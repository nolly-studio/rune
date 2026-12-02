import Foundation

/// A folder macOS keeps private from every app until the user allows that app.
/// Rune is allowed into its own vault; another AI app asked to save there may not be.
public enum ProtectedVaultLocation: String, Equatable, Sendable, CaseIterable {
    case documents
    case desktop
    case downloads
    case iCloudDrive

    /// The folder's name in a sentence: "Your vault is in Documents".
    public var displayName: String {
        switch self {
        case .documents: return "Documents"
        case .desktop: return "Desktop"
        case .downloads: return "Downloads"
        case .iCloudDrive: return "iCloud Drive"
        }
    }

    /// The switch under an app's name in Privacy & Security > Files & Folders.
    public var settingsSwitchName: String {
        switch self {
        case .documents: return "Documents Folder"
        case .desktop: return "Desktop Folder"
        case .downloads: return "Downloads Folder"
        case .iCloudDrive: return "iCloud Drive"
        }
    }

    private var relativeRoot: String {
        switch self {
        case .documents: return "Documents"
        case .desktop: return "Desktop"
        case .downloads: return "Downloads"
        case .iCloudDrive: return "Library/Mobile Documents"
        }
    }

    private func root(in homeDirectory: URL) -> String {
        homeDirectory.appendingPathComponent(relativeRoot, isDirectory: true)
            .resolvingSymlinksInPath()
            .standardizedFileURL
            .path
    }

    /// The protected folder a vault sits inside, at any depth.
    public static func containing(
        _ vaultURL: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> ProtectedVaultLocation? {
        let path = vaultURL.resolvingSymlinksInPath().standardizedFileURL.path.lowercased()
        return allCases.first { location in
            let root = location.root(in: homeDirectory).lowercased()
            return path == root || path.hasPrefix(root + "/")
        }
    }

    /// Where a vault could move so that no app needs permission: the same folder name, directly in the home folder.
    ///
    /// Offered only for a folder sitting directly in Documents, Desktop or Downloads. A vault in iCloud Drive
    /// would stop syncing, and one nested deeper is usually part of something else (an Obsidian vault, a project).
    public static func unprotectedDestination(
        for vaultURL: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL? {
        guard let location = containing(vaultURL, homeDirectory: homeDirectory), location != .iCloudDrive else {
            return nil
        }
        let standardized = vaultURL.standardizedFileURL
        guard standardized.deletingLastPathComponent().path == location.root(in: homeDirectory) else { return nil }
        return homeDirectory.standardizedFileURL
            .appendingPathComponent(standardized.lastPathComponent, isDirectory: true)
    }
}

/// What another AI app opens when macOS will not let it into the vault: `rune://vault-access?app=Claude%20Code`.
public struct VaultAccessRequest: Equatable, Sendable, Identifiable {
    public static let scheme = "rune"
    public static let host = "vault-access"

    /// The app that was refused, as it named itself. Nil when it did not say.
    public let appName: String?

    public var id: String { appName ?? "" }

    public init(appName: String? = nil) {
        self.appName = Self.cleaned(appName)
    }

    public init?(url: URL) {
        guard url.scheme?.lowercased() == Self.scheme, url.host?.lowercased() == Self.host else { return nil }
        let name = URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?
            .first { $0.name == "app" }?
            .value
        self.init(appName: name)
    }

    /// Other names the same app goes by in System Settings.
    /// Claude's desktop app runs its coding agent as a separate app called Claude Code, and macOS lists that one.
    public var alsoListedAs: [String] {
        switch appName?.lowercased() {
        case "claude": return ["Claude Code"]
        case "claude code": return ["Claude"]
        default: return []
        }
    }

    /// Anything can open a `rune://` link, and the name is shown to the user as written.
    /// So it is kept to one short plain line: letters, digits, spaces and a few separators.
    private static func cleaned(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let allowedPunctuation: Set<Character> = [" ", ".", "-", "_", "+"]
        let kept = raw.filter { $0.isLetter || $0.isNumber || allowedPunctuation.contains($0) }
        let collapsed = kept.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        let name = String(collapsed.prefix(40)).trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
    }
}

public enum VaultRelocationError: LocalizedError, Equatable, Sendable {
    case vaultMissing(String)
    case destinationInUse(String)

    public var errorDescription: String? {
        switch self {
        case .vaultMissing(let path):
            return "There is no vault folder at \(path) to move."
        case .destinationInUse(let path):
            return "\(path) already has files in it. Move or rename that folder, then try again."
        }
    }
}

extension PromptVaultStore {
    /// Moves the whole vault folder, its hidden `.rune` settings included, and returns a store for the new place.
    /// Never merges: a destination that already holds files is refused. An empty folder there is replaced.
    public func relocated(to destination: URL) throws -> PromptVaultStore {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: vaultURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw VaultRelocationError.vaultMissing(Self.displayPath(vaultURL))
        }

        let resolvedSource = vaultURL.resolvingSymlinksInPath().standardizedFileURL.path
        let resolvedDestination = destination.resolvingSymlinksInPath().standardizedFileURL.path
        if resolvedDestination.caseInsensitiveCompare(resolvedSource) == .orderedSame {
            return self
        }
        if resolvedDestination.lowercased().hasPrefix(resolvedSource.lowercased() + "/") {
            throw VaultRelocationError.destinationInUse(Self.displayPath(destination))
        }

        if fm.fileExists(atPath: destination.path, isDirectory: &isDirectory) {
            let contents = isDirectory.boolValue
                ? try fm.contentsOfDirectory(atPath: destination.path).filter { $0 != ".DS_Store" }
                : [destination.lastPathComponent]
            guard contents.isEmpty else {
                throw VaultRelocationError.destinationInUse(Self.displayPath(destination))
            }
            try fm.removeItem(at: destination)
        }

        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: vaultURL, to: destination)
        return PromptVaultStore(vaultURL: destination)
    }

    private static func displayPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
