import Foundation

/// One credit parsed out of a prompt's free-form `source:` frontmatter.
public struct PromptSource: Equatable, Hashable, Identifiable, Sendable {
    public enum Kind: String, Equatable, Hashable, Sendable {
        case x
        case github
        case youtube
        case web
        case text
    }

    public let kind: Kind
    /// What the reader sees first: "@handle", "owner/repo", a person, a site.
    public let label: String
    /// Quiet second half: a folder in a repo, a page title, a note. May be empty.
    public let detail: String
    public let url: URL?

    public var id: String { "\(kind.rawValue)|\(label)|\(detail)|\(url?.absoluteString ?? "")" }

    private static let reservedXHandles: Set<String> = ["i", "home", "search", "intent", "share", "hashtag", "explore"]
    private static let reservedGitHubHandles: Set<String> = ["orgs", "topics", "features", "marketplace", "search", "sponsors", "settings"]
    private static let blockedTLDs: Set<String> = [
        "local", "internal", "lan", "home", "localhost", "test", "invalid", "example",
        "arpa", "corp", "intranet", "localdomain", "private"
    ]
    private static let blockedSuffixes: [String] = [".ts.net", ".nip.io", ".sslip.io", ".xip.io"]
    private static let dotCharSet = CharacterSet(charactersIn: ".")

    private static func isValidXHandle(_ handle: String) -> Bool {
        let utf8 = handle.utf8
        guard (1...15).contains(utf8.count) else { return false }
        return utf8.allSatisfy { b in
            (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 95
        }
    }

    private static func isValidGitHubHandle(_ handle: String) -> Bool {
        let utf8 = handle.utf8
        guard (1...39).contains(utf8.count), let first = utf8.first else { return false }
        let firstOK = (first >= 65 && first <= 90) || (first >= 97 && first <= 122) || (first >= 48 && first <= 57)
        guard firstOK else { return false }
        return utf8.dropFirst().allSatisfy { b in
            (b >= 65 && b <= 90) || (b >= 97 && b <= 122) || (b >= 48 && b <= 57) || b == 45
        }
    }

    /// Where a picture of whoever this credits can be found, best first. Empty when there is no one to show.
    public var avatarURLs: [URL] {
        guard let url, let host = url.host()?.lowercased() else { return [] }
        let first = url.path.split(separator: "/").first.map(String.init) ?? ""

        switch kind {
        case .x:
            guard Self.isValidXHandle(first),
                  !Self.reservedXHandles.contains(first.lowercased()) else { return [] }
            // X has no public picture URL; without fallback=false a stand-in image comes back as a success
            return [URL(string: "https://unavatar.io/x/\(first)?fallback=false")].compactMap(\.self)
        case .github:
            guard Self.isValidGitHubHandle(first),
                  !Self.reservedGitHubHandles.contains(first.lowercased()) else { return [] }
            return [URL(string: "https://github.com/\(first).png?size=128")].compactMap(\.self)
        case .web:
            guard Self.isPublicHost(host) else { return [] }
            return ["apple-touch-icon.png", "favicon.ico"].compactMap { URL(string: "https://\(host)/\($0)") }
        case .youtube, .text:
            return []
        }
    }

    /// Imported prompts can name any host, so nothing on the local network is ever contacted.
    public static func isPublicHost(_ host: String) -> Bool {
        let lower = host.lowercased().trimmingCharacters(in: dotCharSet)
        let parts = lower.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count >= 2,
              !lower.contains(":"),
              parts.allSatisfy({ !$0.isEmpty }),
              let last = parts.last else {
            return false
        }
        // Reject IPv4/hex-IP literals (e.g. 127.0.0.1, 127.0.0.0x1): TLD must be strictly 2+ ASCII letters.
        guard last.count >= 2,
              last.allSatisfy({ $0.isASCII && $0.isLetter }) else {
            return false
        }
        if blockedTLDs.contains(String(last)) {
            return false
        }
        if blockedSuffixes.contains(where: { lower.hasSuffix($0) }) {
            return false
        }
        return true
    }

    public init(kind: Kind, label: String, detail: String = "", url: URL? = nil) {
        self.kind = kind
        self.label = label
        self.detail = detail
        self.url = url
    }
}

extension PromptItem {
    public var sources: [PromptSource] {
        _derived.sources(for: extraFrontmatter["source"] ?? "")
    }

