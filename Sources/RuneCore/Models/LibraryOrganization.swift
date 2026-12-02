import Foundation

public enum PromptSortOrder: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case recentlyUsed
    case mostUsed
    case recentlyEdited
    case alphabetical

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .recentlyUsed: return "Recently Used"
        case .mostUsed: return "Most Used"
        case .recentlyEdited: return "Recently Edited"
        case .alphabetical: return "A–Z"
        }
    }

    public var systemImage: String {
        switch self {
        case .recentlyUsed: return "clock"
        case .mostUsed: return "flame"
        case .recentlyEdited: return "pencil"
        case .alphabetical: return "textformat.abc"
        }
    }

    /// Day-group headers ("Today", "Yesterday", …) make sense for date-ordered views.
    public var usesDayGroups: Bool {
        switch self {
        case .recentlyUsed, .recentlyEdited:
            return true
        case .mostUsed, .alphabetical:
            return false
        }
    }
}

public struct PromptUsageRecord: Codable, Equatable, Sendable {
    public var useCount: Int
    public var lastUsedAt: Date

    public init(useCount: Int = 0, lastUsedAt: Date = Date()) {
        self.useCount = useCount
        self.lastUsedAt = lastUsedAt
    }
}

public struct PromptUsagePayload: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var records: [String: PromptUsageRecord]

    public init(version: Int = PromptUsagePayload.currentVersion, records: [String: PromptUsageRecord] = [:]) {
        self.version = version
        self.records = records
    }
}

public struct VaultFolderNode: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { fullPath }
    public let name: String
    public let fullPath: String
    public let depth: Int
    public let promptCount: Int
    public var children: [VaultFolderNode]

    public init(
        name: String,
        fullPath: String,
        depth: Int,
        promptCount: Int,
        children: [VaultFolderNode] = []
    ) {
        self.name = name
        self.fullPath = fullPath
        self.depth = depth
        self.promptCount = promptCount
        self.children = children
    }

    public var hasChildren: Bool {
        !children.isEmpty
    }
}

public struct TagSummary: Identifiable, Codable, Equatable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let count: Int

    public init(name: String, count: Int) {
        self.name = name
        self.count = count
    }
}
