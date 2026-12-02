import Foundation
import AppKit
import RuneCore

struct InstalledAppInfo {
    let bundleID: String
    let appURL: URL
    let displayName: String
    let icon: NSImage
    let declaredSchemes: Set<String>
}

/// Discovers installed desktop AI harnesses and custom `.app` bundles via LaunchServices
/// without shell commands or directory scanning, caching their native macOS icons and URL schemes.
@MainActor
final class InstalledHarnessDetector {
    static let shared = InstalledHarnessDetector()

    private var iconCache: [String: NSImage] = [:]
    private var appCacheByBundleID: [String: InstalledAppInfo] = [:]

    private init() {}

    /// Scans all built-in harnesses plus user-defined custom desktop destinations and returns
    /// installed app metadata keyed by matched bundle identifier.
    func refresh(customDesktopDestinations: [CustomDesktopDestination]) -> [String: InstalledAppInfo] {
        var candidateBundleIDs = Set<String>()
        for harness in DesktopHarnessCatalog.allHarnesses {
            candidateBundleIDs.formUnion(harness.candidateBundleIDs)
        }
        for custom in customDesktopDestinations {
            candidateBundleIDs.formUnion(custom.bundleIdentifiers)
        }

        var discovered: [String: InstalledAppInfo] = [:]
        for bundleID in candidateBundleIDs {
            if let info = resolveInstalledApp(bundleID: bundleID) {
                discovered[bundleID] = info
            }
        }

        appCacheByBundleID = discovered
        return discovered
    }

    func installedInfo(for bundleID: String) -> InstalledAppInfo? {
        if let cached = appCacheByBundleID[bundleID] {
            if FileManager.default.fileExists(atPath: cached.appURL.path) {
                return cached
            }
            appCacheByBundleID.removeValue(forKey: bundleID)
        }
        if let resolved = resolveInstalledApp(bundleID: bundleID) {
            appCacheByBundleID[bundleID] = resolved
            return resolved
        }
        return nil
    }

    func installedInfo(for descriptor: DesktopHarnessDescriptor) -> InstalledAppInfo? {
        for bundleID in descriptor.candidateBundleIDs {
            if let info = installedInfo(for: bundleID) {
                return info
            }
        }
        return nil
    }

    func installedInfo(for custom: CustomDesktopDestination) -> InstalledAppInfo? {
        for bundleID in custom.bundleIdentifiers {
            if let info = installedInfo(for: bundleID) {
                return info
            }
        }
        return nil
    }

    /// Returns true if the target app bundle declares `scheme` in its Info.plist
    /// or is registered with LaunchServices as the handler for `<scheme>://`.
    func supportsScheme(_ scheme: String, appInfo: InstalledAppInfo) -> Bool {
        let normalized = scheme.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        if appInfo.declaredSchemes.contains(normalized) {
            return true
        }
        if let probeURL = URL(string: "\(normalized)://"),
           let handlerURL = NSWorkspace.shared.urlForApplication(toOpen: probeURL) {
            return handlerURL.standardizedFileURL == appInfo.appURL.standardizedFileURL
        }
        return false
    }

    /// Reads bundle identifier, human display name, and native icon from a user-selected `.app` bundle.
    func inspectAppBundle(at appURL: URL) -> InstalledAppInfo? {
        let standardized = appURL.standardizedFileURL
        guard let bundle = Bundle(url: standardized),
              let bundleID = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              !bundleID.isEmpty else {
            return nil
        }

        let displayName = Self.displayName(for: bundle, appURL: standardized)
        let icon = Self.loadAppIcon(at: standardized, cacheKey: bundleID, cache: &iconCache)
        let schemes = Self.declaredURLSchemes(in: bundle)
        let info = InstalledAppInfo(
            bundleID: bundleID,
            appURL: standardized,
            displayName: displayName,
            icon: icon,
            declaredSchemes: schemes
        )
        appCacheByBundleID[bundleID] = info
        return info
    }

    // MARK: - Private Helpers

    private func resolveInstalledApp(bundleID: String) -> InstalledAppInfo? {
        guard let appURL = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return nil
        }
        let standardized = appURL.standardizedFileURL
        guard FileManager.default.fileExists(atPath: standardized.path),
              !standardized.path.contains("/.Trash/") else {
            return nil
        }
        let bundle = Bundle(url: standardized)
        let displayName = bundle.map { Self.displayName(for: $0, appURL: standardized) }
            ?? standardized.deletingPathExtension().lastPathComponent
        let icon = Self.loadAppIcon(at: standardized, cacheKey: bundleID, cache: &iconCache)
        let schemes = bundle.map(Self.declaredURLSchemes(in:)) ?? []
        return InstalledAppInfo(
            bundleID: bundleID,
            appURL: standardized,
            displayName: displayName,
            icon: icon,
            declaredSchemes: schemes
        )
    }

    private static func displayName(for bundle: Bundle, appURL: URL) -> String {
        if let display = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String,
           !display.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return display.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String,
           !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return name.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return appURL.deletingPathExtension().lastPathComponent
    }

    private static func loadAppIcon(
        at appURL: URL,
        cacheKey: String,
        cache: inout [String: NSImage]
    ) -> NSImage {
        if let existing = cache[cacheKey] {
            return existing
        }
        let icon = NSWorkspace.shared.icon(forFile: appURL.path)
        icon.size = NSSize(width: 32, height: 32)
        cache[cacheKey] = icon
        return icon
    }

    private static func declaredURLSchemes(in bundle: Bundle) -> Set<String> {
        guard let urlTypes = bundle.object(forInfoDictionaryKey: "CFBundleURLTypes") as? [[String: Any]] else {
            return []
        }
        var schemes = Set<String>()
        for entry in urlTypes {
            if let list = entry["CFBundleURLSchemes"] as? [String] {
                for raw in list {
                    let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                    if !clean.isEmpty {
                        schemes.insert(clean)
                    }
                }
            }
        }
        return schemes
    }
}
