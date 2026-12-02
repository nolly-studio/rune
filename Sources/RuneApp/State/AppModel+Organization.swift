import Foundation
import RuneCore

extension AppModel {
    private var usageTrackerStore: UsageTrackerStore {
        UsageTrackerStore(vaultStore: vaultStore)
    }

    // MARK: - Derived Organization Collections

    var allTagSummaries: [TagSummary] {
        vaultStore.buildTagSummaries(prompts: prompts)
    }

    var allFolderPaths: [String] {
        if !vaultFolderTree.isEmpty {
            var paths: [String] = []
            func collect(_ nodes: [VaultFolderNode]) {
                for node in nodes {
                    paths.append(node.fullPath)
                    collect(node.children)
                }
            }
            collect(vaultFolderTree)
            return paths
        }
        return vaultStore.allFolderPaths(prompts: prompts)
    }

    var sortedFilteredPrompts: [PromptItem] {
        promptsInSection(matching: searchQuery)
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
        let query = PromptSearchQuery(searchQuery)
        guard let partial = query.partialTag else { return [] }
        let scope = promptsInSection(matching: query.droppingPartialTag)
        return vaultStore.buildTagSummaries(prompts: scope).filter { tag in
            let name = PromptSearchQuery.normalize(tag.name)
            return name.hasPrefix(partial) && !query.tags.contains(name)
        }
    }

    var selectedPrompts: [PromptItem] {
        sortedFilteredPrompts.filter { selectedPromptIDs.contains($0.id) }
    }

    var shouldSuppressDiskWatcher: Bool {
        Date() < suppressWatcherUntil
    }

    // MARK: - Usage & Folder Tree Loading

    func loadUsageAndFolders() {
        usageRecords = usageTrackerStore.load()
        vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
    }

    func refreshFolderTree() {
        vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
    }

    func recordPromptUsage(_ promptID: String) {
        let updated = usageTrackerStore.recordUsage(for: promptID, in: usageRecords)
        usageRecords = updated
        do {
            try usageTrackerStore.save(updated)
        } catch {
            errorBannerMessage = error.localizedDescription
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
            vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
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
            vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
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
            vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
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
            prompts = try vaultStore.loadPrompts()
            vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
            showToast("Duplicated as “\(duplicated.title)”")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func movePrompt(_ promptID: String, toFolder targetFolder: String) {
        guard let prompt = prompts.first(where: { $0.id == promptID }) else { return }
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

            prompts = try vaultStore.loadPrompts()
            vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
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
            }
            prompts = try vaultStore.loadPrompts()
            vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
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
            _ = try vaultStore.batchAddTag(cleaned, to: targets)
            prompts = try vaultStore.loadPrompts()
            vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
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
            for prompt in targets {
                try vaultStore.deletePrompt(prompt)
                if focus == .prompt(prompt.id) {
                    focus = nil
                }
            }
            prompts = try vaultStore.loadPrompts()
            vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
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

        if scope.contains(.vault) {
            var isDir: ObjCBool = false
            let vaultExists = FileManager.default.fileExists(atPath: vaultStore.vaultURL.path, isDirectory: &isDir) && isDir.boolValue
            if !vaultExists {
                errorBannerMessage = "Your prompt vault “\(vaultStore.vaultURL.lastPathComponent)” is unavailable (it may have been moved or unmounted). Choose a vault folder in Settings."
            } else {
                do {
                    prompts = try vaultStore.loadPrompts()
                    profiles = vaultStore.loadProfiles()
                    usageRecords = usageTrackerStore.load()
                    vaultFolderTree = vaultStore.buildFolderTree(prompts: prompts)
                    loadDestinationsAndRefreshHarnesses()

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
                } catch {
                    errorBannerMessage = error.localizedDescription
                }
            }
        }

        if scope.contains(.skills) {
            do {
                skills = try skillStore.loadSkills()
                refreshSkillAudit()
                if case .skill(let id) = focus, !skills.contains(where: { $0.id == id }) {
                    focus = nil
                }
            } catch {
                errorBannerMessage = error.localizedDescription
            }
        }

        if scope.contains(.mcp) {
            reloadMCPServers()
        }

        if scope.contains(.mountedVaults) {
            loadMountedVaults()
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
