import Foundation
import RuneCore

extension AppModel {
    private var usageTrackerStore: UsageTrackerStore {
        UsageTrackerStore(vaultStore: vaultStore)
    }

    // MARK: - Derived Organization Collections

    var allTagSummaries: [TagSummary] {
        let rev = promptsRevision
        if let cached = derivedCache.allTagSummaries, cached.promptsRev == rev {
            return cached.value
        }
        let summaries = vaultStore.buildTagSummaries(prompts: prompts)
        derivedCache.allTagSummaries = (rev, summaries)
        return summaries
    }

    var allFolderPaths: [String] {
        let fRev = folderTreeRevision
        let pRev = promptsRevision
        if let cached = derivedCache.allFolderPaths,
           cached.folderTreeRev == fRev,
           cached.promptsRev == pRev {
            return cached.value
        }
        let paths: [String]
        if !vaultFolderTree.isEmpty {
            var collected: [String] = []
            func collect(_ nodes: [VaultFolderNode]) {
                for node in nodes {
                    collected.append(node.fullPath)
                    collect(node.children)
                }
            }
            collect(vaultFolderTree)
            paths = collected
        } else {
            paths = vaultStore.allFolderPaths(prompts: prompts)
        }
        derivedCache.allFolderPaths = (fRev, pRev, paths)
        return paths
    }

    var sortedFilteredPrompts: [PromptItem] {
        let key = AppModelDerivedCache.SortedPromptsKey(
            promptsRev: promptsRevision,
            mountedPromptsRev: mountedPromptsRevision,
            usageRev: usageRevision,
            section: section,
            query: searchQuery,
            sort: promptSortOrder
        )
        if let cached = derivedCache.sortedPrompts, cached.key == key {
            return cached.value
        }
        let result = promptsInSection(matching: searchQuery)
        derivedCache.sortedPrompts = (key, result)
        return result
    }

    private func promptsInSection(matching query: String) -> [PromptItem] {
        switch section {
        case .pinned:
            return SearchEngine.filterPrompts(
                prompts,
                query: query,
                favoritesOnly: true,
                sort: promptSortOrder,
                usage: usageRecords
            )
        case .folder(let folder):
            return SearchEngine.filterPrompts(
                prompts,
                query: query,
                folder: folder,
                sort: promptSortOrder,
                usage: usageRecords
            )
        case .tag(let tag):
            return SearchEngine.filterPrompts(
                prompts,
                query: query,
                tag: tag,
                sort: promptSortOrder,
                usage: usageRecords
            )
        case .mountedVault(let vaultID):
            return SearchEngine.filterPrompts(
                mountedPromptsByVaultID[vaultID] ?? [],
                query: query,
                sort: promptSortOrder,
                usage: usageRecords
            )
        case .prompts, .skills, .mcps:
            return SearchEngine.filterPrompts(
                prompts,
                query: query,
                sort: promptSortOrder,
                usage: usageRecords
            )
        }
    }

    /// Tags that can finish the `#tag` being typed, counted within what is already on screen.
    var tagSuggestions: [TagSummary] {
        let key = AppModelDerivedCache.TagSuggestionsKey(
            promptsRev: promptsRevision,
            mountedPromptsRev: mountedPromptsRevision,
            usageRev: usageRevision,
            section: section,
            query: searchQuery,
            sort: promptSortOrder
        )
        if let cached = derivedCache.tagSuggestions, cached.key == key {
            return cached.value
        }
        let query = PromptSearchQuery(searchQuery)
        let result: [TagSummary]
        if let partial = query.partialTag {
            let scope = promptsInSection(matching: query.droppingPartialTag)
            result = vaultStore.buildTagSummaries(prompts: scope).filter { tag in
                let name = PromptSearchQuery.normalize(tag.name)
                return name.hasPrefix(partial) && !query.tags.contains(name)
            }
        } else {
            result = []
        }
        derivedCache.tagSuggestions = (key, result)
        return result
    }

    var selectedPrompts: [PromptItem] {
        guard !selectedPromptIDs.isEmpty else { return [] }
        return sortedFilteredPrompts.filter { selectedPromptIDs.contains($0.id) }
    }

    var shouldSuppressDiskWatcher: Bool {
        Date() < suppressWatcherUntil
    }

    // MARK: - In-Memory Incremental Prompt Updates

