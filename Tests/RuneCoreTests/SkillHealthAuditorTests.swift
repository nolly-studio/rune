import Foundation
import Testing
@testable import RuneCore

@Suite("SkillHealthAuditor Tests")
struct SkillHealthAuditorTests {
    private func makeTempHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-skill-audit-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeSkill(
        slug: String,
        name: String? = nil,
        description: String,
        mode: SkillMode = .on,
        claudeState: AgentLinkState = .symlinked,
        otherStates: [AgentRuntime: AgentLinkState] = [:],
        hasCanonicalSource: Bool = true,
        rawMarkdown: String? = nil,
        supportingFiles: [SkillSupportingFile] = []
    ) -> Skill {
        let resolvedName = name ?? slug
        var states: [AgentRuntime: AgentLinkState] = Dictionary(
            uniqueKeysWithValues: AgentRuntime.allCases.map { ($0, AgentLinkState.notInstalled) }
        )
        states[.claude] = claudeState
        for (runtime, state) in otherStates {
            states[runtime] = state
        }

        let markdown = rawMarkdown ?? """
        ---
        name: \(resolvedName)
        description: \(description.isEmpty ? "\"\"" : "\"\(description.replacingOccurrences(of: "\"", with: "\\\""))\"")
        ---

        # \(resolvedName)

        Instructions here.
        """

        return Skill(
            id: slug,
            folderName: slug,
            name: resolvedName,
            description: description,
            markdownFileURL: URL(fileURLWithPath: "/tmp/\(slug)/SKILL.md"),
            displaySourcePath: "~/.agents/skills/\(slug)",
            hasCanonicalSource: hasCanonicalSource,
            mode: mode,
            agentStates: states,
            rawMarkdown: markdown,
            supportingFiles: supportingFiles
        )
    }

    // MARK: - Trigger Overlap Detection

    @Test("Overlap detection flags near-duplicate triggers and ignores unrelated boilerplate")
    func triggerOverlapPrecisionAndRecall() {
        let reactZodA = makeSkill(
            slug: "react-zod-forms",
            description: "React form validation with Zod for type-safe React form inputs and field errors."
        )
        let reactZodB = makeSkill(
            slug: "zod-form-validator",
            description: "Validate React forms using Zod schemas."
        )
        let unrelatedPostgres = makeSkill(
            slug: "postgres-migrations",
            description: "Use when the user asks to build and review PostgreSQL database migrations in a project."
        )
        let unrelatedSwiftUI = makeSkill(
            slug: "swiftui-accessibility",
            description: "Use when the user asks to build and review VoiceOver accessibility traits in a SwiftUI project."
        )
        let offDuplicate = makeSkill(
            slug: "paused-zod-forms",
            description: "Validate React forms using Zod schemas and custom field resolvers.",
            mode: .off
        )
        let slashOnlyDuplicate = makeSkill(
            slug: "manual-zod-forms",
            description: "Validate React forms using Zod schemas manually.",
            mode: .userInvocableOnly
        )

        let report = SkillHealthAuditor.audit(
            skills: [reactZodA, reactZodB, unrelatedPostgres, unrelatedSwiftUI, offDuplicate, slashOnlyDuplicate],
            claudeOverrides: [:]
        )

        let overlaps = report.findings.filter { $0.category == .triggerOverlap }
        #expect(overlaps.count == 1)

        let finding = overlaps[0]
        #expect(finding.severity == .warning)
        #expect(Set(finding.affectedSkillIDs) == Set(["react-zod-forms", "zod-form-validator"]))
        // Heavier skill (react-zod-forms) should be first and targeted for Slash only savings
        #expect(finding.affectedSkillIDs.first == "react-zod-forms")
        #expect(finding.estimatedTokenSavings == reactZodA.estimatedSessionTokens)
        #expect(finding.sharedTerms.contains("react"))
        #expect(finding.sharedTerms.contains("zod"))
        #expect(finding.sharedTerms.contains("form"))
        #expect(finding.suggestedFixes.contains(.setSkillMode(skillID: "react-zod-forms", mode: .userInvocableOnly)))
        #expect(finding.suggestedFixes.contains(.openSkill(skillID: "react-zod-forms")))
        #expect(finding.suggestedFixes.contains(.openSkill(skillID: "zod-form-validator")))
    }

