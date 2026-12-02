import Foundation

public enum VaultFolderError: LocalizedError, Equatable, Sendable {
    case invalidFolderName(String)
    case folderAlreadyExists(String)
    case folderNotFound(String)
    case cannotMoveIntoSubfolder(from: String, to: String)

    public var errorDescription: String? {
        switch self {
        case .invalidFolderName(let path):
            return "“\(path)” is not a valid folder name."
        case .folderAlreadyExists(let path):
            return "A folder named “\(path)” already exists."
        case .folderNotFound(let path):
            return "Folder “\(path)” could not be found."
        case .cannotMoveIntoSubfolder(let from, let to):
            return "Cannot move “\(from)” inside its own subfolder “\(to)”."
        }
    }
}

extension PromptVaultStore {
    /// Returns the on-disk URL for a relative folder path inside the vault.
    public func folderURL(for relativePath: String) -> URL {
        let clean = normalizeFolderPath(relativePath)
        guard !clean.isEmpty else { return vaultURL }
        return vaultURL.appendingPathComponent(clean, isDirectory: true)
    }

    /// Scans all non-hidden subdirectories in `vaultURL` (including empty folders) and merges with
    /// prompt folder paths to build a sorted recursive tree with inclusive `promptCount`.
    public func buildFolderTree(prompts: [PromptItem]) -> [VaultFolderNode] {
        buildFolderTree(prompts: prompts, diskFolders: scanDiskFolders())
    }

    /// Scans all non-hidden subdirectories on disk under `vaultURL`.
    public func scanDiskFolders() -> Set<String> {
        scanDiskFolderPaths()
    }

    /// Builds a sorted recursive folder tree purely in memory from `prompts` and a pre-scanned set of disk folders.
    public func buildFolderTree(prompts: [PromptItem], diskFolders: Set<String>) -> [VaultFolderNode] {
        var folderPaths = diskFolders

        // Track inclusive prompt counts across every ancestor segment
        var inclusiveCounts: [String: Int] = [:]
        for prompt in prompts {
            let clean = normalizeFolderPath(prompt.folder)
            guard !clean.isEmpty else { continue }
            var running = ""
            for segment in clean.split(separator: "/").map(String.init) {
                running = running.isEmpty ? segment : "\(running)/\(segment)"
                folderPaths.insert(running)
                inclusiveCounts[running, default: 0] += 1
            }
        }

        // Group folder paths by parent path ("": top-level)
        var childrenByParent: [String: Set<String>] = [:]
        for path in folderPaths {
            let parts = path.split(separator: "/").map(String.init)
            var running = ""
            for (index, segment) in parts.enumerated() {
                let parent = running
                running = running.isEmpty ? segment : "\(running)/\(segment)"
                childrenByParent[parent, default: []].insert(running)
                if index == parts.count - 1 && childrenByParent[running] == nil {
                    childrenByParent[running] = []
                }
            }
        }

        func buildNodes(parent: String, depth: Int) -> [VaultFolderNode] {
            let childPaths = (childrenByParent[parent] ?? []).sorted { lhs, rhs in
                let lhsName = (lhs as NSString).lastPathComponent
                let rhsName = (rhs as NSString).lastPathComponent
                let cmp = lhsName.localizedCaseInsensitiveCompare(rhsName)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs < rhs
            }
            return childPaths.map { path in
                VaultFolderNode(
                    name: (path as NSString).lastPathComponent,
                    fullPath: path,
                    depth: depth,
                    promptCount: inclusiveCounts[path] ?? 0,
                    children: buildNodes(parent: path, depth: depth + 1)
                )
            }
        }

        return buildNodes(parent: "", depth: 0)
    }

    /// Flat sorted list of all folder paths (including empty nested folders) for folder pickers.
    public func allFolderPaths(prompts: [PromptItem]) -> [String] {
        var flat: [String] = []
        func visit(_ nodes: [VaultFolderNode]) {
            for node in nodes {
                flat.append(node.fullPath)
                visit(node.children)
            }
        }
        visit(buildFolderTree(prompts: prompts))
        return flat
    }

