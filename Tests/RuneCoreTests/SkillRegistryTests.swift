import Foundation
import Testing
@testable import RuneCore

@Suite("Skill Registry, Lifecycle & Non-Dev UX Tests")
struct SkillRegistryTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-skill-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Source Parsing & Unsupported Escape Hatch

    @Test("parseSource handles GitHub shorthand, GitHub URLs, skills.sh URLs, and pack links")
    func parseSupportedSources() throws {
        #expect(
            try SkillsRegistryService.parseSource("vercel-labs/agent-skills")
                == .github(owner: "vercel-labs", repo: "agent-skills", skillFilter: nil, branch: nil, subpath: nil)
        )
        #expect(
            try SkillsRegistryService.parseSource("vercel-labs/agent-skills@web-design-guidelines")
                == .github(owner: "vercel-labs", repo: "agent-skills", skillFilter: "web-design-guidelines", branch: nil, subpath: nil)
        )
        #expect(
            try SkillsRegistryService.parseSource("https://github.com/anthropics/skills")
                == .github(owner: "anthropics", repo: "skills", skillFilter: nil, branch: nil, subpath: nil)
        )
        #expect(
            try SkillsRegistryService.parseSource("https://github.com/anthropics/skills.git")
                == .github(owner: "anthropics", repo: "skills", skillFilter: nil, branch: nil, subpath: nil)
        )
        #expect(
            try SkillsRegistryService.parseSource("https://github.com/anthropics/skills/tree/main/skills/pdf")
                == .github(owner: "anthropics", repo: "skills", skillFilter: nil, branch: "main", subpath: "skills/pdf")
        )
        #expect(
            try SkillsRegistryService.parseSource("https://skills.sh/vercel-labs/agent-skills/web-design-guidelines")
                == .github(owner: "vercel-labs", repo: "agent-skills", skillFilter: "web-design-guidelines", branch: nil, subpath: nil)
        )
        #expect(
            try SkillsRegistryService.parseSource("https://skills.sh/p/starter-design-pack")
                == .skillsPack(packID: "starter-design-pack")
        )
        #expect(
            try SkillsRegistryService.parseSource("npx skills add vercel-labs/agent-skills@web-design-guidelines")
                == .github(owner: "vercel-labs", repo: "agent-skills", skillFilter: "web-design-guidelines", branch: nil, subpath: nil)
        )
    }

    @Test("parseSource rejects SSH and non-GitHub hosts with 1-click CLI escape hatch")
    func parseUnsupportedRemoteSources() {
        let sshInput = "git@github.com:org/private-skills.git"
        #expect(throws: SkillRegistryError.unsupportedRemoteSource(cliCommand: "npx skills add \(sshInput)")) {
            try SkillsRegistryService.parseSource(sshInput)
        }

        let gitlabInput = "https://gitlab.com/team/internal-skills.git"
        #expect(throws: SkillRegistryError.unsupportedRemoteSource(cliCommand: "npx skills add \(gitlabInput)")) {
            try SkillsRegistryService.parseSource(gitlabInput)
        }

        let sshSchemeInput = "ssh://git@git.company.internal/team/skills.git"
        #expect(throws: SkillRegistryError.unsupportedRemoteSource(cliCommand: "npx skills add \(sshSchemeInput)")) {
            try SkillsRegistryService.parseSource(sshSchemeInput)
        }

        #expect(throws: SkillRegistryError.invalidSource("")) {
            try SkillsRegistryService.parseSource("   ")
        }
        #expect(throws: SkillRegistryError.invalidSource("just-one-word")) {
            try SkillsRegistryService.parseSource("just-one-word")
        }
    }

    @Test("decodeSearchResponse handles both wrapped skills object and top-level array")
    func decodeSearchResponseFormats() throws {
        let wrappedJSON = """
        {
          "skills": [
            {
              "id": "vercel-labs/agent-skills/web-design-guidelines",
              "skillId": "web-design-guidelines",
              "name": "Web Design Guidelines",
              "source": "vercel-labs/agent-skills",
              "installs": 14200,
              "description": "Audit UI for craft and accessibility."
            }
          ]
        }
        """
        let wrapped = try SkillsRegistryService.decodeSearchResponse(Data(wrappedJSON.utf8))
        #expect(wrapped.count == 1)
        #expect(wrapped[0].skillId == "web-design-guidelines")
        #expect(wrapped[0].source == "vercel-labs/agent-skills")
        #expect(wrapped[0].installs == 14_200)
        #expect(wrapped[0].formattedInstalls == "14.2k")

        let arrayJSON = """
        [
          {
            "id": "anthropics/skills/pdf",
            "name": "pdf",
            "topSource": "anthropics/skills",
            "installCount": 850
          }
        ]
        """
        let array = try SkillsRegistryService.decodeSearchResponse(Data(arrayJSON.utf8))
        #expect(array.count == 1)
        #expect(array[0].skillId == "pdf")
        #expect(array[0].source == "anthropics/skills")
        #expect(array[0].installs == 850)
    }

    // MARK: - Safety Inspection

    @Test("SkillSafetyReport separates instructions-only packages from packages with scripts")
    func safetyReportDetection() {
        let safeFiles: [String: Data] = [
            "SKILL.md": Data("---\nname: writer\n---\nWrite clearly.".utf8),
            "references/style-guide.md": Data("# Style Guide\nKeep sentences short.".utf8),
            "assets/diagram.svg": Data("<svg></svg>".utf8)
        ]
        let safeReport = SkillSafetyReport.analyze(files: safeFiles)
        #expect(safeReport.riskLevel == .instructionsOnly)
        #expect(!safeReport.hasScripts)
        #expect(safeReport.scriptFiles.isEmpty)
        #expect(safeReport.fileCount == 3)

        let riskyFiles: [String: Data] = [
            "SKILL.md": Data("---\nname: deployer\n---\nRun scripts.".utf8),
            "references/guide.md": Data("Notes".utf8),
            "scripts/setup.sh": Data("#!/bin/bash\necho hi\n".utf8),
            "helpers/transform.py": Data("print('ok')\n".utf8),
            "tools/check.ts": Data("export const ok = true;\n".utf8),
            "bin/run.command": Data("echo run\n".utf8),
            "scripts/worker.rb": Data("puts 'hi'\n".utf8)
        ]
        let riskyReport = SkillSafetyReport.analyze(files: riskyFiles)
        #expect(riskyReport.riskLevel == .includesScripts)
        #expect(riskyReport.hasScripts)
        #expect(riskyReport.scriptFiles == [
            "bin/run.command",
            "helpers/transform.py",
            "scripts/setup.sh",
            "scripts/worker.rb",
            "tools/check.ts"
        ])
    }

    // MARK: - SkillLockStore Lossless Persistence & SHA-256 Determinism

    @Test("SkillLockStore preserves unknown top-level and per-entry keys and computes deterministic SHA-256")
    func lockStoreLosslessRoundTripAndHash() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        let lockStore = SkillLockStore(homeDirectory: home)
        let agentsDir = home.appendingPathComponent(".agents", isDirectory: true)
        try FileManager.default.createDirectory(at: agentsDir, withIntermediateDirectories: true)

        let existingJSON = """
        {
          "version": 3,
          "dismissed": { "findSkillsPrompt": true },
          "customNote": "preserve-me",
          "skills": {
            "other-skill": {
              "source": "anthropics/skills",
              "sourceType": "github",
              "installedAt": "2026-01-01T00:00:00Z",
              "updatedAt": "2026-01-01T00:00:00Z",
              "pluginName": "keep-extra-key"
            }
          }
        }
        """
        try existingJSON.write(to: lockStore.lockFileURL, atomically: true, encoding: .utf8)

        let filesA: [String: Data] = [
            "SKILL.md": Data("# Hello\n".utf8),
            "references/a.md": Data("alpha".utf8)
        ]
        let filesB: [String: Data] = [
            "references/a.md": Data("alpha".utf8),
            "SKILL.md": Data("# Hello\n".utf8)
        ]
        let hashA = SkillLockStore.computeContentHash(files: filesA)
        let hashB = SkillLockStore.computeContentHash(files: filesB)
        #expect(hashA == hashB)
        #expect(hashA.count == 64)

        var filesModified = filesA
        filesModified["references/a.md"] = Data("beta".utf8)
        #expect(SkillLockStore.computeContentHash(files: filesModified) != hashA)

        let newEntry = SkillLockEntry(
            source: "vercel-labs/agent-skills",
            sourceType: "github",
            sourceUrl: "https://github.com/vercel-labs/agent-skills.git",
            skillPath: "skills/web-design-guidelines/SKILL.md",
            computedHash: hashA,
            skillFolderHash: "abc123tree",
            installedAt: "2026-12-01T10:00:00Z",
            updatedAt: "2026-12-01T10:00:00Z"
        )
        try lockStore.upsertEntry(newEntry, forSlug: "web-design-guidelines", lastSelectedAgents: ["claude", "cursor"])

        // Raw JSON still has version 3, dismissed, customNote, and other-skill.pluginName
        let rawData = try Data(contentsOf: lockStore.lockFileURL)
        let rawObj = try JSONSerialization.jsonObject(with: rawData) as? [String: Any]
        #expect(rawObj?["version"] as? Int == 3)
        #expect(rawObj?["customNote"] as? String == "preserve-me")
        #expect((rawObj?["dismissed"] as? [String: Bool])?["findSkillsPrompt"] == true)
        let rawSkills = rawObj?["skills"] as? [String: [String: Any]]
        #expect(rawSkills?["other-skill"]?["pluginName"] as? String == "keep-extra-key")

        let loaded = lockStore.loadLockFile()
        #expect(loaded.skills["web-design-guidelines"]?.computedHash == hashA)
        #expect(loaded.skills["web-design-guidelines"]?.skillFolderHash == "abc123tree")
        #expect(loaded.skills["other-skill"]?.source == "anthropics/skills")
        #expect(loaded.lastSelectedAgents == ["claude", "cursor"])

        // Removing the added skill preserves everything else
        try lockStore.removeEntry(forSlug: "web-design-guidelines")
        let afterRemove = lockStore.loadLockFile()
        #expect(afterRemove.skills["web-design-guidelines"] == nil)
        #expect(afterRemove.skills["other-skill"]?.source == "anthropics/skills")
        let afterRawObj = try JSONSerialization.jsonObject(with: try Data(contentsOf: lockStore.lockFileURL)) as? [String: Any]
        #expect(afterRawObj?["customNote"] as? String == "preserve-me")
    }

    // MARK: - Skill Creation, Promotion, Supporting Files, Uninstall & Copy-as-Prompt

    @Test("createSkill, scanSupportingFiles, promotePromptToSkill, plainInstructionsBody, and safe uninstall")
    func skillLifecycleManagement() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        let fm = FileManager.default
        let store = SkillStore(homeDirectory: home)

        // Slugification
        #expect(SkillStore.slugifySkillName("Brand Voice Reviewer") == "brand-voice-reviewer")
        #expect(SkillStore.slugifySkillName("  Café & API (v2)! ") == "cafe-api-v2")
        #expect(SkillStore.slugifySkillName("   ") == "custom-skill")

        // Create a temporary reference file to attach
        let refSource = home.appendingPathComponent("tone-guide.md")
        try "# Tone Guide\nBe direct and warm.\n".write(to: refSource, atomically: true, encoding: .utf8)

        let created = try store.createSkill(
            name: "Brand Voice Reviewer",
            slug: "brand-voice-reviewer",
            description: "Review copy for clarity and brand tone.",
            body: "# Instructions\n\nKeep copy concise and free of filler.",
            runtimes: [.claude, .cursor],
            supportingFiles: [refSource]
        )

        #expect(created.folderName == "brand-voice-reviewer")
        #expect(created.name == "brand-voice-reviewer")
        #expect(created.description == "Review copy for clarity and brand tone.")
        #expect(created.agentStates[.claude] == .symlinked)
        #expect(created.agentStates[.cursor] == .symlinked)
        #expect(created.agentStates[.codex] == .notInstalled)
        #expect(created.supportingFiles.count == 1)
        #expect(created.supportingFiles[0].relativePath == "references/tone-guide.md")
        #expect(created.supportingFiles[0].category == .reference)
        #expect(!created.supportingFiles[0].isExecutableOrScript)

        // Plain instructions body strips YAML frontmatter cleanly
        let plain = store.plainInstructionsBody(for: created)
        #expect(plain == "# Instructions\n\nKeep copy concise and free of filler.")
        #expect(!plain.contains("---"))

        // Add supporting files including script + executable bit detection
        let skillDir = created.markdownFileURL.deletingLastPathComponent()
        let scriptsDir = skillDir.appendingPathComponent("scripts", isDirectory: true)
        let assetsDir = skillDir.appendingPathComponent("assets", isDirectory: true)
        try fm.createDirectory(at: scriptsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: assetsDir, withIntermediateDirectories: true)

        let scriptFile = scriptsDir.appendingPathComponent("lint.py")
        try "print('ok')\n".write(to: scriptFile, atomically: true, encoding: .utf8)

        let execHelper = skillDir.appendingPathComponent("run-tool")
        try "echo ok\n".write(to: execHelper, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execHelper.path)

        let assetFile = assetsDir.appendingPathComponent("logo.svg")
        try "<svg/>".write(to: assetFile, atomically: true, encoding: .utf8)

        let scanned = store.scanSupportingFiles(in: skillDir)
        #expect(scanned.count == 4)
        let byPath = Dictionary(uniqueKeysWithValues: scanned.map { ($0.relativePath, $0) })
        #expect(byPath["references/tone-guide.md"]?.category == .reference)
        #expect(byPath["scripts/lint.py"]?.category == .script)
        #expect(byPath["scripts/lint.py"]?.isExecutableOrScript == true)
        #expect(byPath["run-tool"]?.isExecutableOrScript == true)
        #expect(byPath["assets/logo.svg"]?.category == .asset)
        #expect(byPath["assets/logo.svg"]?.isExecutableOrScript == false)

        // addSupportingFile disambiguates collisions cleanly
        let secondRef = try store.addSupportingFile(from: refSource, to: created, subfolder: "references")
        #expect(secondRef.relativePath == "references/tone-guide-2.md")

        // Promote a PromptItem into a Skill
        let prompt = PromptItem(
            id: "Writing/email-polish.md",
            title: "Email Polisher",
            folder: "Writing",
            tags: ["writing"],
            body: "Tighten this email while keeping it friendly.",
            fileURL: home.appendingPathComponent("Writing/email-polish.md")
        )
        let promoted = try store.promotePromptToSkill(
            prompt,
            slug: "email-polisher",
            description: "Polish draft emails for clarity.",
            runtimes: [.claude]
        )
        #expect(promoted.folderName == "email-polisher")
        #expect(store.plainInstructionsBody(for: promoted) == "Tighten this email while keeping it friendly.")
        #expect(promoted.agentStates[.claude] == .symlinked)

        // Prepare Claude override + lockfile entry + a protected .localFolder in Codex before uninstall
        try store.setClaudeModes(["brand-voice-reviewer": .nameOnly, "email-polisher": .off])
        let lockStore = SkillLockStore(homeDirectory: home)
        try lockStore.upsertEntry(
            SkillLockEntry(
                source: "example/repo",
                sourceType: "github",
                installedAt: "2026-12-01T00:00:00Z",
                updatedAt: "2026-12-01T00:00:00Z"
            ),
            forSlug: "brand-voice-reviewer"
        )
        let protectedCodexDir = home.appendingPathComponent(".codex/skills/brand-voice-reviewer", isDirectory: true)
        try fm.createDirectory(at: protectedCodexDir, withIntermediateDirectories: true)
        try created.rawMarkdown.write(
            to: protectedCodexDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )

        let reloadedBeforeUninstall = try store.loadSkills()
        let targetSkill = try #require(reloadedBeforeUninstall.first(where: { $0.folderName == "brand-voice-reviewer" }))
        #expect(targetSkill.agentStates[.codex] == .localFolder)
        #expect(targetSkill.lockEntry?.source == "example/repo")

        try store.uninstallSkill(targetSkill)

        // Canonical folder removed, symlinks unlinked, Claude override cleared, lock entry removed
        #expect(!fm.fileExists(atPath: skillDir.path))
        #expect(!fm.fileExists(atPath: home.appendingPathComponent(".claude/skills/brand-voice-reviewer").path))
        #expect(!fm.fileExists(atPath: home.appendingPathComponent(".cursor/skills/brand-voice-reviewer").path))
        // Protected local folder in Codex is untouched!
        #expect(fm.fileExists(atPath: protectedCodexDir.appendingPathComponent("SKILL.md").path))
        // Claude override removed for uninstalled skill, preserved for other skill
        let remainingOverrides = store.readClaudeSkillOverrides()
        #expect(remainingOverrides["brand-voice-reviewer"] == nil)
        #expect(remainingOverrides["email-polisher"] == .off)
        // Lockfile entry removed
        #expect(lockStore.entry(forSlug: "brand-voice-reviewer") == nil)
    }

    // MARK: - Atomic Commit & Update Status

    @Test("commitInstall writes atomically, rejects path traversal, and evaluateUpdateStatus detects drift")
    func commitInstallAndUpdateDetection() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        let store = SkillStore(homeDirectory: home)
        let service = SkillsRegistryService()

        let markdown = """
        ---
        name: craft-review
        description: Review interfaces for clarity and restraint.
        ---

        Check spacing, typography, and contrast.
        """
        let files: [String: Data] = [
            "SKILL.md": Data(markdown.utf8),
            "references/checklist.md": Data("- Contrast >= 4.5:1\n".utf8)
        ]
        let hash = SkillLockStore.computeContentHash(files: files)
        let staged = StagedSkillInstall(
            slug: "craft-review",
            name: "craft-review",
            description: "Review interfaces for clarity and restraint.",
            source: "acme/skills",
            sourceURL: "https://github.com/acme/skills.git",
            skillPath: "skills/craft-review/SKILL.md",
            rawSkillMarkdown: markdown,
            files: files,
            computedHash: hash,
            safety: SkillSafetyReport.analyze(files: files),
            alreadyInstalled: false,
            remoteTreeSHA: "tree-sha-v1"
        )

        let installed = try service.commitInstall(staged, targetRuntimes: [.claude, .gemini], skillStore: store)
        #expect(installed.folderName == "craft-review")
        #expect(installed.agentStates[.claude] == .symlinked)
        #expect(installed.agentStates[.gemini] == .symlinked)
        #expect(installed.supportingFiles.count == 1)
        #expect(installed.lockEntry?.source == "acme/skills")
        #expect(installed.lockEntry?.computedHash == hash)
        #expect(installed.lockEntry?.skillFolderHash == "tree-sha-v1")

        // Path traversal is rejected
        let malicious = StagedSkillInstall(
            slug: "evil",
            name: "evil",
            description: "Bad",
            source: "bad/repo",
            sourceURL: "https://github.com/bad/repo.git",
            skillPath: "SKILL.md",
            rawSkillMarkdown: markdown,
            files: ["../escape.txt": Data("nope".utf8), "SKILL.md": Data(markdown.utf8)],
            computedHash: "deadbeef",
            safety: SkillSafetyReport.analyze(files: [:]),
            alreadyInstalled: false
        )
        #expect(throws: SkillRegistryError.self) {
            try service.commitInstall(malicious, targetRuntimes: [], skillStore: store)
        }

        // Update evaluation
        let upToDate = SkillsRegistryService.evaluateUpdateStatus(
            skillName: "craft-review",
            source: "acme/skills",
            localHash: "tree-sha-v1",
            remoteHash: "tree-sha-v1"
        )
        #expect(upToDate?.hasUpdate == false)

        let outdated = SkillsRegistryService.evaluateUpdateStatus(
            skillName: "craft-review",
            source: "acme/skills",
            localHash: "tree-sha-v1",
            remoteHash: "tree-sha-v2"
        )
        #expect(outdated?.hasUpdate == true)
    }

    // MARK: - ContextLoadBand Thresholds & Plain-English Mode Copy

    @Test("ContextLoadBand thresholds match specification for single skills and totals")
    func contextLoadBandThresholds() {
        // Total token thresholds: 0 -> zero, <=800 -> light, <=2000 -> moderate, >2000 -> heavy
        #expect(ContextLoadBand.forTotalTokens(0) == .zero)
        #expect(ContextLoadBand.forTotalTokens(1) == .light)
        #expect(ContextLoadBand.forTotalTokens(800) == .light)
        #expect(ContextLoadBand.forTotalTokens(801) == .moderate)
        #expect(ContextLoadBand.forTotalTokens(2000) == .moderate)
        #expect(ContextLoadBand.forTotalTokens(2001) == .heavy)

        // Single skill token thresholds: 0 -> zero, <=80 -> light, <=180 -> moderate, >180 -> heavy
        #expect(ContextLoadBand.forSkillTokens(0) == .zero)
        #expect(ContextLoadBand.forSkillTokens(1) == .light)
        #expect(ContextLoadBand.forSkillTokens(80) == .light)
        #expect(ContextLoadBand.forSkillTokens(81) == .moderate)
        #expect(ContextLoadBand.forSkillTokens(180) == .moderate)
        #expect(ContextLoadBand.forSkillTokens(181) == .heavy)

        #expect(ContextLoadBand.zero.meterLevel == 0)
        #expect(ContextLoadBand.light.meterLevel == 1)
        #expect(ContextLoadBand.moderate.meterLevel == 2)
        #expect(ContextLoadBand.heavy.meterLevel == 3)

        // End-to-end Skill.loadBand and SkillStats.loadBand
        let dummyURL = URL(fileURLWithPath: "/tmp/SKILL.md")
        let lightSkill = Skill(
            id: "light",
            folderName: "light",
            name: "light",
            description: String(repeating: "a", count: 200), // ~50 tok
            markdownFileURL: dummyURL,
            displaySourcePath: "~/.agents/skills/light",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: [.claude: .symlinked],
            rawMarkdown: ""
        )
        let heavySkill = Skill(
            id: "heavy",
            folderName: "heavy",
            name: "heavy",
            description: String(repeating: "b", count: 900), // ~225 tok
            markdownFileURL: dummyURL,
            displaySourcePath: "~/.agents/skills/heavy",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: [.claude: .symlinked],
            rawMarkdown: ""
        )
        let offSkill = Skill(
            id: "off",
            folderName: "off",
            name: "off",
            description: String(repeating: "c", count: 1000),
            markdownFileURL: dummyURL,
            displaySourcePath: "~/.agents/skills/off",
            hasCanonicalSource: true,
            mode: .off,
            agentStates: [.claude: .symlinked],
            rawMarkdown: ""
        )

        #expect(lightSkill.loadBand == .light)
        #expect(heavySkill.loadBand == .heavy)
        #expect(offSkill.loadBand == .zero)

        let stats = SkillStats.compute(from: [lightSkill, heavySkill, offSkill])
        #expect(stats.estimatedTokens == 275)
        #expect(stats.loadBand == .light)

        // Plain-English SkillMode copy
        for mode in SkillMode.allCases {
            #expect(!mode.friendlyTitle.isEmpty)
            #expect(!mode.friendlySummary.isEmpty)
            #expect(mode.runtimeScopeNote.contains("Claude Code"))
            #expect(mode.runtimeScopeNote.contains("Cursor"))
        }
    }
}