    @Test("Overlap detection flags identical non-empty descriptions even when terse")
    func triggerOverlapIdenticalDescriptions() {
        let skillA = makeSkill(slug: "alpha-lint", description: "Format TypeScript imports")
        let skillB = makeSkill(slug: "beta-lint", description: "  Format   TypeScript imports ")

        let report = SkillHealthAuditor.audit(skills: [skillA, skillB], claudeOverrides: [:])
        let overlaps = report.findings.filter { $0.category == .triggerOverlap }
        #expect(overlaps.count == 1)
        #expect(overlaps[0].severity == .warning)
        #expect(!overlaps[0].sharedTerms.isEmpty)
    }

    @Test("Boilerplate-only shared descriptions do not false positive")
    func triggerOverlapNoBoilerplateFalsePositive() {
        let skillA = makeSkill(
            slug: "docker-deploy",
            description: "Use when the user asks to create and run Docker containers for deployment."
        )
        let skillB = makeSkill(
            slug: "figma-tokens",
            description: "Use when the user asks to create and run Figma design token exports."
        )

        let report = SkillHealthAuditor.audit(skills: [skillA, skillB], claudeOverrides: [:])
        #expect(report.findings.filter { $0.category == .triggerOverlap }.isEmpty)
    }

    @Test("Overlap detection flags near-duplicate Zod form descriptions even with unrelated skill names")
    func triggerOverlapUnrelatedNames() {
        let skillA = makeSkill(slug: "alpha-helper", description: "React form validation with Zod")
        let skillB = makeSkill(slug: "beta-helper", description: "Validate React forms using Zod schemas")

        let report = SkillHealthAuditor.audit(skills: [skillA, skillB], claudeOverrides: [:])
        let overlaps = report.findings.filter { $0.category == .triggerOverlap }
        #expect(overlaps.count == 1)
        #expect(overlaps[0].sharedTerms.contains("react"))
        #expect(overlaps[0].sharedTerms.contains("zod"))
        #expect(overlaps[0].sharedTerms.contains("form"))
    }

    // MARK: - Broken Symlink Detection & Safe Autofix

    @Test("Broken symlink detection catches dangling links, removes safely, and refuses real folders or outside paths")
    func brokenSymlinkDetectionAndRemovalSafety() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let fm = FileManager.default
        let claudeSkillsDir = home.appendingPathComponent(".claude/skills", isDirectory: true)
        let canonicalDir = home.appendingPathComponent(".agents/skills/healthy-skill", isDirectory: true)
        let realLocalDir = claudeSkillsDir.appendingPathComponent("real-local-skill", isDirectory: true)
        try fm.createDirectory(at: claudeSkillsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: canonicalDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: realLocalDir, withIntermediateDirectories: true)

        let validMD = """
        ---
        name: healthy-skill
        description: Handles healthy skill verification cleanly across runtimes.
        ---
        # Healthy
        """
        try validMD.write(to: canonicalDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try """
        ---
        name: real-local-skill
        description: Local non-symlink folder that must never be deleted automatically.
        ---
        # Local
        """.write(to: realLocalDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        // Working symlink
        let liveLink = claudeSkillsDir.appendingPathComponent("healthy-skill")
        try fm.createSymbolicLink(atPath: liveLink.path, withDestinationPath: "../../.agents/skills/healthy-skill")

        // Dangling symlink with NO canonical target
        let ghostLink = claudeSkillsDir.appendingPathComponent("ghost-skill")
        try fm.createSymbolicLink(atPath: ghostLink.path, withDestinationPath: "../../.agents/skills/nonexistent-ghost")

        // Outside dangling symlink (not inside any runtime skills dir)
        let outsideLink = home.appendingPathComponent("outside-dangling-link")
        try fm.createSymbolicLink(atPath: outsideLink.path, withDestinationPath: "/nonexistent/target")

        let store = SkillStore(homeDirectory: home)
        let skills = try store.loadSkills()
        // SkillStore skips the broken symlink, while SkillHealthAuditor catches it
        #expect(!skills.contains(where: { $0.folderName == "ghost-skill" }))

        let report = SkillHealthAuditor.audit(skills: skills, skillStore: store)
        let brokenFindings = report.findings.filter { $0.category == .brokenSymlink }
        #expect(brokenFindings.count == 1)
        #expect(brokenFindings[0].severity == .error)
        #expect(brokenFindings[0].suggestedFixes == [.removeBrokenSymlink(path: ghostLink.path)])

        // Refuse real local folder inside ~/.claude/skills/
        #expect(throws: SkillAuditError.self) {
            try SkillHealthAuditor.removeBrokenSymlink(at: realLocalDir.path, skillStore: store)
        }
        #expect(fm.fileExists(atPath: realLocalDir.path))

        // Refuse working (non-broken) symlink inside ~/.claude/skills/
        #expect(throws: SkillAuditError.self) {
            try SkillHealthAuditor.removeBrokenSymlink(at: liveLink.path, skillStore: store)
        }
        #expect(fm.fileExists(atPath: liveLink.path))

