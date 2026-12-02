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

    /// Relative path under the user's home directory where this harness stores MCP server config.
    public var relativeConfigPath: String {
        switch self {
        case .claudeDesktop: return "Library/Application Support/Claude/claude_desktop_config.json"
        case .claudeCode: return ".claude.json"
        case .cursor: return ".cursor/mcp.json"
        case .codex: return ".codex/config.toml"
        case .gemini: return ".gemini/settings.json"
        }
    }

    public var displayConfigPath: String {
        "~/" + relativeConfigPath
    }

    public var configFileName: String {
        (relativeConfigPath as NSString).lastPathComponent
    }

    public var isTOML: Bool {
        self == .codex
    }

    public var agentRuntime: AgentRuntime {
        switch self {
        case .claudeDesktop, .claudeCode: return .claude
        case .cursor: return .cursor
        case .codex: return .codex
        case .gemini: return .gemini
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

    public var configuredHarnesses: [MCPHarness] {
        MCPHarness.allCases.filter { (harnessStates[$0] ?? .notConfigured) != .notConfigured }
    }

    public var stashedHarnesses: [MCPHarness] {
        MCPHarness.allCases.filter { harnessStates[$0] == .disabledStashed }
    }

    public func state(in harness: MCPHarness) -> MCPHarnessInstallState {
        harnessStates[harness] ?? .notConfigured
    }

    public var endpointSummary: String {
        if let command, !command.isEmpty {
            return ([command] + args).joined(separator: " ")
        }
        return url ?? ""
    }

    public var tokenBadgeText: String {
        if let tools = measuredToolCount {
            return "\(tools) \(tools == 1 ? "tool" : "tools") · \(estimatedTokens.formatted()) tok"
        }
        return "~\(estimatedTokens.formatted()) tok"
    }

    /// Snapshots current per-server, per-harness enablement for configured harnesses so Skill Profiles
    /// can capture and restore MCP states cleanly.
    public static func currentStatesSnapshot(from servers: [MCPServerRecord]) -> [String: [String: Bool]] {
        var result: [String: [String: Bool]] = [:]
        for server in servers {
            var harnessMap: [String: Bool] = [:]
            for harness in MCPHarness.allCases {
                let state = server.state(in: harness)
                if state != .notConfigured {
                    harnessMap[harness.rawValue] = state.isEnabled
                }
            }
            if !harnessMap.isEmpty {
                result[server.name] = harnessMap
            }
        }
        return result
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

    public static func compute(from servers: [MCPServerRecord], in harness: MCPHarness) -> MCPStats {
        let configured = servers.filter { $0.state(in: harness) != .notConfigured }
        let enabled = configured.filter { $0.isEnabled(in: harness) }
        let tokens = enabled.reduce(0) { $0 + max(0, $1.estimatedTokens) }
        return MCPStats(
            totalServers: configured.count,
            enabledInClaudeCount: enabled.count,
            estimatedClaudeTokens: tokens,
            loadBand: ContextLoadBand.forTotalTokens(tokens)
        )
    }
}

/// Full local server configuration used for reading, editing, cloning across harnesses, and local click-to-reveal.
/// Unlike `MCPServerRecord`, this struct can hold raw environment values and HTTP headers — never export it unscrubbed.
public struct MCPServerDefinition: Codable, Equatable, Hashable, Sendable {
    public var name: String
    public var transport: MCPTransportKind
    public var command: String?
    public var args: [String]
    public var url: String?
    public var env: [String: String]
    public var headers: [String: String]
    public var cwd: String?

    public init(
        name: String,
        transport: MCPTransportKind = .stdio,
        command: String? = nil,
        args: [String] = [],
        url: String? = nil,
        env: [String: String] = [:],
        headers: [String: String] = [:],
        cwd: String? = nil
    ) {
        self.name = name
        self.transport = transport
        self.command = command
        self.args = args
        self.url = url
        self.env = env
        self.headers = headers
        self.cwd = cwd
    }

    /// Stable, secret-free cache key based strictly on transport, command, args, and URL.
    public var fingerprint: String {
        var components: [String] = [transport.rawValue]
        if let command, !command.isEmpty {
            components.append("cmd:\(command)")
        }
        if !args.isEmpty {
            components.append("args:\(args.joined(separator: "\u{1F}"))")
        }
        if let url, !url.isEmpty {
            components.append("url:\(url)")
        }
        let canonical = components.joined(separator: "\u{1E}")
        return Self.fnv1aHex(canonical)
    }

    public var displayEndpointSummary: String {
        if let command, !command.isEmpty {
            return ([command] + args).joined(separator: " ")
        }
        return url ?? ""
    }

    public static func inferTransport(
        explicitType: String? = nil,
        command: String?,
        url: String?,
        usedHTTPURLKey: Bool = false
    ) -> MCPTransportKind {
        if let rawType = explicitType?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(), !rawType.isEmpty {
            switch rawType {
            case "stdio":
                return .stdio
            case "sse":
                return .sse
            case "http", "streamable-http", "streamable_http", "streamablehttp":
                return .http
            default:
                break
            }
        }
        if let command, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .stdio
        }
        if usedHTTPURLKey {
            return .http
        }
        if let url, !url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
            if let parsed = URL(string: trimmed) {
                if parsed.path.lowercased().hasSuffix("/sse") {
                    return .sse
                }
            } else if trimmed.lowercased().hasSuffix("/sse") {
                return .sse
            }
            return .http
        }
        return .unknown
    }

    private static func fnv1aHex(_ input: String) -> String {
        // Dual 64-bit FNV-1a (forward + reversed salt) gives a deterministic 128-bit hex key with zero external deps.
        let prime: UInt64 = 1099511628211
        var h1: UInt64 = 14695981039346656037
        var h2: UInt64 = 14695981039346656037 ^ 0x9E3779B97F4A7C15
        let bytes = Array(input.utf8)
        for byte in bytes {
            h1 ^= UInt64(byte)
            h1 &*= prime
        }
        for byte in bytes.reversed() {
            h2 ^= UInt64(byte)
            h2 &*= prime
        }
        let s1 = String(h1, radix: 16)
        let s2 = String(h2, radix: 16)
        let p1 = String(repeating: "0", count: max(0, 16 - s1.count)) + s1
        let p2 = String(repeating: "0", count: max(0, 16 - s2.count)) + s2
        return p1 + p2
    }
}

