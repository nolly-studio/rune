import Foundation

public enum SkillAuditError: LocalizedError, Equatable, Sendable {
    case pathOutsideRuntimeDirectory(String)
    case notASymbolicLink(String)
    case symlinkNotBroken(String)
    case missingCanonicalSource(String)
    case invalidFolderName(String)

    public var errorDescription: String? {
        switch self {
        case .pathOutsideRuntimeDirectory(let path):
            return "Refused to modify “\(path)” because it is not directly inside a known AI runtime skills directory."
        case .notASymbolicLink(let path):
            return "Refused to remove “\(URL(fileURLWithPath: path).lastPathComponent)” because it is not a symbolic link."
        case .symlinkNotBroken(let path):
            return "Refused to remove “\(URL(fileURLWithPath: path).lastPathComponent)” because its target still exists."
        case .missingCanonicalSource(let folderName):
            return "Cannot repair “\(folderName)” because ~/.agents/skills/\(folderName) does not exist."
        case .invalidFolderName(let folderName):
            return "Invalid skill folder name “\(folderName)”."
        }
    }
}

public struct BrokenSymlinkRecord: Equatable, Hashable, Sendable {
    public let runtime: AgentRuntime
    public let folderName: String
    public let path: String
    public let destination: String?
    public let hasCanonicalTarget: Bool

    public init(
        runtime: AgentRuntime,
        folderName: String,
        path: String,
        destination: String? = nil,
        hasCanonicalTarget: Bool = false
    ) {
        self.runtime = runtime
        self.folderName = folderName
        self.path = path
        self.destination = destination
        self.hasCanonicalTarget = hasCanonicalTarget
    }
}

/// Deterministic, 100% local static analyzer for installed skills, runtime symlinks,
/// Claude settings overrides, frontmatter validity, and trigger-description overlap.
public struct SkillHealthAuditor: Sendable {
    public static let overlapSimilarityThreshold: Double = 0.35
    public static let overlapMinimumSharedTerms: Int = 3
    public static let descriptionBloatCharThreshold: Int = 600
    public static let heavyBudgetShareThreshold: Double = 0.25
    public static let weakDescriptionMinChars: Int = 20

    private static let bigramWeight: Double = 0.5

    /// Common English function words + generic skill-trigger boilerplate stripped before overlap scoring.
    private static let stopWords: Set<String> = [
        // Required prompt-boilerplate & English stop words
        "use", "when", "user", "asks", "want", "wants", "help", "skill", "claude",
        "agent", "tool", "task", "file", "files", "code", "project", "make", "build",
        "create", "write", "run", "check", "review", "using", "with", "for", "the",
        "and", "from", "into", "this", "that", "your",
        // Inflectional variants of boilerplate words
        "used", "useful", "whenever", "users", "ask", "asked", "asking", "wanted",
        "helps", "helpful", "skills", "agents", "tools", "tasks", "projects",
        "makes", "making", "builds", "building", "creates", "creating", "writes",
        "writing", "runs", "running", "checks", "checking", "reviews", "reviewing",
        "need", "needs", "needed", "trigger", "triggers", "triggered", "invoke",
        "invoked", "codex", "cursor", "gemini", "assistant",
        // Standard English function words
        "a", "an", "or", "but", "if", "in", "on", "at", "to", "of", "by", "as",
        "is", "are", "was", "were", "be", "been", "being", "have", "has", "had",
        "do", "does", "did", "will", "would", "should", "could", "can", "may",
        "might", "must", "shall", "not", "no", "nor", "so", "than", "then", "too",
        "very", "just", "only", "also", "about", "above", "after", "again", "all",
        "any", "because", "before", "between", "both", "each", "few", "here", "how",
        "it", "its", "me", "my", "more", "most", "new", "now", "off", "once", "one",
        "other", "our", "out", "over", "own", "same", "some", "such", "their", "them",
        "there", "these", "they", "those", "through", "under", "up", "us", "we",
        "what", "where", "which", "while", "who", "whom", "why", "you", "yours",
        "via", "per", "etc", "like", "apply"
    ]

    /// Technical terms ending in `s` that should keep their trailing `s` during singularization.
    private static let preserveTrailingSWords: Set<String> = [
        "postgres", "kubernetes", "https", "aws", "ios", "macos", "redis",
        "nextjs", "nodejs", "vuejs", "reactjs", "express", "cypress", "devops",
        "css", "scss", "sass", "less", "dns", "tls", "ts", "js", "mjs", "cjs"
    ]

    public init() {}

    // MARK: - Audit Entry Points

    /// Loads skills from `skillStore` and runs a complete local health audit.
    public static func audit(skillStore: SkillStore) throws -> SkillAuditReport {
        let skills = try skillStore.loadSkills()
        return audit(skills: skills, skillStore: skillStore)
    }

    /// Runs all 8 local health checks against `skills` and the live filesystem state in `skillStore`.
    public static func audit(skills: [Skill], skillStore: SkillStore) -> SkillAuditReport {
        let brokenSymlinks = scanBrokenSymlinks(in: skillStore)
        let overrides = skillStore.readClaudeSkillOverrides()
        return audit(
            skills: skills,
            claudeOverrides: overrides,
            brokenSymlinks: brokenSymlinks,
            homeDirectory: skillStore.homeDirectory
        )
    }

