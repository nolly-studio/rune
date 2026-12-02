import Foundation

public enum SkillMode: String, CaseIterable, Codable, Sendable, Identifiable {
    case on = "on"
    case nameOnly = "name-only"
    case userInvocableOnly = "user-invocable-only"
    case off = "off"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .on: return "On"
        case .nameOnly: return "Name only"
        case .userInvocableOnly: return "Slash only"
        case .off: return "Off"
        }
    }

    public var shortLabel: String {
        switch self {
        case .on: return "On"
        case .nameOnly: return "Name"
        case .userInvocableOnly: return "Slash"
        case .off: return "Off"
        }
    }

    public var explanation: String {
        switch self {
        case .on:
            return "Full description injected into every Claude Code session."
        case .nameOnly:
            return "Only the skill name is listed to keep context usage low."
        case .userInvocableOnly:
            return "Hidden from auto-routing; invoke explicitly with a slash command."
        case .off:
            return "Disabled in Claude Code with zero context cost."
        }
    }

    public var friendlyTitle: String {
        switch self {
        case .on: return "Always available"
        case .nameOnly: return "Light reminder"
        case .userInvocableOnly: return "Manual only"
        case .off: return "Turned off"
        }
    }

    public var friendlySummary: String {
        switch self {
        case .on:
            return "Claude sees the full summary at the start of every chat and uses this skill automatically when relevant."
        case .nameOnly:
            return "Claude only sees the skill's name to save space, and opens the full instructions when needed."
        case .userInvocableOnly:
            return "Uses zero chat space until you call it yourself with a slash command."
        case .off:
            return "Paused in Claude Code with zero chat space used."
        }
    }

    /// One short line for the skill page, where the control beside it already names the mode.
    public func shortSummary(skillName: String) -> String {
        switch self {
        case .on: return "Used automatically whenever it fits."
        case .nameOnly: return "Claude sees the name and opens it if needed."
        case .userInvocableOnly: return "Runs only when you type /\(skillName)."
        case .off: return "Claude won't use it."
        }
    }

    public static var runtimeScopeNote: String {
        "Auto-trigger modes control Claude Code. Open any skill and toggle Linked AI Tools for Cursor, Codex, and Gemini."
    }

    public var runtimeScopeNote: String {
        Self.runtimeScopeNote
    }

    public var next: SkillMode {
        let all = Self.allCases
        guard let idx = all.firstIndex(of: self) else { return .on }
        return all[(idx + 1) % all.count]
    }
}

public enum SkillFilter: String, CaseIterable, Sendable, Identifiable {
    case all = "All"
    case on = "On"
    case limited = "Limited"
    case off = "Off"

    public var id: String { rawValue }

    public func matches(_ mode: SkillMode) -> Bool {
        switch self {
        case .all: return true
        case .on: return mode == .on
        case .limited: return mode == .nameOnly || mode == .userInvocableOnly
        case .off: return mode == .off
        }
    }
}

public enum AgentRuntime: String, CaseIterable, Codable, Sendable, Identifiable, Hashable {
    case claude
    case codex
    case cursor
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .gemini: return "Gemini"
        }
    }

    public var relativeSkillsPath: String {
        switch self {
        case .claude: return ".claude/skills"
        case .codex: return ".codex/skills"
        case .cursor: return ".cursor/skills"
        case .gemini: return ".gemini/config/skills"
        }
    }

    public func symlinkRelativeTarget(folderName: String) -> String {
        switch self {
        case .gemini:
            return "../../../.agents/skills/\(folderName)"
        case .claude, .codex, .cursor:
            return "../../.agents/skills/\(folderName)"
        }
    }
}

public enum AgentLinkState: Equatable, Sendable {
    case notInstalled
    case symlinked
    case localFolder

    public var isInstalled: Bool {
        self != .notInstalled
    }
}

public enum ContextLoadBand: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case zero       // 0 tok
    case light      // total <= 800 tok (or single skill <= 80 tok)
    case moderate   // total 801...2000 tok (or single skill 81...180 tok)
    case heavy      // total > 2000 tok (or single skill > 180 tok)

    public var label: String {
        switch self {
        case .zero: return "Zero overhead"
        case .light: return "Light"
        case .moderate: return "Moderate"
        case .heavy: return "Heavy"
        }
    }

    public var loadPhrase: String {
        switch self {
        case .zero: return "Zero overhead"
        case .light: return "Light load"
        case .moderate: return "Moderate load"
        case .heavy: return "Heavy load"
        }
    }

    public var explanation: String {
        switch self {
        case .zero:
            return "No skills are adding startup instructions to new chats."
        case .light:
            return "Keeping load light leaves plenty of room in every chat for your actual work."
        case .moderate:
            return "A moderate share of startup space is used by active skill summaries. Switch rarely used skills to Manual only or Off to free up room."
        case .heavy:
            return "Heavy startup load can crowd out conversation context. Consider switching less-used skills to Manual only or Off, or using a Skill Profile."
        }
    }

    public var meterLevel: Int { // 0...3 segments for quiet visual indicator
        switch self {
        case .zero: return 0
        case .light: return 1
        case .moderate: return 2
        case .heavy: return 3
        }
    }

    public static func forTotalTokens(_ tokens: Int) -> ContextLoadBand {
        if tokens <= 0 { return .zero }
        if tokens <= 800 { return .light }
        if tokens <= 2000 { return .moderate }
        return .heavy
    }

    public static func forSkillTokens(_ tokens: Int) -> ContextLoadBand {
        if tokens <= 0 { return .zero }
        if tokens <= 80 { return .light }
        if tokens <= 180 { return .moderate }
        return .heavy
    }
}