        // Refuse dangling symlink outside runtime dirs
        #expect(throws: SkillAuditError.self) {
            try SkillHealthAuditor.removeBrokenSymlink(at: outsideLink.path, skillStore: store)
        }
        #expect((try? fm.attributesOfItem(atPath: outsideLink.path)) != nil)

        // Refuse path traversal escaping runtime dir
        let traversalPath = claudeSkillsDir.path + "/../../outside-dangling-link"
        #expect(throws: SkillAuditError.self) {
            try SkillHealthAuditor.removeBrokenSymlink(at: traversalPath, skillStore: store)
        }

        // Remove the actual broken symlink safely
        try SkillHealthAuditor.removeBrokenSymlink(at: ghostLink.path, skillStore: store)
        #expect((try? fm.attributesOfItem(atPath: ghostLink.path)) == nil)

        let afterReport = SkillHealthAuditor.audit(skills: try store.loadSkills(), skillStore: store)
        #expect(afterReport.findings.filter { $0.category == .brokenSymlink }.isEmpty)
    }

    @Test("Broken symlink with existing canonical source suggests and performs repair")
    func brokenSymlinkRepair() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let fm = FileManager.default
        let canonicalSkill = home.appendingPathComponent(".agents/skills/recoverable-skill", isDirectory: true)
        let claudeSkillsDir = home.appendingPathComponent(".claude/skills", isDirectory: true)
        try fm.createDirectory(at: canonicalSkill, withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeSkillsDir, withIntermediateDirectories: true)

        try """
        ---
        name: recoverable-skill
        description: Canonical skill whose Claude symlink drifted to a wrong path.
        ---
        # Recoverable
        """.write(to: canonicalSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        let badLink = claudeSkillsDir.appendingPathComponent("recoverable-skill")
        try fm.createSymbolicLink(atPath: badLink.path, withDestinationPath: "../../wrong/path/recoverable-skill")

        let store = SkillStore(homeDirectory: home)
        let before = SkillHealthAuditor.audit(skills: try store.loadSkills(), skillStore: store)
        let broken = before.findings.filter { $0.category == .brokenSymlink }
        #expect(broken.count == 1)
        #expect(broken[0].suggestedFixes == [.repairBrokenSymlink(runtime: .claude, folderName: "recoverable-skill")])

        try SkillHealthAuditor.repairBrokenSymlink(runtime: .claude, folderName: "recoverable-skill", skillStore: store)
        #expect(fm.fileExists(atPath: badLink.path))

        let reloaded = try store.loadSkills()
        #expect(reloaded.first(where: { $0.folderName == "recoverable-skill" })?.isInClaude == true)

        let after = SkillHealthAuditor.audit(skills: reloaded, skillStore: store)
        #expect(after.findings.filter { $0.category == .brokenSymlink }.isEmpty)

        // Invalid folder names are rejected
        #expect(throws: SkillAuditError.self) {
            try SkillHealthAuditor.repairBrokenSymlink(runtime: .claude, folderName: "../escape", skillStore: store)
        }
    }

    // MARK: - Orphan Override Detection & Pruning

    @Test("Orphan override detection and pruning cleans stale settings while preserving valid keys")
    func orphanOverridesAndPruning() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let fm = FileManager.default
        let canonicalActive = home.appendingPathComponent(".agents/skills/active-skill", isDirectory: true)
        let canonicalCursorOnly = home.appendingPathComponent(".agents/skills/cursor-only", isDirectory: true)
        let claudeSkills = home.appendingPathComponent(".claude/skills", isDirectory: true)
        let cursorSkills = home.appendingPathComponent(".cursor/skills", isDirectory: true)
        try fm.createDirectory(at: canonicalActive, withIntermediateDirectories: true)
        try fm.createDirectory(at: canonicalCursorOnly, withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeSkills, withIntermediateDirectories: true)
        try fm.createDirectory(at: cursorSkills, withIntermediateDirectories: true)

        try """
        ---
        name: active-skill
        description: Active skill linked in Claude with an intentional slash-only override.
        ---
        # Active
        """.write(to: canonicalActive.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        try """
        ---
        name: cursor-only
        description: Skill linked only in Cursor, not in Claude Code.
        ---
        # Cursor Only
        """.write(to: canonicalCursorOnly.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        try fm.createSymbolicLink(
            atPath: claudeSkills.appendingPathComponent("active-skill").path,
            withDestinationPath: "../../.agents/skills/active-skill"
        )
        try fm.createSymbolicLink(
            atPath: cursorSkills.appendingPathComponent("cursor-only").path,
            withDestinationPath: "../../.agents/skills/cursor-only"
        )

        let settingsURL = home.appendingPathComponent(".claude/settings.json")
        let settingsJSON = """
        {
          "theme": "snow",
          "skillOverrides": {
            "active-skill": "user-invocable-only",
            "deleted-legacy-skill": "off",
            "cursor-only": "name-only"
          }
        }
        """
        try settingsJSON.write(to: settingsURL, atomically: true, encoding: .utf8)

        let store = SkillStore(homeDirectory: home)
        let skills = try store.loadSkills()
        let report = SkillHealthAuditor.audit(skills: skills, skillStore: store)

        let orphanFindings = report.findings.filter { $0.category == .orphanOverride }
        #expect(orphanFindings.count == 1)
        #expect(orphanFindings[0].severity == .warning)
        #expect(orphanFindings[0].suggestedFixes == [.pruneOrphanOverrides(names: ["cursor-only", "deleted-legacy-skill"])])

        let pruned = try SkillHealthAuditor.pruneOrphanOverrides(
            names: ["cursor-only", "deleted-legacy-skill"],
            in: store
        )
        #expect(pruned == 2)
        #expect(store.hasBackupFile)

        // Verify valid override and unrelated keys remain untouched
        let updatedData = try Data(contentsOf: settingsURL)
        let updatedObj = try #require(JSONSerialization.jsonObject(with: updatedData) as? [String: Any])
        #expect(updatedObj["theme"] as? String == "snow")
        let updatedOverrides = updatedObj["skillOverrides"] as? [String: String]
        #expect(updatedOverrides == ["active-skill": "user-invocable-only"])

        let afterReport = SkillHealthAuditor.audit(skills: skills, skillStore: store)
        #expect(afterReport.findings.filter { $0.category == .orphanOverride }.isEmpty)
    }

    // MARK: - Description Bloat, Weak Descriptions, Frontmatter & Info Checks

    @Test("Description bloat flags >600-char active Claude skills and computes Slash-only token savings")
    func descriptionBloatDetection() {
        let longDescription = String(repeating: "Detailed Kubernetes deployment instructions and helm chart auditing guidance. ", count: 10)
        #expect(longDescription.count > 600)

        let bloatedOn = makeSkill(slug: "bloated-on", description: longDescription, mode: .on)
        let bloatedNameOnly = makeSkill(slug: "bloated-name-only", description: longDescription, mode: .nameOnly)
        let bloatedOff = makeSkill(slug: "bloated-off", description: longDescription, mode: .off)
        let conciseOn = makeSkill(slug: "concise-on", description: "Compact trigger description for Swift concurrency diagnostics.")

        let report = SkillHealthAuditor.audit(
            skills: [bloatedOn, bloatedNameOnly, bloatedOff, conciseOn],
            claudeOverrides: [:]
        )

        let bloatFindings = report.findings.filter { $0.category == .descriptionBloat }
        #expect(bloatFindings.count == 1)
        #expect(bloatFindings[0].affectedSkillIDs == ["bloated-on"])
        #expect(bloatFindings[0].estimatedTokenSavings == bloatedOn.estimatedSessionTokens)
        #expect(bloatFindings[0].suggestedFixes.contains(.setSkillMode(skillID: "bloated-on", mode: .nameOnly)))
        #expect(bloatFindings[0].suggestedFixes.contains(.setSkillMode(skillID: "bloated-on", mode: .userInvocableOnly)))
    }

    @Test("Weak descriptions, frontmatter issues, unlinked canonical skills, and executable scripts are surfaced accurately")
    func weakFrontmatterUnlinkedAndScriptsChecks() {
        let missingDesc = makeSkill(slug: "empty-desc", description: "")
        let shortDesc = makeSkill(slug: "short-desc", description: "Too brief.")
        let offEmptyDesc = makeSkill(slug: "off-empty", description: "", mode: .off)

        let brokenFrontmatter = makeSkill(
            slug: "bad-yaml",
            description: "Valid length description so only frontmatter error triggers here.",
            rawMarkdown: """
            ---
            name: bad-yaml
            \tbad-indent: true
            description: Valid length description so only frontmatter error triggers here.
            ---
            # Body
            """
        )

        let unquotedColonFrontmatter = makeSkill(
            slug: "warn-yaml",
            description: "Triggers when working on GraphQL resolvers and schema linting.",
            rawMarkdown: """
            ---
            name: warn-yaml
            description: Note: Triggers when working on GraphQL resolvers and schema linting.
            ---
            # Body
            """
        )

        let unlinkedCanonical = makeSkill(
            slug: "dormant-skill",
            description: "Stored canonically in ~/.agents/skills but not linked anywhere yet.",
            claudeState: .notInstalled,
            hasCanonicalSource: true
        )

        let scriptedSkill = makeSkill(
            slug: "deploy-helper",
            description: "Automates staging deploys with bundled shell verification scripts.",
            supportingFiles: [
                SkillSupportingFile(
                    relativePath: "scripts/deploy.sh",
                    fileURL: URL(fileURLWithPath: "/tmp/deploy-helper/scripts/deploy.sh"),
                    category: .script,
                    byteCount: 256,
                    isExecutableOrScript: true
                )
            ]
        )

        let report = SkillHealthAuditor.audit(
            skills: [missingDesc, shortDesc, offEmptyDesc, brokenFrontmatter, unquotedColonFrontmatter, unlinkedCanonical, scriptedSkill],
            claudeOverrides: [:]
        )

        // Weak descriptions: missingDesc + shortDesc only (not offEmptyDesc or unlinkedCanonical)
        let weakIDs = Set(report.findings.filter { $0.category == .weakDescription }.flatMap(\.affectedSkillIDs))
        #expect(weakIDs == Set(["empty-desc", "short-desc"]))

        // Frontmatter: error on bad-yaml, warning on warn-yaml
        let fmFindings = report.findings.filter { $0.category == .frontmatterError }
        #expect(fmFindings.contains { $0.affectedSkillIDs == ["bad-yaml"] && $0.severity == .error })
        #expect(fmFindings.contains { $0.affectedSkillIDs == ["warn-yaml"] && $0.severity == .warning })

        // Unlinked canonical (.info)
        let unlinkedFindings = report.findings.filter { $0.category == .unlinkedCanonical }
        #expect(unlinkedFindings.count == 1)
        #expect(unlinkedFindings[0].severity == .info)
        #expect(unlinkedFindings[0].affectedSkillIDs == ["dormant-skill"])

        // Executable scripts (.info)
        let scriptFindings = report.findings.filter { $0.category == .executableScripts }
        #expect(scriptFindings.count == 1)
        #expect(scriptFindings[0].severity == .info)
        #expect(scriptFindings[0].affectedSkillIDs == ["deploy-helper"])
        #expect(scriptFindings[0].detail.contains("scripts/deploy.sh"))

        // Health score formula: 100 - errors*18 - warnings*7 - infos*1, clamped 0...100
        let expectedScore = max(0, min(100, 100 - report.errorCount * 18 - report.warningCount * 7 - report.infoCount * 1))
        #expect(report.healthScore == expectedScore)
        #expect(report.potentialTokenSavings == report.findings.compactMap(\.estimatedTokenSavings).reduce(0, +))
    }

    @Test("Report health score clamps to 0...100, separates safe fixes, filters minSeverity, and round-trips Codable")
    func reportHelpersAndCodableRoundTrip() throws {
        #expect(SkillAuditReport.computeHealthScore(errors: 0, warnings: 0, infos: 0) == 100)
        #expect(SkillAuditReport.computeHealthScore(errors: 1, warnings: 2, infos: 3) == 65)
        #expect(SkillAuditReport.computeHealthScore(errors: 10, warnings: 5, infos: 5) == 0)

        let broken = BrokenSymlinkRecord(
            runtime: .claude,
            folderName: "ghost",
            path: "/tmp/.claude/skills/ghost",
            hasCanonicalTarget: false
        )
        let bloated = makeSkill(
            slug: "heavy-skill",
            description: String(repeating: "Comprehensive Terraform infrastructure deployment guide. ", count: 14)
        )
        let unlinked = makeSkill(
            slug: "unlinked-skill",
            description: "Stored canonically for future linking into runtimes.",
            claudeState: .notInstalled,
            hasCanonicalSource: true
        )

        let report = SkillHealthAuditor.audit(
            skills: [bloated, unlinked],
            claudeOverrides: ["stale-key": .off],
            brokenSymlinks: [broken]
        )

        #expect(report.hasActionableIssues)
        #expect(report.safeAutomaticFixCount == 2)
        #expect(report.safeAutomaticFixActions.contains(.removeBrokenSymlink(path: broken.path)))
        #expect(report.safeAutomaticFixActions.contains(.pruneOrphanOverrides(names: ["stale-key"])))
        #expect(!report.safeAutomaticFixActions.contains { !$0.isSafeAutomaticFix })

        #expect(report.findings(minSeverity: .error).allSatisfy { $0.severity == .error })
        #expect(report.findings(minSeverity: .warning).allSatisfy { $0.severity != .info })
        #expect(report.findings(minSeverity: .info).count == report.findings.count)

        let encoded = try JSONEncoder().encode(report)
        let decoded = try JSONDecoder().decode(SkillAuditReport.self, from: encoded)
        #expect(decoded == report)
    }

    // MARK: - Performance Benchmark

    @Test("Auditing 100 synthetic skills completes well under 150ms")
    func audit100SkillsPerformance() {
        let domains = [
            "kubernetes", "terraform", "postgres", "graphql", "swiftui",
            "metal", "rust", "wasm", "cloudflare", "drizzle",
            "tailwind", "remotion", "ffmpeg", "sqlite", "redis",
            "prometheus", "opentelemetry", "playwright", "vitest", "biome"
        ]
        let actions = [
            "profiling", "benchmarking", "linting", "packaging", "monitoring",
            "scaffolding", "debugging", "formatting", "auditing", "migrating"
        ]

        var syntheticSkills: [Skill] = []
        syntheticSkills.reserveCapacity(100)
        for idx in 0..<100 {
            let domainA = domains[idx % domains.count]
            let domainB = domains[(idx * 7 + 3) % domains.count]
            let action = actions[(idx / 5) % actions.count]
            syntheticSkills.append(
                makeSkill(
                    slug: "synthetic-\(idx)-\(domainA)",
                    description: "Specialized \(action) toolkit for \(domainA) and \(domainB) pipelines with deterministic diagnostics #\(idx)."
                )
            )
        }

        let clock = ContinuousClock()
        var capturedReport: SkillAuditReport?
        let elapsed = clock.measure {
            capturedReport = SkillHealthAuditor.audit(skills: syntheticSkills, claudeOverrides: [:])
        }

        let elapsedMs = Double(elapsed.components.seconds) * 1000.0
            + Double(elapsed.components.attoseconds) / 1_000_000_000_000_000.0

        #expect(capturedReport?.scannedSkillCount == 100)
        #expect(elapsedMs < 150.0, "Expected 100-skill audit under 150ms, took \(elapsedMs)ms")
    }
}
