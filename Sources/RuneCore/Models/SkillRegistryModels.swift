import Foundation

public struct RegistrySkillSummary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String            // e.g. "vercel-labs/agent-skills/web-design-guidelines"
    public let skillId: String       // folder slug
    public let name: String
    public let source: String        // "owner/repo"
    public let installs: Int?
    public let description: String?

    public init(
        id: String,
        skillId: String,
        name: String,
        source: String,
        installs: Int? = nil,
        description: String? = nil
    ) {
        self.id = id
        self.skillId = skillId
        self.name = name
        self.source = source
        self.installs = installs
        self.description = description
    }

    public var formattedInstalls: String? {
        guard let installs, installs > 0 else { return nil }
        if installs >= 1_000_000 {
            return String(format: "%.1fM", Double(installs) / 1_000_000.0)
        }
        if installs >= 1_000 {
            return String(format: "%.1fk", Double(installs) / 1_000.0)
        }
        return "\(installs)"
    }
}

public enum ParsedSkillSource: Equatable, Hashable, Sendable {
    case github(owner: String, repo: String, skillFilter: String? = nil, branch: String? = nil, subpath: String? = nil)
    case skillsPack(packID: String)

    public var canonicalSource: String {
        switch self {
        case .github(let owner, let repo, _, _, _):
            return "\(owner)/\(repo)"
        case .skillsPack(let packID):
            return "skills.sh/p/\(packID)"
        }
    }

    public var sourceURL: String {
        switch self {
        case .github(let owner, let repo, _, _, _):
            return "https://github.com/\(owner)/\(repo).git"
        case .skillsPack(let packID):
            return "https://skills.sh/p/\(packID)"
        }
    }

    public var skillFilter: String? {
        switch self {
        case .github(_, _, let filter, _, _):
            return filter
        case .skillsPack:
            return nil
        }
    }
}

public struct SkillSafetyReport: Codable, Equatable, Sendable {
    public enum RiskLevel: String, Codable, Equatable, Sendable {
        case instructionsOnly
        case includesScripts
    }

    public static let scriptFileExtensions: Set<String> = [
        "sh", "bash", "zsh", "fish",
        "py", "js", "mjs", "cjs", "ts", "mts", "cts",
        "rb", "pl", "php", "command",
        "scpt", "applescript", "ps1", "bat", "cmd", "exe"
    ]

    public let riskLevel: RiskLevel
    public let fileCount: Int
    public let scriptFiles: [String]
    public let totalBytes: Int

    public init(
        riskLevel: RiskLevel,
        fileCount: Int,
        scriptFiles: [String],
        totalBytes: Int
    ) {
        self.riskLevel = riskLevel
        self.fileCount = fileCount
        self.scriptFiles = scriptFiles
        self.totalBytes = totalBytes
    }

    public var hasScripts: Bool {
        riskLevel == .includesScripts || !scriptFiles.isEmpty
    }

    public var summaryBadgeTitle: String {
        switch riskLevel {
        case .instructionsOnly:
            return "Instructions only"
        case .includesScripts:
            return "Includes scripts — review before enabling"
        }
    }

    public var formattedTotalBytes: String {
        ByteCountFormatter.string(fromByteCount: Int64(totalBytes), countStyle: .file)
    }

    public static func isScriptRelativePath(_ relativePath: String) -> Bool {
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        let ext = (normalized as NSString).pathExtension.lowercased()
        if scriptFileExtensions.contains(ext) {
            return true
        }
        let components = normalized.split(separator: "/").map { $0.lowercased() }
        if let first = components.first, first == "scripts" || first == "script" || first == "bin" {
            let docExtensions: Set<String> = ["md", "markdown", "txt", "json", "yaml", "yml"]
            return !docExtensions.contains(ext)
        }
        return false
    }

    public static func analyze(files: [String: Data], executablePaths: Set<String> = []) -> SkillSafetyReport {
        var scripts: [String] = []
        var totalBytes = 0

        for path in files.keys.sorted() {
            let data = files[path] ?? Data()
            totalBytes += data.count
            if isScriptRelativePath(path) || executablePaths.contains(path) || hasShebang(data) {
                scripts.append(path)
            }
        }

        return SkillSafetyReport(
            riskLevel: scripts.isEmpty ? .instructionsOnly : .includesScripts,
            fileCount: files.count,
            scriptFiles: scripts,
            totalBytes: totalBytes
        )
    }

    private static func hasShebang(_ data: Data) -> Bool {
        guard data.count >= 2 else { return false }
        let prefix = data.prefix(2)
        return prefix.elementsEqual([0x23, 0x21]) // "#!"
    }
}

public struct StagedSkillInstall: Identifiable, Codable, Equatable, Sendable {
    public var id: String { slug }
    public let slug: String
    public let name: String
    public let description: String
    public let source: String
    public let sourceURL: String
    public let skillPath: String
    public let rawSkillMarkdown: String
    public let files: [String: Data]  // relative path -> raw bytes
    public let computedHash: String   // SHA-256 hex digest
    public let safety: SkillSafetyReport
    public let alreadyInstalled: Bool
    public let remoteTreeSHA: String?