    /// Pure, filesystem-free audit overload for deterministic unit tests and in-memory analysis.
    public static func audit(
        skills: [Skill],
        claudeOverrides: [String: SkillMode],
        brokenSymlinks: [BrokenSymlinkRecord] = [],
        homeDirectory: URL? = nil,
        now: Date = Date()
    ) -> SkillAuditReport {
        var findings: [SkillAuditFinding] = []
        let sortedSkills = skills.sorted {
            if $0.id != $1.id { return $0.id < $1.id }
            return $0.name < $1.name
        }

        // 1. Broken Symlinks (.error)
        findings.append(contentsOf: checkBrokenSymlinks(brokenSymlinks, homeDirectory: homeDirectory))

        // 2. Frontmatter Validation (.error / .warning)
        findings.append(contentsOf: checkFrontmatter(sortedSkills))

        // 3. Trigger Overlap Matrix (.warning)
        findings.append(contentsOf: checkTriggerOverlaps(sortedSkills))

        // 4. Description Bloat (.warning)
        findings.append(contentsOf: checkDescriptionBloat(sortedSkills))

        // 5. Weak / Missing Descriptions (.warning)
        findings.append(contentsOf: checkWeakDescriptions(sortedSkills))

        // 6. Orphan Claude Overrides (.warning)
        findings.append(contentsOf: checkOrphanOverrides(sortedSkills, claudeOverrides: claudeOverrides))

        // 7. Unlinked Canonical Skills (.info)
        findings.append(contentsOf: checkUnlinkedCanonical(sortedSkills))

        // 8. Executable Scripts Inventory (.info)
        findings.append(contentsOf: checkExecutableScripts(sortedSkills))

        findings.sort { lhs, rhs in
            if lhs.severity.sortOrder != rhs.severity.sortOrder {
                return lhs.severity.sortOrder < rhs.severity.sortOrder
            }
            if lhs.category.sortOrder != rhs.category.sortOrder {
                return lhs.category.sortOrder < rhs.category.sortOrder
            }
            let lhsSavings = lhs.estimatedTokenSavings ?? 0
            let rhsSavings = rhs.estimatedTokenSavings ?? 0
            if lhsSavings != rhsSavings {
                return lhsSavings > rhsSavings
            }
            let titleOrder = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
            if titleOrder != .orderedSame {
                return titleOrder == .orderedAscending
            }
            return lhs.id < rhs.id
        }

        let errors = findings.filter { $0.severity == .error }.count
        let warnings = findings.filter { $0.severity == .warning }.count
        let infos = findings.filter { $0.severity == .info }.count
        let savings = findings.compactMap(\.estimatedTokenSavings).reduce(0, +)
        let score = SkillAuditReport.computeHealthScore(errors: errors, warnings: warnings, infos: infos)

        return SkillAuditReport(
            generatedAt: now,
            scannedSkillCount: skills.count,
            findings: findings,
            errorCount: errors,
            warningCount: warnings,
            infoCount: infos,
            potentialTokenSavings: savings,
            healthScore: score
        )
    }

    // MARK: - Broken Symlink Scanning

    /// Enumerates raw directory entries across every `AgentRuntime` skills folder to catch
    /// dangling symlinks that `SkillStore.loadSkills()` skips.
    public static func scanBrokenSymlinks(in skillStore: SkillStore) -> [BrokenSymlinkRecord] {
        let fm = FileManager.default
        var broken: [BrokenSymlinkRecord] = []

        for runtime in AgentRuntime.allCases {
            let dir = skillStore.runtimeSkillsDirectory(for: runtime)
            guard let entryNames = try? fm.contentsOfDirectory(atPath: dir.path) else {
                continue
            }

            for entryName in entryNames.sorted() {
                guard !entryName.hasPrefix(".") else { continue }
                let entryURL = dir.appendingPathComponent(entryName, isDirectory: false)
                guard let attrs = try? fm.attributesOfItem(atPath: entryURL.path),
                      let fileType = attrs[.type] as? FileAttributeType,
                      fileType == .typeSymbolicLink else {
                    continue
                }

                // `fileExists(atPath:)` follows symlinks; false means the symlink is dangling.
                guard !fm.fileExists(atPath: entryURL.path) else { continue }

                let destination = try? fm.destinationOfSymbolicLink(atPath: entryURL.path)
                let canonicalDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(entryName, isDirectory: true)
                var isDir: ObjCBool = false
                let hasCanonical = fm.fileExists(atPath: canonicalDir.path, isDirectory: &isDir) && isDir.boolValue

                broken.append(BrokenSymlinkRecord(
                    runtime: runtime,
                    folderName: entryName,
                    path: entryURL.path,
                    destination: destination,
                    hasCanonicalTarget: hasCanonical
                ))
            }
        }

        return broken
    }

    // MARK: - Safe Autofix Methods

