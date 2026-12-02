import Foundation
import RuneCore

extension AppModel {
    // MARK: - Stores & Derived Helpers

    var mountedVaultStore: MountedVaultStore {
        MountedVaultStore(vaultStore: vaultStore)
    }

    var allMountedPrompts: [PromptItem] {
        let mvRev = mountedVaultsRevision
        let mpRev = mountedPromptsRevision
        if let cached = derivedCache.allMountedPrompts,
           cached.mountedVaultsRev == mvRev,
           cached.mountedPromptsRev == mpRev {
            return cached.value
        }
        let combined = mountedVaults
            .filter(\.isEnabled)
            .flatMap { mountedPromptsByVaultID[$0.id] ?? [] }
            .sorted {
                if $0.isFavorite != $1.isFavorite { return $0.isFavorite && !$1.isFavorite }
                return $0.updatedAt > $1.updatedAt
            }
        derivedCache.allMountedPrompts = (mvRev, mpRev, combined)
        return combined
    }

    var mountedVaultByID: [String: MountedVault] {
        let rev = mountedVaultsRevision
        if let cached = derivedCache.mountedVaultByID, cached.rev == rev {
            return cached.value
        }
        let dict = Dictionary(mountedVaults.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        derivedCache.mountedVaultByID = (rev, dict)
        return dict
    }

    func prompts(forMountedVaultID vaultID: String) -> [PromptItem] {
        mountedPromptsByVaultID[vaultID] ?? []
    }

    func teamSkills(forMountedVaultID vaultID: String) -> [TeamSkillCandidate] {
        mountedTeamSkills.filter { $0.vaultID == vaultID }
    }

    func mountedVault(forID vaultID: String) -> MountedVault? {
        mountedVaultByID[vaultID]
    }

    func mountedVault(for prompt: PromptItem) -> MountedVault? {
        guard prompt.isFromMountedVault else { return nil }
        return mountedVault(forID: prompt.vaultID)
    }

    func syncState(forMountedVaultID vaultID: String) -> VaultSyncState {
        if let existing = vaultSyncStateByID[vaultID] {
            return existing
        }
        guard let vault = mountedVault(forID: vaultID) else {
            return .localOnly
        }
        return defaultSyncState(for: vault)
    }

    // MARK: - Loading

    func loadMountedVaults() {
        let payload = mountedVaultStore.load()
        mountedVaults = payload.vaults

        let fm = FileManager.default
        let loader = MultiVaultPromptLoader()

        var nextPromptsByID: [String: [PromptItem]] = [:]
        var nextTeamSkills: [TeamSkillCandidate] = []
        var nextSyncStates: [String: VaultSyncState] = [:]

        for vault in payload.vaults {
            let resolvedURL = vault.resolvedURL()
            var isDir: ObjCBool = false
            let existsOnDisk = fm.fileExists(atPath: resolvedURL.path, isDirectory: &isDir) && isDir.boolValue

            if !existsOnDisk {
                nextPromptsByID[vault.id] = []
                nextSyncStates[vault.id] = .missingOnDisk
                continue
            }

            if vault.isEnabled {
                nextPromptsByID[vault.id] = loader.loadPrompts(from: vault)
                if vault.includeTeamSkills {
                    nextTeamSkills.append(
                        contentsOf: loader.loadTeamSkills(
                            from: vault,
                            installedSkillStore: skillStore,
                            installedSkills: skills
                        )
                    )
                }
            } else {
                nextPromptsByID[vault.id] = []
            }

            if let existingState = vaultSyncStateByID[vault.id], existingState != .missingOnDisk {
                if existingState == .syncing {
                    nextSyncStates[vault.id] = .syncing
                } else if !vault.isGitBacked && existingState != .localOnly {
                    nextSyncStates[vault.id] = .localOnly
                } else {
                    nextSyncStates[vault.id] = existingState
                }
            } else {
                nextSyncStates[vault.id] = defaultSyncState(for: vault)
            }
        }

        mountedPromptsByVaultID = nextPromptsByID
        mountedTeamSkills = nextTeamSkills.sorted {
            if $0.vaultName.caseInsensitiveCompare($1.vaultName) != .orderedSame {
                return $0.vaultName.localizedCaseInsensitiveCompare($1.vaultName) == .orderedAscending
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
        vaultSyncStateByID = nextSyncStates

        // If the user was focused on a mounted prompt that no longer exists, drop focus cleanly.
        if case .prompt(let focusedID) = focus,
           focusedID.hasPrefix("vault:"),
           focusedPrompt == nil {
            focus = nil
        }
        if case .mountedVault(let activeVaultID) = section,
           !mountedVaults.contains(where: { $0.id == activeVaultID && $0.isEnabled }) {
            section = .prompts
        }
    }

    // MARK: - CRUD

    @discardableResult
    func addMountedVault(_ vault: MountedVault) -> MountedVault? {
        markInternalWrite()
        do {
            let saved = try mountedVaultStore.add(vault)
            loadMountedVaults()
            onWatcherInputsChanged?()
            showToast("Mounted “\(saved.name)”")
            return saved
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func updateMountedVault(_ vault: MountedVault) -> MountedVault? {
        markInternalWrite()
        do {
            let updated = try mountedVaultStore.update(vault)
            loadMountedVaults()
            onWatcherInputsChanged?()
            showToast("Updated “\(updated.name)”")
            return updated
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    func removeMountedVault(id: String) {
        markInternalWrite()
        do {
            let removed = try mountedVaultStore.remove(id: id)
            if case .prompt(let focusedID) = focus,
               focusedID.hasPrefix("vault:\(id)::") {
                focus = nil
            }
            if section == .mountedVault(id) {
                section = .prompts
            }
            loadMountedVaults()
            onWatcherInputsChanged?()
            if let removed {
                showToast("Unmounted “\(removed.name)”")
            }
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Git Sync

    func syncMountedVault(id: String, silentWhenUpToDate: Bool = false) async {
        guard let vault = mountedVault(forID: id) else { return }
        guard vaultSyncStateByID[id] != .syncing else { return }

        vaultSyncStateByID[id] = .syncing
        let repoURL = vault.resolvedURL()
        let service = GitVaultSyncService()

        do {
            let result = try await service.syncRepository(at: repoURL)
            let refreshedInfo = await Task.detached(priority: .utility) {
                service.inspectRepository(at: repoURL)
            }.value

            applySyncOutcome(
                result,
                repoInfo: refreshedInfo,
                forVaultID: id,
                silentWhenUpToDate: silentWhenUpToDate
            )
        } catch {
            vaultSyncStateByID[id] = .error
            persistSyncMetadata(
                forVaultID: id,
                lastSyncedAt: nil,
                lastSyncError: error.localizedDescription,
                repoInfo: nil
            )
            errorBannerMessage = "Sync failed for “\(vault.name)”: \(error.localizedDescription)"
        }
    }

    func syncAllAutoSyncVaults() async {
        let targets = mountedVaults.filter { $0.isEnabled && $0.autoSyncOnLaunch && $0.isGitBacked }
        guard !targets.isEmpty else { return }

        var updatedVaultCount = 0

        for vault in targets {
            let beforeSyncedAt = vault.lastSyncedAt
            let beforePrompts = mountedPromptsByVaultID[vault.id]
            await syncMountedVault(id: vault.id, silentWhenUpToDate: true)
            if let refreshed = mountedVault(forID: vault.id),
               vaultSyncStateByID[vault.id] == .upToDate,
               refreshed.lastSyncedAt != beforeSyncedAt,
               mountedPromptsByVaultID[vault.id] != beforePrompts {
                updatedVaultCount += 1
            }
        }

        if updatedVaultCount > 1 {
            showToast("Synced updates across \(updatedVaultCount) mounted vaults")
        }
    }

    // MARK: - Copy to Personal Vault & Install Team Skills

    @discardableResult
    func copyMountedPromptToPersonalVault(_ prompt: PromptItem) -> PromptItem? {
        let vaultName = mountedVault(for: prompt)?.name ?? prompt.vaultID
        markInternalWrite()
        do {
            let copied = try MultiVaultPromptLoader().copyPromptToPersonalVault(
                prompt,
                vaultName: vaultName,
                into: vaultStore
            )
            upsertPromptInMemory(copied)
            refreshFolderTreeInMemory()
            searchQuery = ""
            section = copied.folder.isEmpty ? .prompts : .folder(copied.folder)
            focus = .prompt(copied.id)
            showToast("Copied “\(copied.title)” to your vault")
            return copied
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func installTeamSkill(
        _ candidate: TeamSkillCandidate,
        runtimes: [AgentRuntime] = [.claude]
    ) -> Skill? {
        markInternalWrite()
        do {
            let installed = try MultiVaultPromptLoader().installTeamSkill(
                candidate,
                into: skillStore,
                runtimes: runtimes
            )
            skills = try skillStore.loadSkills()
            refreshSkillAudit()
            loadMountedVaults()
            onWatcherInputsChanged?()
            showToast("Installed “\(installed.name)” to My Skills")
            return installed
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    /// Saves edits to a prompt belonging to a writable (`.readWrite`) mounted vault without touching `.rune/`.
    @discardableResult
    func saveMountedPrompt(_ prompt: PromptItem, silent: Bool = false) -> PromptItem? {
        guard prompt.isFromMountedVault,
              !prompt.isReadOnly,
              let vault = mountedVault(forID: prompt.vaultID),
              vault.accessMode == .readWrite else {
            return nil
        }

        markInternalWrite()
        do {
            let secondaryStore = PromptVaultStore(vaultURL: vault.resolvedURL())
            let savedRaw = try secondaryStore.savePrompt(prompt)
            let namespaced = PromptItem(
                id: PromptItem.namespacedID(vaultID: vault.id, relativePath: savedRaw.relativePath),
                title: savedRaw.title,
                folder: savedRaw.folder,
                tags: savedRaw.tags,
                isFavorite: savedRaw.isFavorite,
                body: savedRaw.body,
                fileURL: savedRaw.fileURL,
                updatedAt: savedRaw.updatedAt,
                extraFrontmatter: savedRaw.extraFrontmatter,
                vaultID: vault.id,
                isReadOnly: false
            )
            var nextVaultPrompts = mountedPromptsByVaultID[vault.id] ?? []
            if namespaced.id != prompt.id {
                nextVaultPrompts.removeAll { $0.id == prompt.id }
            }
            if let idx = nextVaultPrompts.firstIndex(where: { $0.id == namespaced.id }) {
                nextVaultPrompts[idx] = namespaced
            } else {
                nextVaultPrompts.append(namespaced)
            }
            nextVaultPrompts.sort {
                if $0.isFavorite != $1.isFavorite { return $0.isFavorite && !$1.isFavorite }
                return $0.updatedAt > $1.updatedAt
            }
            mountedPromptsByVaultID[vault.id] = nextVaultPrompts
            if focus == .prompt(prompt.id) && namespaced.id != prompt.id {
                focus = .prompt(namespaced.id)
            }
            if !silent {
                showToast("Saved “\(namespaced.title)”")
            }
            return namespaced
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: - Private Helpers

    private func defaultSyncState(for vault: MountedVault) -> VaultSyncState {
        guard vault.isGitBacked else { return .localOnly }
        if vault.lastSyncError != nil { return .error }
        if vault.lastSyncedAt != nil { return .upToDate }
        return .idle
    }

    private func applySyncOutcome(
        _ result: GitSyncResult,
        repoInfo: GitRepoInfo,
        forVaultID vaultID: String,
        silentWhenUpToDate: Bool
    ) {
        let vaultName = mountedVault(forID: vaultID)?.name ?? vaultID
        vaultSyncStateByID[vaultID] = result.vaultSyncState

        let now = Date()
        switch result {
        case .updated(let commitsPulled):
            persistSyncMetadata(
                forVaultID: vaultID,
                lastSyncedAt: now,
                lastSyncError: nil,
                repoInfo: repoInfo
            )
            loadMountedVaults()
            showToast(
                "Pulled \(commitsPulled) \(commitsPulled == 1 ? "update" : "updates") for “\(vaultName)”"
            )

        case .alreadyUpToDate:
            persistSyncMetadata(
                forVaultID: vaultID,
                lastSyncedAt: now,
                lastSyncError: nil,
                repoInfo: repoInfo
            )
            loadMountedVaults()
            if !silentWhenUpToDate {
                showToast("“\(vaultName)” is up to date")
            }

        case .dirtyWorkingTree:
            persistSyncMetadata(
                forVaultID: vaultID,
                lastSyncedAt: nil,
                lastSyncError: result.errorMessage,
                repoInfo: repoInfo
            )
            showToast("“\(vaultName)” has local changes — skipped pull")

        case .divergedBranch:
            persistSyncMetadata(
                forVaultID: vaultID,
                lastSyncedAt: nil,
                lastSyncError: result.errorMessage,
                repoInfo: repoInfo
            )
            errorBannerMessage = "“\(vaultName)” has diverged from remote. Resolve it in Git before syncing."

        case .authFailed(let detail):
            persistSyncMetadata(
                forVaultID: vaultID,
                lastSyncedAt: nil,
                lastSyncError: detail,
                repoInfo: repoInfo
            )
            errorBannerMessage = "Authentication failed while syncing “\(vaultName)”: \(detail)"

        case .networkError(let detail):
            persistSyncMetadata(
                forVaultID: vaultID,
                lastSyncedAt: nil,
                lastSyncError: detail,
                repoInfo: repoInfo
            )
            errorBannerMessage = "Could not sync “\(vaultName)”: \(detail)"

        case .missingOnDisk:
            persistSyncMetadata(
                forVaultID: vaultID,
                lastSyncedAt: nil,
                lastSyncError: result.errorMessage,
                repoInfo: nil
            )
            loadMountedVaults()
            errorBannerMessage = "Vault folder for “\(vaultName)” was not found on this Mac."

        case .localOnly:
            persistSyncMetadata(
                forVaultID: vaultID,
                lastSyncedAt: nil,
                lastSyncError: nil,
                repoInfo: repoInfo
            )
            loadMountedVaults()
            if !silentWhenUpToDate {
                showToast("“\(vaultName)” is a local folder (no Git remote)")
            }

        case .unsupportedPlatform:
            errorBannerMessage = result.errorMessage
        }
    }

    private func persistSyncMetadata(
        forVaultID vaultID: String,
        lastSyncedAt: Date?,
        lastSyncError: String?,
        repoInfo: GitRepoInfo?
    ) {
        guard var vault = mountedVault(forID: vaultID) else { return }
        if let lastSyncedAt {
            vault.lastSyncedAt = lastSyncedAt
        }
        vault.lastSyncError = lastSyncError
        if let repoInfo, repoInfo.isGitRepository {
            if let branch = repoInfo.branch {
                vault.gitBranch = branch
            }
            if let remote = repoInfo.remoteURL {
                vault.gitRemoteURL = remote
            }
        }
        markInternalWrite()
        if let saved = try? mountedVaultStore.update(vault),
           let idx = mountedVaults.firstIndex(where: { $0.id == saved.id }) {
            mountedVaults[idx] = saved
        }
    }
}
