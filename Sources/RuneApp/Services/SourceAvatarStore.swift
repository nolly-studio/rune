import AppKit
import CryptoKit
import ImageIO
import RuneCore

/// Pictures for prompt sources: memory (`NSCache`), then a disk cache, then the network.
/// Failures are remembered for a while, so a missing picture costs one request rather than one per scroll.
/// Intentionally non-`@Observable`: individual `PromptAvatar` views receive their resolved `NSImage`
/// directly instead of broadcasting invalidations to every visible row whenever any image loads.
@MainActor
final class SourceAvatarStore {
    static let shared = SourceAvatarStore()

    private static let maxMemoryEntries = 256
    private static let maxMissingEntries = 512

    private let imageCache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = maxMemoryEntries
        return cache
    }()
    private var missingURLs: Set<URL> = []
    private var inFlight: [URL: Task<SourceAvatarFetchOutcome, Never>] = [:]
    private let loader = SourceAvatarLoader()

    private init() {}

    func clearMemoryCache() {
        for task in inFlight.values {
            task.cancel()
        }
        inFlight.removeAll()
        imageCache.removeAllObjects()
        missingURLs.removeAll()
    }

    /// The first picture already known in memory among the candidates.
    func image(for urls: [URL]) -> NSImage? {
        for url in urls {
            if let img = imageCache.object(forKey: url as NSURL) {
                return img
            }
        }
        return nil
    }

    /// Tries each candidate in turn and returns the first loaded picture (if any).
    @discardableResult
    func load(_ urls: [URL]) async -> NSImage? {
        for url in urls {
            if let existing = imageCache.object(forKey: url as NSURL) {
                return existing
            }
            if missingURLs.contains(url) {
                continue
            }
            let task = inFlight[url] ?? Task { [loader] in
                await loader.fetch(url: url)
            }
            inFlight[url] = task
            let outcome = await task.value
            inFlight[url] = nil
            switch outcome {
            case .image(let cgImage):
                let nsImage = NSImage(cgImage: cgImage, size: .zero)
                imageCache.setObject(nsImage, forKey: url as NSURL)
                return nsImage
            case .permanentMiss:
                if missingURLs.count >= Self.maxMissingEntries {
                    missingURLs.removeAll(keepingCapacity: true)
                }
                missingURLs.insert(url)
            case .transientFailure:
                // Never permanently cache offline/rate-limit/5xx failures in memory
                continue
            }
        }
        return nil
    }
}

private enum SourceAvatarFetchOutcome: Sendable {
    case image(CGImage)
    case permanentMiss
    case transientFailure
}

/// Blocks HTTP 3xx redirects to non-public / local-network / non-HTTPS hosts so untrusted `source:` URLs cannot SSRF localhost.
private final class PublicRedirectGuard: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        guard let url = request.url,
              let scheme = url.scheme?.lowercased(),
              scheme == "https",
              let host = url.host,
              PromptSource.isPublicHost(host) else {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}

private actor SourceAvatarLoader {
    private static let pixelSize = 128
    private static let maxBytes = 3_000_000
    private static let keepPicture: TimeInterval = 30 * 24 * 3600
    private static let keepFailure: TimeInterval = 24 * 3600

    private let directory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("\(Bundle.main.bundleIdentifier ?? "Rune")/SourceAvatars", isDirectory: true)
    }()

    private let redirectGuard = PublicRedirectGuard()

    private lazy var session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        configuration.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: configuration, delegate: redirectGuard, delegateQueue: nil)
    }()

    func fetch(url: URL) async -> SourceAvatarFetchOutcome {
        guard url.scheme?.lowercased() == "https",
              let host = url.host,
              PromptSource.isPublicHost(host) else {
            return .permanentMiss
        }

        let file = directory.appendingPathComponent(Self.fileName(for: url))
        if let cached = cachedData(at: file) {
            if cached.isEmpty { return .permanentMiss }
            if let img = Self.decode(cached) { return .image(img) }
            return .permanentMiss
        }

        do {
            let (bytes, response) = try await session.bytes(from: url)
            guard let http = response as? HTTPURLResponse else { return .transientFailure }
            if http.expectedContentLength > Int64(Self.maxBytes) {
                store(Data(), at: file)
                return .permanentMiss
            }
            if http.statusCode == 200 {
                var data = Data()
                if http.expectedContentLength > 0 {
                    data.reserveCapacity(min(Int(http.expectedContentLength), Self.maxBytes))
                }
                for try await byte in bytes {
                    data.append(byte)
                    if data.count > Self.maxBytes {
                        store(Data(), at: file)
                        return .permanentMiss
                    }
                }
                if let image = Self.decode(data) {
                    store(Self.pngData(image) ?? data, at: file)
                    return .image(image)
                }
                store(Data(), at: file)
                return .permanentMiss
            }
            // Rate limits and server trouble are temporary, so only a real "no" is remembered on disk
            if http.statusCode == 404 || http.statusCode == 410 {
                store(Data(), at: file)
                return .permanentMiss
            }
            return .transientFailure
        } catch {
            return .transientFailure
        }
    }

    private func cachedData(at file: URL) -> Data? {
        guard let data = try? Data(contentsOf: file),
              let written = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        else { return nil }
        let lifetime = data.isEmpty ? Self.keepFailure : Self.keepPicture
        return Date().timeIntervalSince(written) < lifetime ? data : nil
    }

    private func store(_ data: Data, at file: URL) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }

    private static func fileName(for url: URL) -> String {
        SHA256.hash(data: Data(url.absoluteString.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    private static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        // An .ico holds several sizes
        let best = (0..<CGImageSourceGetCount(source)).max { width(source, $0) < width(source, $1) } ?? 0
        guard width(source, best) >= 32 else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(source, best, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixelSize
        ] as CFDictionary)
    }

    private static func width(_ source: CGImageSource, _ index: Int) -> Int {
        let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        return properties?[kCGImagePropertyPixelWidth] as? Int ?? 0
    }

    private static func pngData(_ image: CGImage) -> Data? {
        NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    }
}