    /// Removes orphan override keys from `~/.claude/settings.json` by setting them to `.on`
    /// through `SkillStore.setClaudeModes`, preserving unknown keys, symlinks, and one-time backups.
    @discardableResult
    public static func pruneOrphanOverrides(names: [String], in skillStore: SkillStore) throws -> Int {
        let existing = skillStore.readClaudeSkillOverrides()
        let uniqueTargets = Set(names).filter { existing[$0] != nil }
        guard !uniqueTargets.isEmpty else { return 0 }

        let changes = Dictionary(uniqueKeysWithValues: uniqueTargets.map { ($0, SkillMode.on) })
        try skillStore.setClaudeModes(changes)
        return uniqueTargets.count
    }

    /// Convenience overload that discovers and prunes all orphan overrides against `skills`.
    @discardableResult
    public static func pruneOrphanOverrides(skills: [Skill], in skillStore: SkillStore) throws -> Int {
        let installedClaudeNames = Set(skills.filter(\.isInClaude).map(\.name))
        let orphanNames = skillStore.readClaudeSkillOverrides().keys
            .filter { !installedClaudeNames.contains($0) }
            .sorted()
        return try pruneOrphanOverrides(names: orphanNames, in: skillStore)
    }

    /// Safely deletes a dangling symlink strictly inside one of the `AgentRuntime` skills directories.
    /// Refuses real directories, regular files, working symlinks, or any path outside runtime skills dirs.
    public static func removeBrokenSymlink(at path: String, skillStore: SkillStore) throws {
        guard !path.isEmpty else {
            throw SkillAuditError.pathOutsideRuntimeDirectory(path)
        }
        let rawComponents = path.split(separator: "/")
        guard !rawComponents.contains("..") else {
            throw SkillAuditError.pathOutsideRuntimeDirectory(path)
        }

        let targetURL = URL(fileURLWithPath: path, isDirectory: false)
        let entryName = targetURL.lastPathComponent
        guard !entryName.isEmpty, entryName != ".", entryName != ".." else {
            throw SkillAuditError.pathOutsideRuntimeDirectory(path)
        }

        let resolvedParent = targetURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let allowedParents = AgentRuntime.allCases.map {
            skillStore.runtimeSkillsDirectory(for: $0).resolvingSymlinksInPath().standardizedFileURL
        }
        guard allowedParents.contains(resolvedParent) else {
            throw SkillAuditError.pathOutsideRuntimeDirectory(path)
        }

        let fm = FileManager.default
        guard let attrs = try? fm.attributesOfItem(atPath: targetURL.path),
              let fileType = attrs[.type] as? FileAttributeType,
              fileType == .typeSymbolicLink else {
            throw SkillAuditError.notASymbolicLink(path)
        }

        guard !fm.fileExists(atPath: targetURL.path) else {
            throw SkillAuditError.symlinkNotBroken(path)
        }

        try fm.removeItem(atPath: targetURL.path)
    }

    /// URL convenience overload for `removeBrokenSymlink(at:skillStore:)`.
    public static func removeBrokenSymlink(at url: URL, skillStore: SkillStore) throws {
        try removeBrokenSymlink(at: url.path, skillStore: skillStore)
    }

    /// Replaces a dangling symlink in `runtime`'s skills directory with a valid relative symlink
    /// pointing to `~/.agents/skills/<folderName>`. Refuses to overwrite real folders or invalid names.
    public static func repairBrokenSymlink(
        runtime: AgentRuntime,
        folderName: String,
        skillStore: SkillStore
    ) throws {
        guard !folderName.isEmpty,
              !folderName.hasPrefix("."),
              !folderName.contains("/"),
              !folderName.contains("\\"),
              !folderName.contains("..") else {
            throw SkillAuditError.invalidFolderName(folderName)
        }

        let fm = FileManager.default
        let canonicalDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(folderName, isDirectory: true)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: canonicalDir.path, isDirectory: &isDir), isDir.boolValue else {
            throw SkillAuditError.missingCanonicalSource(folderName)
        }

        let runtimeDir = skillStore.runtimeSkillsDirectory(for: runtime)
        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
        let targetEntry = runtimeDir.appendingPathComponent(folderName, isDirectory: false)

        if let attrs = try? fm.attributesOfItem(atPath: targetEntry.path),
           let fileType = attrs[.type] as? FileAttributeType {
            guard fileType == .typeSymbolicLink else {
                throw SkillAuditError.notASymbolicLink(targetEntry.path)
            }
            try fm.removeItem(atPath: targetEntry.path)
        }