public struct SkillSupportingFile: Identifiable, Codable, Equatable, Hashable, Sendable {
    public enum Category: String, Codable, Equatable, Hashable, Sendable {
        case reference
        case script
        case asset
        case other
    }

    public var id: String { relativePath }
    public let relativePath: String
    public let fileURL: URL
    public let category: Category
    public let byteCount: Int
    public let isExecutableOrScript: Bool

    public init(
        relativePath: String,
        fileURL: URL,
        category: Category,
        byteCount: Int,
        isExecutableOrScript: Bool
    ) {
        self.relativePath = relativePath
        self.fileURL = fileURL
        self.category = category
        self.byteCount = byteCount
        self.isExecutableOrScript = isExecutableOrScript
    }
}

public struct SessionInjectionPreview: Equatable, Sendable {
    public let statusLabel: String
    public let injectedChars: Int
    public let estimatedTokens: Int
    public let snippet: String

    public var costSummary: String {
        if injectedChars == 0 {
            return "0 chars"
        }
        return "\(injectedChars.formatted()) chars (~\(estimatedTokens) tok)"
    }
}

public struct Skill: Identifiable, Equatable, Sendable {
    public let id: String            // canonical key (frontmatter `name:` or folderName)
    public let folderName: String
    public let name: String
    public let description: String
    public let markdownFileURL: URL
    public let displaySourcePath: String
    public let hasCanonicalSource: Bool
    public var mode: SkillMode
    public var agentStates: [AgentRuntime: AgentLinkState]
    public var rawMarkdown: String
    public var supportingFiles: [SkillSupportingFile]
    public var lockEntry: SkillLockEntry?

    public init(
        id: String,
        folderName: String,
        name: String,
        description: String,
        markdownFileURL: URL,
        displaySourcePath: String,
        hasCanonicalSource: Bool,
        mode: SkillMode,
        agentStates: [AgentRuntime: AgentLinkState],
        rawMarkdown: String,
        supportingFiles: [SkillSupportingFile] = [],
        lockEntry: SkillLockEntry? = nil
    ) {
        self.id = id
        self.folderName = folderName
        self.name = name
        self.description = description
        self.markdownFileURL = markdownFileURL
        self.displaySourcePath = displaySourcePath
        self.hasCanonicalSource = hasCanonicalSource
        self.mode = mode
        self.agentStates = agentStates
        self.rawMarkdown = rawMarkdown
        self.supportingFiles = supportingFiles
        self.lockEntry = lockEntry
    }

    public var descriptionCharCount: Int {
        description.count
    }

    public var sessionInjectedChars: Int {
        switch mode {
        case .on:
            return description.count
        case .nameOnly:
            return name.count + 4
        case .userInvocableOnly, .off:
            return 0
        }
    }

    public var isInClaude: Bool {
        agentStates[.claude]?.isInstalled ?? false
    }

    public var estimatedSessionTokens: Int {
        sessionInjectedChars == 0 ? 0 : max(1, Int((Double(sessionInjectedChars) / 4.0).rounded()))
    }

    public var loadBand: ContextLoadBand {
        guard isInClaude else { return .zero }
        return ContextLoadBand.forSkillTokens(estimatedSessionTokens)
    }

    public var hasExecutableScripts: Bool {
        supportingFiles.contains(where: \.isExecutableOrScript)
    }

    public var injectionPreview: SessionInjectionPreview {
        switch mode {
        case .on:
            let chars = description.count
            let snippet = description.isEmpty ? "- \(name)" : "- \(name): \(description)"
            return SessionInjectionPreview(
                statusLabel: "Loaded at chat start · auto-triggered",
                injectedChars: chars,
                estimatedTokens: chars == 0 ? 0 : max(1, Int((Double(chars) / 4.0).rounded())),
                snippet: snippet
            )
        case .nameOnly:
            let chars = name.count + 4
            return SessionInjectionPreview(
                statusLabel: "Name listed only · description omitted",
                injectedChars: chars,
                estimatedTokens: max(1, Int((Double(chars) / 4.0).rounded())),
                snippet: "- \(name)"
            )
        case .userInvocableOnly:
            return SessionInjectionPreview(
                statusLabel: "Hidden until you type /\(name)",
                injectedChars: 0,
                estimatedTokens: 0,
                snippet: "(not loaded until you type /\(name))"
            )
        case .off:
            return SessionInjectionPreview(
                statusLabel: "Paused in Claude Code",
                injectedChars: 0,
                estimatedTokens: 0,
                snippet: "(omitted from new Claude Code sessions)"
            )
        }
    }
}