    public var sourceByline: String? {
        _derived.byline(for: extraFrontmatter["source"] ?? "")
    }

    public var sourceAvatarURLs: [URL] {
        _derived.avatarURLs(for: extraFrontmatter["source"] ?? "")
    }
}

/// Reads the `source:` line people actually write ("Jane Street · @name (https://…) · file: https://…")
/// into separate credits. The frontmatter itself is never rewritten.
public enum PromptAttribution {
    private static let genericLabels: Set<String> = ["", "file", "link", "source", "url", "via", "repo", "post", "from"]
    private static let cleanLabelChars = CharacterSet(charactersIn: " \t()[]:,;-|")
    private static let cleanNoteChars = CharacterSet(charactersIn: " \t()[]:,;-|.")
    private static let trailingPunctuation: Set<Character> = [",", ".", ";", ":", "!", "?"]
    private static let linkRegex: NSRegularExpression? = try? NSRegularExpression(
        pattern: #"\[([^\]]+)\]\((https?://[^\s)]+)\)|(https?://(?:[^\s()<>]|\([^\s()<>]*\))+)"#,
        options: [.caseInsensitive]
    )

    /// The picture that stands for a whole prompt: a person first, then the site it came from.
    public static func avatarURLs(for sources: [PromptSource]) -> [URL] {
        guard !sources.isEmpty else { return [] }
        let people = sources.filter { $0.kind == .x || $0.kind == .github }
        let sites = sources.filter { $0.kind == .web }
        return (people + sites).flatMap(\.avatarURLs)
    }

    /// The short name a list row shows for a prompt's sources.
    public static func byline(for sources: [PromptSource]) -> String? {
        guard !sources.isEmpty else { return nil }
        let person = sources.first { $0.kind == .x } ?? sources.first { $0.kind == .github } ?? sources.first { $0.url != nil }
        return person?.label
    }

    public static func parse(_ raw: String) -> [PromptSource] {
        guard !raw.isEmpty else { return [] }
        var seen = Set<String>()
        return raw
            .replacingOccurrences(of: "\n", with: " · ")
            .components(separatedBy: " · ")
            .flatMap(parseSegment)
            .filter { seen.insert($0.id).inserted }
    }

    // MARK: - Segments

    private static func parseSegment(_ rawSegment: String) -> [PromptSource] {
        let segment = rawSegment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !segment.isEmpty else { return [] }

        let links = linkMatches(in: segment)
        guard !links.isEmpty else {
            if let url = bareDomainURL(segment) {
                return [makeSource(url: url, label: "", note: "")]
            }
            return [PromptSource(kind: .text, label: segment)]
        }

        var sources: [PromptSource] = []
        var cursor = segment.startIndex
        for (index, link) in links.enumerated() {
            let before = cleanLabel(String(segment[cursor..<link.range.lowerBound]))
            let isLast = index == links.count - 1
            let after = isLast ? cleanNote(String(segment[link.range.upperBound...])) : ""
            sources.append(makeSource(url: link.url, label: link.title ?? before, note: after))
            cursor = link.range.upperBound
        }
        return sources
    }

    private struct LinkMatch {
        let range: Range<String.Index>
        let url: URL
        let title: String?
    }

