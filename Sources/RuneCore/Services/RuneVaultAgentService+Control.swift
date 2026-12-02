import Foundation

/// Errors thrown by Rune CLI & MCP control operations (profiles, skills, MCP servers, mounted vaults, and setup packs).
public enum RuneControlError: LocalizedError, Equatable, Sendable {
    case notYetWired(feature: String)
    case profileNotFound(String)
    case ambiguousProfile(query: String, matches: [String])
    case profileAlreadyExists(String)
    case invalidProfileName
    case invalidSkillMode(String)
    case skillNotFound(String)
    case invalidRuntime(String)
    case invalidHarness(String)
    case invalidSeverity(String)
    case invalidArguments(String)
    case mcpServerNotFound(String)
    case vaultNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .notYetWired(let feature):
            return "\(feature) backend is not wired in this build yet."
        case .profileNotFound(let query):
            return "Profile “\(query)” was not found."
        case .ambiguousProfile(let query, let matches):
            return "Profile “\(query)” is ambiguous. Matching profiles: \(matches.joined(separator: ", "))."
        case .profileAlreadyExists(let name):
            return "A profile named “\(name)” already exists. Pass --overwrite to replace it."
        case .invalidProfileName:
            return "Profile name cannot be empty."
        case .invalidSkillMode(let raw):
            return "Invalid skill mode “\(raw)”. Use one of: on, name (name-only), slash (user-invocable-only), off."
        case .skillNotFound(let query):
            return "Skill “\(query)” was not found."
        case .invalidRuntime(let raw):
            return "Invalid AI runtime “\(raw)”. Use one of: claude, codex, cursor, gemini."
        case .invalidHarness(let raw):
            return "Invalid MCP harness “\(raw)”. Use one of: claude-desktop, claude-code, cursor, codex, gemini."
        case .invalidSeverity(let raw):
            return "Invalid audit severity “\(raw)”. Use one of: error, warning, info."
        case .invalidArguments(let detail):
            return detail
        case .mcpServerNotFound(let name):
            return "MCP server “\(name)” was not found."
        case .vaultNotFound(let query):
            return "Mounted vault “\(query)” was not found."
        }
    }
}

/// Decoupled, `Sendable` backend hooks for cross-lane Rune v1.1 services
/// (`MCPConfigStore`, `SkillHealthAuditor`, `MountedVaultStore` / `GitVaultSyncService`, and `SetupBundleBuilder`).
/// Defaults to clean `.notYetWired` stubs until Phase 2 binds the concrete stores.
public struct RuneControlBackends: Sendable {
    public struct SetupBundleExportRequest: Sendable {
        public let profile: SkillProfile
        public let skills: [Skill]
        public let prompts: [PromptItem]
        public let mcpServers: [MCPServerRecord]
        public let includeMCP: Bool
        public let folderFilter: String?

        public init(
            profile: SkillProfile,
            skills: [Skill],
            prompts: [PromptItem],
            mcpServers: [MCPServerRecord],
            includeMCP: Bool,
            folderFilter: String?
        ) {
            self.profile = profile
            self.skills = skills
            self.prompts = prompts
            self.mcpServers = mcpServers
            self.includeMCP = includeMCP
            self.folderFilter = folderFilter
        }
    }

    public var loadMCPs: @Sendable (_ homeDirectory: URL) throws -> [MCPServerRecord]
    public var toggleMCP: @Sendable (_ homeDirectory: URL, _ serverName: String, _ harnesses: [MCPHarness], _ enabled: Bool) throws -> RuneVaultAgentService.MCPToggleResultDTO
    public var applyMCPStates: @Sendable (_ homeDirectory: URL, _ states: [String: [String: Bool]]) throws -> [String]
    public var auditSkills: @Sendable (_ homeDirectory: URL, _ skills: [Skill]) throws -> SkillAuditReport
    public var pruneOrphanOverrides: @Sendable (_ homeDirectory: URL) throws -> [String]
    public var listMountedVaults: @Sendable (_ vaultURL: URL, _ homeDirectory: URL) throws -> [RuneVaultAgentService.MountedVaultSummaryDTO]
    public var syncMountedVault: @Sendable (_ vaultURL: URL, _ homeDirectory: URL, _ idOrName: String?) throws -> [RuneVaultAgentService.VaultSyncResultDTO]
    public var exportSetupBundle: @Sendable (_ request: SetupBundleExportRequest) throws -> RunePackBundle

    public init(
        loadMCPs: @escaping @Sendable (_ homeDirectory: URL) throws -> [MCPServerRecord] = { _ in
            throw RuneControlError.notYetWired(feature: "MCP server manager")
        },
        toggleMCP: @escaping @Sendable (_ homeDirectory: URL, _ serverName: String, _ harnesses: [MCPHarness], _ enabled: Bool) throws -> RuneVaultAgentService.MCPToggleResultDTO = { _, _, _, _ in
            throw RuneControlError.notYetWired(feature: "MCP server manager")
        },
        applyMCPStates: @escaping @Sendable (_ homeDirectory: URL, _ states: [String: [String: Bool]]) throws -> [String] = { _, _ in
            throw RuneControlError.notYetWired(feature: "MCP server manager")
        },
        auditSkills: @escaping @Sendable (_ homeDirectory: URL, _ skills: [Skill]) throws -> SkillAuditReport = { _, _ in
            throw RuneControlError.notYetWired(feature: "Skill health audit")
        },
        pruneOrphanOverrides: @escaping @Sendable (_ homeDirectory: URL) throws -> [String] = { _ in
            throw RuneControlError.notYetWired(feature: "Skill health audit")
        },
        listMountedVaults: @escaping @Sendable (_ vaultURL: URL, _ homeDirectory: URL) throws -> [RuneVaultAgentService.MountedVaultSummaryDTO] = { _, _ in
            throw RuneControlError.notYetWired(feature: "Mounted vaults")
        },
        syncMountedVault: @escaping @Sendable (_ vaultURL: URL, _ homeDirectory: URL, _ idOrName: String?) throws -> [RuneVaultAgentService.VaultSyncResultDTO] = { _, _, _ in
            throw RuneControlError.notYetWired(feature: "Mounted vault sync")
        },
        exportSetupBundle: @escaping @Sendable (_ request: SetupBundleExportRequest) throws -> RunePackBundle = { _ in
            throw RuneControlError.notYetWired(feature: "Setup bundle exporter")
        }
    ) {
        self.loadMCPs = loadMCPs
        self.toggleMCP = toggleMCP
        self.applyMCPStates = applyMCPStates
        self.auditSkills = auditSkills
        self.pruneOrphanOverrides = pruneOrphanOverrides
        self.listMountedVaults = listMountedVaults
        self.syncMountedVault = syncMountedVault
        self.exportSetupBundle = exportSetupBundle
    }

