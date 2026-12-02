import Foundation

public enum SkillAuditSeverity: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case error
    case warning
    case info

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .error: return "Error"
        case .warning: return "Warning"
        case .info: return "Info"
        }
    }

    public var pluralLabel: String {
        switch self {
        case .error: return "Errors"
        case .warning: return "Warnings"
        case .info: return "Info"
        }
    }

    public var systemImage: String {
        switch self {
        case .error: return "exclamationmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .info: return "info.circle"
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

public enum SkillAuditCategory: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case brokenSymlink
    case frontmatterError
    case triggerOverlap
    case descriptionBloat
    case weakDescription
    case orphanOverride
    case unlinkedCanonical
    case executableScripts

    public var id: String { rawValue }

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

    public var sortOrder: Int {
        switch self {
        case .brokenSymlink: return 0
        case .frontmatterError: return 1
        case .triggerOverlap: return 2
        case .descriptionBloat: return 3
        case .weakDescription: return 4
        case .orphanOverride: return 5
        case .unlinkedCanonical: return 6
        case .executableScripts: return 7
        }
    }

    public var systemImage: String {
        switch self {
        case .brokenSymlink: return "link.badge.plus"
        case .frontmatterError: return "doc.badge.gearshape"
        case .triggerOverlap: return "square.on.square.intersection.dashed"
        case .descriptionBloat: return "gauge.with.dots.needle.67percent"
        case .weakDescription: return "text.badge.minus"
        case .orphanOverride: return "slider.horizontal.below.square.and.square.filled"
        case .unlinkedCanonical: return "link"
        case .executableScripts: return "terminal"
        }
    }

    public var summaryDescription: String {
        switch self {
        case .brokenSymlink:
            return "Symlinks in AI runtime folders whose target no longer exists."
        case .frontmatterError:
            return "YAML syntax or metadata issues in SKILL.md frontmatter."
        case .triggerOverlap:
            return "Active Claude skills with similar trigger descriptions that may compete."
        case .descriptionBloat:
            return "Long active descriptions that consume excess startup chat context."
        case .weakDescription:
            return "Active skills with missing or very short trigger descriptions."
        case .orphanOverride:
            return "Entries in Claude settings.json pointing to skills no longer linked to Claude."
        case .unlinkedCanonical:
            return "Canonical skills stored in ~/.agents/skills not linked to any AI tool."
        case .executableScripts:
            return "Installed skills that bundle executable or script files."
        }
    }
}

public enum SkillAuditFixAction: Codable, Equatable, Hashable, Sendable {
    case setSkillMode(skillID: String, mode: SkillMode)
    case removeBrokenSymlink(path: String)
    case repairBrokenSymlink(runtime: AgentRuntime, folderName: String)
    case pruneOrphanOverrides(names: [String])
    case openSkill(skillID: String)

    /// True for low-risk mechanical cleanups (broken symlinks and orphan overrides)
    /// that can be safely batched without changing a user's active skill preferences.
    public var isSafeAutomaticFix: Bool {
        switch self {
        case .removeBrokenSymlink, .repairBrokenSymlink, .pruneOrphanOverrides:
            return true
        case .setSkillMode, .openSkill:
            return false
        }
    }

    public var buttonTitle: String {
        switch self {
        case .setSkillMode(_, let mode):
            return "Switch to \(mode.label)"
        case .removeBrokenSymlink:
            return "Remove broken link"
        case .repairBrokenSymlink(let runtime, _):
            return "Repair in \(runtime.displayName)"
        case .pruneOrphanOverrides(let names):
            return names.count == 1 ? "Prune 1 orphan" : "Prune \(names.count) orphans"
        case .openSkill:
            return "Open skill"
        }
    }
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

    public var hasSafeAutomaticFix: Bool {
        suggestedFixes.contains(where: \.isSafeAutomaticFix)
    }

    public var primarySafeFix: SkillAuditFixAction? {
        suggestedFixes.first(where: \.isSafeAutomaticFix)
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
        let resolvedScore = healthScore ?? Self.computeHealthScore(
            errors: resolvedErrors,
            warnings: resolvedWarnings,
            infos: resolvedInfos
        )

        self.generatedAt = generatedAt
        self.scannedSkillCount = scannedSkillCount
        self.findings = findings
        self.errorCount = resolvedErrors
        self.warningCount = resolvedWarnings
        self.infoCount = resolvedInfos
        self.potentialTokenSavings = resolvedSavings
        self.healthScore = resolvedScore
    }

    public static func computeHealthScore(errors: Int, warnings: Int, infos: Int) -> Int {
        max(0, min(100, 100 - errors * 18 - warnings * 7 - infos * 1))
    }

    public var hasActionableIssues: Bool {
        errorCount > 0 || warningCount > 0
    }

    public var isClean: Bool {
        findings.isEmpty
    }

    public var healthLabel: String {
        if healthScore >= 90 { return "Healthy" }
        if healthScore >= 70 { return "Needs attention" }
        return "Action needed"
    }

    /// Deduplicated list of safe mechanical fix actions (one primary safe fix per finding).
    public var safeAutomaticFixActions: [SkillAuditFixAction] {
        var seen = Set<SkillAuditFixAction>()
        var result: [SkillAuditFixAction] = []
        for finding in findings {
            guard let fix = finding.primarySafeFix, seen.insert(fix).inserted else { continue }
            result.append(fix)
        }
        return result
    }

    public var safeAutomaticFixCount: Int {
        safeAutomaticFixActions.count
    }

    public func findings(matchingSeverity severity: SkillAuditSeverity?) -> [SkillAuditFinding] {
        guard let severity else { return findings }
        return findings.filter { $0.severity == severity }
    }

    public func findings(minSeverity: SkillAuditSeverity) -> [SkillAuditFinding] {
        findings.filter { $0.severity.sortOrder <= minSeverity.sortOrder }
    }
}