    private static func linkMatches(in text: String) -> [LinkMatch] {
        // Fast skip if there is no `http` substring (case-insensitive)
        guard text.range(of: "http", options: [.caseInsensitive, .literal]) != nil,
              let regex = linkRegex else {
            return []
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.matches(in: text, range: nsRange).compactMap { match -> LinkMatch? in
            if match.range(at: 2).location != NSNotFound,
               let fullRange = Range(match.range, in: text),
               let targetRange = Range(match.range(at: 2), in: text),
               let url = webURL(String(text[targetRange])) {
                let title = Range(match.range(at: 1), in: text).map { String(text[$0]) }
                return LinkMatch(range: fullRange, url: url, title: title)
            }
            guard match.range(at: 3).location != NSNotFound,
                  let bareRange = Range(match.range(at: 3), in: text) else {
                return nil
            }
            var trimmed = text[bareRange]
            while let last = trimmed.last, trailingPunctuation.contains(last) {
                trimmed.removeLast()
            }
            guard let url = webURL(String(trimmed)) else { return nil }
            return LinkMatch(range: trimmed.startIndex..<trimmed.endIndex, url: url, title: nil)
        }
    }

    // MARK: - Naming

    private static func makeSource(url: URL, label: String, note: String) -> PromptSource {
        let host = displayHost(url)
        let path = url.path.split(separator: "/").map(String.init)
        let isGenericLabel = genericLabels.contains(label.lowercased())
        let kind = kind(forHost: host)

        switch kind {
        case .x:
            let handle = path.first.map { "@\($0)" } ?? host
            return PromptSource(kind: kind, label: isGenericLabel ? handle : label, detail: note, url: url)
        case .github:
            let repo = path.count >= 2 ? "\(path[0])/\(path[1])" : (path.first ?? host)
            let leaf = path.count > 4 ? path.last ?? "" : ""
            return PromptSource(
                kind: kind,
                label: isGenericLabel ? repo : label,
                detail: note.isEmpty ? (isGenericLabel ? leaf : repo) : note,
                url: url
            )
        case .youtube, .web, .text:
            let page = path.last.map(readableSlug) ?? ""
            return PromptSource(
                kind: kind,
                label: isGenericLabel ? host : label,
                detail: note.isEmpty ? (isGenericLabel ? page : host) : note,
                url: url
            )
        }
    }

    private static func kind(forHost host: String) -> PromptSource.Kind {
        switch host {
        case "x.com", "twitter.com", "mobile.twitter.com": return .x
        case "github.com", "gist.github.com", "raw.githubusercontent.com": return .github
        case "youtube.com", "m.youtube.com", "youtu.be": return .youtube
        default: return .web
        }
    }

    private static func displayHost(_ url: URL) -> String {
        let host = (url.host() ?? "").lowercased()
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }

    /// "how-to-be-more-ambitious" reads as "How to be more ambitious". Opaque ids are dropped.
    private static func readableSlug(_ slug: String) -> String {
        let stem = (slug as NSString).deletingPathExtension
        let words = stem.split(whereSeparator: { $0 == "-" || $0 == "_" })
        guard words.count >= 2, stem.contains(where: \.isLetter) else { return "" }
        let sentence = words.joined(separator: " ")
        return sentence.prefix(1).uppercased() + sentence.dropFirst()
    }

    // MARK: - Cleanup

    private static func cleanLabel(_ raw: String) -> String {
        raw.trimmingCharacters(in: cleanLabelChars)
    }

    private static func cleanNote(_ raw: String) -> String {
        raw.trimmingCharacters(in: cleanNoteChars)
    }

    private static func webURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
              let host = url.host(), !host.isEmpty else {
            return nil
        }
        return url
    }

    private static let bareDomainTLDs: Set<String> = [
        "com", "org", "net", "io", "dev", "ai", "co", "app", "me", "xyz", "edu", "gov", "blog", "so"
    ]

    /// Treats "felixrieseberg.com/some-page" as a link, but leaves "SKILL.md" and "Node.js" as text.
    private static func bareDomainURL(_ text: String) -> URL? {
        guard !text.contains(where: \.isWhitespace), !text.contains("@") else { return nil }
        let host = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
        let parts = host.lowercased().split(separator: ".")
        guard parts.count >= 2, let tld = parts.last, bareDomainTLDs.contains(String(tld)) else { return nil }
        return webURL("https://\(text)")
    }
}