    public static let unwired = RuneControlBackends()

    /// Live production backends bound directly to `MCPConfigStore`, `SkillHealthAuditor`,
    /// `MountedVaultStore`, `MultiVaultPromptLoader`, `GitVaultSyncService`, and `SetupBundleBuilder`.
    public static let live = RuneControlBackends(
        loadMCPs: { homeDirectory in
            try MCPConfigStore(homeDirectory: homeDirectory).loadServers()
        },
        toggleMCP: { homeDirectory, serverName, harnesses, enabled in
            let store = MCPConfigStore(homeDirectory: homeDirectory)
            let existing = try store.loadServers()
            guard let matched = existing.first(where: { $0.name == serverName })
                ?? existing.first(where: { $0.name.caseInsensitiveCompare(serverName) == .orderedSame }) else {
                throw RuneControlError.mcpServerNotFound(serverName)
            }
            for harness in harnesses {
                try store.setServerEnabled(matched.name, in: harness, enabled: enabled)
            }
            let refreshedList = try store.loadServers()
            let refreshed = refreshedList.first(where: { $0.name == matched.name })
            var stateMap: [String: String] = [:]
            if let refreshed {
                for (harness, state) in refreshed.harnessStates {
                    stateMap[harness.rawValue] = state.rawValue
                }
            } else {
                for harness in harnesses {
                    stateMap[harness.rawValue] = (enabled ? MCPHarnessInstallState.enabled : .disabledStashed).rawValue
                }
            }
            return RuneVaultAgentService.MCPToggleResultDTO(
                server: matched.name,
                enabled: enabled,
                harnesses: harnesses.map(\.rawValue),
                harnessStates: stateMap
            )
        },
        applyMCPStates: { homeDirectory, states in
            let store = MCPConfigStore(homeDirectory: homeDirectory)
            let result = try store.applyMCPStates(states)
            return result.missingServers
        },
        auditSkills: { homeDirectory, skills in
            let skillStore = SkillStore(homeDirectory: homeDirectory)
            return SkillHealthAuditor.audit(skills: skills, skillStore: skillStore)
        },
        pruneOrphanOverrides: { homeDirectory in
            let skillStore = SkillStore(homeDirectory: homeDirectory)
            let skills = try skillStore.loadSkills()
            let installedClaudeNames = Set(skills.filter(\.isInClaude).map(\.name))
            let orphanNames = skillStore.readClaudeSkillOverrides().keys
                .filter { !installedClaudeNames.contains($0) }
                .sorted()
            if !orphanNames.isEmpty {
                _ = try SkillHealthAuditor.pruneOrphanOverrides(names: orphanNames, in: skillStore)
            }
            return orphanNames
        },
        listMountedVaults: { vaultURL, homeDirectory in
            let store = MountedVaultStore(primaryVaultURL: vaultURL, homeDirectory: homeDirectory)
            let payload = store.load()
            let loader = MultiVaultPromptLoader()
            let gitService = GitVaultSyncService()
            let skillStore = SkillStore(homeDirectory: homeDirectory)
            let fm = FileManager.default

            return payload.vaults.map { vault in
                let resolvedURL = vault.resolvedURL(homeDirectory: homeDirectory)
                var isDir: ObjCBool = false
                let exists = fm.fileExists(atPath: resolvedURL.path, isDirectory: &isDir) && isDir.boolValue

                let syncState: VaultSyncState
                let branch: String?
                let remoteURL: String?
                if !exists {
                    syncState = .missingOnDisk
                    branch = vault.gitBranch
                    remoteURL = vault.gitRemoteURL
                } else {
                    let info = gitService.inspectRepository(at: resolvedURL)
                    branch = info.branch ?? vault.gitBranch
                    remoteURL = info.remoteURL ?? vault.gitRemoteURL
                    if !info.isGitRepository || remoteURL == nil {
                        syncState = .localOnly
                    } else if info.isDirty {
                        syncState = .dirtyLocal
                    } else if vault.lastSyncError != nil {
                        syncState = .error
                    } else if vault.lastSyncedAt != nil {
                        syncState = .upToDate
                    } else {
                        syncState = .idle
                    }
                }

                let prompts = exists ? loader.loadPrompts(from: vault, homeDirectory: homeDirectory) : []
                let teamSkills = (exists && vault.includeTeamSkills)
                    ? loader.loadTeamSkills(from: vault, installedSkillStore: skillStore, homeDirectory: homeDirectory)
                    : []

                return RuneVaultAgentService.MountedVaultSummaryDTO(
                    id: vault.id,
                    name: vault.name,
                    path: vault.path,
                    resolvedPath: resolvedURL.path,
                    accessMode: vault.accessMode.rawValue,
                    isEnabled: vault.isEnabled,
                    includeTeamSkills: vault.includeTeamSkills,
                    gitRemoteURL: remoteURL,
                    gitBranch: branch,
                    autoSyncOnLaunch: vault.autoSyncOnLaunch,
                    syncState: syncState.rawValue,
                    promptCount: prompts.count,
                    teamSkillCount: teamSkills.count,
                    lastSyncedAt: vault.lastSyncedAt,
                    lastSyncError: vault.lastSyncError
                )
            }
        },
        syncMountedVault: { vaultURL, homeDirectory, idOrName in
            let store = MountedVaultStore(primaryVaultURL: vaultURL, homeDirectory: homeDirectory)
            var payload = store.load()
            let gitService = GitVaultSyncService()

            let targetIndices: [Int]
            if let idOrName {
                let query = idOrName.trimmingCharacters(in: .whitespacesAndNewlines)
                if let exactID = payload.vaults.firstIndex(where: { $0.id == query }) {
                    targetIndices = [exactID]
                } else if let exactName = payload.vaults.firstIndex(where: {
                    $0.name.caseInsensitiveCompare(query) == .orderedSame
                }) {
                    targetIndices = [exactName]
                } else {
                    let lowered = query.lowercased()
                    let prefixMatches = payload.vaults.indices.filter { idx in
                        payload.vaults[idx].id.lowercased().hasPrefix(lowered)
                            || payload.vaults[idx].name.lowercased().hasPrefix(lowered)
                    }
                    if prefixMatches.count == 1 {
                        targetIndices = prefixMatches
                    } else {
                        throw RuneControlError.vaultNotFound(query)
                    }
                }
            } else {
                targetIndices = payload.vaults.indices.filter { payload.vaults[$0].isEnabled }
            }

            var results: [RuneVaultAgentService.VaultSyncResultDTO] = []
            var registryDirty = false

            for idx in targetIndices {
                let vault = payload.vaults[idx]
                let resolvedURL = vault.resolvedURL(homeDirectory: homeDirectory)
                let outcome = try gitService.syncRepositoryBlocking(at: resolvedURL)
                let now = Date()

                let status: String
                let commitsPulled: Int
                let message: String
                var syncedAt: Date? = vault.lastSyncedAt

                switch outcome {
                case .updated(let count):
                    status = "updated"
                    commitsPulled = count
                    message = "Pulled \(count) \(count == 1 ? "commit" : "commits")."
                    syncedAt = now
                    payload.vaults[idx].lastSyncedAt = now
                    payload.vaults[idx].lastSyncError = nil
                    registryDirty = true
                case .alreadyUpToDate:
                    status = "upToDate"
                    commitsPulled = 0
                    message = "Already up to date."
                    syncedAt = now
                    payload.vaults[idx].lastSyncedAt = now
                    payload.vaults[idx].lastSyncError = nil
                    registryDirty = true
                case .dirtyWorkingTree:
                    status = "dirtyLocal"
                    commitsPulled = 0
                    message = outcome.errorMessage ?? "Working tree has uncommitted changes."
                    payload.vaults[idx].lastSyncError = message
                    registryDirty = true
                case .divergedBranch:
                    status = "diverged"
                    commitsPulled = 0
                    message = outcome.errorMessage ?? "Local branch has diverged from remote."
                    payload.vaults[idx].lastSyncError = message
                    registryDirty = true
                case .missingOnDisk:
                    status = "missingOnDisk"
                    commitsPulled = 0
                    message = outcome.errorMessage ?? "Vault folder was not found on disk."
                    payload.vaults[idx].lastSyncError = message
                    registryDirty = true
                case .localOnly:
                    status = "localOnly"
                    commitsPulled = 0
                    message = "Local folder (no Git remote configured)."
                case .authFailed(let detail):
                    status = "authFailed"
                    commitsPulled = 0
                    message = outcome.errorMessage ?? detail
                    payload.vaults[idx].lastSyncError = message
                    registryDirty = true
                case .networkError(let detail):
                    status = "networkError"
                    commitsPulled = 0
                    message = outcome.errorMessage ?? detail
                    payload.vaults[idx].lastSyncError = message
                    registryDirty = true
                case .unsupportedPlatform:
                    status = "unsupportedPlatform"
                    commitsPulled = 0
                    message = outcome.errorMessage ?? "Git vault syncing is only available on macOS."
                }

                results.append(
                    RuneVaultAgentService.VaultSyncResultDTO(
                        vaultID: vault.id,
                        vaultName: vault.name,
                        status: status,
                        commitsPulled: commitsPulled,
                        message: message,
                        syncedAt: syncedAt
                    )
                )
            }

            if registryDirty {
                try? store.save(payload)
            }

            return results
        },
        exportSetupBundle: { request in
            let selectedSkills = request.skills.filter { skill in
                request.profile.mode(forSkillNamed: skill.name) != .off
            }
            let selectedMCPs: [MCPServerRecord]
            if request.includeMCP {
                if let mcpStates = request.profile.mcpStates {
                    let referencedNames = Set(mcpStates.keys)
                    let matching = request.mcpServers.filter { referencedNames.contains($0.name) }
                    selectedMCPs = matching.isEmpty ? request.mcpServers.filter(\.isEnabledAnywhere) : matching
                } else {
                    selectedMCPs = request.mcpServers.filter(\.isEnabledAnywhere)
                }
            } else {
                selectedMCPs = []
            }

            let options = SetupBundleExportOptions(
                name: request.profile.name,
                description: "Setup bundle exported from Rune",
                author: nil,
                profile: request.profile,
                skills: selectedSkills,
                prompts: request.prompts,
                mcpServers: selectedMCPs,
                includeMCPTemplates: request.includeMCP
            )
            return SetupBundleBuilder.buildBundle(options: options)
        }
    )

