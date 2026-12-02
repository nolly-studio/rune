import Foundation

public enum VaultAccessMode: String, Codable, Equatable, Hashable, Sendable {
    case readOnly
    case readWrite

    public var displayLabel: String {
        switch self {
        case .readOnly: return "Read-only"
        case .readWrite: return "Read & write"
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
}
