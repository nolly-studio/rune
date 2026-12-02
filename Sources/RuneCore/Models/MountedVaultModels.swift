import Foundation

public enum VaultAccessMode: String, CaseIterable, Identifiable, Codable, Equatable, Hashable, Sendable {
    case readOnly
    case readWrite

    public var id: String { rawValue }

    public var displayLabel: String {
        switch self {
        case .readOnly: return "Read-only"
        case .readWrite: return "Read & write"
        }
    }

    public var shortLabel: String {
        switch self {
        case .readOnly: return "Read-only"
        case .readWrite: return "Writable"
        }
    }

    public var summary: String {
        switch self {
        case .readOnly:
            return "Browse, search, and copy prompts safely without writing to this folder."
        case .readWrite:
            return "Edit and save Markdown prompts directly inside this folder."
        }
    }

    public var systemImage: String {
        switch self {
        case .readOnly: return "lock"
        case .readWrite: return "pencil"
        }
    }
}

public enum VaultSyncState: String, Codable, Equatable, Hashable, Sendable {
    case localOnly
    case idle
    case syncing
    case upToDate
    case dirtyLocal
    case diverged
    case missingOnDisk
    case error

    public var displayLabel: String {
        switch self {
        case .localOnly: return "Local folder"
        case .idle: return "Ready to sync"
        case .syncing: return "Syncing…"
        case .upToDate: return "Up to date"
        case .dirtyLocal: return "Local changes"
        case .diverged: return "Branch diverged"
        case .missingOnDisk: return "Folder missing"
        case .error: return "Sync failed"
        }
    }

    public var systemImage: String {
        switch self {
        case .localOnly: return "folder"
        case .idle: return "arrow.triangle.2.circlepath"
        case .syncing: return "arrow.triangle.2.circlepath"
        case .upToDate: return "checkmark.circle"
        case .dirtyLocal: return "pencil.circle"
        case .diverged: return "arrow.triangle.branch"
        case .missingOnDisk: return "folder.badge.questionmark"
        case .error: return "exclamationmark.triangle"
        }
    }

    public var needsAttention: Bool {
        switch self {
        case .dirtyLocal, .diverged, .missingOnDisk, .error:
            return true
        case .localOnly, .idle, .syncing, .upToDate:
            return false
        }
    }
}

public struct MountedVault: Identifiable, Codable, Equatable, Hashable, Sendable {
    /// Stable slug identifier, e.g. `"team-engineering"`.
    public let id: String
    public var name: String
    /// Stored with `~` abbreviation for cross-Mac portability.
    public var path: String
    public var accessMode: VaultAccessMode
    public var isEnabled: Bool
    public var includeTeamSkills: Bool
    public var gitRemoteURL: String?
    public var gitBranch: String?
    public var autoSyncOnLaunch: Bool
    public var lastSyncedAt: Date?
    public var lastSyncError: String?

    public init(
        id: String,
        name: String,
        path: String,
        accessMode: VaultAccessMode = .readOnly,
        isEnabled: Bool = true,
        includeTeamSkills: Bool = true,
        gitRemoteURL: String? = nil,
        gitBranch: String? = nil,
        autoSyncOnLaunch: Bool = false,
        lastSyncedAt: Date? = nil,
        lastSyncError: String? = nil
    ) {
        self.id = id
        self.name = name
        self.path = path
        self.accessMode = accessMode
        self.isEnabled = isEnabled
        self.includeTeamSkills = includeTeamSkills
        self.gitRemoteURL = gitRemoteURL
        self.gitBranch = gitBranch
        self.autoSyncOnLaunch = autoSyncOnLaunch
        self.lastSyncedAt = lastSyncedAt
        self.lastSyncError = lastSyncError
    }