    public static let `default` = RuneControlBackends.live
}

extension RuneVaultAgentService {
    private var controlVaultStore: PromptVaultStore { PromptVaultStore(vaultURL: vaultURL) }
    private var controlSkillStore: SkillStore { SkillStore(homeDirectory: homeDirectory) }

    // MARK: - Control DTOs

    public struct ProfileSummaryDTO: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let isActive: Bool
        public let skillCount: Int
        public let onSkillCount: Int
        public let limitedSkillCount: Int
        public let offSkillCount: Int
        public let defaultUnlistedMode: String
        public let includesMCP: Bool
        public let mcpServerCount: Int
        public let updatedAt: Date

        public init(
            id: String,
            name: String,
            isActive: Bool,
            skillCount: Int,
            onSkillCount: Int,
            limitedSkillCount: Int,
            offSkillCount: Int,
            defaultUnlistedMode: String,
            includesMCP: Bool,
            mcpServerCount: Int,
            updatedAt: Date
        ) {
            self.id = id
            self.name = name
            self.isActive = isActive
            self.skillCount = skillCount
            self.onSkillCount = onSkillCount
            self.limitedSkillCount = limitedSkillCount
            self.offSkillCount = offSkillCount
            self.defaultUnlistedMode = defaultUnlistedMode
            self.includesMCP = includesMCP
            self.mcpServerCount = mcpServerCount
            self.updatedAt = updatedAt
        }
    }

    public struct ProfileDetailDTO: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let isActive: Bool
        public let modes: [String: String]
        public let defaultUnlistedMode: String
        public let includesMCP: Bool
        public let mcpStates: [String: [String: Bool]]?
        public let updatedAt: Date

        public init(
            id: String,
            name: String,
            isActive: Bool,
            modes: [String: String],
            defaultUnlistedMode: String,
            includesMCP: Bool,
            mcpStates: [String: [String: Bool]]?,
            updatedAt: Date
        ) {
            self.id = id
            self.name = name
            self.isActive = isActive
            self.modes = modes
            self.defaultUnlistedMode = defaultUnlistedMode
            self.includesMCP = includesMCP
            self.mcpStates = mcpStates
            self.updatedAt = updatedAt
        }
    }

    public struct SkillModeChangeDTO: Codable, Equatable, Sendable {
        public let slug: String
        public let name: String
        public let from: String
        public let to: String

        public init(slug: String, name: String, from: String, to: String) {
            self.slug = slug
            self.name = name
            self.from = from
            self.to = to
        }
    }

    public struct MCPStateChangeDTO: Codable, Equatable, Sendable {
        public let server: String
        public let harness: String
        public let from: Bool
        public let to: Bool

        public init(server: String, harness: String, from: Bool, to: Bool) {
            self.server = server
            self.harness = harness
            self.from = from
            self.to = to
        }
    }

    public struct ProfileApplyResultDTO: Codable, Equatable, Sendable {
        public let profileID: String
        public let profileName: String
        public let dryRun: Bool
        public let skillsApplied: Bool
        public let mcpApplied: Bool
        public let skillChanges: [SkillModeChangeDTO]
        public let mcpChanges: [MCPStateChangeDTO]
        public let missingSkills: [String]
        public let missingMCPs: [String]

        public init(
            profileID: String,
            profileName: String,
            dryRun: Bool,
            skillsApplied: Bool,
            mcpApplied: Bool,
            skillChanges: [SkillModeChangeDTO],
            mcpChanges: [MCPStateChangeDTO],
            missingSkills: [String],
            missingMCPs: [String]
        ) {
            self.profileID = profileID
            self.profileName = profileName
            self.dryRun = dryRun
            self.skillsApplied = skillsApplied
            self.mcpApplied = mcpApplied
            self.skillChanges = skillChanges
            self.mcpChanges = mcpChanges
            self.missingSkills = missingSkills
            self.missingMCPs = missingMCPs
        }
    }

    public struct ProfileDeleteResultDTO: Codable, Equatable, Sendable {
        public let deletedID: String
        public let deletedName: String

        public init(deletedID: String, deletedName: String) {
            self.deletedID = deletedID
            self.deletedName = deletedName
        }
    }

    public struct SkillModeUpdateDTO: Codable, Equatable, Sendable {
        public let mode: String
        public let updated: [SkillModeChangeDTO]
        public let changedCount: Int

        public init(mode: String, updated: [SkillModeChangeDTO], changedCount: Int) {
            self.mode = mode
            self.updated = updated
            self.changedCount = changedCount
        }
    }

    public struct SkillLinkResultDTO: Codable, Equatable, Sendable {
        public let slug: String
        public let name: String
        public let enabled: Bool
        public let runtimes: [String]
        public let linkedRuntimes: [String]

        public init(
            slug: String,
            name: String,
            enabled: Bool,
            runtimes: [String],
            linkedRuntimes: [String]
        ) {
            self.slug = slug
            self.name = name
            self.enabled = enabled
            self.runtimes = runtimes
            self.linkedRuntimes = linkedRuntimes
        }
    }

    public struct SkillAuditResultDTO: Codable, Equatable, Sendable {
        public let generatedAt: Date
        public let scannedSkillCount: Int
        public let errorCount: Int
        public let warningCount: Int
        public let infoCount: Int
        public let potentialTokenSavings: Int
        public let healthScore: Int
        public let minSeverityFilter: String?
        public let prunedOrphanOverrides: [String]
        public let findings: [SkillAuditFinding]

        public init(
            generatedAt: Date,
            scannedSkillCount: Int,
            errorCount: Int,
            warningCount: Int,
            infoCount: Int,
            potentialTokenSavings: Int,
            healthScore: Int,
            minSeverityFilter: String?,
            prunedOrphanOverrides: [String],
            findings: [SkillAuditFinding]
        ) {
            self.generatedAt = generatedAt
            self.scannedSkillCount = scannedSkillCount
            self.errorCount = errorCount
            self.warningCount = warningCount
            self.infoCount = infoCount
            self.potentialTokenSavings = potentialTokenSavings
            self.healthScore = healthScore
            self.minSeverityFilter = minSeverityFilter
            self.prunedOrphanOverrides = prunedOrphanOverrides
            self.findings = findings
        }
    }

    /// Scrubbed summary of an MCP server configuration. Never carries raw environment variable values.
    public struct MCPSummaryDTO: Codable, Equatable, Sendable {
        public let name: String
        public let transport: String
        public let command: String?
        public let args: [String]
        public let url: String?
        public let envKeys: [String]
        public let secretEnvKeys: [String]
        public let harnessStates: [String: String]
        public let enabledHarnesses: [String]
        public let measuredToolCount: Int?
        public let estimatedTokens: Int
        public let isEstimateHeuristic: Bool

        public init(
            name: String,
            transport: String,
            command: String?,
            args: [String],
            url: String?,
            envKeys: [String],
            secretEnvKeys: [String],
            harnessStates: [String: String],
            enabledHarnesses: [String],
            measuredToolCount: Int?,
            estimatedTokens: Int,
            isEstimateHeuristic: Bool
        ) {
            self.name = name
            self.transport = transport
            self.command = command
            self.args = args
            self.url = url
            self.envKeys = envKeys
            self.secretEnvKeys = secretEnvKeys
            self.harnessStates = harnessStates
            self.enabledHarnesses = enabledHarnesses
            self.measuredToolCount = measuredToolCount
            self.estimatedTokens = estimatedTokens
            self.isEstimateHeuristic = isEstimateHeuristic
        }

        public init(record: MCPServerRecord) {
            var states: [String: String] = [:]
            for (harness, state) in record.harnessStates {
                states[harness.rawValue] = state.rawValue
            }
            self.init(
                name: record.name,
                transport: record.transport.rawValue,
                command: record.command,
                args: record.args,
                url: record.url,
                envKeys: record.envKeys.sorted(),
                secretEnvKeys: record.secretEnvKeys.sorted(),
                harnessStates: states,
                enabledHarnesses: record.enabledHarnesses.map(\.rawValue),
                measuredToolCount: record.measuredToolCount,
                estimatedTokens: record.estimatedTokens,
                isEstimateHeuristic: record.isEstimateHeuristic
            )
        }
    }

    public struct MCPToggleResultDTO: Codable, Equatable, Sendable {
        public let server: String
        public let enabled: Bool
        public let harnesses: [String]
        public let harnessStates: [String: String]

        public init(
            server: String,
            enabled: Bool,
            harnesses: [String],
            harnessStates: [String: String]
        ) {
            self.server = server
            self.enabled = enabled
            self.harnesses = harnesses
            self.harnessStates = harnessStates
        }
    }

    public struct MountedVaultSummaryDTO: Codable, Equatable, Sendable {
        public let id: String
        public let name: String
        public let path: String
        public let resolvedPath: String
        public let accessMode: String
        public let isEnabled: Bool
        public let includeTeamSkills: Bool
        public let gitRemoteURL: String?
        public let gitBranch: String?
        public let autoSyncOnLaunch: Bool
        public let syncState: String
        public let promptCount: Int
        public let teamSkillCount: Int
        public let lastSyncedAt: Date?
        public let lastSyncError: String?

        public init(
            id: String,
            name: String,
            path: String,
            resolvedPath: String,
            accessMode: String,
            isEnabled: Bool,
            includeTeamSkills: Bool,
            gitRemoteURL: String? = nil,
            gitBranch: String? = nil,
            autoSyncOnLaunch: Bool = false,
            syncState: String,
            promptCount: Int = 0,
            teamSkillCount: Int = 0,
            lastSyncedAt: Date? = nil,
            lastSyncError: String? = nil
        ) {
            self.id = id
            self.name = name
            self.path = path
            self.resolvedPath = resolvedPath
            self.accessMode = accessMode
            self.isEnabled = isEnabled
            self.includeTeamSkills = includeTeamSkills
            self.gitRemoteURL = gitRemoteURL
            self.gitBranch = gitBranch
            self.autoSyncOnLaunch = autoSyncOnLaunch
            self.syncState = syncState
            self.promptCount = promptCount
            self.teamSkillCount = teamSkillCount
            self.lastSyncedAt = lastSyncedAt
            self.lastSyncError = lastSyncError
        }
    }

    public struct VaultSyncResultDTO: Codable, Equatable, Sendable {
        public let vaultID: String
        public let vaultName: String
        public let status: String
        public let commitsPulled: Int
        public let message: String
        public let syncedAt: Date?

        public init(
            vaultID: String,
            vaultName: String,
            status: String,
            commitsPulled: Int = 0,
            message: String,
            syncedAt: Date? = nil
        ) {
            self.vaultID = vaultID
            self.vaultName = vaultName
            self.status = status
            self.commitsPulled = commitsPulled
            self.message = message
            self.syncedAt = syncedAt
        }
    }

    public struct PackExportResultDTO: Codable, Equatable, Sendable {
        public let profileID: String
        public let profileName: String
        public let outputPath: String
        public let bundleVersion: Int
        public let skillCount: Int
        public let promptCount: Int
        public let mcpServerCount: Int
        public let byteCount: Int

        public init(
            profileID: String,
            profileName: String,
            outputPath: String,
            bundleVersion: Int,
            skillCount: Int,
            promptCount: Int,
            mcpServerCount: Int,
            byteCount: Int
        ) {
            self.profileID = profileID
            self.profileName = profileName
            self.outputPath = outputPath
            self.bundleVersion = bundleVersion
            self.skillCount = skillCount
            self.promptCount = promptCount
            self.mcpServerCount = mcpServerCount
            self.byteCount = byteCount
        }
    }

    // MARK: - Friendly Parsers

    /// Parses user-friendly skill mode aliases (`on`, `name` / `name-only`, `slash` / `user-invocable-only`, `off`).
    public static func parseSkillMode(_ raw: String) throws -> SkillMode {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "on":
            return .on
        case "name", "name-only", "name_only", "nameonly":
            return .nameOnly
        case "slash", "slash-only", "user-invocable-only", "user_invocable_only":
            return .userInvocableOnly
        case "off":
            return .off
        default:
            throw RuneControlError.invalidSkillMode(raw)
        }
    }

    /// Parses an AI runtime identifier (`claude`, `codex`, `cursor`, `gemini`).
    public static func parseAgentRuntime(_ raw: String) throws -> AgentRuntime {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "claude", "claude-code":
            return .claude
        case "codex":
            return .codex
        case "cursor":
            return .cursor
        case "gemini":
            return .gemini
        default:
            throw RuneControlError.invalidRuntime(raw)
        }
    }

    /// Parses an MCP harness identifier (`claude-desktop`, `claude-code`, `cursor`, `codex`, `gemini`).
    public static func parseMCPHarness(_ raw: String) throws -> MCPHarness {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let exact = MCPHarness(rawValue: normalized) {
            return exact
        }
        switch normalized {
        case "claudedesktop", "claude_desktop":
            return .claudeDesktop
        case "claudecode", "claude_code":
            return .claudeCode
        default:
            throw RuneControlError.invalidHarness(raw)
        }
    }

    /// Parses a skill audit severity threshold (`error`, `warning`, `info`).
    public static func parseAuditSeverity(_ raw: String) throws -> SkillAuditSeverity {
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "error", "errors":
            return .error
        case "warning", "warnings", "warn":
            return .warning
        case "info":
            return .info
        default:
            throw RuneControlError.invalidSeverity(raw)
        }
    }

    // MARK: - Profile Control

    public func listProfiles(
        backends: RuneControlBackends = .default
    ) throws -> [ProfileSummaryDTO] {
        let profiles = try controlVaultStore.loadProfilesStrict()
        let skills = (try? controlSkillStore.loadSkills()) ?? []
        let mcpServers = (try? backends.loadMCPs(homeDirectory)) ?? []

        return profiles.map { profile in
            summarizeProfile(profile, skills: skills, mcpServers: mcpServers)
        }
    }

    public func showProfile(
        nameOrID: String,
        backends: RuneControlBackends = .default
    ) throws -> ProfileDetailDTO {
        let profiles = try controlVaultStore.loadProfilesStrict()
        let profile = try resolveProfile(nameOrID, in: profiles)
        let skills = (try? controlSkillStore.loadSkills()) ?? []
        let mcpServers = (try? backends.loadMCPs(homeDirectory)) ?? []

        return detailProfile(profile, skills: skills, mcpServers: mcpServers)
    }

    public func saveProfile(
        name: String,
        includeMCP: Bool = false,
        overwrite: Bool = false,
        backends: RuneControlBackends = .default
    ) throws -> ProfileDetailDTO {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw RuneControlError.invalidProfileName
        }

        var profiles = try controlVaultStore.loadProfilesStrict()
        let existingIndex = profiles.firstIndex {
            $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame
        }
        if let existingIndex, !overwrite {
            throw RuneControlError.profileAlreadyExists(profiles[existingIndex].name)
        }

        let skills = try controlSkillStore.loadSkills()
        var modes: [String: SkillMode] = [:]
        for skill in skills where skill.isInClaude && skill.mode != .off {
            modes[skill.name] = skill.mode
        }

        let mcpServers: [MCPServerRecord]
        let mcpStates: [String: [String: Bool]]?
        if includeMCP {
            let loaded = try backends.loadMCPs(homeDirectory)
            mcpServers = loaded
            var snapshot: [String: [String: Bool]] = [:]
            for server in loaded {
                var harnessMap: [String: Bool] = [:]
                for (harness, installState) in server.harnessStates where installState != .notConfigured {
                    harnessMap[harness.rawValue] = installState.isEnabled
                }
                if !harnessMap.isEmpty {
                    snapshot[server.name] = harnessMap
                }
            }
            mcpStates = snapshot
        } else {
            mcpServers = (try? backends.loadMCPs(homeDirectory)) ?? []
            mcpStates = nil
        }

        let savedProfile: SkillProfile
        if let existingIndex {
            savedProfile = SkillProfile(
                id: profiles[existingIndex].id,
                name: trimmedName,
                modes: modes,
                defaultUnlistedMode: .off,
                mcpStates: mcpStates,
                updatedAt: Date()
            )
            profiles[existingIndex] = savedProfile
        } else {
            savedProfile = SkillProfile(
                name: trimmedName,
                modes: modes,
                defaultUnlistedMode: .off,
                mcpStates: mcpStates,
                updatedAt: Date()
            )
            profiles.append(savedProfile)
        }

        try controlVaultStore.saveProfiles(profiles)
        return detailProfile(savedProfile, skills: skills, mcpServers: mcpServers)
    }

    public func applyProfile(
        nameOrID: String,
        skillsOnly: Bool = false,
        mcpOnly: Bool = false,
        dryRun: Bool = false,
        backends: RuneControlBackends = .default
    ) throws -> ProfileApplyResultDTO {
        if skillsOnly && mcpOnly {
            throw RuneControlError.invalidArguments("Cannot combine --skills-only and --mcp-only.")
        }

        let profiles = try controlVaultStore.loadProfilesStrict()
        let profile = try resolveProfile(nameOrID, in: profiles)

        var skillChanges: [SkillModeChangeDTO] = []
        var missingSkills: [String] = []
        var skillModesToWrite: [String: SkillMode] = [:]

        if !mcpOnly {
            let skills = try controlSkillStore.loadSkills()
            let claudeSkills = skills
                .filter(\.isInClaude)
                .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            let installedNames = Set(claudeSkills.map(\.name))

            missingSkills = profile.modes.keys
                .filter { !installedNames.contains($0) }
                .sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }

            for skill in claudeSkills {
                let targetMode = profile.mode(forSkillNamed: skill.name)
                skillModesToWrite[skill.name] = targetMode
                if skill.mode != targetMode {
                    skillChanges.append(
                        SkillModeChangeDTO(
                            slug: skill.folderName,
                            name: skill.name,
                            from: skill.mode.rawValue,
                            to: targetMode.rawValue
                        )
                    )
                }
            }
        }

        var mcpChanges: [MCPStateChangeDTO] = []
        var missingMCPSet = Set<String>()
        var mcpStatesToApply: [String: [String: Bool]] = [:]

        if !skillsOnly, let expectedMCPStates = profile.mcpStates {
            let currentMCPs = try backends.loadMCPs(homeDirectory)
            let serversByName = Dictionary(
                currentMCPs.map { ($0.name, $0) },
                uniquingKeysWith: { first, _ in first }
            )

            for serverName in expectedMCPStates.keys.sorted() {
                guard let server = serversByName[serverName] else {
                    missingMCPSet.insert(serverName)
                    continue
                }
                let harnessMap = expectedMCPStates[serverName] ?? [:]
                for harnessRaw in harnessMap.keys.sorted() {
                    guard let harness = MCPHarness(rawValue: harnessRaw),
                          let targetEnabled = harnessMap[harnessRaw] else {
                        continue
                    }
                    let currentEnabled = server.isEnabled(in: harness)
                    if currentEnabled != targetEnabled {
                        mcpChanges.append(
                            MCPStateChangeDTO(
                                server: serverName,
                                harness: harness.rawValue,
                                from: currentEnabled,
                                to: targetEnabled
                            )
                        )
                        mcpStatesToApply[serverName, default: [:]][harnessRaw] = targetEnabled
                    }
                }
            }
        }

        if !dryRun {
            if !mcpOnly && !skillChanges.isEmpty {
                try controlSkillStore.setClaudeModes(skillModesToWrite)
            }
            if !skillsOnly && !mcpStatesToApply.isEmpty {
                let extraMissing = try backends.applyMCPStates(homeDirectory, mcpStatesToApply)
                missingMCPSet.formUnion(extraMissing)
            }
        }

        return ProfileApplyResultDTO(
            profileID: profile.id,
            profileName: profile.name,
            dryRun: dryRun,
            skillsApplied: !dryRun && !mcpOnly,
            mcpApplied: !dryRun && !skillsOnly && profile.mcpStates != nil,
            skillChanges: skillChanges,
            mcpChanges: mcpChanges,
            missingSkills: missingSkills,
            missingMCPs: missingMCPSet.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        )
    }

    public func deleteProfile(
        nameOrID: String,
        backends: RuneControlBackends = .default
    ) throws -> ProfileDeleteResultDTO {
        _ = backends
        var profiles = try controlVaultStore.loadProfilesStrict()
        let target = try resolveProfile(nameOrID, in: profiles)
        profiles.removeAll { $0.id == target.id }
        try controlVaultStore.saveProfiles(profiles)
        return ProfileDeleteResultDTO(deletedID: target.id, deletedName: target.name)
    }

    // MARK: - Skill Mode, Runtime Linking & Audit Control

    public func setSkillModes(
        skills requestedSkills: [String],
        mode: SkillMode
    ) throws -> SkillModeUpdateDTO {
        let cleaned = requestedSkills
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else {
            throw RuneControlError.invalidArguments("Specify at least one skill slug or name.")
        }

        let installed = try controlSkillStore.loadSkills()
        var resolved: [Skill] = []
        var seenIDs = Set<String>()
        for query in cleaned {
            let match = try resolveSkill(query, in: installed)
            if seenIDs.insert(match.id).inserted {
                resolved.append(match)
            }
        }

        var modeMap: [String: SkillMode] = [:]
        var updates: [SkillModeChangeDTO] = []
        for skill in resolved {
            modeMap[skill.name] = mode
            updates.append(
                SkillModeChangeDTO(
                    slug: skill.folderName,
                    name: skill.name,
                    from: skill.mode.rawValue,
                    to: mode.rawValue
                )
            )
        }

        try controlSkillStore.setClaudeModes(modeMap)

        let changedCount = updates.filter { $0.from != $0.to }.count
        return SkillModeUpdateDTO(mode: mode.rawValue, updated: updates, changedCount: changedCount)
    }

    public func linkSkill(
        slugOrName: String,
        runtimes: [AgentRuntime],
        enabled: Bool
    ) throws -> SkillLinkResultDTO {
        var uniqueRuntimes: [AgentRuntime] = []
        var seen = Set<AgentRuntime>()
        for runtime in runtimes where seen.insert(runtime).inserted {
            uniqueRuntimes.append(runtime)
        }
        guard !uniqueRuntimes.isEmpty else {
            throw RuneControlError.invalidArguments("Specify at least one runtime (claude, codex, cursor, gemini).")
        }

        let installed = try controlSkillStore.loadSkills()
        let skill = try resolveSkill(slugOrName, in: installed)

        // Pre-validate every requested runtime before mutating any symlink so failures remain atomic.
        if enabled {
            guard skill.hasCanonicalSource else {
                throw SkillStoreError.missingCanonicalSource(skill.name)
            }
        } else {
            for runtime in uniqueRuntimes where skill.agentStates[runtime] == .localFolder {
                let targetEntry = controlSkillStore
                    .runtimeSkillsDirectory(for: runtime)
                    .appendingPathComponent(skill.folderName)
                throw SkillStoreError.protectedLocalFolder(targetEntry)
            }
        }

        for runtime in uniqueRuntimes {
            try controlSkillStore.setAgentEnabled(runtime, enabled: enabled, for: skill)
        }

        let reloaded = (try? controlSkillStore.loadSkills()) ?? installed
        let refreshed = reloaded.first(where: { $0.id == skill.id }) ?? skill
        let linked = AgentRuntime.allCases
            .filter { refreshed.agentStates[$0]?.isInstalled == true }
            .map(\.rawValue)

        return SkillLinkResultDTO(
            slug: refreshed.folderName,
            name: refreshed.name,
            enabled: enabled,
            runtimes: uniqueRuntimes.map(\.rawValue),
            linkedRuntimes: linked
        )
    }

    public func auditSkills(
        minSeverity: SkillAuditSeverity? = nil,
        fixOrphans: Bool = false,
        backends: RuneControlBackends = .default
    ) throws -> SkillAuditResultDTO {
        let pruned: [String]
        if fixOrphans {
            pruned = try backends.pruneOrphanOverrides(homeDirectory)
        } else {
            pruned = []
        }

        let skills = try controlSkillStore.loadSkills()
        let report = try backends.auditSkills(homeDirectory, skills)

        let filteredFindings: [SkillAuditFinding]
        if let minSeverity {
            filteredFindings = report.findings.filter { $0.severity.sortOrder <= minSeverity.sortOrder }
        } else {
            filteredFindings = report.findings
        }

        return SkillAuditResultDTO(
            generatedAt: report.generatedAt,
            scannedSkillCount: report.scannedSkillCount,
            errorCount: report.errorCount,
            warningCount: report.warningCount,
            infoCount: report.infoCount,
            potentialTokenSavings: report.potentialTokenSavings,
            healthScore: report.healthScore,
            minSeverityFilter: minSeverity?.rawValue,
            prunedOrphanOverrides: pruned,
            findings: filteredFindings
        )
    }

    // MARK: - MCP Server Control

    public func listMCPs(
        harness: MCPHarness? = nil,
        backends: RuneControlBackends = .default
    ) throws -> [MCPSummaryDTO] {
        let servers = try backends.loadMCPs(homeDirectory)
        let filtered: [MCPServerRecord]
        if let harness {
            filtered = servers.filter { server in
                guard let state = server.harnessStates[harness] else { return false }
                return state != .notConfigured
            }
        } else {
            filtered = servers
        }

        return filtered
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            .map(MCPSummaryDTO.init(record:))
    }

    public func toggleMCP(
        server: String,
        harness: MCPHarness? = nil,
        allHarnesses: Bool = false,
        enabled: Bool,
        backends: RuneControlBackends = .default
    ) throws -> MCPToggleResultDTO {
        let trimmedServer = server.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedServer.isEmpty else {
            throw RuneControlError.invalidArguments("Specify an MCP server name.")
        }
        if allHarnesses && harness != nil {
            throw RuneControlError.invalidArguments("Specify either a specific harness or all harnesses, not both.")
        }
        guard allHarnesses || harness != nil else {
            throw RuneControlError.invalidArguments("Specify --harness <name> or --all-harnesses.")
        }

        let targetHarnesses: [MCPHarness]
        if let harness {
            targetHarnesses = [harness]
        } else {
            // Prefer harnesses where this server is configured when MCP inventory is available.
            if let records = try? backends.loadMCPs(homeDirectory),
               let match = records.first(where: { $0.name == trimmedServer })
                   ?? records.first(where: { $0.name.caseInsensitiveCompare(trimmedServer) == .orderedSame }) {
                let configured = MCPHarness.allCases.filter {
                    let state = match.harnessStates[$0] ?? .notConfigured
                    return state != .notConfigured
                }
                targetHarnesses = configured.isEmpty ? MCPHarness.allCases : configured
            } else {
                targetHarnesses = MCPHarness.allCases
            }
        }

        return try backends.toggleMCP(homeDirectory, trimmedServer, targetHarnesses, enabled)
    }

    // MARK: - Mounted Vault Control

    public func listVaults(
        backends: RuneControlBackends = .default
    ) throws -> [MountedVaultSummaryDTO] {
        try backends.listMountedVaults(vaultURL, homeDirectory)
    }

    public func syncVault(
        idOrName: String? = nil,
        backends: RuneControlBackends = .default
    ) throws -> [VaultSyncResultDTO] {
        let trimmed = idOrName?.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedTarget = (trimmed?.isEmpty == false) ? trimmed : nil
        return try backends.syncMountedVault(vaultURL, homeDirectory, normalizedTarget)
    }

    // MARK: - Setup Bundle Export

    public func exportProfilePack(
        nameOrID: String,
        outputURL: URL,
        folderFilter: String? = nil,
        includeMCP: Bool = true,
        backends: RuneControlBackends = .default
    ) throws -> PackExportResultDTO {
        let profiles = try controlVaultStore.loadProfilesStrict()
        let profile = try resolveProfile(nameOrID, in: profiles)
        let skills = try controlSkillStore.loadSkills()
        let allPrompts = try controlVaultStore.loadPrompts()

        let normalizedFolder = folderFilter?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let activeFilter = (normalizedFolder?.isEmpty == false) ? normalizedFolder : nil

        let filteredPrompts: [PromptItem]
        if let activeFilter {
            let prefix = activeFilter.lowercased() + "/"
            filteredPrompts = allPrompts.filter { prompt in
                prompt.folder.caseInsensitiveCompare(activeFilter) == .orderedSame
                    || prompt.folder.lowercased().hasPrefix(prefix)
            }
        } else {
            filteredPrompts = allPrompts
        }

        let mcpServers: [MCPServerRecord] = includeMCP
            ? ((try? backends.loadMCPs(homeDirectory)) ?? [])
            : []

        let request = RuneControlBackends.SetupBundleExportRequest(
            profile: profile,
            skills: skills,
            prompts: filteredPrompts,
            mcpServers: mcpServers,
            includeMCP: includeMCP,
            folderFilter: activeFilter
        )
        let bundle = try backends.exportSetupBundle(request)
        let data = try PromptPackCodec.encode(bundle)

        let standardizedOutput = outputURL.standardizedFileURL
        try FileManager.default.createDirectory(
            at: standardizedOutput.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: standardizedOutput, options: .atomic)

        return PackExportResultDTO(
            profileID: profile.id,
            profileName: profile.name,
            outputPath: standardizedOutput.path,
            bundleVersion: bundle.version,
            skillCount: bundle.skills.count,
            promptCount: bundle.prompts.count,
            mcpServerCount: bundle.mcpServers.count,
            byteCount: data.count
        )
    }

    // MARK: - Resolution & Mapping Helpers

    private func resolveProfile(_ nameOrID: String, in profiles: [SkillProfile]) throws -> SkillProfile {
        let trimmed = nameOrID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw RuneControlError.profileNotFound(nameOrID)
        }

        // 1. Exact ID match
        if let exactID = profiles.first(where: { $0.id == trimmed }) {
            return exactID
        }

        // 2. Case-insensitive exact name match
        let exactNameMatches = profiles.filter {
            $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
        }
        if exactNameMatches.count == 1 {
            return exactNameMatches[0]
        }
        if exactNameMatches.count > 1 {
            throw RuneControlError.ambiguousProfile(
                query: trimmed,
                matches: exactNameMatches.map { "\($0.name) (\($0.id))" }.sorted()
            )
        }

        // 3. Unique case-insensitive prefix match (name or ID)
        let lowered = trimmed.lowercased()
        let prefixMatches = profiles.filter {
            $0.name.lowercased().hasPrefix(lowered) || $0.id.lowercased().hasPrefix(lowered)
        }
        if prefixMatches.count == 1 {
            return prefixMatches[0]
        }
        if prefixMatches.count > 1 {
            throw RuneControlError.ambiguousProfile(
                query: trimmed,
                matches: prefixMatches.map(\.name).sorted()
            )
        }

        throw RuneControlError.profileNotFound(trimmed)
    }

    private func resolveSkill(_ slugOrName: String, in skills: [Skill]) throws -> Skill {
        let trimmed = slugOrName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw RuneControlError.skillNotFound(slugOrName)
        }

        if let exactSlug = skills.first(where: { $0.folderName == trimmed }) {
            return exactSlug
        }
        if let exactName = skills.first(where: { $0.name == trimmed }) {
            return exactName
        }
        if let ciSlug = skills.first(where: { $0.folderName.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return ciSlug
        }
        if let ciName = skills.first(where: { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return ciName
        }

        throw RuneControlError.skillNotFound(trimmed)
    }

    private func summarizeProfile(
        _ profile: SkillProfile,
        skills: [Skill],
        mcpServers: [MCPServerRecord]
    ) -> ProfileSummaryDTO {
        var onCount = 0
        var limitedCount = 0
        var offCount = 0
        for mode in profile.modes.values {
            switch mode {
            case .on:
                onCount += 1
            case .nameOnly, .userInvocableOnly:
                limitedCount += 1
            case .off:
                offCount += 1
            }
        }
        return ProfileSummaryDTO(
            id: profile.id,
            name: profile.name,
            isActive: profile.matches(skills: skills, mcpServers: mcpServers),
            skillCount: profile.modes.count,
            onSkillCount: onCount,
            limitedSkillCount: limitedCount,
            offSkillCount: offCount,
            defaultUnlistedMode: profile.defaultUnlistedMode.rawValue,
            includesMCP: profile.mcpStates != nil,
            mcpServerCount: profile.mcpStates?.count ?? 0,
            updatedAt: profile.updatedAt
        )
    }

    private func detailProfile(
        _ profile: SkillProfile,
        skills: [Skill],
        mcpServers: [MCPServerRecord]
    ) -> ProfileDetailDTO {
        var modeStrings: [String: String] = [:]
        modeStrings.reserveCapacity(profile.modes.count)
        for (skillName, mode) in profile.modes {
            modeStrings[skillName] = mode.rawValue
        }
        return ProfileDetailDTO(
            id: profile.id,
            name: profile.name,
            isActive: profile.matches(skills: skills, mcpServers: mcpServers),
            modes: modeStrings,
            defaultUnlistedMode: profile.defaultUnlistedMode.rawValue,
            includesMCP: profile.mcpStates != nil,
            mcpStates: profile.mcpStates,
            updatedAt: profile.updatedAt
        )
    }
}