        let relativeDestination = runtime.symlinkRelativeTarget(folderName: folderName)
        try fm.createSymbolicLink(atPath: targetEntry.path, withDestinationPath: relativeDestination)
    }

    // MARK: - Individual Checks

    private static func checkBrokenSymlinks(
        _ records: [BrokenSymlinkRecord],
        homeDirectory: URL?
    ) -> [SkillAuditFinding] {
        records.map { record in
            let displayPath: String = {
                if let homePath = homeDirectory?.path, record.path.hasPrefix(homePath) {
                    return "~" + record.path.dropFirst(homePath.count)
                }
                return record.path
            }()

            let destNote = record.destination.map { " pointing to “\($0)”" } ?? ""
            let detail: String
            let fixes: [SkillAuditFixAction]
            if record.hasCanonicalTarget {
                detail = "Symlink at \(displayPath)\(destNote) is broken, but ~/.agents/skills/\(record.folderName) exists and can be re-linked automatically."
                fixes = [.repairBrokenSymlink(runtime: record.runtime, folderName: record.folderName)]
            } else {
                detail = "Symlink at \(displayPath)\(destNote) points to a missing folder. Removing it cleans up \(record.runtime.displayName)’s skills directory."
                fixes = [.removeBrokenSymlink(path: record.path)]
            }

            return SkillAuditFinding(
                id: "broken-symlink:\(record.runtime.rawValue):\(record.folderName)",
                severity: .error,
                category: .brokenSymlink,
                title: "Broken symlink “\(record.folderName)” in \(record.runtime.displayName)",
                detail: detail,
                affectedSkillIDs: record.hasCanonicalTarget ? [record.folderName] : [],
                suggestedFixes: fixes
            )
        }
    }

    private static func checkFrontmatter(_ skills: [Skill]) -> [SkillAuditFinding] {
        var findings: [SkillAuditFinding] = []
        for skill in skills {
            let validation = SkillFrontmatterDocument.validate(
                raw: skill.rawMarkdown,
                originalName: skill.name
            )
            guard !validation.issues.isEmpty else { continue }

            let errors = validation.errors
            if !errors.isEmpty {
                let title = errors.count == 1
                    ? "Frontmatter error in “\(skill.name)”"
                    : "\(errors.count) frontmatter errors in “\(skill.name)”"
                let detail = errors.map(\.message).joined(separator: " ")
                findings.append(SkillAuditFinding(
                    id: "frontmatter:\(skill.id):error",
                    severity: .error,
                    category: .frontmatterError,
                    title: title,
                    detail: detail,
                    affectedSkillIDs: [skill.id],
                    suggestedFixes: [.openSkill(skillID: skill.id)]
                ))
            }

            let warnings = validation.warnings
            if !warnings.isEmpty {
                let title = warnings.count == 1
                    ? "Frontmatter warning in “\(skill.name)”"
                    : "\(warnings.count) frontmatter warnings in “\(skill.name)”"
                let detail = warnings.map(\.message).joined(separator: " ")
                findings.append(SkillAuditFinding(
                    id: "frontmatter:\(skill.id):warning",
                    severity: .warning,
                    category: .frontmatterError,
                    title: title,
                    detail: detail,
                    affectedSkillIDs: [skill.id],
                    suggestedFixes: [.openSkill(skillID: skill.id)]
                ))
            }
        }
        return findings
    }

    private static func checkTriggerOverlaps(_ skills: [Skill]) -> [SkillAuditFinding] {
        let activeSkills = skills.filter {
            $0.isInClaude && ($0.mode == .on || $0.mode == .nameOnly)
        }
        let docCount = activeSkills.count
        guard docCount >= 2 else { return [] }

        // 1. Tokenize each active skill into stemmed unigrams + bigrams
        var termToID: [String: Int] = [:]
        var isUnigramID: [Bool] = []
        var docFreq: [Int] = []

        struct TokenizedSkill {
            let unigramCounts: [Int: Int]
            let bigramCounts: [Int: Int]
            let surfaceByTermID: [Int: String]
            let normalizedDescription: String
        }

        func internTerm(_ key: String, isUnigram: Bool) -> Int {
            if let existing = termToID[key] {
                return existing
            }
            let newID = termToID.count
            termToID[key] = newID
            isUnigramID.append(isUnigram)
            docFreq.append(0)
            return newID
        }

        var tokenized: [TokenizedSkill] = []
        tokenized.reserveCapacity(docCount)

        for skill in activeSkills {
            let namePairs = extractMeaningfulTokens(from: skill.name)
            let descPairs = extractMeaningfulTokens(from: skill.description)

            var unigramCounts: [Int: Int] = [:]
            var bigramCounts: [Int: Int] = [:]
            var surfaceByTermID: [Int: String] = [:]

            func recordUnigrams(_ pairs: [(stem: String, surface: String)]) {
                for pair in pairs {
                    let id = internTerm(pair.stem, isUnigram: true)
                    unigramCounts[id, default: 0] += 1
                    if let existing = surfaceByTermID[id] {
                        if pair.surface.count < existing.count ||
                            (pair.surface.count == existing.count && pair.surface < existing) {
                            surfaceByTermID[id] = pair.surface
                        }
                    } else {
                        surfaceByTermID[id] = pair.surface
                    }
                }
            }

            func recordBigrams(_ pairs: [(stem: String, surface: String)]) {
                guard pairs.count >= 2 else { return }
                for idx in 0..<(pairs.count - 1) {
                    let key = "bg:\(pairs[idx].stem) \(pairs[idx + 1].stem)"
                    let id = internTerm(key, isUnigram: false)
                    bigramCounts[id, default: 0] += 1
                }
            }

            recordUnigrams(namePairs)
            recordUnigrams(descPairs)
            recordBigrams(namePairs)
            recordBigrams(descPairs)

            for id in unigramCounts.keys {
                docFreq[id] += 1
            }
            for id in bigramCounts.keys {
                docFreq[id] += 1
            }

            let normDesc = skill.description
                .lowercased()
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")

            tokenized.append(TokenizedSkill(
                unigramCounts: unigramCounts,
                bigramCounts: bigramCounts,
                surfaceByTermID: surfaceByTermID,
                normalizedDescription: normDesc
            ))
        }

        // 2. Compute smooth IDF weights and sparse sorted vectors + inverted unigram postings
        let vocabCount = docFreq.count
        var idf = [Double](repeating: 1.0, count: vocabCount)
        let nPlusOne = 1.0 + Double(docCount)
        for id in 0..<vocabCount {
            idf[id] = log(nPlusOne / (1.0 + Double(docFreq[id]))) + 1.0
        }

        var vectors: [[(termID: Int, weight: Double)]] = []
        vectors.reserveCapacity(docCount)
        var norms = [Double](repeating: 0, count: docCount)
        var unigramPostings: [Int: [Int]] = [:]
        var docsByNormalizedDesc: [String: [Int]] = [:]

        for docIdx in 0..<docCount {
            let doc = tokenized[docIdx]
            var entries: [(termID: Int, weight: Double)] = []
            entries.reserveCapacity(doc.unigramCounts.count + doc.bigramCounts.count)
            var sumSq = 0.0

            for (termID, count) in doc.unigramCounts {
                let tf = 1.0 + log(Double(count))
                let w = tf * idf[termID]
                entries.append((termID, w))
                sumSq += w * w
                unigramPostings[termID, default: []].append(docIdx)
            }

            for (termID, count) in doc.bigramCounts {
                let tf = 1.0 + log(Double(count))
                let w = tf * idf[termID] * bigramWeight
                entries.append((termID, w))
                sumSq += w * w
            }

            entries.sort { $0.termID < $1.termID }
            vectors.append(entries)
            norms[docIdx] = sqrt(sumSq)

            if !doc.normalizedDescription.isEmpty {
                docsByNormalizedDesc[doc.normalizedDescription, default: []].append(docIdx)
            }
        }

        // 3. Gather candidate pairs that share >= overlapMinimumSharedTerms unigrams
        //    or have identical non-empty descriptions.
        var candidatePairs: [(Int, Int)] = []
        var seenPairs = Set<UInt64>()

        if docCount <= 512 {
            var sharedCounts = [UInt16](repeating: 0, count: docCount * docCount)
            for docs in unigramPostings.values where docs.count >= 2 {
                let count = docs.count
                for a in 0..<(count - 1) {
                    let rowOffset = docs[a] * docCount
                    for b in (a + 1)..<count {
                        let idx = rowOffset + docs[b]
                        let next = sharedCounts[idx] &+ 1
                        sharedCounts[idx] = next
                        if next == UInt16(overlapMinimumSharedTerms) {
                            let i = docs[a]
                            let j = docs[b]
                            let key = (UInt64(i) << 32) | UInt64(j)
                            if seenPairs.insert(key).inserted {
                                candidatePairs.append((i, j))
                            }
                        }
                    }
                }
            }
        } else {
            var pairCounts: [UInt64: Int] = [:]
            for docs in unigramPostings.values where docs.count >= 2 {
                let count = docs.count
                for a in 0..<(count - 1) {
                    let i = docs[a]
                    for b in (a + 1)..<count {
                        let j = docs[b]
                        let key = (UInt64(i) << 32) | UInt64(j)
                        let next = (pairCounts[key] ?? 0) + 1
                        pairCounts[key] = next
                        if next == overlapMinimumSharedTerms && seenPairs.insert(key).inserted {
                            candidatePairs.append((i, j))
                        }
                    }
                }
            }
        }

        for docs in docsByNormalizedDesc.values where docs.count >= 2 {
            for a in 0..<(docs.count - 1) {
                for b in (a + 1)..<docs.count {
                    let i = docs[a]
                    let j = docs[b]
                    let key = (UInt64(i) << 32) | UInt64(j)
                    if seenPairs.insert(key).inserted {
                        candidatePairs.append((i, j))
                    }
                }
            }
        }

        // 4. Score candidate pairs with exact sparse IDF cosine similarity
        var findings: [SkillAuditFinding] = []
        for (i, j) in candidatePairs {
            let skillA = activeSkills[i]
            let skillB = activeSkills[j]
            let docA = tokenized[i]
            let docB = tokenized[j]

            let isIdenticalDescription = !docA.normalizedDescription.isEmpty
                && docA.normalizedDescription == docB.normalizedDescription

            let (dot, sharedUnigramIDs) = sparseDotAndSharedUnigrams(
                vectors[i],
                vectors[j],
                isUnigramID: isUnigramID
            )

            let similarity: Double
            if norms[i] > 0 && norms[j] > 0 {
                similarity = min(1.0, dot / (norms[i] * norms[j]))
            } else {
                similarity = isIdenticalDescription ? 1.0 : 0.0
            }

            let meetsThreshold = (similarity >= overlapSimilarityThreshold
                && sharedUnigramIDs.count >= overlapMinimumSharedTerms)
                || isIdenticalDescription
            guard meetsThreshold else { continue }

            // Rank top shared meaningful terms by IDF descending, using the cleanest surface form
            let rankedSharedTerms: [String] = sharedUnigramIDs
                .map { termID -> (label: String, idf: Double) in
                    let label = bestSurfaceLabel(
                        termID: termID,
                        docA: docA.surfaceByTermID,
                        docB: docB.surfaceByTermID
                    )
                    return (label, idf[termID])
                }
                .sorted { lhs, rhs in
                    if abs(lhs.idf - rhs.idf) > 1e-9 {
                        return lhs.idf > rhs.idf
                    }
                    return lhs.label < rhs.label
                }
                .prefix(6)
                .map(\.label)

            let sharedTerms: [String]
            if !rankedSharedTerms.isEmpty {
                sharedTerms = rankedSharedTerms
            } else if isIdenticalDescription {
                var seen = Set<String>()
                sharedTerms = Array(
                    extractRawWords(from: skillA.description)
                        .filter { seen.insert($0).inserted }
                        .prefix(4)
                )
            } else {
                sharedTerms = []
            }

            // Pick heavier skill (most tokens saved by switching to Slash only)
            let heavier: Skill
            let lighter: Skill
            if skillA.estimatedSessionTokens != skillB.estimatedSessionTokens {
                heavier = skillA.estimatedSessionTokens > skillB.estimatedSessionTokens ? skillA : skillB
                lighter = heavier.id == skillA.id ? skillB : skillA
            } else if skillA.descriptionCharCount != skillB.descriptionCharCount {
                heavier = skillA.descriptionCharCount > skillB.descriptionCharCount ? skillA : skillB
                lighter = heavier.id == skillA.id ? skillB : skillA
            } else {
                heavier = skillA
                lighter = skillB
            }

            let savings = heavier.estimatedSessionTokens
            let similarityPct = Int((similarity * 100).rounded())
            let termsList = sharedTerms.isEmpty ? "" : " (\(sharedTerms.joined(separator: ", ")))"
            let reasonPhrase = isIdenticalDescription
                ? "have identical trigger descriptions"
                : "share \(similarityPct)% trigger similarity\(termsList)"
            let savingsPhrase = savings > 0
                ? " Switching “\(heavier.name)” to Slash only avoids auto-routing conflicts and saves ~\(savings) tok per session."
                : " Switching “\(heavier.name)” to Slash only avoids auto-routing conflicts."

            let canonicalIDPair = skillA.id < skillB.id
                ? "\(skillA.id)::\(skillB.id)"
                : "\(skillB.id)::\(skillA.id)"

            findings.append(SkillAuditFinding(
                id: "trigger-overlap:\(canonicalIDPair)",
                severity: .warning,
                category: .triggerOverlap,
                title: "“\(heavier.name)” overlaps with “\(lighter.name)”",
                detail: "“\(heavier.name)” and “\(lighter.name)” \(reasonPhrase).\(savingsPhrase)",
                affectedSkillIDs: [heavier.id, lighter.id],
                sharedTerms: sharedTerms,
                estimatedTokenSavings: savings > 0 ? savings : nil,
                suggestedFixes: [
                    .setSkillMode(skillID: heavier.id, mode: .userInvocableOnly),
                    .openSkill(skillID: heavier.id),
                    .openSkill(skillID: lighter.id)
                ]
            ))
        }

        return findings
    }

    private static func checkDescriptionBloat(_ skills: [Skill]) -> [SkillAuditFinding] {
        let stats = SkillStats.compute(from: skills)
        let isHeavyBudget = stats.loadBand == .heavy
        var findings: [SkillAuditFinding] = []

        for skill in skills where skill.isInClaude && skill.mode == .on {
            let exceedsCharLimit = skill.descriptionCharCount > descriptionBloatCharThreshold
            let share = stats.estimatedTokens > 0
                ? Double(skill.estimatedSessionTokens) / Double(stats.estimatedTokens)
                : 0
            let exceedsHeavyShare = isHeavyBudget && share > heavyBudgetShareThreshold

            guard exceedsCharLimit || exceedsHeavyShare else { continue }

            let slashSavings = skill.estimatedSessionTokens
            let nameOnlyTokens = max(1, Int((Double(skill.name.count + 4) / 4.0).rounded()))
            let nameOnlySavings = max(0, slashSavings - nameOnlyTokens)

            let reason: String
            if exceedsHeavyShare && !exceedsCharLimit {
                let sharePct = Int((share * 100).rounded())
                reason = "contributes \(sharePct)% (~\(slashSavings) tok) of your heavy \(stats.estimatedTokens.formatted())-token startup budget"
            } else if exceedsHeavyShare {
                let sharePct = Int((share * 100).rounded())
                reason = "injects \(skill.descriptionCharCount.formatted()) chars (~\(slashSavings) tok, \(sharePct)% of your heavy startup budget)"
            } else {
                reason = "injects \(skill.descriptionCharCount.formatted()) chars (~\(slashSavings) tok) into every Claude session"
            }

            let detail = "“\(skill.name)” \(reason). Switch to Name only (saves ~\(nameOnlySavings) tok) or Slash only (saves ~\(slashSavings) tok)."

            findings.append(SkillAuditFinding(
                id: "description-bloat:\(skill.id)",
                severity: .warning,
                category: .descriptionBloat,
                title: "Long description on “\(skill.name)” (~\(slashSavings) tok)",
                detail: detail,
                affectedSkillIDs: [skill.id],
                estimatedTokenSavings: slashSavings > 0 ? slashSavings : nil,
                suggestedFixes: [
                    .setSkillMode(skillID: skill.id, mode: .nameOnly),
                    .setSkillMode(skillID: skill.id, mode: .userInvocableOnly),
                    .openSkill(skillID: skill.id)
                ]
            ))
        }

        return findings
    }

    private static func checkWeakDescriptions(_ skills: [Skill]) -> [SkillAuditFinding] {
        var findings: [SkillAuditFinding] = []

        for skill in skills {
            let isLinkedAnywhere = skill.agentStates.values.contains(where: \.isInstalled)
            let isActive = isLinkedAnywhere && (!skill.isInClaude || skill.mode != .off)
            guard isActive else { continue }

            let trimmed = skill.description.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                findings.append(SkillAuditFinding(
                    id: "weak-description:\(skill.id)",
                    severity: .warning,
                    category: .weakDescription,
                    title: "Missing description on “\(skill.name)”",
                    detail: "“\(skill.name)” has no description in its SKILL.md frontmatter, so AI tools cannot tell when to trigger it.",
                    affectedSkillIDs: [skill.id],
                    suggestedFixes: [.openSkill(skillID: skill.id)]
                ))
            } else if trimmed.count < weakDescriptionMinChars {
                findings.append(SkillAuditFinding(
                    id: "weak-description:\(skill.id)",
                    severity: .warning,
                    category: .weakDescription,
                    title: "Very short description on “\(skill.name)”",
                    detail: "“\(skill.name)” has only \(trimmed.count) characters in its description (recommended: at least \(weakDescriptionMinChars) chars explaining when to trigger it).",
                    affectedSkillIDs: [skill.id],
                    suggestedFixes: [.openSkill(skillID: skill.id)]
                ))
            }
        }

        return findings
    }

    private static func checkOrphanOverrides(
        _ skills: [Skill],
        claudeOverrides: [String: SkillMode]
    ) -> [SkillAuditFinding] {
        let installedClaudeNames = Set(skills.filter(\.isInClaude).map(\.name))
        let orphanNames = claudeOverrides.keys
            .filter { !installedClaudeNames.contains($0) }
            .sorted()

        guard !orphanNames.isEmpty else { return [] }

        let previewLimit = 6
        let listed = orphanNames.prefix(previewLimit).joined(separator: ", ")
        let overflow = orphanNames.count > previewLimit ? ", and \(orphanNames.count - previewLimit) more" : ""
        let title = orphanNames.count == 1
            ? "1 orphan override in Claude settings"
            : "\(orphanNames.count) orphan overrides in Claude settings"
        let detail = "Found stale skillOverrides in ~/.claude/settings.json for skills not currently linked to Claude: \(listed)\(overflow)."

        return [
            SkillAuditFinding(
                id: "orphan-overrides",
                severity: .warning,
                category: .orphanOverride,
                title: title,
                detail: detail,
                suggestedFixes: [.pruneOrphanOverrides(names: orphanNames)]
            )
        ]
    }

    private static func checkUnlinkedCanonical(_ skills: [Skill]) -> [SkillAuditFinding] {
        skills.compactMap { skill in
            guard skill.hasCanonicalSource,
                  !skill.agentStates.values.contains(where: \.isInstalled) else {
                return nil
            }
            return SkillAuditFinding(
                id: "unlinked-canonical:\(skill.id)",
                severity: .info,
                category: .unlinkedCanonical,
                title: "“\(skill.name)” is not linked to any AI tool",
                detail: "Stored in ~/.agents/skills/\(skill.folderName) but not linked into Claude, Codex, Cursor, or Gemini.",
                affectedSkillIDs: [skill.id],
                suggestedFixes: [.openSkill(skillID: skill.id)]
            )
        }
    }

    private static func checkExecutableScripts(_ skills: [Skill]) -> [SkillAuditFinding] {
        skills.compactMap { skill in
            guard skill.hasExecutableScripts else { return nil }
            let scriptPaths = skill.supportingFiles
                .filter(\.isExecutableOrScript)
                .map(\.relativePath)
                .sorted()
            let count = scriptPaths.count
            let previewLimit = 4
            let listed = scriptPaths.prefix(previewLimit).joined(separator: ", ")
            let overflow = count > previewLimit ? ", and \(count - previewLimit) more" : ""
            let title = count == 1
                ? "“\(skill.name)” includes 1 executable script"
                : "“\(skill.name)” includes \(count) executable scripts"
            let detail = "Supporting script files: \(listed)\(overflow). Review scripts before running untrusted skills."

            return SkillAuditFinding(
                id: "executable-scripts:\(skill.id)",
                severity: .info,
                category: .executableScripts,
                title: title,
                detail: detail,
                affectedSkillIDs: [skill.id],
                suggestedFixes: [.openSkill(skillID: skill.id)]
            )
        }
    }

    // MARK: - Tokenization & Vector Helpers

    private static func extractRawWords(from text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        var words: [String] = []
        var current = ""

        for scalar in text.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                current.unicodeScalars.append(scalar)
            } else if !current.isEmpty {
                if current.count >= 2 && current.contains(where: \.isLetter) {
                    words.append(current)
                }
                current.removeAll(keepingCapacity: true)
            }
        }
        if !current.isEmpty && current.count >= 2 && current.contains(where: \.isLetter) {
            words.append(current)
        }
        return words
    }

    private static func extractMeaningfulTokens(from text: String) -> [(stem: String, surface: String)] {
        let rawWords = extractRawWords(from: text)
        var result: [(stem: String, surface: String)] = []
        result.reserveCapacity(rawWords.count)

        for raw in rawWords {
            if stopWords.contains(raw) { continue }
            let stemmed = lightweightStem(raw)
            if stemmed.count < 2 || stopWords.contains(stemmed) { continue }
            result.append((stem: stemmed, surface: raw))
        }
        return result
    }

    /// Conservative English singularization & derivational stemmer tailored for technical terms
    /// (e.g., `forms`→`form`, `schemas`→`schema`, `validation`/`validate`/`validating`→`valid`).
    static func lightweightStem(_ word: String) -> String {
        var s = word

        // 1. Plural normalization
        if s.count >= 5 && s.hasSuffix("ies") {
            s = String(s.dropLast(3)) + "y"
        } else if s.count >= 5 && (s.hasSuffix("ches") || s.hasSuffix("shes") || s.hasSuffix("xes") || s.hasSuffix("zes") || s.hasSuffix("sses")) {
            s = String(s.dropLast(2))
        } else if s.count >= 4 && s.hasSuffix("s")
                    && !preserveTrailingSWords.contains(s)
                    && !s.hasSuffix("ss")
                    && !s.hasSuffix("us")
                    && !s.hasSuffix("is")
                    && !s.hasSuffix("os")
                    && !s.hasSuffix("js") {
            s = String(s.dropLast(1))
        }

        // 2. Common derivational & verb inflections (require stem >= 4 to protect short tech words)
        if s.count >= 9 && s.hasSuffix("ation") {
            return String(s.dropLast(5))
        }
        if s.count >= 9 && s.hasSuffix("ating") {
            return String(s.dropLast(5))
        }
        if s.count >= 8 && (s.hasSuffix("ated") || s.hasSuffix("ator")) {
            return String(s.dropLast(4))
        }
        if s.count >= 7 && s.hasSuffix("ate") {
            return String(s.dropLast(3))
        }
        if s.count >= 7 && s.hasSuffix("ing") {
            return stripDoubledTail(String(s.dropLast(3)))
        }
        if s.count >= 6 && s.hasSuffix("ed") {
            return stripDoubledTail(String(s.dropLast(2)))
        }

        // 3. Soft silent-e trimming for common verb/noun pairs (parse/parsing, style/styling, configure/configuring)
        if s.count >= 5 && (s.hasSuffix("re") || s.hasSuffix("se") || s.hasSuffix("ze") || s.hasSuffix("ce") || s.hasSuffix("ge") || s.hasSuffix("ve") || s.hasSuffix("le")) {
            return String(s.dropLast(1))
        }

        return s
    }

    private static func stripDoubledTail(_ stem: String) -> String {
        guard stem.count >= 4, let last = stem.last else { return stem }
        let beforeLast = stem[stem.index(stem.endIndex, offsetBy: -2)]
        let doubleable: Set<Character> = ["b", "d", "g", "m", "n", "p", "r", "t"]
        if last == beforeLast && doubleable.contains(last) {
            return String(stem.dropLast(1))
        }
        return stem
    }

    private static func sparseDotAndSharedUnigrams(
        _ lhs: [(termID: Int, weight: Double)],
        _ rhs: [(termID: Int, weight: Double)],
        isUnigramID: [Bool]
    ) -> (dot: Double, sharedUnigrams: [Int]) {
        var i = 0
        var j = 0
        var dot = 0.0
        var shared: [Int] = []

        while i < lhs.count && j < rhs.count {
            let a = lhs[i]
            let b = rhs[j]
            if a.termID == b.termID {
                dot += a.weight * b.weight
                if isUnigramID[a.termID] {
                    shared.append(a.termID)
                }
                i += 1
                j += 1
            } else if a.termID < b.termID {
                i += 1
            } else {
                j += 1
            }
        }
        return (dot, shared)
    }

    private static func bestSurfaceLabel(
        termID: Int,
        docA: [Int: String],
        docB: [Int: String]
    ) -> String {
        switch (docA[termID], docB[termID]) {
        case let (a?, b?):
            if a.count != b.count { return a.count < b.count ? a : b }
            return a <= b ? a : b
        case let (a?, nil):
            return a
        case let (nil, b?):
            return b
        case (nil, nil):
            return ""
        }
    }
}