    public func resolvedURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "~" {
            return homeDirectory.standardizedFileURL
        }
        if trimmed.hasPrefix("~/") {
            let relative = String(trimmed.dropFirst(2))
            return homeDirectory
                .appendingPathComponent(relative, isDirectory: true)
                .standardizedFileURL
        }
        return URL(fileURLWithPath: trimmed, isDirectory: true).standardizedFileURL
    }

    public static func abbreviatePath(
        _ url: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        func stripTrailingSlash(_ value: String) -> String {
            var copy = value
            while copy.count > 1 && copy.hasSuffix("/") {
                copy.removeLast()
            }
            return copy
        }

        let candidatePath = stripTrailingSlash(url.standardizedFileURL.path)
        let homePath = stripTrailingSlash(homeDirectory.standardizedFileURL.path)
        if candidatePath == homePath {
            return "~"
        }
        if candidatePath.hasPrefix(homePath + "/") {
            return "~/" + String(candidatePath.dropFirst(homePath.count + 1))
        }

        let resolvedCandidate = stripTrailingSlash(url.resolvingSymlinksInPath().standardizedFileURL.path)
        let resolvedHome = stripTrailingSlash(homeDirectory.resolvingSymlinksInPath().standardizedFileURL.path)
        if resolvedCandidate == resolvedHome {
            return "~"
        }
        if resolvedCandidate.hasPrefix(resolvedHome + "/") {
            return "~/" + String(resolvedCandidate.dropFirst(resolvedHome.count + 1))
        }

        return candidatePath
    }

    public static func abbreviatePath(
        _ rawPath: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> String {
        let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed == "~" || trimmed.hasPrefix("~/") {
            var normalized = trimmed
            while normalized.count > 2 && normalized.hasSuffix("/") {
                normalized.removeLast()
            }
            return normalized
        }
        let targetURL = URL(fileURLWithPath: trimmed, isDirectory: true)
        return abbreviatePath(targetURL, homeDirectory: homeDirectory)
    }

    public var isGitBacked: Bool {
        !(gitRemoteURL?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    public var displayPath: String {
        path
    }

    /// Converts a human vault name into a readable lowercase kebab-case slug (e.g. `"Team Engineering"` -> `"team-engineering"`).
    public static func slugifyName(_ raw: String) -> String {
        let folded = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()

        var result = ""
        var lastWasHyphen = false
        for scalar in folded.unicodeScalars {
            let isAlnum = (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
            if isAlnum {
                result.append(Character(scalar))
                lastWasHyphen = false
            } else if !lastWasHyphen && !result.isEmpty {
                result.append("-")
                lastWasHyphen = true
            }
        }

        while result.hasSuffix("-") {
            result.removeLast()
        }

        if result.count > 48 {
            result = String(result.prefix(48))
            while result.hasSuffix("-") {
                result.removeLast()
            }
        }

        return result.isEmpty ? "vault" : result
    }

    /// Extracts a readable repository name from an HTTPS, SSH, SCP-style, or file Git URL.
    public static func suggestedRepoName(from remoteURL: String) -> String? {
        var trimmed = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.hasPrefix("-") else { return nil }
        while trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        if trimmed.lowercased().hasSuffix(".git") {
            trimmed = String(trimmed.dropLast(4))
        }
        let lastSegment: String
        if let slashIdx = trimmed.lastIndex(of: "/") {
            lastSegment = String(trimmed[trimmed.index(after: slashIdx)...])
        } else if let colonIdx = trimmed.lastIndex(of: ":") {
            lastSegment = String(trimmed[trimmed.index(after: colonIdx)...])
        } else {
            return nil
        }
        let cleaned = lastSegment.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }

    /// Default directory where Rune clones mounted team Git vaults.
    public static func defaultCloneBaseDirectory(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory
            .appendingPathComponent("Library/Application Support/Rune/MountedVaults", isDirectory: true)
            .standardizedFileURL
    }

    public static func defaultCloneDirectory(
        forSlug slug: String,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let safeSlug = slugifyName(slug)
        return defaultCloneBaseDirectory(homeDirectory: homeDirectory)
            .appendingPathComponent(safeSlug, isDirectory: true)
            .standardizedFileURL
    }
}

public struct MountedVaultRegistryPayload: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var vaults: [MountedVault]

    public init(
        version: Int = MountedVaultRegistryPayload.currentVersion,
        vaults: [MountedVault] = []
    ) {
        self.version = version
        self.vaults = vaults
    }
}

public struct TeamSkillCandidate: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { "\(vaultID)::\(slug)" }
    public let vaultID: String
    public let vaultName: String
    public let slug: String
    public let name: String
    public let description: String
    public let directoryURL: URL
    public let markdownFileURL: URL
    public let supportingFiles: [SkillSupportingFile]
    public let hasExecutableScripts: Bool
    public let alreadyInstalledLocally: Bool

    public init(
        vaultID: String,
        vaultName: String,
        slug: String,
        name: String,
        description: String,
        directoryURL: URL,
        markdownFileURL: URL,
        supportingFiles: [SkillSupportingFile] = [],
        hasExecutableScripts: Bool = false,
        alreadyInstalledLocally: Bool = false
    ) {
        self.vaultID = vaultID
        self.vaultName = vaultName
        self.slug = slug
        self.name = name
        self.description = description
        self.directoryURL = directoryURL
        self.markdownFileURL = markdownFileURL
        self.supportingFiles = supportingFiles
        self.hasExecutableScripts = hasExecutableScripts
        self.alreadyInstalledLocally = alreadyInstalledLocally
    }

    public var scriptFiles: [SkillSupportingFile] {
        supportingFiles.filter(\.isExecutableOrScript)
    }

    public var descriptionTokens: Int {
        description.isEmpty ? 0 : max(1, Int((Double(description.count) / 4.0).rounded()))
    }
}
