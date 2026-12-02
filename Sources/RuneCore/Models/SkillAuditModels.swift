import Foundation

public enum SkillAuditSeverity: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case error
    case warning
    case info

    public var label: String {
        switch self {
        case .error: return "Error"
        case .warning: return "Warning"
        case .info: return "Info"
        }
    }

    public var sortOrder: Int {
        switch self {
        case .error: return 0
        case .warning: return 1
        case .info: return 2
        }
    }
}

public enum SkillAuditCategory: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case brokenSymlink
    case frontmatterError
    case triggerOverlap
    case descriptionBloat
    case weakDescription
    case orphanOverride
    case unlinkedCanonical
    case executableScripts

    public var displayName: String {
        switch self {
        case .brokenSymlink: return "Broken Symlinks"
        case .frontmatterError: return "Frontmatter Errors"
        case .triggerOverlap: return "Trigger Overlap"
        case .descriptionBloat: return "Description Bloat"
        case .weakDescription: return "Weak Descriptions"
        case .orphanOverride: return "Orphan Overrides"
        case .unlinkedCanonical: return "Unlinked Skills"
        case .executableScripts: return "Executable Scripts"
        }
    }
}

public enum SkillAuditFixAction: Codable, Equatable, Hashable, Sendable {
    case setSkillMode(skillID: String, mode: SkillMode)
    case removeBrokenSymlink(path: String)
    case repairBrokenSymlink(runtime: AgentRuntime, folderName: String)
    case pruneOrphanOverrides(names: [String])
    case openSkill(skillID: String)
}

public struct SkillAuditFinding: Identifiable, Codable, Equatable, Hashable, Sendable {
    public let id: String
    public let severity: SkillAuditSeverity
    public let category: SkillAuditCategory
    public let title: String
    public let detail: String
    public let affectedSkillIDs: [String]
    public let sharedTerms: [String]
    public let estimatedTokenSavings: Int?
    public let suggestedFixes: [SkillAuditFixAction]

    public init(
        id: String = UUID().uuidString,
        severity: SkillAuditSeverity,
        category: SkillAuditCategory,
        title: String,
        detail: String,
        affectedSkillIDs: [String] = [],
        sharedTerms: [String] = [],
        estimatedTokenSavings: Int? = nil,
        suggestedFixes: [SkillAuditFixAction] = []
    ) {
        self.id = id
        self.severity = severity
        self.category = category
        self.title = title
        self.detail = detail
        self.affectedSkillIDs = affectedSkillIDs
        self.sharedTerms = sharedTerms
        self.estimatedTokenSavings = estimatedTokenSavings
        self.suggestedFixes = suggestedFixes
    }
}

public struct SkillAuditReport: Codable, Equatable, Sendable {
    public let generatedAt: Date
    public let scannedSkillCount: Int
    public let findings: [SkillAuditFinding]
    public let errorCount: Int
    public let warningCount: Int
    public let infoCount: Int
    public let potentialTokenSavings: Int
    public let healthScore: Int

    public init(
        generatedAt: Date = Date(),
        scannedSkillCount: Int = 0,
        findings: [SkillAuditFinding] = [],
        errorCount: Int? = nil,
        warningCount: Int? = nil,
        infoCount: Int? = nil,
        potentialTokenSavings: Int? = nil,
        healthScore: Int? = nil
    ) {
        let resolvedErrors = errorCount ?? findings.filter { $0.severity == .error }.count
        let resolvedWarnings = warningCount ?? findings.filter { $0.severity == .warning }.count
        let resolvedInfos = infoCount ?? findings.filter { $0.severity == .info }.count
        let resolvedSavings = potentialTokenSavings ?? findings.compactMap(\.estimatedTokenSavings).reduce(0, +)
        let resolvedScore = healthScore ?? max(0, min(100, 100 - resolvedErrors * 15 - resolvedWarnings * 5))

        self.generatedAt = generatedAt
        self.scannedSkillCount = scannedSkillCount
        self.findings = findings
        self.errorCount = resolvedErrors
        self.warningCount = resolvedWarnings
        self.infoCount = resolvedInfos
        self.potentialTokenSavings = resolvedSavings
        self.healthScore = resolvedScore
    }
}
