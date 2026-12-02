import Foundation
import Testing
@testable import RuneCore

@Suite("CLI & MCP Profile, Skill, MCP & Vault Control")
struct CLIProfileControlTests {
    private func makeTempDir(prefix: String = "rune-cli-ctrl") throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Creates a canonical skill in `~/.agents/skills/<folderName>` and optionally symlinks it into runtimes.
    private func installTestSkill(
        home: URL,
        folderName: String,
        frontmatterName: String? = nil,
        description: String,
        linkRuntimes: [AgentRuntime] = [.claude]
    ) throws {
        let fm = FileManager.default
        let skillName = frontmatterName ?? folderName
        let canonicalDir = home.appendingPathComponent(".agents/skills/\(folderName)", isDirectory: true)
        try fm.createDirectory(at: canonicalDir, withIntermediateDirectories: true)
        let markdown = """
        ---
        name: \(skillName)
        description: "\(description)"
        ---

        # \(skillName)

        Instructions for \(skillName).
        """
        try markdown.write(
            to: canonicalDir.appendingPathComponent("SKILL.md"),
            atomically: true,
            encoding: .utf8
        )
        let store = SkillStore(homeDirectory: home)
        let loaded = try store.loadSkills()
        let skill = try #require(loaded.first { $0.folderName == folderName })
        for runtime in linkRuntimes {
            try store.setAgentEnabled(runtime, enabled: true, for: skill)
        }
    }

    // MARK: - Profile Lifecycle & Friendly Mode Aliases

    @Test("Full profile lifecycle: save, list, show, mode aliases, dry-run apply, real apply, overwrite & delete")
    func profileLifecycleAndAliases() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = root.appendingPathComponent("Vault", isDirectory: true)
        let home = root.appendingPathComponent("Home", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)

        try installTestSkill(
            home: home,
            folderName: "swift-ui-craft",
            frontmatterName: "swift-craft",
            description: "Craft SwiftUI views with clean typography and layout."
        )
        try installTestSkill(
            home: home,
            folderName: "postgres-migrations",
            description: "Safely author and verify PostgreSQL schema migrations."
        )

        let service = RuneVaultAgentService(vaultURL: vault, homeDirectory: home)