public struct MCPMeasuredMetrics: Codable, Equatable, Hashable, Sendable {
    public let serverName: String
    public let fingerprint: String
    public let toolCount: Int
    public let toolNames: [String]
    public let schemaCharCount: Int
    public let estimatedTokens: Int
    public let measuredAt: Date

    public init(
        serverName: String,
        fingerprint: String,
        toolCount: Int,
        toolNames: [String],
        schemaCharCount: Int,
        estimatedTokens: Int,
        measuredAt: Date = Date()
    ) {
        self.serverName = serverName
        self.fingerprint = fingerprint
        self.toolCount = toolCount
        self.toolNames = toolNames
        self.schemaCharCount = schemaCharCount
        self.estimatedTokens = estimatedTokens
        self.measuredAt = measuredAt
    }
}

public struct MCPProfileApplyChange: Equatable, Hashable, Sendable {
    public let serverName: String
    public let harness: MCPHarness
    public let previousEnabled: Bool
    public let newEnabled: Bool

    public init(serverName: String, harness: MCPHarness, previousEnabled: Bool, newEnabled: Bool) {
        self.serverName = serverName
        self.harness = harness
        self.previousEnabled = previousEnabled
        self.newEnabled = newEnabled
    }
}

public struct MCPProfileApplyResult: Equatable, Sendable {
    public let previousStates: [String: [String: Bool]]
    public let appliedChanges: [MCPProfileApplyChange]
    public let missingServers: [String]
    public let warnings: [String]

    public init(
        previousStates: [String: [String: Bool]],
        appliedChanges: [MCPProfileApplyChange],
        missingServers: [String],
        warnings: [String]
    ) {
        self.previousStates = previousStates
        self.appliedChanges = appliedChanges
        self.missingServers = missingServers
        self.warnings = warnings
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
