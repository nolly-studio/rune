import Foundation

public enum MCPHarness: String, CaseIterable, Codable, CodingKeyRepresentable, Hashable, Identifiable, Sendable {
    case claudeDesktop = "claude-desktop"
    case claudeCode = "claude-code"
    case cursor = "cursor"
    case codex = "codex"
    case gemini = "gemini"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeDesktop: return "Claude Desktop"
        case .claudeCode: return "Claude Code"
        case .cursor: return "Cursor"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }

    public var shortName: String {
        switch self {
        case .claudeDesktop: return "Desktop"
        case .claudeCode: return "Claude Code"
        case .cursor: return "Cursor"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }

    public var runtimeIconAsset: String? {
        switch self {
        case .claudeDesktop: return "claude"
        case .claudeCode: return "claude"
        case .cursor: return "cursor"
        case .codex: return "codex"
        case .gemini: return "gemini"
        }
    }

    public var systemImage: String {
        switch self {
        case .claudeDesktop: return "sparkles"
        case .claudeCode: return "terminal"
        case .cursor: return "cursorarrow.rays"
        case .codex: return "chevron.left.forwardslash.chevron.right"
        case .gemini: return "sparkle"
        }
    }
}

public enum MCPTransportKind: String, Codable, Equatable, Hashable, Sendable {
    case stdio
    case http
    case sse
    case unknown

    public var displayLabel: String {
        switch self {
        case .stdio: return "stdio"
        case .http: return "HTTP"
        case .sse: return "SSE"
        case .unknown: return "Unknown"
        }
    }
}

public enum MCPHarnessInstallState: String, Codable, Equatable, Hashable, Sendable {
    /// Present in the harness's live configuration file.
    case enabled
    /// Saved in ~/.agents/mcp-stash.json and removed from the live harness configuration file.
    case disabledStashed
    /// Not configured for this harness.
    case notConfigured

    public var isEnabled: Bool {
        self == .enabled
    }
}

public struct MCPServerRecord: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let transport: MCPTransportKind
    public let command: String?
    public let args: [String]
    public let url: String?
    /// Environment variable key names ONLY — never raw secret values on the summary model.
    public let envKeys: [String]
    /// Subset of `envKeys` matching secret key patterns.
    public let secretEnvKeys: Set<String>
    public var harnessStates: [MCPHarness: MCPHarnessInstallState]
    public var measuredToolCount: Int?
    public var estimatedTokens: Int
    public var isEstimateHeuristic: Bool

    public init(
        name: String,
        transport: MCPTransportKind = .stdio,
        command: String? = nil,
        args: [String] = [],
        url: String? = nil,
        envKeys: [String] = [],
        secretEnvKeys: Set<String> = [],
        harnessStates: [MCPHarness: MCPHarnessInstallState] = [:],
        measuredToolCount: Int? = nil,
        estimatedTokens: Int = 700,
        isEstimateHeuristic: Bool = true
    ) {
        self.name = name
        self.transport = transport
        self.command = command
        self.args = args
        self.url = url
        self.envKeys = envKeys
        self.secretEnvKeys = secretEnvKeys
        self.harnessStates = harnessStates
        self.measuredToolCount = measuredToolCount
        self.estimatedTokens = estimatedTokens
        self.isEstimateHeuristic = isEstimateHeuristic
    }

    public func isEnabled(in harness: MCPHarness) -> Bool {
        harnessStates[harness]?.isEnabled ?? false
    }

    public var isEnabledAnywhere: Bool {
        harnessStates.values.contains(where: \.isEnabled)
    }

    public var enabledHarnesses: [MCPHarness] {
        MCPHarness.allCases.filter { isEnabled(in: $0) }
    }
}

public struct MCPStats: Equatable, Sendable {
    public let totalServers: Int
    public let enabledInClaudeCount: Int
    public let estimatedClaudeTokens: Int
    public let loadBand: ContextLoadBand

    public init(
        totalServers: Int,
        enabledInClaudeCount: Int,
        estimatedClaudeTokens: Int,
        loadBand: ContextLoadBand
    ) {
        self.totalServers = totalServers
        self.enabledInClaudeCount = enabledInClaudeCount
        self.estimatedClaudeTokens = estimatedClaudeTokens
        self.loadBand = loadBand
    }

    public static func compute(from servers: [MCPServerRecord]) -> MCPStats {
        let claudeEnabled = servers.filter {
            $0.isEnabled(in: .claudeCode) || $0.isEnabled(in: .claudeDesktop)
        }
        let tokens = claudeEnabled.reduce(0) { $0 + max(0, $1.estimatedTokens) }
        return MCPStats(
            totalServers: servers.count,
            enabledInClaudeCount: claudeEnabled.count,
            estimatedClaudeTokens: tokens,
            loadBand: ContextLoadBand.forTotalTokens(tokens)
        )
    }
}

public enum SecretScrubber {
    public static let maskedValue = "••••••••"

    private static let secretKeyFragments: [String] = [
        "key",
        "token",
        "secret",
        "pass",
        "pwd",
        "auth",
        "bearer",
        "credential",
        "cookie",
        "private"
    ]

    /// Returns true if an environment variable key looks like it could carry a secret or credential.
    public static func isSecretKey(_ key: String) -> Bool {
        let lowered = key.lowercased()
        return secretKeyFragments.contains { lowered.contains($0) }
    }

    /// Returns an export-safe placeholder token (`"${KEY}"`) for an environment variable name.
    public static func placeholder(forKey key: String) -> String {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        return "${\(trimmed)}"
    }

    /// Replaces ALL environment values with `${KEY}` placeholders so exported bundles never leak secrets.
    public static func scrubEnvToPlaceholders(_ env: [String: String]) -> [String: String] {
        var result: [String: String] = [:]
        result.reserveCapacity(env.count)
        for key in env.keys {
            result[key] = placeholder(forKey: key)
        }
        return result
    }
}