        // Friendly skill mode aliases parse accurately (case-insensitive)
        #expect(try RuneVaultAgentService.parseSkillMode("on") == .on)
        #expect(try RuneVaultAgentService.parseSkillMode("name") == .nameOnly)
        #expect(try RuneVaultAgentService.parseSkillMode("NAME-ONLY") == .nameOnly)
        #expect(try RuneVaultAgentService.parseSkillMode("slash") == .userInvocableOnly)
        #expect(try RuneVaultAgentService.parseSkillMode("user-invocable-only") == .userInvocableOnly)
        #expect(try RuneVaultAgentService.parseSkillMode("off") == .off)
        #expect(throws: RuneControlError.self) {
            _ = try RuneVaultAgentService.parseSkillMode("bogus-mode")
        }

        // Set modes by folder slug AND frontmatter name using friendly aliases
        let slashUpdate = try service.setSkillModes(
            skills: ["swift-ui-craft"],
            mode: try RuneVaultAgentService.parseSkillMode("slash")
        )
        #expect(slashUpdate.mode == SkillMode.userInvocableOnly.rawValue)
        #expect(slashUpdate.changedCount == 1)
        #expect(slashUpdate.updated.first?.name == "swift-craft")
        #expect(slashUpdate.updated.first?.slug == "swift-ui-craft")

        let nameUpdate = try service.setSkillModes(
            skills: ["postgres-migrations"],
            mode: try RuneVaultAgentService.parseSkillMode("name")
        )
        #expect(nameUpdate.mode == SkillMode.nameOnly.rawValue)
        #expect(nameUpdate.changedCount == 1)

        // Save current state as a profile
        let saved = try service.saveProfile(name: "Swift Deep Work")
        #expect(saved.name == "Swift Deep Work")
        #expect(saved.isActive == true)
        #expect(saved.modes["swift-craft"] == SkillMode.userInvocableOnly.rawValue)
        #expect(saved.modes["postgres-migrations"] == SkillMode.nameOnly.rawValue)
        #expect(saved.includesMCP == false)

        // Duplicate name without overwrite fails cleanly
        #expect(throws: RuneControlError.profileAlreadyExists("Swift Deep Work")) {
            _ = try service.saveProfile(name: "swift deep work", overwrite: false)
        }

        // List marks the saved profile active
        let listed = try service.listProfiles()
        #expect(listed.count == 1)
        #expect(listed[0].isActive == true)
        #expect(listed[0].limitedSkillCount == 2)

        // Profile lookup: exact ID, case-insensitive name, and unique prefix
        #expect(try service.showProfile(nameOrID: saved.id).id == saved.id)
        #expect(try service.showProfile(nameOrID: "swift deep work").id == saved.id)
        #expect(try service.showProfile(nameOrID: "Swift D").id == saved.id)

        // Ambiguous prefix lists matching profile names cleanly
        let second = try service.saveProfile(name: "Swift Review")
        #expect(second.id != saved.id)
        do {
            _ = try service.showProfile(nameOrID: "Swift")
            Issue.record("Expected ambiguousProfile error for shared prefix")
        } catch let error as RuneControlError {
            #expect(error == .ambiguousProfile(query: "Swift", matches: ["Swift Deep Work", "Swift Review"]))
        }

        // Mutate both skills to .off using frontmatter name + slug
        let offUpdate = try service.setSkillModes(skills: ["swift-craft", "postgres-migrations"], mode: .off)
        #expect(offUpdate.changedCount == 2)
        #expect(try service.listProfiles().allSatisfy { !$0.isActive })

        // Snapshot settings.json before dry-run
        let settingsURL = SkillStore(homeDirectory: home).claudeSettingsURL
        let beforeDryRunData = try Data(contentsOf: settingsURL)

        // Dry-run reports exact diff and does NOT mutate disk
        let dryRun = try service.applyProfile(nameOrID: "Swift Deep", dryRun: true)
        #expect(dryRun.dryRun == true)
        #expect(dryRun.skillsApplied == false)
        #expect(dryRun.skillChanges.count == 2)
        #expect(dryRun.skillChanges.contains(where: { $0.name == "swift-craft" && $0.from == "off" && $0.to == "user-invocable-only" }))
        #expect(dryRun.skillChanges.contains(where: { $0.name == "postgres-migrations" && $0.from == "off" && $0.to == "name-only" }))
        #expect(dryRun.missingSkills.isEmpty)
        let afterDryRunData = try Data(contentsOf: settingsURL)
        #expect(afterDryRunData == beforeDryRunData)

        // Real apply persists overrides to settings.json and restores active state
        let applied = try service.applyProfile(nameOrID: "Swift Deep", dryRun: false)
        #expect(applied.dryRun == false)
        #expect(applied.skillsApplied == true)
        #expect(applied.skillChanges.count == 2)

        let overrides = SkillStore(homeDirectory: home).readClaudeSkillOverrides()
        #expect(overrides["swift-craft"] == .userInvocableOnly)
        #expect(overrides["postgres-migrations"] == .nameOnly)
        #expect(try service.showProfile(nameOrID: saved.id).isActive == true)

        // Overwrite preserves profile ID while updating modes
        _ = try service.setSkillModes(skills: ["swift-craft"], mode: .on)
        let overwritten = try service.saveProfile(name: "Swift Deep Work", overwrite: true)
        #expect(overwritten.id == saved.id)
        #expect(overwritten.modes["swift-craft"] == SkillMode.on.rawValue)

        // Delete removes profile cleanly
        let deleted = try service.deleteProfile(nameOrID: saved.id)
        #expect(deleted.deletedID == saved.id)
        #expect(deleted.deletedName == "Swift Deep Work")
        let remaining = try service.listProfiles()
        #expect(remaining.map(\.name) == ["Swift Review"])
    }

    // MARK: - Skill Runtime Linking & Local Folder Protection

    @Test("linkSkill creates and removes symlinks and protects non-symlink local folders")
    func skillLinkingAndLocalFolderProtection() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = root.appendingPathComponent("Vault", isDirectory: true)
        let home = root.appendingPathComponent("Home", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)

        try installTestSkill(
            home: home,
            folderName: "release-helper",
            description: "Draft release notes cleanly.",
            linkRuntimes: [.claude]
        )

        let service = RuneVaultAgentService(vaultURL: vault, homeDirectory: home)

        // Link into Codex and Gemini
        let linked = try service.linkSkill(slugOrName: "release-helper", runtimes: [.codex, .gemini], enabled: true)
        #expect(linked.enabled == true)
        #expect(Set(linked.linkedRuntimes) == Set(["claude", "codex", "gemini"]))

        // Unlink from Codex
        let unlinked = try service.linkSkill(slugOrName: "release-helper", runtimes: [.codex], enabled: false)
        #expect(unlinked.enabled == false)
        #expect(Set(unlinked.linkedRuntimes) == Set(["claude", "gemini"]))

        // Create a real local folder in Cursor (not a symlink)
        let cursorLocalDir = home.appendingPathComponent(".cursor/skills/release-helper", isDirectory: true)
        try FileManager.default.createDirectory(at: cursorLocalDir, withIntermediateDirectories: true)
        try "---\nname: release-helper\ndescription: Local copy\n---\nBody\n"
            .write(to: cursorLocalDir.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)

        // Attempting to unlink both Gemini (symlink) and Cursor (local folder) fails atomically without removing either
        #expect(throws: SkillStoreError.self) {
            _ = try service.linkSkill(slugOrName: "release-helper", runtimes: [.gemini, .cursor], enabled: false)
        }
        #expect(FileManager.default.fileExists(atPath: cursorLocalDir.path))
        let reloaded = try SkillStore(homeDirectory: home).loadSkills()
        let skill = try #require(reloaded.first { $0.folderName == "release-helper" })
        #expect(skill.agentStates[.gemini] == .symlinked)
        #expect(skill.agentStates[.cursor] == .localFolder)
    }

    // MARK: - Mock RuneControlBackends Flows (MCP, Audit, Vaults, Pack Export)

    @Test("Mock RuneControlBackends covers MCP list/toggle/profiles, skill audit, vault sync, and setup pack export")
    func mockBackendsIntegrationFlows() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = root.appendingPathComponent("Vault", isDirectory: true)
        let home = root.appendingPathComponent("Home", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)

        try installTestSkill(
            home: home,
            folderName: "api-reviewer",
            description: "Review HTTP API designs for clarity and safety."
        )
        let vaultStore = PromptVaultStore(vaultURL: vault)
        try vaultStore.ensureVaultReady(seedIfEmpty: false)
        _ = try vaultStore.createPrompt(title: "PR Review", folder: "Engineering", body: "Review {{diff}}")
        _ = try vaultStore.createPrompt(title: "Weekly Update", folder: "Writing", body: "Summarize {{notes}}")

        final class RecordingBox: @unchecked Sendable {
            var toggledCalls: [(server: String, harnesses: [MCPHarness], enabled: Bool)] = []
            var appliedMCPStates: [[String: [String: Bool]]] = []
            var prunedOrphansCalled = false
            var syncedTargets: [String?] = []
            var exportedRequests: [RuneControlBackends.SetupBundleExportRequest] = []
        }
        let recorder = RecordingBox()

        let githubRecord = MCPServerRecord(
            name: "github",
            transport: .stdio,
            command: "npx",
            args: ["-y", "@modelcontextprotocol/server-github"],
            envKeys: ["GITHUB_TOKEN", "GITHUB_HOST"],
            secretEnvKeys: ["GITHUB_TOKEN"],
            harnessStates: [
                .claudeCode: .enabled,
                .cursor: .disabledStashed,
                .codex: .notConfigured
            ],
            measuredToolCount: 24,
            estimatedTokens: 3200,
            isEstimateHeuristic: false
        )
        let postgresRecord = MCPServerRecord(
            name: "postgres",
            transport: .stdio,
            command: "npx",
            args: ["-y", "@modelcontextprotocol/server-postgres"],
            envKeys: ["DATABASE_URL"],
            secretEnvKeys: ["DATABASE_URL"],
            harnessStates: [
                .claudeCode: .disabledStashed,
                .claudeDesktop: .enabled
            ],
            estimatedTokens: 650,
            isEstimateHeuristic: true
        )

        let backends = RuneControlBackends(
            loadMCPs: { _ in [githubRecord, postgresRecord] },
            toggleMCP: { _, server, harnesses, enabled in
                recorder.toggledCalls.append((server, harnesses, enabled))
                var states: [String: String] = [:]
                for h in harnesses {
                    states[h.rawValue] = enabled ? MCPHarnessInstallState.enabled.rawValue : MCPHarnessInstallState.disabledStashed.rawValue
                }
                return RuneVaultAgentService.MCPToggleResultDTO(
                    server: server,
                    enabled: enabled,
                    harnesses: harnesses.map(\.rawValue),
                    harnessStates: states
                )
            },
            applyMCPStates: { _, states in
                recorder.appliedMCPStates.append(states)
                return []
            },
            auditSkills: { _, skills in
                SkillAuditReport(
                    scannedSkillCount: skills.count,
                    findings: [
                        SkillAuditFinding(
                            id: "err-1",
                            severity: .error,
                            category: .brokenSymlink,
                            title: "Broken symlink",
                            detail: "Dangling link detected"
                        ),
                        SkillAuditFinding(
                            id: "warn-1",
                            severity: .warning,
                            category: .descriptionBloat,
                            title: "Long description",
                            detail: "Exceeds 600 chars",
                            estimatedTokenSavings: 180
                        ),
                        SkillAuditFinding(
                            id: "info-1",
                            severity: .info,
                            category: .executableScripts,
                            title: "Contains scripts",
                            detail: "Has scripts/run.sh"
                        )
                    ]
                )
            },
            pruneOrphanOverrides: { _ in
                recorder.prunedOrphansCalled = true
                return ["stale-skill-a", "stale-skill-b"]
            },
            listMountedVaults: { _, _ in
                [
                    RuneVaultAgentService.MountedVaultSummaryDTO(
                        id: "team-eng",
                        name: "Team Engineering",
                        path: "~/Work/team-prompts",
                        resolvedPath: "/Users/example/Work/team-prompts",
                        accessMode: VaultAccessMode.readOnly.rawValue,
                        isEnabled: true,
                        includeTeamSkills: true,
                        gitRemoteURL: "https://github.com/acme/team-prompts.git",
                        gitBranch: "main",
                        autoSyncOnLaunch: true,
                        syncState: VaultSyncState.upToDate.rawValue,
                        promptCount: 14,
                        teamSkillCount: 3
                    )
                ]
            },
            syncMountedVault: { _, _, target in
                recorder.syncedTargets.append(target)
                return [
                    RuneVaultAgentService.VaultSyncResultDTO(
                        vaultID: "team-eng",
                        vaultName: "Team Engineering",
                        status: "updated",
                        commitsPulled: 2,
                        message: "Pulled 2 new commits from origin/main.",
                        syncedAt: Date()
                    )
                ]
            },
            exportSetupBundle: { request in
                recorder.exportedRequests.append(request)
                let mcpEntries = request.includeMCP
                    ? request.mcpServers.map { server in
                        RunePackBundle.MCPServerEntry(
                            name: server.name,
                            transport: server.transport,
                            command: server.command,
                            args: server.args,
                            url: server.url,
                            envPlaceholders: Dictionary(
                                uniqueKeysWithValues: server.envKeys.map { ($0, SecretScrubber.placeholder(forKey: $0)) }
                            ),
                            harnesses: server.enabledHarnesses.map(\.rawValue)
                        )
                    }
                    : []
                let base = PromptPackCodec.makeBundle(
                    prompts: request.prompts,
                    skills: request.skills,
                    name: request.profile.name
                )
                return RunePackBundle(
                    version: RunePackBundle.currentVersion,
                    kind: .setup,
                    name: request.profile.name,
                    prompts: base.prompts,
                    skills: base.skills,
                    profile: RunePackBundle.ProfileEntry(
                        name: request.profile.name,
                        modes: request.profile.modes,
                        defaultUnlistedMode: request.profile.defaultUnlistedMode,
                        mcpStates: request.includeMCP ? request.profile.mcpStates : nil
                    ),
                    mcpServers: mcpEntries
                )
            }
        )

        let service = RuneVaultAgentService(vaultURL: vault, homeDirectory: home)

        // 1. Unwired stubs fail cleanly when invoked explicitly
        #expect(throws: RuneControlError.notYetWired(feature: "MCP server manager")) {
            _ = try service.listMCPs(backends: .unwired)
        }
        #expect(throws: RuneControlError.notYetWired(feature: "Skill health audit")) {
            _ = try service.auditSkills(backends: .unwired)
        }
        #expect(throws: RuneControlError.notYetWired(feature: "Mounted vaults")) {
            _ = try service.listVaults(backends: .unwired)
        }

        // 2. MCP list + harness filter + zero secret values
        let allMCPs = try service.listMCPs(backends: backends)
        #expect(allMCPs.map(\.name) == ["github", "postgres"])
        #expect(allMCPs[0].envKeys == ["GITHUB_HOST", "GITHUB_TOKEN"])
        #expect(allMCPs[0].secretEnvKeys == ["GITHUB_TOKEN"])
        let cursorMCPs = try service.listMCPs(harness: .cursor, backends: backends)
        #expect(cursorMCPs.map(\.name) == ["github"])

        // 3. MCP toggle single harness and all configured harnesses
        let singleToggle = try service.toggleMCP(
            server: "github",
            harness: .cursor,
            allHarnesses: false,
            enabled: true,
            backends: backends
        )
        #expect(singleToggle.harnesses == ["cursor"])
        #expect(singleToggle.enabled == true)

        let allToggle = try service.toggleMCP(
            server: "github",
            harness: nil,
            allHarnesses: true,
            enabled: false,
            backends: backends
        )
        // Targets only harnesses where github is configured (claude-code & cursor, NOT codex)
        #expect(Set(allToggle.harnesses) == Set(["claude-code", "cursor"]))
        #expect(recorder.toggledCalls.count == 2)

        // 4. Profile save with MCP + apply with dryRun, skillsOnly, mcpOnly, and full apply
        let savedWithMCP = try service.saveProfile(name: "Backend", includeMCP: true, backends: backends)
        #expect(savedWithMCP.includesMCP == true)
        #expect(savedWithMCP.mcpStates?["github"]?["claude-code"] == true)
        #expect(savedWithMCP.mcpStates?["github"]?["cursor"] == false)
        #expect(savedWithMCP.mcpStates?["postgres"]?["claude-desktop"] == true)

        // Inject a profile whose mcpStates differ from current records and include a missing server
        var profiles = try vaultStore.loadProfilesStrict()
        profiles.append(
            SkillProfile(
                name: "Focus",
                modes: ["api-reviewer": .nameOnly, "ghost-skill": .on],
                defaultUnlistedMode: .off,
                mcpStates: [
                    "github": ["claude-code": false, "cursor": true],
                    "missing-mcp": ["claude-code": true]
                ]
            )
        )
        try vaultStore.saveProfiles(profiles)

        #expect(throws: RuneControlError.self) {
            _ = try service.applyProfile(nameOrID: "Focus", skillsOnly: true, mcpOnly: true, backends: backends)
        }

        let focusDryRun = try service.applyProfile(nameOrID: "Focus", dryRun: true, backends: backends)
        #expect(focusDryRun.dryRun == true)
        #expect(focusDryRun.skillChanges.count == 1)
        #expect(focusDryRun.mcpChanges.count == 2)
        #expect(focusDryRun.missingSkills == ["ghost-skill"])
        #expect(focusDryRun.missingMCPs == ["missing-mcp"])
        #expect(recorder.appliedMCPStates.isEmpty)

        // Apply MCP-only leaves skill mode unchanged and calls applyMCPStates
        let mcpOnlyApply = try service.applyProfile(nameOrID: "Focus", mcpOnly: true, dryRun: false, backends: backends)
        #expect(mcpOnlyApply.skillsApplied == false)
        #expect(mcpOnlyApply.mcpApplied == true)
        #expect(mcpOnlyApply.skillChanges.isEmpty)
        #expect(mcpOnlyApply.mcpChanges.count == 2)
        #expect(recorder.appliedMCPStates.count == 1)

        // 5. Skill audit filtering + orphan pruning
        let warningsAndAbove = try service.auditSkills(
            minSeverity: .warning,
            fixOrphans: true,
            backends: backends
        )
        #expect(recorder.prunedOrphansCalled == true)
        #expect(warningsAndAbove.prunedOrphanOverrides == ["stale-skill-a", "stale-skill-b"])
        #expect(warningsAndAbove.findings.map(\.id) == ["err-1", "warn-1"])
        #expect(warningsAndAbove.errorCount == 1)
        #expect(warningsAndAbove.warningCount == 1)
        #expect(warningsAndAbove.infoCount == 1)

        // 6. Mounted vaults list & sync
        let vaults = try service.listVaults(backends: backends)
        #expect(vaults.count == 1)
        #expect(vaults[0].id == "team-eng")
        let syncResults = try service.syncVault(idOrName: "team-eng", backends: backends)
        #expect(syncResults.count == 1)
        #expect(syncResults[0].commitsPulled == 2)
        #expect(recorder.syncedTargets == ["team-eng"])

        // 7. Setup bundle export filters prompts by folder and writes a valid v2 .runepack
        let packURL = root.appendingPathComponent("exports/backend.runepack")
        let exported = try service.exportProfilePack(
            nameOrID: "Backend",
            outputURL: packURL,
            folderFilter: "Engineering",
            includeMCP: true,
            backends: backends
        )
        #expect(exported.profileName == "Backend")
        #expect(exported.bundleVersion == RunePackBundle.currentVersion)
        #expect(exported.promptCount == 1)
        #expect(exported.skillCount == 1)
        #expect(exported.mcpServerCount == 2)
        #expect(exported.byteCount > 0)

        let decodedBundle = try PromptPackCodec.decode(try Data(contentsOf: packURL))
        #expect(decodedBundle.kind == .setup)
        #expect(decodedBundle.prompts.map(\.title) == ["PR Review"])
        #expect(decodedBundle.mcpServers.first(where: { $0.name == "github" })?.envPlaceholders["GITHUB_TOKEN"] == "${GITHUB_TOKEN}")
    }

    // MARK: - Built `rune-cli mcp` Binary JSON-RPC Smoke Test

    #if os(macOS)
    private static func findBuiltRuneCLIBinary() -> URL? {
        let fm = FileManager.default
        let packageRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // RuneCoreTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // package root

        var candidates: [URL] = [
            packageRoot.appendingPathComponent(".build/debug/rune-cli"),
            packageRoot.appendingPathComponent(".build/arm64-apple-macosx/debug/rune-cli"),
            packageRoot.appendingPathComponent(".build/x86_64-apple-macosx/debug/rune-cli")
        ]

        if let arg0 = ProcessInfo.processInfo.arguments.first {
            let siblingDir = URL(fileURLWithPath: arg0).deletingLastPathComponent()
            candidates.insert(siblingDir.appendingPathComponent("rune-cli"), at: 0)
            candidates.insert(siblingDir.deletingLastPathComponent().appendingPathComponent("rune-cli"), at: 1)
        }

        return candidates.first { fm.isExecutableFile(atPath: $0.path) }
    }

    @Test("Built rune-cli mcp responds with strict JSON-RPC 2.0 on initialize, tools/list, and profile tools")
    func runeCLIMCPSmokeTest() throws {
        guard let binaryURL = Self.findBuiltRuneCLIBinary() else {
            // When `swift test` runs before `swift build --product rune-cli`, skip cleanly rather than failing offline.
            return
        }

        let root = try makeTempDir(prefix: "rune-mcp-smoke")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = root.appendingPathComponent("Vault", isDirectory: true)
        let home = root.appendingPathComponent("Home", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try installTestSkill(
            home: home,
            folderName: "smoke-skill",
            description: "Skill used for MCP JSON-RPC smoke verification."
        )

        let requests = [
            #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"test","version":"1.0"}}}"#,
            #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#,
            #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{}}"#,
            #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"rune_save_profile","arguments":{"name":"Smoke Profile"}}}"#,
            #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"rune_list_profiles","arguments":{}}}"#,
            #"{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"rune_set_skill_mode","arguments":{"skills":["smoke-skill"],"mode":"slash"}}}"#,
            #"{"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"rune_apply_profile","arguments":{"name_or_id":"Smoke","dry_run":true}}}"#
        ].joined(separator: "\n") + "\n"

        let process = Process()
        process.executableURL = binaryURL
        process.arguments = ["--vault", vault.path, "mcp"]
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = home.path
        process.environment = env

        let stdinPipe = Pipe()
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        try process.run()
        stdinPipe.fileHandleForWriting.write(Data(requests.utf8))
        stdinPipe.fileHandleForWriting.closeFile()

        let stdoutData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
        let stderrData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        #expect(process.terminationStatus == 0)
        #expect(stderrData.isEmpty)

        let rawOutput = try #require(String(data: stdoutData, encoding: .utf8))
        let lines = rawOutput
            .split(whereSeparator: \.isNewline)
            .map(String.init)
            .filter { !$0.isEmpty }

        // 6 requests with IDs -> exactly 6 JSON-RPC responses (notification receives none, zero stdout pollution)
        #expect(lines.count == 6)

        var responsesByID: [Int: [String: Any]] = [:]
        for line in lines {
            let parsed = try #require(
                try JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                "Every stdout line must be strict JSON-RPC 2.0"
            )
            #expect(parsed["jsonrpc"] as? String == "2.0")
            let id = try #require(parsed["id"] as? Int)
            responsesByID[id] = parsed
        }

        // 1. initialize -> serverInfo.version == 1.1.0
        let initResult = try #require(responsesByID[1]?["result"] as? [String: Any])
        let serverInfo = try #require(initResult["serverInfo"] as? [String: Any])
        #expect(serverInfo["name"] as? String == "rune")
        #expect(serverInfo["version"] as? String == "1.1.0")

        // 2. tools/list -> includes all 10 new v1.1 tools alongside the original 10
        let toolsResult = try #require(responsesByID[2]?["result"] as? [String: Any])
        let tools = try #require(toolsResult["tools"] as? [[String: Any]])
        let toolNames = Set(tools.compactMap { $0["name"] as? String })
        let expectedNewTools: Set<String> = [
            "rune_list_profiles",
            "rune_apply_profile",
            "rune_save_profile",
            "rune_set_skill_mode",
            "rune_link_skill",
            "rune_audit_skills",
            "rune_list_mcps",
            "rune_toggle_mcp",
            "rune_list_vaults",
            "rune_sync_vault"
        ]
        #expect(expectedNewTools.isSubset(of: toolNames))
        #expect(toolNames.contains("rune_list_prompts"))
        #expect(toolNames.contains("rune_list_skills"))

        // 3-6. Profile save/list/mode/apply dry-run succeeded without tool errors
        for id in [3, 4, 5, 6] {
            let callResult = try #require(responsesByID[id]?["result"] as? [String: Any])
            #expect(callResult["isError"] as? Bool == false)
        }

        // Verify dry-run diff returned smoke-skill changing from user-invocable-only -> on
        let applyResult = try #require(responsesByID[6]?["result"] as? [String: Any])
        let content = try #require(applyResult["content"] as? [[String: Any]])
        let text = try #require(content.first?["text"] as? String)
        #expect(text.contains("\"dryRun\" : true"))
        #expect(text.contains("\"from\" : \"user-invocable-only\""))
        #expect(text.contains("\"to\" : \"on\""))
    }

    @Test("Built rune-cli subcommands work end-to-end with isolated HOME and vault")
    func runeCLISubcommandsEndToEnd() throws {
        guard let binaryURL = Self.findBuiltRuneCLIBinary() else {
            return
        }

        let root = try makeTempDir(prefix: "rune-cli-e2e")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = root.appendingPathComponent("Vault", isDirectory: true)
        let home = root.appendingPathComponent("Home", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try installTestSkill(
            home: home,
            folderName: "cli-demo",
            description: "Skill used for CLI end-to-end testing."
        )

        func runCLI(_ args: [String]) throws -> (status: Int32, stdout: String, stderr: String) {
            let process = Process()
            process.executableURL = binaryURL
            process.arguments = args
            var env = ProcessInfo.processInfo.environment
            env["HOME"] = home.path
            process.environment = env

            let outPipe = Pipe()
            let errPipe = Pipe()
            process.standardOutput = outPipe
            process.standardError = errPipe
            try process.run()
            let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return (
                process.terminationStatus,
                String(data: outData, encoding: .utf8) ?? "",
                String(data: errData, encoding: .utf8) ?? ""
            )
        }

        // version
        let versionRes = try runCLI(["version"])
        #expect(versionRes.status == 0)
        #expect(versionRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "rune-cli 1.1.0")

        // bare `vault` preserves existing path output
        let vaultRes = try runCLI(["--vault", vault.path, "vault"])
        #expect(vaultRes.status == 0)
        #expect(vaultRes.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == vault.path)

        // bare `skills` preserves existing listing output
        let bareSkills = try runCLI(["--vault", vault.path, "skills", "--json"])
        #expect(bareSkills.status == 0)
        #expect(bareSkills.stdout.contains("\"slug\" : \"cli-demo\""))

        // profile save -> skills mode -> profile apply --dry-run -> profile apply -> profile delete
        let saveRes = try runCLI(["--vault", vault.path, "profile", "save", "Daily", "--json"])
        #expect(saveRes.status == 0)
        #expect(saveRes.stdout.contains("\"name\" : \"Daily\""))

        let modeRes = try runCLI(["--vault", vault.path, "skills", "mode", "cli-demo", "slash", "--json"])
        #expect(modeRes.status == 0)
        #expect(modeRes.stdout.contains("\"mode\" : \"user-invocable-only\""))

        let dryRunRes = try runCLI(["--vault", vault.path, "profile", "apply", "Daily", "--dry-run", "--json"])
        #expect(dryRunRes.status == 0)
        #expect(dryRunRes.stdout.contains("\"dryRun\" : true"))
        #expect(dryRunRes.stdout.contains("\"to\" : \"on\""))

        let applyRes = try runCLI(["--vault", vault.path, "profile", "apply", "Daily", "--json"])
        #expect(applyRes.status == 0)
        #expect(applyRes.stdout.contains("\"skillsApplied\" : true"))

        let linkRes = try runCLI(["--vault", vault.path, "skills", "link", "cli-demo", "--to", "codex,cursor", "--json"])
        #expect(linkRes.status == 0)
        #expect(linkRes.stdout.contains("\"codex\""))
        #expect(linkRes.stdout.contains("\"cursor\""))

        let unlinkRes = try runCLI(["--vault", vault.path, "skills", "link", "cli-demo", "--to", "codex", "--unlink", "--json"])
        #expect(unlinkRes.status == 0)
        #expect(unlinkRes.stdout.contains("\"enabled\" : false"))

        let delRes = try runCLI(["--vault", vault.path, "profile", "delete", "Daily", "--json"])
        #expect(delRes.status == 0)
        #expect(delRes.stdout.contains("\"deletedName\" : \"Daily\""))
    }
    #endif

    // MARK: - Live Default Backends Integration

    @Test("Default live RuneControlBackends runs MCP, skill audit, vault list, and setup pack export against disk")
    func liveDefaultBackendsEndToEnd() throws {
        let root = try makeTempDir(prefix: "rune-live-backends")
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = root.appendingPathComponent("Vault", isDirectory: true)
        let home = root.appendingPathComponent("Home", isDirectory: true)
        let teamVault = root.appendingPathComponent("TeamVault", isDirectory: true)
        try FileManager.default.createDirectory(at: vault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: teamVault, withIntermediateDirectories: true)

        try installTestSkill(
            home: home,
            folderName: "swift-architect",
            description: "Design Swift 6 modules with strict Sendable boundaries and clean architecture."
        )
        // Seed an orphan override in Claude settings
        try SkillStore(homeDirectory: home).setClaudeModes(["deleted-legacy-skill": .off])

        // Seed a live MCP server with a secret env var in Claude Code
        let mcpStore = MCPConfigStore(homeDirectory: home)
        try mcpStore.saveServerDefinition(
            MCPServerDefinition(
                name: "github",
                transport: .stdio,
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-github"],
                env: ["GITHUB_TOKEN": "ghp_live_secret_987654"]
            ),
            into: .claudeCode
        )

        // Seed a primary prompt and a mounted team vault with 1 prompt
        let vaultStore = PromptVaultStore(vaultURL: vault)
        try vaultStore.ensureVaultReady(seedIfEmpty: false)
        _ = try vaultStore.createPrompt(title: "Ship Checklist", folder: "Engineering", body: "Check {{release}}")

        try "---\ntitle: Team RFC\n---\nDraft RFC for {{feature}}\n"
            .write(to: teamVault.appendingPathComponent("rfc.md"), atomically: true, encoding: .utf8)
        let mountedStore = MountedVaultStore(primaryVaultURL: vault, homeDirectory: home)
        _ = try mountedStore.add(
            MountedVault(id: "team-eng", name: "Team Eng", path: teamVault.path, accessMode: .readOnly)
        )

        // Exercise default live backends (no mocks!)
        let service = RuneVaultAgentService(vaultURL: vault, homeDirectory: home)

        // 1. Live MCP list is scrubbed and toggle works losslessly
        let mcps = try service.listMCPs()
        #expect(mcps.count == 1)
        #expect(mcps[0].name == "github")
        #expect(mcps[0].envKeys == ["GITHUB_TOKEN"])
        #expect(mcps[0].secretEnvKeys == ["GITHUB_TOKEN"])

        let savedProfile = try service.saveProfile(name: "Engineering", includeMCP: true)
        #expect(savedProfile.includesMCP == true)
        #expect(savedProfile.mcpStates?["github"]?["claude-code"] == true)

        let toggledOff = try service.toggleMCP(server: "github", harness: .claudeCode, enabled: false)
        #expect(toggledOff.enabled == false)
        #expect(toggledOff.harnessStates["claude-code"] == MCPHarnessInstallState.disabledStashed.rawValue)

        // Applying profile restores github MCP in Claude Code
        let applied = try service.applyProfile(nameOrID: "Engineering")
        #expect(applied.mcpApplied == true)
        #expect(applied.mcpChanges.count == 1)
        #expect(try service.listMCPs()[0].enabledHarnesses == ["claude-code"])

        // 2. Live skill audit detects & prunes orphan override
        let auditBefore = try service.auditSkills()
        #expect(auditBefore.findings.contains(where: { $0.category == .orphanOverride }))
        let auditPruned = try service.auditSkills(fixOrphans: true)
        #expect(auditPruned.prunedOrphanOverrides == ["deleted-legacy-skill"])
        #expect(!auditPruned.findings.contains(where: { $0.category == .orphanOverride }))

        // 3. Live mounted vault list reports team vault & prompt count
        let vaults = try service.listVaults()
        #expect(vaults.count == 1)
        #expect(vaults[0].id == "team-eng")
        #expect(vaults[0].promptCount == 1)

        // 4. Live setup pack export scrubs raw MCP secrets completely
        let outURL = root.appendingPathComponent("engineering.runepack")
        let exported = try service.exportProfilePack(
            nameOrID: "Engineering",
            outputURL: outURL,
            folderFilter: "Engineering",
            includeMCP: true
        )
        #expect(exported.bundleVersion == 2)
        #expect(exported.mcpServerCount == 1)
        let rawBytes = try String(contentsOf: outURL, encoding: .utf8)
        #expect(!rawBytes.contains("ghp_live_secret_987654"))
        #expect(rawBytes.contains("${GITHUB_TOKEN}"))
    }
}