    /// Aggregates prompt tags case-insensitively, sorted by count descending then A–Z.
    public func buildTagSummaries(prompts: [PromptItem]) -> [TagSummary] {
        var countsByLower: [String: (displayName: String, count: Int)] = [:]

        for prompt in prompts {
            var seenInPrompt = Set<String>()
            for rawTag in prompt.tags {
                let cleaned = cleanTagName(rawTag)
                guard !cleaned.isEmpty else { continue }
                let key = cleaned.lowercased()
                guard seenInPrompt.insert(key).inserted else { continue }
                if var existing = countsByLower[key] {
                    existing.count += 1
                    countsByLower[key] = existing
                } else {
                    countsByLower[key] = (displayName: cleaned, count: 1)
                }
            }
        }

        return countsByLower.values
            .map { TagSummary(name: $0.displayName, count: $0.count) }
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
            }
    }

    /// Creates a folder (and any intermediate parent directories) inside the vault.
    @discardableResult
    public func createFolder(relativePath: String) throws -> String {
        let clean = normalizeFolderPath(relativePath)
        guard !clean.isEmpty else {
            throw VaultFolderError.invalidFolderName(relativePath)
        }
        let targetURL = vaultURL.appendingPathComponent(clean, isDirectory: true)
        guard isWithinVault(targetURL) else {
            throw VaultFolderError.invalidFolderName(relativePath)
        }
        try FileManager.default.createDirectory(at: targetURL, withIntermediateDirectories: true)
        return clean
    }

    /// Renames or moves a folder atomically if the target does not already exist.
    /// Returns a mapping of `[oldPromptID: newPromptID]` for every Markdown prompt inside the folder.
    @discardableResult
    public func renameFolder(from oldPath: String, to newPath: String) throws -> [String: String] {
        let fm = FileManager.default
        let oldClean = normalizeFolderPath(oldPath)
        let newClean = normalizeFolderPath(newPath)

        guard !oldClean.isEmpty else {
            throw VaultFolderError.invalidFolderName(oldPath)
        }
        guard !newClean.isEmpty else {
            throw VaultFolderError.invalidFolderName(newPath)
        }
        if oldClean == newClean {
            return [:]
        }
        if newClean.lowercased().hasPrefix(oldClean.lowercased() + "/") {
            throw VaultFolderError.cannotMoveIntoSubfolder(from: oldClean, to: newClean)
        }

        let oldURL = vaultURL.appendingPathComponent(oldClean, isDirectory: true)
        let newURL = vaultURL.appendingPathComponent(newClean, isDirectory: true)
        guard isWithinVault(oldURL), isWithinVault(newURL) else {
            throw VaultFolderError.invalidFolderName(newPath)
        }

        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: oldURL.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw VaultFolderError.folderNotFound(oldClean)
        }

        let isCaseOnlyRename = oldClean.lowercased() == newClean.lowercased()
        if !isCaseOnlyRename && fm.fileExists(atPath: newURL.path) {
            throw VaultFolderError.folderAlreadyExists(newClean)
        }

        // Collect all Markdown prompt relative paths prior to moving
        var remap: [String: String] = [:]
        let oldBasePath = resolvedStandardPath(for: oldURL)
        let oldFallbackPath = oldURL.standardizedFileURL.path
        if let enumerator = fm.enumerator(
            at: oldURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) {
            for case let fileURL as URL in enumerator {
                guard fileURL.pathExtension.lowercased() == "md" else { continue }
                let subPath = relativePath(of: fileURL, underResolvedBase: oldBasePath, fallbackBase: oldFallbackPath)
                guard !subPath.isEmpty else { continue }
                remap["\(oldClean)/\(subPath)"] = "\(newClean)/\(subPath)"
            }
        }

        let newParent = newURL.deletingLastPathComponent()
        try fm.createDirectory(at: newParent, withIntermediateDirectories: true)

        if isCaseOnlyRename {
            let tempURL = oldURL
                .deletingLastPathComponent()
                .appendingPathComponent(".rune-rename-\(UUID().uuidString)", isDirectory: true)
            try fm.moveItem(at: oldURL, to: tempURL)
            do {
                try fm.moveItem(at: tempURL, to: newURL)
            } catch {
                try? fm.moveItem(at: tempURL, to: oldURL)
                throw error
            }
        } else {
            try fm.moveItem(at: oldURL, to: newURL)
        }

        PromptFileReadCache.shared.invalidate(vaultKey: resolvedStandardPath(for: vaultURL))
        return remap
    }

    /// Moves a folder to macOS Trash (falling back to `removeItem` on volumes without Trash).
    public func deleteFolder(relativePath: String) throws {
        let fm = FileManager.default
        let clean = normalizeFolderPath(relativePath)
        guard !clean.isEmpty else {
            throw VaultFolderError.invalidFolderName(relativePath)
        }
        let targetURL = vaultURL.appendingPathComponent(clean, isDirectory: true)
        guard isWithinVault(targetURL) else {
            throw VaultFolderError.invalidFolderName(relativePath)
        }
        guard fm.fileExists(atPath: targetURL.path) else { return }

        PromptFileReadCache.shared.invalidate(vaultKey: resolvedStandardPath(for: vaultURL))
        #if os(macOS)
        do {
            try fm.trashItem(at: targetURL, resultingItemURL: nil)
            return
        } catch let error as CocoaError where error.code == .featureUnsupported {
            // Fall through only on volumes without Trash
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFeatureUnsupportedError {
            // Same fallback via NSError bridge
        }
        #endif
        try fm.removeItem(at: targetURL)
    }

    /// Clones a prompt as `"<Title> Copy"` in the same folder, preserving tags, extra frontmatter,
    /// and body while resetting `isFavorite` to `false`.
    @discardableResult
    public func duplicatePrompt(_ prompt: PromptItem) throws -> PromptItem {
        let trimmedTitle = prompt.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseTitle = trimmedTitle.isEmpty ? "Untitled Prompt" : trimmedTitle
        return try createPrompt(
            title: "\(baseTitle) Copy",
            folder: prompt.folder,
            tags: prompt.tags,
            isFavorite: false,
            extraFrontmatter: prompt.extraFrontmatter,
            body: prompt.body
        )
    }

    /// Moves a batch of prompts into `toFolder` (use `""` for Vault Root), returning `(oldID, saved)` pairs.
    @discardableResult
    public func batchMove(
        prompts: [PromptItem],
        toFolder: String
    ) throws -> [(oldID: String, saved: PromptItem)] {
        let targetFolder = normalizeFolderPath(toFolder)
        if !targetFolder.isEmpty {
            _ = try createFolder(relativePath: targetFolder)
        }

        var results: [(oldID: String, saved: PromptItem)] = []
        results.reserveCapacity(prompts.count)

        for prompt in prompts {
            if normalizeFolderPath(prompt.folder) == targetFolder {
                results.append((oldID: prompt.id, saved: prompt))
                continue
            }
            var moved = prompt
            moved.folder = targetFolder
            let saved = try savePrompt(moved)
            results.append((oldID: prompt.id, saved: saved))
        }
        return results
    }

    /// Adds a tag to every prompt in `prompts` that does not already have it (case-insensitive).
    @discardableResult
    public func batchAddTag(_ tag: String, to prompts: [PromptItem]) throws -> [PromptItem] {
        let cleaned = cleanTagName(tag)
        guard !cleaned.isEmpty else { return prompts }
        let lowered = cleaned.lowercased()

        var results: [PromptItem] = []
        results.reserveCapacity(prompts.count)

        for prompt in prompts {
            let alreadyHasTag = prompt.tags.contains { cleanTagName($0).lowercased() == lowered }
            if alreadyHasTag {
                results.append(prompt)
                continue
            }
            var updated = prompt
            updated.tags.append(cleaned)
            let saved = try savePrompt(updated)
            results.append(saved)
        }
        return results
    }

    // MARK: - Private Helpers

    private func scanDiskFolderPaths() -> Set<String> {
        let fm = FileManager.default
        let resolvedVaultURL = vaultURL.resolvingSymlinksInPath().standardizedFileURL
        guard fm.fileExists(atPath: resolvedVaultURL.path) else { return [] }

        guard let enumerator = fm.enumerator(
            at: resolvedVaultURL,
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let resolvedVaultPath = resolvedVaultURL.path
        let standardVaultPath = vaultURL.standardizedFileURL.path
        var found = Set<String>()

        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey]),
                  values.isDirectory == true else {
                continue
            }
            let rel = relativePath(of: url, underResolvedBase: resolvedVaultPath, fallbackBase: standardVaultPath)
            let clean = normalizeFolderPath(rel)
            if !clean.isEmpty {
                found.insert(clean)
            }
        }
        return found
    }

    private func normalizeFolderPath(_ folder: String) -> String {
        folder
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }
            .joined(separator: "/")
    }

    private func cleanTagName(_ raw: String) -> String {
        raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func isWithinVault(_ candidateURL: URL) -> Bool {
        let vaultPath = resolvedStandardPath(for: vaultURL)
        let candidatePath = resolvedStandardPath(for: candidateURL)
        return candidatePath == vaultPath || candidatePath.hasPrefix(vaultPath + "/")
    }

    private func resolvedStandardPath(for url: URL) -> String {
        url.resolvingSymlinksInPath().standardizedFileURL.path
    }

    private func relativePath(of url: URL, underResolvedBase resolvedBase: String, fallbackBase: String) -> String {
        let resolvedPath = resolvedStandardPath(for: url)
        if resolvedPath.hasPrefix(resolvedBase + "/") {
            return String(resolvedPath.dropFirst(resolvedBase.count + 1))
        }
        let standardPath = url.standardizedFileURL.path
        if standardPath.hasPrefix(fallbackBase + "/") {
            return String(standardPath.dropFirst(fallbackBase.count + 1))
        }
        return ""
    }
}