    func upsertPromptInMemory(_ saved: PromptItem, replacingOldID oldID: String? = nil) {
        var next = prompts
        if let oldID, oldID != saved.id {
            next.removeAll { $0.id == oldID }
        }
        if let idx = next.firstIndex(where: { $0.id == saved.id }) {
            next[idx] = saved
        } else {
            next.append(saved)
        }
        next.sort {
            if $0.isFavorite != $1.isFavorite { return $0.isFavorite && !$1.isFavorite }
            return $0.updatedAt > $1.updatedAt
        }
        prompts = next
        if !saved.folder.isEmpty {
            cachedDiskFolders.insert(saved.folder)
        }
    }

    func removePromptInMemory(id: String) {
        prompts.removeAll { $0.id == id }
    }

    func removePromptsInMemory(ids: Set<String>) {
        guard !ids.isEmpty else { return }
        prompts.removeAll { ids.contains($0.id) }
    }

    // MARK: - Usage & Folder Tree Loading

    func loadUsageAndFoldersIfNeeded() {
        guard !hasLoadedUsageAndFolders else { return }
        loadUsageAndFolders()
    }

    func loadUsageAndFolders() {
        usageRecords = usageTrackerStore.load()
        cachedDiskFolders = vaultStore.scanDiskFolders()
        vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts, diskFolders: cachedDiskFolders)
        hasLoadedUsageAndFolders = true
    }

    func refreshFolderTree() {
        cachedDiskFolders = vaultStore.scanDiskFolders()
        vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts, diskFolders: cachedDiskFolders)
    }

    func refreshFolderTreeInMemory() {
        vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts, diskFolders: cachedDiskFolders)
    }

    func recordPromptUsage(_ promptID: String) {
        let updated = usageTrackerStore.recordUsage(for: promptID, in: usageRecords)
        usageRecords = updated
        let store = usageTrackerStore
        Task.detached(priority: .utility) {
            try? store.save(updated)
        }
    }

    func toggleFolderCollapsed(_ fullPath: String) {
        if collapsedFolders.contains(fullPath) {
            collapsedFolders.remove(fullPath)
        } else {
            collapsedFolders.insert(fullPath)
        }
    }

    // MARK: - Folder CRUD

    func createFolder(path: String) {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        markInternalWrite()
        do {
            let createdPath = try vaultStore.createFolder(relativePath: trimmed)
            isFoldersSectionCollapsed = false
            expandAncestors(of: createdPath)
            cachedDiskFolders.insert(createdPath)
            refreshFolderTreeInMemory()
            section = .folder(createdPath)
            focus = nil
            showToast("Created folder “\(createdPath)”")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func renameFolder(from oldPath: String, to newPath: String) {
        let trimmedNew = newPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedNew.isEmpty else { return }

        let normalizedOld = sanitizeRelativeFolderPath(oldPath)
        let normalizedNew = sanitizeRelativeFolderPath(trimmedNew)
        guard !normalizedOld.isEmpty, !normalizedNew.isEmpty, normalizedOld != normalizedNew else { return }

        markInternalWrite()
        do {
            let remap = try vaultStore.renameFolder(from: normalizedOld, to: normalizedNew)

            let migratedUsage = usageTrackerStore.migrateFolderPrefix(
                from: normalizedOld,
                to: normalizedNew,
                in: usageRecords
            )
            if migratedUsage != usageRecords {
                usageRecords = migratedUsage
                try? usageTrackerStore.save(migratedUsage)
            }

            migrateVariableStateForFolder(from: normalizedOld, to: normalizedNew)
            migrateDestinationsForFolderRename(from: normalizedOld, to: normalizedNew)

            for (oldID, newID) in remap {
                if let activePreset = activePresetIDByPromptID.removeValue(forKey: oldID) {
                    activePresetIDByPromptID[newID] = activePreset
                }
                if selectedPromptIDs.remove(oldID) != nil {
                    selectedPromptIDs.insert(newID)
                }
                if focus == .prompt(oldID) {
                    focus = .prompt(newID)
                }
            }

            if case .folder(let activeFolder) = section {
                if activeFolder == normalizedOld {
                    section = .folder(normalizedNew)
                } else if activeFolder.hasPrefix(normalizedOld + "/") {
                    let suffix = String(activeFolder.dropFirst(normalizedOld.count + 1))
                    section = .folder("\(normalizedNew)/\(suffix)")
                }
            }

            var updatedCollapsed = Set<String>()
            for collapsed in collapsedFolders {
                if collapsed == normalizedOld {
                    updatedCollapsed.insert(normalizedNew)
                } else if collapsed.hasPrefix(normalizedOld + "/") {
                    let suffix = String(collapsed.dropFirst(normalizedOld.count + 1))
                    updatedCollapsed.insert("\(normalizedNew)/\(suffix)")
                } else {
                    updatedCollapsed.insert(collapsed)
                }
            }
            collapsedFolders = updatedCollapsed

            prompts = try vaultStore.loadPrompts()
            refreshFolderTree()
            let displayName = (normalizedNew as NSString).lastPathComponent
            showToast("Renamed folder to “\(displayName)”")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func deleteFolder(path: String) {
        let normalized = sanitizeRelativeFolderPath(path)
        guard !normalized.isEmpty else { return }

        markInternalWrite()
        do {
            try vaultStore.deleteFolder(relativePath: normalized)
            prompts = try vaultStore.loadPrompts()
            refreshFolderTree()
            removeDestinationsForDeletedFolder(normalized)

            let validIDs = Set(prompts.map(\.id))
            selectedPromptIDs = selectedPromptIDs.intersection(validIDs)
            if case .prompt(let id) = focus, !validIDs.contains(id) {
                focus = nil
            }
            collapsedFolders = collapsedFolders.filter {
                $0 != normalized && !$0.hasPrefix(normalized + "/")
            }
            if case .folder(let activeFolder) = section,
               activeFolder == normalized || activeFolder.hasPrefix(normalized + "/") {
                section = .prompts
            }
            let displayName = (normalized as NSString).lastPathComponent
            showToast("Moved “\(displayName)” to Trash")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Duplicate & Move

    func duplicatePrompt(_ prompt: PromptItem) {
        markInternalWrite()
        do {
            let duplicated = try vaultStore.duplicatePrompt(prompt)
            upsertPromptInMemory(duplicated)
            refreshFolderTreeInMemory()
            showToast("Duplicated as “\(duplicated.title)”")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func movePrompt(_ promptID: String, toFolder targetFolder: String) {
        guard let prompt = promptByID[promptID] else { return }
        let cleanTarget = sanitizeRelativeFolderPath(targetFolder)
        guard prompt.folder != cleanTarget else { return }

        markInternalWrite()
        do {
            var moved = prompt
            moved.folder = cleanTarget
            let saved = try vaultStore.savePrompt(moved)

            if saved.id != prompt.id {
                let migratedUsage = usageTrackerStore.migrateID(
                    from: prompt.id,
                    to: saved.id,
                    in: usageRecords
                )
                if migratedUsage != usageRecords {
                    usageRecords = migratedUsage
                    try? usageTrackerStore.save(migratedUsage)
                }
                migrateVariableState(from: prompt.id, to: saved.id)
                if selectedPromptIDs.remove(prompt.id) != nil {
                    selectedPromptIDs.insert(saved.id)
                }
                if focus == .prompt(prompt.id) {
                    focus = .prompt(saved.id)
                }
            }

            upsertPromptInMemory(saved, replacingOldID: prompt.id)
            refreshFolderTreeInMemory()
            let destLabel = cleanTarget.isEmpty ? "Vault Root" : cleanTarget
            showToast("Moved “\(saved.title)” to \(destLabel)")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Batch Selection & Actions

    func togglePromptSelection(_ promptID: String) {
        if selectedPromptIDs.contains(promptID) {
            selectedPromptIDs.remove(promptID)
        } else {
            selectedPromptIDs.insert(promptID)
        }
    }

    func clearPromptSelection() {
        selectedPromptIDs.removeAll()
        isSelectingPrompts = false
    }

    func batchMoveSelectedPrompts(toFolder targetFolder: String) {
        let targets = selectedPrompts.filter { !$0.isFromMountedVault && !$0.isReadOnly }
        guard !targets.isEmpty else { return }

        let cleanTarget = sanitizeRelativeFolderPath(targetFolder)
        markInternalWrite()
        do {
            let results = try vaultStore.batchMove(prompts: targets, toFolder: cleanTarget)
            var updatedUsage = usageRecords
            var usageChanged = false

            for (oldID, saved) in results where oldID != saved.id {
                let migrated = usageTrackerStore.migrateID(from: oldID, to: saved.id, in: updatedUsage)
                if migrated != updatedUsage {
                    updatedUsage = migrated
                    usageChanged = true
                }
                migrateVariableState(from: oldID, to: saved.id)
                if focus == .prompt(oldID) {
                    focus = .prompt(saved.id)
                }
            }

            if usageChanged {
                usageRecords = updatedUsage
                try? usageTrackerStore.save(updatedUsage)
            }

            if !cleanTarget.isEmpty {
                expandAncestors(of: cleanTarget)
                cachedDiskFolders.insert(cleanTarget)
            }
            var nextPrompts = prompts
            var indexByID = Dictionary(uniqueKeysWithValues: nextPrompts.enumerated().map { ($0.element.id, $0.offset) })
            for (oldID, saved) in results {
                if let idx = indexByID[oldID] {
                    nextPrompts[idx] = saved
                    indexByID.removeValue(forKey: oldID)
                    indexByID[saved.id] = idx
                }
            }
            nextPrompts.sort {
                if $0.isFavorite != $1.isFavorite { return $0.isFavorite && !$1.isFavorite }
                return $0.updatedAt > $1.updatedAt
            }
            prompts = nextPrompts
            refreshFolderTreeInMemory()
            clearPromptSelection()
            let destLabel = cleanTarget.isEmpty ? "Vault Root" : cleanTarget
            showToast("Moved \(targets.count) \(targets.count == 1 ? "prompt" : "prompts") to \(destLabel)")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func batchAddTagToSelectedPrompts(_ tag: String) {
        let cleaned = tag
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }

        let targets = selectedPrompts.filter { !$0.isFromMountedVault && !$0.isReadOnly }
        guard !targets.isEmpty else { return }

        markInternalWrite()
        do {
            let updatedList = try vaultStore.batchAddTag(cleaned, to: targets)
            let updatedByID = Dictionary(uniqueKeysWithValues: updatedList.map { ($0.id, $0) })
            prompts = prompts.map { updatedByID[$0.id] ?? $0 }.sorted {
                if $0.isFavorite != $1.isFavorite { return $0.isFavorite && !$1.isFavorite }
                return $0.updatedAt > $1.updatedAt
            }
            refreshFolderTreeInMemory()
            clearPromptSelection()
            showToast("Added #\(cleaned) to \(targets.count) \(targets.count == 1 ? "prompt" : "prompts")")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func batchDeleteSelectedPrompts() {
        let targets = selectedPrompts.filter { !$0.isFromMountedVault && !$0.isReadOnly }
        guard !targets.isEmpty else { return }

        markInternalWrite()
        do {
            var deletedIDs = Set<String>()
            deletedIDs.reserveCapacity(targets.count)
            for prompt in targets {
                try vaultStore.deletePrompt(prompt)
                deletedIDs.insert(prompt.id)
                if focus == .prompt(prompt.id) {
                    focus = nil
                }
            }
            removePromptsInMemory(ids: deletedIDs)
            refreshFolderTreeInMemory()
            clearPromptSelection()
            showToast("Moved \(targets.count) \(targets.count == 1 ? "prompt" : "prompts") to Trash")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Live Disk Sync

    func markInternalWrite() {
        suppressWatcherUntil = Date().addingTimeInterval(0.7)
    }

    func handleExternalDiskChange(_ scope: WatchChangeScope) {
        guard !shouldSuppressDiskWatcher else { return }

        let vStore = vaultStore
        let uStore = usageTrackerStore
        let dStore = DestinationStore(vaultStore: vaultStore)
        let sStore = skillStore
        let mStore = mcpStore

        externalReloadTask?.cancel()
        externalReloadTask = Task { @MainActor [weak self] in
            guard let self else { return }

            struct ExternalReloadResult: Sendable {
                var vaultMissing: Bool = false
                var vaultError: String?
                var prompts: [PromptItem]?
                var profiles: [SkillProfile]?
                var usageRecords: [String: PromptUsageRecord]?
                var diskFolders: Set<String>?
                var folderTree: [VaultFolderNode]?
                var destinationPayload: DestinationStorePayload?
                var skills: [Skill]?
                var skillsError: String?
                var skillAudit: SkillAuditReport?
                var mcpServers: [MCPServerRecord]?
                var mcpError: String?
            }

            let loaded = await Task.detached(priority: .userInitiated) { () -> ExternalReloadResult in
                var res = ExternalReloadResult()

                if scope.contains(.vault) {
                    var isDir: ObjCBool = false
                    let vaultExists = FileManager.default.fileExists(atPath: vStore.vaultURL.path, isDirectory: &isDir) && isDir.boolValue
                    if !vaultExists {
                        res.vaultMissing = true
                    } else {
                        do {
                            let nextPrompts = try vStore.loadPrompts()
                            let nextProfiles = vStore.loadProfiles()
                            let nextUsage = uStore.load()
                            let nextDiskFolders = vStore.scanDiskFolders()
                            let nextTree = vStore.buildFolderTree(prompts: nextPrompts, diskFolders: nextDiskFolders)
                            let nextDestinations = dStore.load()
                            res.prompts = nextPrompts
                            res.profiles = nextProfiles
                            res.usageRecords = nextUsage
                            res.diskFolders = nextDiskFolders
                            res.folderTree = nextTree
                            res.destinationPayload = nextDestinations
                        } catch {
                            res.vaultError = error.localizedDescription
                        }
                    }
                }

                if scope.contains(.skills) {
                    do {
                        let nextSkills = try sStore.loadSkills()
                        res.skills = nextSkills
                        res.skillAudit = SkillHealthAuditor.audit(skills: nextSkills, skillStore: sStore)
                    } catch {
                        res.skillsError = error.localizedDescription
                    }
                }

                if scope.contains(.mcp) {
                    do {
                        res.mcpServers = try mStore.loadServers()
                    } catch {
                        res.mcpError = error.localizedDescription
                    }
                }

                return res
            }.value

            guard !Task.isCancelled else { return }

            if scope.contains(.vault) {
                if loaded.vaultMissing {
                    errorBannerMessage = "Your prompt vault “\(vaultStore.vaultURL.lastPathComponent)” is unavailable (it may have been moved or unmounted). Choose a vault folder in Settings."
                } else if let err = loaded.vaultError {
                    errorBannerMessage = err
                } else if let nextPrompts = loaded.prompts {
                    prompts = nextPrompts
                    if let nextProfiles = loaded.profiles { profiles = nextProfiles }
                    if let nextUsage = loaded.usageRecords { usageRecords = nextUsage }
                    if let nextDiskFolders = loaded.diskFolders { cachedDiskFolders = nextDiskFolders }
                    if let nextTree = loaded.folderTree { vaultFolderTree = nextTree }
                    if let nextDestinations = loaded.destinationPayload {
                        destinationPayload = nextDestinations
                    }
                    refreshInstalledHarnessesIfStale()

                    let validPrimaryIDs = Set(prompts.map(\.id))
                    let validAllPromptIDs = Set(allPrompts.map(\.id))
                    selectedPromptIDs = selectedPromptIDs.intersection(validPrimaryIDs)
                    if case .prompt(let id) = focus, !validAllPromptIDs.contains(id) {
                        focus = nil
                    }
                    if case .folder(let activeFolder) = section {
                        let validFolders = Set(allFolderPaths)
                        if !validFolders.contains(activeFolder) {
                            section = .prompts
                        }
                    }
                    if case .tag(let activeTag) = section {
                        let lowered = activeTag.lowercased()
                        if !allTagSummaries.contains(where: { $0.name.lowercased() == lowered }) {
                            section = .prompts
                        }
                    }
                    if let currentError = errorBannerMessage, currentError.contains("is unavailable (it may have been moved or unmounted)") {
                        errorBannerMessage = nil
                    }
                }
            }

            if scope.contains(.skills) {
                if let err = loaded.skillsError {
                    errorBannerMessage = err
                } else if let nextSkills = loaded.skills {
                    skills = nextSkills
                    if let audit = loaded.skillAudit {
                        skillAuditReport = audit
                    }
                    if case .skill(let id) = focus, !skills.contains(where: { $0.id == id }) {
                        focus = nil
                    }
                }
            }

            if scope.contains(.mcp) {
                if let err = loaded.mcpError {
                    errorBannerMessage = err
                } else if let nextServers = loaded.mcpServers {
                    mcpServers = nextServers
                    if case .mcpServer(let id) = focus, !mcpServers.contains(where: { $0.id == id }) {
                        focus = nil
                    }
                }
            }

            if scope.contains(.mountedVaults) {
                loadMountedVaults()
            }
        }
    }

    // MARK: - Helpers

    private func sanitizeRelativeFolderPath(_ path: String) -> String {
        path
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }
            .joined(separator: "/")
    }

    private func expandAncestors(of fullPath: String) {
        var components = fullPath.split(separator: "/").map(String.init)
        guard components.count > 1 else { return }
        components.removeLast()
        var running = ""
        for segment in components {
            running = running.isEmpty ? segment : "\(running)/\(segment)"
            collapsedFolders.remove(running)
        }
    }
}