public struct SkillStats: Equatable, Sendable {
    public let totalSkills: Int
    public let claudeInstalledCount: Int
    public let onCount: Int
    public let limitedCount: Int
    public let offCount: Int
    public let totalInjectedChars: Int

    public var activeCount: Int {
        onCount + limitedCount
    }

    public var estimatedTokens: Int {
        Int((Double(totalInjectedChars) / 4.0).rounded())
    }

    public var loadBand: ContextLoadBand {
        ContextLoadBand.forTotalTokens(estimatedTokens)
    }

    public static func compute(from skills: [Skill]) -> SkillStats {
        var onCount = 0
        var limitedCount = 0
        var offCount = 0
        var claudeCount = 0
        var chars = 0

        for skill in skills {
            if skill.isInClaude {
                claudeCount += 1
                switch skill.mode {
                case .on:
                    onCount += 1
                    chars += skill.descriptionCharCount
                case .nameOnly:
                    limitedCount += 1
                    chars += skill.name.count + 4
                case .userInvocableOnly:
                    limitedCount += 1
                case .off:
                    offCount += 1
                }
            }
        }

        return SkillStats(
            totalSkills: skills.count,
            claudeInstalledCount: claudeCount,
            onCount: onCount,
            limitedCount: limitedCount,
            offCount: offCount,
            totalInjectedChars: chars
        )
    }
}

public struct SkillProfile: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var modes: [String: SkillMode]
    public var defaultUnlistedMode: SkillMode
    /// Optional per-server, per-harness MCP enablement map: `[serverName: [MCPHarness.rawValue: Bool]]`.
    /// `nil` means "leave MCP servers unchanged when applying this profile" (v1 compatibility).
    public var mcpStates: [String: [String: Bool]]?
    public var updatedAt: Date

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case modes
        case defaultUnlistedMode
        case mcpStates
        case updatedAt
    }

    public init(
        id: String = UUID().uuidString,
        name: String,
        modes: [String: SkillMode],
        defaultUnlistedMode: SkillMode = .off,
        mcpStates: [String: [String: Bool]]? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.modes = modes
        self.defaultUnlistedMode = defaultUnlistedMode
        self.mcpStates = mcpStates
        self.updatedAt = updatedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.name = try container.decode(String.self, forKey: .name)
        self.modes = try container.decode([String: SkillMode].self, forKey: .modes)
        self.defaultUnlistedMode = try container.decode(SkillMode.self, forKey: .defaultUnlistedMode)
        self.mcpStates = try container.decodeIfPresent([String: [String: Bool]].self, forKey: .mcpStates)
        self.updatedAt = try container.decode(Date.self, forKey: .updatedAt)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(modes, forKey: .modes)
        try container.encode(defaultUnlistedMode, forKey: .defaultUnlistedMode)
        if let mcpStates {
            try container.encode(mcpStates, forKey: .mcpStates)
        }
        try container.encode(updatedAt, forKey: .updatedAt)
    }

    public func mode(forSkillNamed name: String) -> SkillMode {
        modes[name] ?? defaultUnlistedMode
    }

    /// True when every skill Claude can see is already in the mode this profile asks for.
    public func matches(_ skills: [Skill]) -> Bool {
        let visible = skills.filter(\.isInClaude)
        return !visible.isEmpty && visible.allSatisfy { $0.mode == mode(forSkillNamed: $0.name) }
    }

    /// True when every skill Claude can see matches this profile and, if `mcpStates` is present,
    /// every specified `(server, harness)` enablement state matches `mcpServers`.
    public func matches(skills: [Skill], mcpServers: [MCPServerRecord]) -> Bool {
        let visibleSkills = skills.filter(\.isInClaude)
        let skillsMatch = visibleSkills.allSatisfy { $0.mode == mode(forSkillNamed: $0.name) }

        guard let expectedMCPStates = mcpStates else {
            return !visibleSkills.isEmpty && skillsMatch
        }

        guard skillsMatch else { return false }
        if visibleSkills.isEmpty && expectedMCPStates.isEmpty {
            return false
        }

        let serversByName = Dictionary(
            mcpServers.map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        for (serverName, harnessMap) in expectedMCPStates {
            let server = serversByName[serverName]
            for (harnessRawValue, expectedEnabled) in harnessMap {
                guard let harness = MCPHarness(rawValue: harnessRawValue) else { continue }
                let actualEnabled = server?.isEnabled(in: harness) ?? false
                if actualEnabled != expectedEnabled {
                    return false
                }
            }
        }
        return true
    }
}