    public init(
        slug: String,
        name: String,
        description: String,
        source: String,
        sourceURL: String,
        skillPath: String,
        rawSkillMarkdown: String,
        files: [String: Data],
        computedHash: String,
        safety: SkillSafetyReport,
        alreadyInstalled: Bool,
        remoteTreeSHA: String? = nil
    ) {
        self.slug = slug
        self.name = name
        self.description = description
        self.source = source
        self.sourceURL = sourceURL
        self.skillPath = skillPath
        self.rawSkillMarkdown = rawSkillMarkdown
        self.files = files
        self.computedHash = computedHash
        self.safety = safety
        self.alreadyInstalled = alreadyInstalled
        self.remoteTreeSHA = remoteTreeSHA
    }

    public var estimatedDescriptionTokens: Int {
        description.isEmpty ? 0 : max(1, Int((Double(description.count) / 4.0).rounded()))
    }

    public var loadBand: ContextLoadBand {
        ContextLoadBand.forSkillTokens(estimatedDescriptionTokens)
    }
}

public struct SkillLockEntry: Codable, Equatable, Sendable {
    public var source: String
    public var sourceType: String     // "github", "local", etc.
    public var sourceUrl: String?
    public var skillPath: String?
    public var computedHash: String?
    public var skillFolderHash: String?
    public var installedAt: String
    public var updatedAt: String

    public init(
        source: String,
        sourceType: String,
        sourceUrl: String? = nil,
        skillPath: String? = nil,
        computedHash: String? = nil,
        skillFolderHash: String? = nil,
        installedAt: String,
        updatedAt: String
    ) {
        self.source = source
        self.sourceType = sourceType
        self.sourceUrl = sourceUrl
        self.skillPath = skillPath
        self.computedHash = computedHash
        self.skillFolderHash = skillFolderHash
        self.installedAt = installedAt
        self.updatedAt = updatedAt
    }
}

public struct SkillLockFile: Codable, Equatable, Sendable {
    public var version: Int
    public var skills: [String: SkillLockEntry]
    public var lastSelectedAgents: [String]?

    public init(
        version: Int = 1,
        skills: [String: SkillLockEntry] = [:],
        lastSelectedAgents: [String]? = nil
    ) {
        self.version = version
        self.skills = skills
        self.lastSelectedAgents = lastSelectedAgents
    }
}

public struct SkillUpdateStatus: Identifiable, Codable, Equatable, Sendable {
    public var id: String { skillName }
    public let skillName: String
    public let source: String
    public let localHash: String
    public let remoteHash: String
    public let hasUpdate: Bool

    public init(
        skillName: String,
        source: String,
        localHash: String,
        remoteHash: String,
        hasUpdate: Bool
    ) {
        self.skillName = skillName
        self.source = source
        self.localHash = localHash
        self.remoteHash = remoteHash
        self.hasUpdate = hasUpdate
    }
}

public enum SkillRegistryError: LocalizedError, Equatable, Sendable {
    case invalidSource(String)
    case unsupportedRemoteSource(cliCommand: String)
    case networkError(String)
    case httpError(statusCode: Int, message: String)
    case rateLimited(resetHint: String?)
    case repositoryNotFound(String)
    case noSkillsFound(String)
    case skillNotFound(skillId: String, source: String)
    case packResolutionFailed(String)
    case invalidSkillPackage(String)
    case decodingError(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSource(let raw):
            return "“\(raw)” isn’t a recognized GitHub repo or skills.sh link. Try owner/repo, owner/repo@skill, or a skills.sh URL."
        case .unsupportedRemoteSource:
            return "This source uses SSH or a custom Git host that Rune can’t fetch directly. Copy the CLI command to install it from Terminal."
        case .networkError(let reason):
            return "Couldn’t reach the network (\(reason)). Check your connection and try again."
        case .httpError(let statusCode, let message):
            return "Server returned HTTP \(statusCode): \(message)"
        case .rateLimited(let hint):
            if let hint, !hint.isEmpty {
                return "GitHub API rate limit reached (\(hint)). Try again shortly."
            }
            return "GitHub API rate limit reached. Wait a few minutes and try again."
        case .repositoryNotFound(let repo):
            return "Repository “\(repo)” wasn’t found on GitHub (or is private)."
        case .noSkillsFound(let source):
            return "No SKILL.md files were found in “\(source)”."
        case .skillNotFound(let skillId, let source):
            return "Skill “\(skillId)” wasn’t found in “\(source)”."
        case .packResolutionFailed(let packID):
            return "Couldn’t resolve skills.sh pack “\(packID)”. Try pasting the repository directly or using the skills CLI."
        case .invalidSkillPackage(let reason):
            return "This skill package couldn’t be installed safely: \(reason)"
        case .decodingError(let reason):
            return "Received an unexpected response from the registry (\(reason))."
        }
    }
}
