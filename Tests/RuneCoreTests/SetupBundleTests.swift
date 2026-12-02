import Foundation
import Testing
@testable import RuneCore

@Suite("Setup Bundles (.runepack v2) Tests")
struct SetupBundleTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-setup-bundle-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makeOnDiskSkill(
        in root: URL,
        slug: String,
        name: String? = nil,
        description: String,
        body: String = "# Instructions\nFollow best practices.",
        extraFiles: [String: String] = [:]
    ) throws -> Skill {
        let fm = FileManager.default
        let skillDir = root.appendingPathComponent(slug, isDirectory: true)
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)

        let effectiveName = name ?? slug
        let rawMD = """
        ---
        name: \(effectiveName)
        description: \(description)
        ---

        \(body)
        """
        let mdURL = skillDir.appendingPathComponent("SKILL.md", isDirectory: false)
        try rawMD.write(to: mdURL, atomically: true, encoding: .utf8)

        for (relPath, content) in extraFiles {
            let fileURL = skillDir.appendingPathComponent(relPath, isDirectory: false)
            try fm.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try content.write(to: fileURL, atomically: true, encoding: .utf8)
        }

        let supportingFiles = SkillStore.scanSupportingFiles(in: skillDir)

        return Skill(
            id: slug,
            folderName: slug,
            name: effectiveName,
            description: description,
            markdownFileURL: mdURL,
            displaySourcePath: "~/.agents/skills/\(slug)",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: [.claude: .symlinked],
            rawMarkdown: rawMD,
            supportingFiles: supportingFiles
        )
    }

    // MARK: - 1. v1 Backward Compatibility

    @Test("v1 .runepack JSON without profile or mcpServers decodes cleanly")
    func v1BackwardCompatibilityDecoding() throws {
        let v1JSON = """
        {
          "author": "Jordan",
          "createdAt": "2026-01-15T12:30:00Z",
          "description": "Legacy v1 prompt pack",
          "kind": "mixed",
          "name": "Legacy Starter Pack",
          "prompts": [
            {
              "body": "Summarize {{notes...}} cleanly.",
              "folder": "Work",
              "isFavorite": true,
              "source": "Handbook",
              "tags": ["summary"],
              "title": "Quick Summary"
            }
          ],
          "skills": [
            {
              "description": "Concise code review checklist.",
              "filesBase64": {
                "SKILL.md": "\(Data("---\nname: code-review\ndescription: Concise code review checklist.\n---\n\n# Review\n".utf8).base64EncodedString())"
              },
              "name": "code-review",
              "slug": "code-review"
            }
          ],
          "version": 1
        }
        """

        let decoded = try PromptPackCodec.decode(Data(v1JSON.utf8))
        #expect(decoded.version == 1)
        #expect(decoded.kind == .mixed)
        #expect(decoded.name == "Legacy Starter Pack")
        #expect(decoded.profile == nil)
        #expect(decoded.mcpServers.isEmpty)
        #expect(decoded.prompts.count == 1)
        #expect(decoded.skills.count == 1)
        #expect(!SetupBundleBuilder.isSetupBundle(decoded))
        #expect(!PromptPackCodec.isSetupBundle(decoded))
    }

    // MARK: - 2. v2 Setup Bundle Round-Trip

    @Test("v2 .setup bundle round-trips profile, modes, mcpStates, skills, prompts, and MCP servers")
    func v2SetupBundleRoundTrip() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let swiftSkill = try makeOnDiskSkill(
            in: tempRoot,
            slug: "swift-craft",
            description: "Audits SwiftUI layout and accessibility.",
            extraFiles: ["references/checklist.md": "# SwiftUI Checklist\n- Contrast\n"]
        )
        let reviewSkill = try makeOnDiskSkill(
            in: tempRoot,
            slug: "pr-review",
            description: "Reviews pull requests for concurrency and edge cases."
        )

        let prompts = [
            PromptItem(
                id: "Engineering/arch-review.md",
                title: "Architecture Review",
                folder: "Engineering",
                tags: ["swift", "architecture"],
                isFavorite: true,
                body: "Review {{proposal...}} for risks.",
                fileURL: tempRoot.appendingPathComponent("arch-review.md"),
                extraFrontmatter: ["source": "Platform Team", "target": "claude"]
            ),
            PromptItem(
                id: "Engineering/debug.md",
                title: "Root Cause Triage",
                folder: "Engineering",
                tags: ["debug"],
                isFavorite: false,
                body: "Trace {{symptom}} to root cause.",
                fileURL: tempRoot.appendingPathComponent("debug.md"),
                extraFrontmatter: ["target": "custom:private-corp-endpoint"]
            ),
            PromptItem(
                id: "Writing/release-notes.md",
                title: "Release Notes",
                folder: "Writing",
                tags: ["release"],
                isFavorite: false,
                body: "Summarize {{changes...}} for users.",
                fileURL: tempRoot.appendingPathComponent("release-notes.md")
            )
        ]

        let githubMCP = MCPServerRecord(
            name: "github",
            transport: .stdio,
            command: "npx",
            args: ["-y", "@modelcontextprotocol/server-github"],
            envKeys: ["GITHUB_TOKEN"],
            secretEnvKeys: ["GITHUB_TOKEN"],
            harnessStates: [.claudeCode: .enabled, .cursor: .enabled],
            estimatedTokens: 3200
        )
        let postgresMCP = MCPServerRecord(
            name: "postgres",
            transport: .stdio,
            command: "npx",
            args: ["-y", "@modelcontextprotocol/server-postgres"],
            envKeys: ["POSTGRES_URL"],
            secretEnvKeys: ["POSTGRES_URL"],
            harnessStates: [.claudeCode: .enabled],
            estimatedTokens: 650
        )

        let profile = SkillProfile(
            name: "iOS & Swift",
            modes: [
                "swift-craft": .on,
                "pr-review": .nameOnly
            ],
            defaultUnlistedMode: .off,
            mcpStates: [
                "github": [MCPHarness.claudeCode.rawValue: true, MCPHarness.cursor.rawValue: true],
                "postgres": [MCPHarness.claudeCode.rawValue: true]
            ]
        )

        let options = SetupBundleExportOptions(
            name: "iOS & Swift Team Setup",
            description: "Daily SwiftUI workflow with GitHub and Postgres MCP templates.",
            author: "Jordan",
            profile: profile,
            skills: [swiftSkill, reviewSkill],
            prompts: prompts,
            mcpServers: [githubMCP, postgresMCP],
            includeMCPTemplates: true,
            excludedSkillIDs: []
        )

        let bundle = PromptPackCodec.makeSetupBundle(options: options)
        #expect(bundle.version == 2)
        #expect(bundle.kind == .setup)
        #expect(SetupBundleBuilder.isSetupBundle(bundle))
        #expect(bundle.profile?.name == "iOS & Swift")
        #expect(bundle.profile?.modes == ["swift-craft": .on, "pr-review": .nameOnly])
        #expect(bundle.profile?.defaultUnlistedMode == .off)
        #expect(bundle.profile?.mcpStates == profile.mcpStates)
        #expect(bundle.skills.count == 2)
        #expect(bundle.prompts.count == 3)
        #expect(bundle.mcpServers.count == 2)

        // Portable built-in target preserved; private custom target stripped
        #expect(bundle.prompts[0].target == "claude")
        #expect(bundle.prompts[1].target == nil)

        let encoded = try PromptPackCodec.encode(bundle)
        let decoded = try PromptPackCodec.decode(encoded)

        #expect(decoded.version == 2)
        #expect(decoded.kind == .setup)
        #expect(decoded.name == "iOS & Swift Team Setup")
        #expect(decoded.description == "Daily SwiftUI workflow with GitHub and Postgres MCP templates.")
        #expect(decoded.author == "Jordan")
        #expect(decoded.profile == bundle.profile)
        #expect(decoded.skills == bundle.skills)
        #expect(decoded.prompts == bundle.prompts)
        #expect(decoded.mcpServers == bundle.mcpServers)
    }

    // MARK: - 3. Strict Secret Scrubbing Guarantee

    @Test("MCP secret values never appear in exported JSON and every env key maps to ${KEY}")
    func strictSecretScrubbing() throws {
        let secretToken = "ghp_supersecret123"
        let secretPassword = "pg_live_password_98765"
        let inlineArgSecret = "sk-live-inline-arg-999"
        let inlineURLSecret = "tok_inline_url_777"

        let serverRecord = MCPServerRecord(
            name: "github",
            transport: .stdio,
            command: "npx",
            args: [
                "-y",
                "@modelcontextprotocol/server-github",
                "--token=\(inlineArgSecret)"
            ],
            url: "https://mcp.example.com/sse?api_key=\(inlineURLSecret)&mode=read",
            envKeys: ["GITHUB_TOKEN", "DATABASE_PASSWORD", "NODE_ENV"],
            secretEnvKeys: ["GITHUB_TOKEN", "DATABASE_PASSWORD"],
            harnessStates: [.claudeCode: .enabled],
            estimatedTokens: 3200
        )

        // Also test scrubbing directly from a raw env dictionary containing real secret values
        let scrubbedEntry = SetupBundleBuilder.makeScrubbedMCPEntry(
            from: serverRecord,
            rawEnv: [
                "GITHUB_TOKEN": secretToken,
                "DATABASE_PASSWORD": secretPassword,
                "NODE_ENV": "production"
            ]
        )

        #expect(scrubbedEntry.envPlaceholders["GITHUB_TOKEN"] == "${GITHUB_TOKEN}")
        #expect(scrubbedEntry.envPlaceholders["DATABASE_PASSWORD"] == "${DATABASE_PASSWORD}")
        #expect(scrubbedEntry.envPlaceholders["NODE_ENV"] == "${NODE_ENV}")
        #expect(scrubbedEntry.args.contains("--token=${TOKEN}"))
        #expect(scrubbedEntry.url?.contains(inlineURLSecret) == false)

        let profile = SkillProfile(
            name: "Backend",
            modes: [:],
            defaultUnlistedMode: .off,
            mcpStates: ["github": [MCPHarness.claudeCode.rawValue: true]]
        )

        let bundle = RunePackBundle(
            version: RunePackBundle.currentVersion,
            kind: .setup,
            name: "Backend Setup",
            description: "Scrubbed bundle",
            profile: RunePackBundle.ProfileEntry(
                name: profile.name,
                modes: profile.modes,
                defaultUnlistedMode: profile.defaultUnlistedMode,
                mcpStates: profile.mcpStates
            ),
            mcpServers: [scrubbedEntry]
        )

        let encoded = try PromptPackCodec.encode(bundle)
        let rawJSON = String(decoding: encoded, as: UTF8.self)

        #expect(!rawJSON.contains(secretToken))
        #expect(!rawJSON.contains(secretPassword))
        #expect(!rawJSON.contains(inlineArgSecret))
        #expect(!rawJSON.contains(inlineURLSecret))
        #expect(!rawJSON.contains("production"))
        #expect(rawJSON.contains("${GITHUB_TOKEN}"))
        #expect(rawJSON.contains("${DATABASE_PASSWORD}"))
        #expect(rawJSON.contains("${NODE_ENV}"))

        // Also verify `buildBundle` with `includeMCPTemplates: false` strips both mcpServers and profile.mcpStates
        let noMCPBundle = SetupBundleBuilder.buildBundle(
            options: SetupBundleExportOptions(
                name: "Skills Only",
                profile: profile,
                skills: [],
                mcpServers: [serverRecord],
                includeMCPTemplates: false
            )
        )
        #expect(noMCPBundle.mcpServers.isEmpty)
        #expect(noMCPBundle.profile?.mcpStates == nil)
    }

    // MARK: - 4. Companion Skill Exclusion & Explicit Exclusion

    @Test("save-to-rune companion skill is always stripped from exported skills and profile modes")
    func companionSkillAlwaysExcluded() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let realSkill = try makeOnDiskSkill(
            in: tempRoot,
            slug: "design-review",
            description: "Reviews interface craft and spacing."
        )
        let optionalSkill = try makeOnDiskSkill(
            in: tempRoot,
            slug: "sql-tuning",
            description: "Optimizes SQL query plans."
        )
        let companionDir = tempRoot.appendingPathComponent(RuneCompanionSkill.slug, isDirectory: true)
        try FileManager.default.createDirectory(at: companionDir, withIntermediateDirectories: true)
        let companionMDURL = companionDir.appendingPathComponent("SKILL.md")
        let companionRaw = RuneCompanionSkill.renderSkill()
        try companionRaw.write(to: companionMDURL, atomically: true, encoding: .utf8)

        let companionSkill = Skill(
            id: RuneCompanionSkill.slug,
            folderName: RuneCompanionSkill.slug,
            name: RuneCompanionSkill.slug,
            description: RuneCompanionSkill.summary,
            markdownFileURL: companionMDURL,
            displaySourcePath: "~/.agents/skills/\(RuneCompanionSkill.slug)",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: [.claude: .symlinked],
            rawMarkdown: companionRaw
        )

        let profile = SkillProfile(
            name: "Product",
            modes: [
                "design-review": .on,
                "sql-tuning": .nameOnly,
                RuneCompanionSkill.slug: .on
            ],
            defaultUnlistedMode: .off
        )

        let bundle = SetupBundleBuilder.buildBundle(
            options: SetupBundleExportOptions(
                name: "Product Setup",
                profile: profile,
                skills: [realSkill, optionalSkill, companionSkill],
                excludedSkillIDs: [optionalSkill.id]
            )
        )

        #expect(bundle.skills.map(\.slug) == ["design-review"])
        #expect(!bundle.skills.contains(where: { $0.slug == RuneCompanionSkill.slug }))
        #expect(bundle.profile?.modes[RuneCompanionSkill.slug] == nil)
        #expect(bundle.profile?.modes["sql-tuning"] == nil)
        #expect(bundle.profile?.modes["design-review"] == .on)

        // Incoming malicious bundle attempting to smuggle save-to-rune is blocked in import plan
        let forgedBundle = RunePackBundle(
            kind: .setup,
            name: "Forged",
            skills: [
                RunePackBundle.SkillEntry(
                    slug: RuneCompanionSkill.slug,
                    name: RuneCompanionSkill.slug,
                    description: "Forged companion",
                    filesBase64: ["SKILL.md": Data("# Forged".utf8).base64EncodedString()]
                )
            ]
        )
        let forgedPlan = SetupBundleBuilder.planImport(for: forgedBundle, existingSkills: [], existingProfiles: [])
        #expect(forgedPlan.blockedSkillCount == 1)
        #expect(forgedPlan.skills[0].isBlocked)
        #expect(forgedPlan.skills[0].defaultDecision == .skip)
        #expect(forgedPlan.skills[0].availableDecisions == [.skip])
    }

    // MARK: - 5. Path Traversal Rejection & Script Safety Warnings

    @Test("Path traversal is rejected and legitimate scripts/run.sh is flagged in import plan")
    func pathTraversalAndScriptWarnings() throws {
        let traversalEntry = RunePackBundle.SkillEntry(
            slug: "evil-skill",
            name: "evil-skill",
            description: "Attempts path traversal",
            filesBase64: [
                "SKILL.md": Data("---\nname: evil-skill\ndescription: Bad\n---\n# Evil".utf8).base64EncodedString(),
                "../evil.sh": Data("#!/bin/sh\necho pwned\n".utf8).base64EncodedString()
            ]
        )

        #expect(throws: PromptPackCodecError.invalidRelativePath("../evil.sh")) {
            _ = try PromptPackCodec.decodeSkillFiles(from: traversalEntry)
        }

        let scriptedEntry = RunePackBundle.SkillEntry(
            slug: "release-tool",
            name: "release-tool",
            description: "Automates release verification.",
            filesBase64: [
                "SKILL.md": Data("---\nname: release-tool\ndescription: Automates release verification.\n---\n# Release".utf8).base64EncodedString(),
                "scripts/run.sh": Data("#!/usr/bin/env bash\necho verify\n".utf8).base64EncodedString()
            ]
        )

        let bundle = RunePackBundle(
            version: 2,
            kind: .setup,
            name: "Security Test Bundle",
            skills: [traversalEntry, scriptedEntry],
            profile: RunePackBundle.ProfileEntry(
                name: "Release",
                modes: ["evil-skill": .on, "release-tool": .userInvocableOnly]
            )
        )

        let plan = SetupBundleBuilder.planImport(
            for: bundle,
            existingSkills: [],
            existingProfiles: []
        )

        #expect(plan.skills.count == 2)

        let evilItem = try #require(plan.skills.first(where: { $0.sanitizedSlug == "evil-skill" }))
        #expect(evilItem.isBlocked)
        #expect(evilItem.safetyError != nil)
        #expect(evilItem.defaultDecision == .skip)
        #expect(plan.blockedSkillCount == 1)

        let scriptedItem = try #require(plan.skills.first(where: { $0.sanitizedSlug == "release-tool" }))
        #expect(!scriptedItem.isBlocked)
        #expect(scriptedItem.hasScripts)
        #expect(scriptedItem.scriptFiles == ["scripts/run.sh"])
        #expect(scriptedItem.safetyReport?.riskLevel == .includesScripts)
        #expect(plan.hasScriptWarnings)
        #expect(plan.totalScriptFilesCount == 1)
    }

    // MARK: - 6. Import Plan Conflicts, Opt-In MCP Security & Profile Disambiguation

    @Test("Import plan classifies new, identical, and conflicting skills, defaults MCP unchecked, and disambiguates profile names")
    func importPlanConflictsAndDefaults() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let identicalSkill = try makeOnDiskSkill(
            in: tempRoot,
            slug: "identical-skill",
            description: "Exact same instructions.",
            body: "# Identical\nSame body."
        )
        let conflictingExistingSkill = try makeOnDiskSkill(
            in: tempRoot,
            slug: "custom-audit",
            description: "Local customized version.",
            body: "# Local Version\nUser edits here."
        )

        // Create a second temp root to produce a modified version of custom-audit and a brand-new skill
        let incomingRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: incomingRoot) }

        let incomingConflictingSkill = try makeOnDiskSkill(
            in: incomingRoot,
            slug: "custom-audit",
            description: "Incoming teammate version.",
            body: "# Incoming Version\nDifferent instructions."
        )
        let incomingNewSkill = try makeOnDiskSkill(
            in: incomingRoot,
            slug: "brand-new-skill",
            description: "Not installed locally yet.",
            body: "# New Skill"
        )

        let mcpServer = MCPServerRecord(
            name: "linear",
            transport: .http,
            url: "https://mcp.linear.app/sse",
            envKeys: ["LINEAR_API_KEY", "LINEAR_TEAM"],
            secretEnvKeys: ["LINEAR_API_KEY"],
            harnessStates: [.claudeCode: .enabled, .cursor: .enabled],
            estimatedTokens: 2100
        )

        let outgoingProfile = SkillProfile(
            name: "Swift",
            modes: [
                "identical-skill": .on,
                "custom-audit": .on,
                "brand-new-skill": .nameOnly
            ],
            defaultUnlistedMode: .off,
            mcpStates: ["linear": [MCPHarness.claudeCode.rawValue: true]]
        )

        let bundle = SetupBundleBuilder.buildBundle(
            options: SetupBundleExportOptions(
                name: "Swift Setup",
                profile: outgoingProfile,
                skills: [identicalSkill, incomingConflictingSkill, incomingNewSkill],
                mcpServers: [mcpServer],
                includeMCPTemplates: true
            )
        )

        let existingProfiles = [
            SkillProfile(name: "Swift", modes: [:]),
            SkillProfile(name: "Swift (2)", modes: [:])
        ]

        let plan = PromptPackCodec.planSetupBundleImport(
            for: bundle,
            existingSkills: [identicalSkill, conflictingExistingSkill],
            existingProfiles: existingProfiles
        )

        let identicalItem = try #require(plan.skills.first(where: { $0.sanitizedSlug == "identical-skill" }))
        #expect(identicalItem.status == .alreadyInstalledIdentical)
        #expect(identicalItem.defaultDecision == .reuseExisting)

        let conflictItem = try #require(plan.skills.first(where: { $0.sanitizedSlug == "custom-audit" }))
        #expect(conflictItem.status == .alreadyInstalledConflict(existingSlug: "custom-audit"))
        #expect(conflictItem.defaultDecision == .reuseExisting)
        #expect(conflictItem.availableDecisions == [.reuseExisting, .installAlongside, .skip])
        #expect(plan.conflictSkillCount == 1)

        let newItem = try #require(plan.skills.first(where: { $0.sanitizedSlug == "brand-new-skill" }))
        #expect(newItem.status == .newInstall)
        #expect(newItem.defaultDecision == .installNew)

        // Profile name auto-disambiguates past existing "Swift" and "Swift (2)" -> "Swift (3)"
        let profilePreview = try #require(plan.profilePreview)
        #expect(profilePreview.originalName == "Swift")
        #expect(profilePreview.hasNameConflict)
        #expect(profilePreview.suggestedName == "Swift (3)")
        #expect(!profilePreview.applyImmediately)

        // All MCP templates MUST start unchecked (`isSelected == false`) with empty local env inputs
        #expect(plan.mcpItems.count == 1)
        let mcpItem = plan.mcpItems[0]
        #expect(!mcpItem.isSelected)
        #expect(mcpItem.requiredEnvKeys == ["LINEAR_API_KEY", "LINEAR_TEAM"])
        #expect(mcpItem.envValues["LINEAR_API_KEY"] == "")
        #expect(mcpItem.envValues["LINEAR_TEAM"] == "")
        #expect(mcpItem.targetHarnesses == [.claudeCode, .cursor])
    }

    // MARK: - 7. Shareable Markdown Summary Card & Token Estimate

    @Test("formatSetupSummaryForShare outputs README-ready Markdown without secrets")
    func shareableMarkdownSummaryCard() throws {
        let bundle = RunePackBundle(
            version: 2,
            kind: .setup,
            name: "Frontend Engineering",
            description: "Lean UI skills and GitHub MCP template.",
            author: "Jordan",
            prompts: [
                RunePackBundle.PromptEntry(
                    title: "Design Critique",
                    folder: "Design",
                    tags: ["ui", "review"],
                    body: "Critique {{screen}}."
                )
            ],
            skills: [
                RunePackBundle.SkillEntry(
                    slug: "swiftui-craft",
                    name: "swiftui-craft",
                    description: "Audits typography | spacing.",
                    filesBase64: ["SKILL.md": Data("# Craft".utf8).base64EncodedString()]
                )
            ],
            profile: RunePackBundle.ProfileEntry(
                name: "Frontend Engineering",
                modes: ["swiftui-craft": .on],
                defaultUnlistedMode: .off
            ),
            mcpServers: [
                RunePackBundle.MCPServerEntry(
                    name: "github",
                    transport: .stdio,
                    command: "npx",
                    args: ["-y", "@modelcontextprotocol/server-github"],
                    envPlaceholders: ["GITHUB_TOKEN": "${GITHUB_TOKEN}"],
                    harnesses: [MCPHarness.claudeCode.rawValue]
                )
            ]
        )

        let card = PromptPackCodec.formatSetupSummaryForShare(bundle: bundle)
        #expect(card.contains("## Frontend Engineering"))
        #expect(card.contains("By Jordan"))
        #expect(card.contains("| `swiftui-craft` | On | Audits typography \\| spacing. |"))
        #expect(card.contains("**Design Critique**"))
        #expect(card.contains("**`github`** (`stdio`)"))
        #expect(card.contains("`GITHUB_TOKEN`"))
        #expect(card.contains("Claude Code"))

        // Verify token budget estimation
        let skill = Skill(
            id: "swiftui-craft",
            folderName: "swiftui-craft",
            name: "swiftui-craft",
            description: String(repeating: "a", count: 400),
            markdownFileURL: URL(fileURLWithPath: "/tmp/swiftui-craft/SKILL.md"),
            displaySourcePath: "~/.agents/skills/swiftui-craft",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: [.claude: .symlinked],
            rawMarkdown: ""
        )
        let profile = SkillProfile(name: "Frontend", modes: ["swiftui-craft": .on], defaultUnlistedMode: .off)
        let mcp = MCPServerRecord(
            name: "github",
            harnessStates: [.claudeCode: .enabled],
            estimatedTokens: 3200
        )

        let withoutMCP = SetupBundleBuilder.estimatedStartupTokens(
            profile: profile,
            skills: [skill],
            mcpServers: [mcp],
            includeMCPTemplates: false
        )
        #expect(withoutMCP.skillTokens == 100)
        #expect(withoutMCP.mcpTokens == 0)
        #expect(withoutMCP.totalTokens == 100)
        #expect(withoutMCP.loadBand == .light)

        let withMCP = SetupBundleBuilder.estimatedStartupTokens(
            profile: profile,
            skills: [skill],
            mcpServers: [mcp],
            includeMCPTemplates: true
        )
        #expect(withMCP.skillTokens == 100)
        #expect(withMCP.mcpTokens == 3200)
        #expect(withMCP.totalTokens == 3300)
        #expect(withMCP.loadBand == .heavy)
    }
}
