import Foundation
import os

struct CachedPromptEntry: Sendable {
    let mtime: TimeInterval
    let fileSize: Int
    let inode: Int
    let item: PromptItem
}

/// Thread-safe incremental file cache keyed by `(vaultPath -> [filePath: CachedPromptEntry])`.
/// Reuses parsed `PromptItem`s (and their warm `_derived` caches!) whenever `(mtime, fileSize, inode)` match.
final class PromptFileReadCache: @unchecked Sendable {
    static let shared = PromptFileReadCache()

    private let lock = OSAllocatedUnfairLock()
    private var vaults: [String: [String: CachedPromptEntry]] = [:]

    func cachedItem(vaultKey: String, path: String, mtime: TimeInterval, fileSize: Int, inode: Int) -> PromptItem? {
        lock.withLock {
            guard let entry = vaults[vaultKey]?[path],
                  entry.mtime == mtime,
                  entry.fileSize == fileSize,
                  entry.inode == inode else {
                return nil
            }
            return entry.item
        }
    }

    func replaceVault(vaultKey: String, entries: [String: CachedPromptEntry]) {
        lock.withLock {
            vaults[vaultKey] = entries
        }
    }

    func invalidate(vaultKey: String) {
        lock.withLock {
            _ = vaults.removeValue(forKey: vaultKey)
        }
    }

    func invalidatePath(vaultKey: String, path: String) {
        lock.withLock {
            _ = vaults[vaultKey]?.removeValue(forKey: path)
        }
    }
}

public struct PromptVaultStore: Sendable {
    public let vaultURL: URL

    public init(vaultURL: URL) {
        self.vaultURL = vaultURL
    }

    public static func defaultVaultURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let iCloudRoot = homeDirectory
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        if FileManager.default.fileExists(atPath: iCloudRoot.path) {
            return iCloudRoot.appendingPathComponent("Rune", isDirectory: true)
        }
        return homeDirectory
            .appendingPathComponent("Documents/Rune", isDirectory: true)
    }

    public static func iCloudRuneVaultURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL? {
        let iCloudRoot = homeDirectory
            .appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        guard FileManager.default.fileExists(atPath: iCloudRoot.path) else { return nil }
        return iCloudRoot.appendingPathComponent("Rune", isDirectory: true)
    }

    public static func documentsRuneVaultURL(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory.appendingPathComponent("Documents/Rune", isDirectory: true)
    }

    public var runeMetadataDirectory: URL {
        vaultURL.appendingPathComponent(".rune", isDirectory: true)
    }

    public var profilesFileURL: URL {
        runeMetadataDirectory.appendingPathComponent("profiles.json", isDirectory: false)
    }

    public var usageFileURL: URL {
        runeMetadataDirectory.appendingPathComponent("usage.json", isDirectory: false)
    }

    public var variableStateFileURL: URL {
        runeMetadataDirectory.appendingPathComponent("variable-state.json", isDirectory: false)
    }

    public var destinationsFileURL: URL {
        runeMetadataDirectory.appendingPathComponent("destinations.json", isDirectory: false)
    }

    /// Ensures the vault folder exists. Seeds starter prompts ONLY if the vault has zero `.md` files and `seedIfEmpty` is true.
    public func ensureVaultReady(seedIfEmpty: Bool = true) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: vaultURL, withIntermediateDirectories: true)
        try fm.createDirectory(at: runeMetadataDirectory, withIntermediateDirectories: true)

        if seedIfEmpty {
            let existing = try loadPrompts()
            if existing.isEmpty {
                try seedStarterPrompts()
            }
        }
    }

    public func loadPrompts() throws -> [PromptItem] {
        let fm = FileManager.default
        let resolvedVaultURL = vaultURL.resolvingSymlinksInPath().standardizedFileURL
        guard fm.fileExists(atPath: resolvedVaultURL.path) else { return [] }

        let keys: [URLResourceKey] = [
            .isDirectoryKey,
            .isSymbolicLinkKey,
            .contentModificationDateKey,
            .fileSizeKey,
            .fileResourceIdentifierKey
        ]
        guard let enumerator = fm.enumerator(
            at: resolvedVaultURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let canonicalVaultPath = resolvedVaultURL.path
        let canonicalVaultPrefix = canonicalVaultPath + "/"
        var prompts: [PromptItem] = []
        var nextCacheEntries: [String: CachedPromptEntry] = [:]

        for case let fileURL as URL in enumerator {
            guard fileURL.pathExtension.lowercased() == "md" else { continue }
            let values = try? fileURL.resourceValues(forKeys: Set(keys))
            if values?.isDirectory == true { continue }

            let isSymlink = values?.isSymbolicLink == true
            let standardPath = isSymlink
                ? fileURL.resolvingSymlinksInPath().standardizedFileURL.path
                : fileURL.standardizedFileURL.path

            let modDate = values?.contentModificationDate ?? Date()
            let mtime = modDate.timeIntervalSinceReferenceDate
            let fileSize = values?.fileSize ?? -1
            let inode = (values?.fileResourceIdentifier as? NSObject)?.hash ?? 0

            if let cached = PromptFileReadCache.shared.cachedItem(
                vaultKey: canonicalVaultPath,
                path: standardPath,
                mtime: mtime,
                fileSize: fileSize,
                inode: inode
            ) {
                prompts.append(cached)
                nextCacheEntries[standardPath] = CachedPromptEntry(
                    mtime: mtime,
                    fileSize: fileSize,
                    inode: inode,
                    item: cached
                )
                continue
            }

            guard let raw = try? String(contentsOf: fileURL, encoding: .utf8) else { continue }

            let relativePath: String
            if standardPath.hasPrefix(canonicalVaultPrefix) {
                relativePath = String(standardPath.dropFirst(canonicalVaultPrefix.count))
            } else {
                relativePath = fileURL.lastPathComponent
            }

            let folder = (relativePath as NSString).deletingLastPathComponent
            let parsed = FrontmatterParser.parse(raw)

            let defaultTitle = fileURL
                .deletingPathExtension()
                .lastPathComponent
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")

            let title = (parsed.fields["title"]?.trimmingCharacters(in: .whitespacesAndNewlines))
                .flatMap { $0.isEmpty ? nil : $0 } ?? defaultTitle

            let tags = parsed.lists["tags"] ?? parsed.fields["tags"]?
                .split(separator: ",")
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty } ?? []

            let isFavorite = (parsed.fields["favorite"]?.lowercased() == "true") ||
                (parsed.fields["pinned"]?.lowercased() == "true")

            var extra = parsed.fields
            extra.removeValue(forKey: "title")
            extra.removeValue(forKey: "tags")
            extra.removeValue(forKey: "favorite")
            extra.removeValue(forKey: "pinned")

            let item = PromptItem(
                id: relativePath,
                title: title,
                folder: folder == "." ? "" : folder,
                tags: tags,
                isFavorite: isFavorite,
                body: parsed.body,
                fileURL: fileURL,
                updatedAt: modDate,
                extraFrontmatter: extra
            )
            prompts.append(item)
            nextCacheEntries[standardPath] = CachedPromptEntry(
                mtime: mtime,
                fileSize: fileSize,
                inode: inode,
                item: item
            )
        }

        PromptFileReadCache.shared.replaceVault(vaultKey: canonicalVaultPath, entries: nextCacheEntries)

        return prompts.sorted {
            if $0.isFavorite != $1.isFavorite { return $0.isFavorite && !$1.isFavorite }
            return $0.updatedAt > $1.updatedAt
        }
    }

    @discardableResult
    public func createPrompt(
        title: String,
        folder: String = "",
        tags: [String] = [],
        isFavorite: Bool = false,
        extraFrontmatter: [String: String] = [:],
        body: String = ""
    ) throws -> PromptItem {
        let fm = FileManager.default
        let cleanFolder = sanitizeFolder(folder)
        let targetDir = cleanFolder.isEmpty
            ? vaultURL
            : vaultURL.appendingPathComponent(cleanFolder, isDirectory: true)
        guard isPathInsideVault(targetDir) else {
            throw VaultFolderError.invalidFolderName(folder)
        }
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let baseSlug = slugify(title.isEmpty ? "untitled-prompt" : title)
        var candidateURL = targetDir.appendingPathComponent("\(baseSlug).md")
        var counter = 2
        while fm.fileExists(atPath: candidateURL.path) {
            candidateURL = targetDir.appendingPathComponent("\(baseSlug)-\(counter).md")
            counter += 1
        }
        guard isPathInsideVault(candidateURL) else {
            throw VaultFolderError.invalidFolderName(folder)
        }

        let content = FrontmatterParser.serialize(
            title: title.isEmpty ? "Untitled Prompt" : title,
            tags: tags,
            isFavorite: isFavorite,
            extraFields: extraFrontmatter,
            body: body
        )
        try Data(content.utf8).write(to: candidateURL, options: .atomic)
        let vaultKey = vaultURL.resolvingSymlinksInPath().standardizedFileURL.path
        PromptFileReadCache.shared.invalidatePath(vaultKey: vaultKey, path: candidateURL.resolvingSymlinksInPath().standardizedFileURL.path)

        let relPath = cleanFolder.isEmpty
            ? candidateURL.lastPathComponent
            : "\(cleanFolder)/\(candidateURL.lastPathComponent)"

        return PromptItem(
            id: relPath,
            title: title.isEmpty ? "Untitled Prompt" : title,
            folder: cleanFolder,
            tags: tags,
            isFavorite: isFavorite,
            body: body,
            fileURL: candidateURL,
            updatedAt: Date(),
            extraFrontmatter: extraFrontmatter
        )
    }

    @discardableResult
    public func savePrompt(_ prompt: PromptItem) throws -> PromptItem {
        let fm = FileManager.default
        let cleanFolder = sanitizeFolder(prompt.folder)
        let targetDir = cleanFolder.isEmpty
            ? vaultURL
            : vaultURL.appendingPathComponent(cleanFolder, isDirectory: true)
        guard isPathInsideVault(targetDir) else {
            throw VaultFolderError.invalidFolderName(prompt.folder)
        }
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let content = FrontmatterParser.serialize(
            title: prompt.title,
            tags: prompt.tags,
            isFavorite: prompt.isFavorite,
            extraFields: prompt.extraFrontmatter,
            body: prompt.body
        )

        var destinationURL = prompt.fileURL
        let currentDir = prompt.fileURL.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL
        let resolvedTargetDir = targetDir.resolvingSymlinksInPath().standardizedFileURL
        let isSameDirCaseInsensitive = currentDir.path.caseInsensitiveCompare(resolvedTargetDir.path) == .orderedSame
        if currentDir.path != resolvedTargetDir.path && !isSameDirCaseInsensitive {
            let fileName = prompt.fileURL.lastPathComponent
            var movedURL = targetDir.appendingPathComponent(fileName)
            var idx = 2
            while fm.fileExists(atPath: movedURL.path) && movedURL.resolvingSymlinksInPath().standardizedFileURL != prompt.fileURL.resolvingSymlinksInPath().standardizedFileURL {
                let stem = prompt.fileURL.deletingPathExtension().lastPathComponent
                movedURL = targetDir.appendingPathComponent("\(stem)-\(idx).md")
                idx += 1
            }
            guard isPathInsideVault(movedURL) else {
                throw VaultFolderError.invalidFolderName(prompt.folder)
            }
            // Write atomically to the destination first, then remove the old file so a failed write never loses data
            try Data(content.utf8).write(to: movedURL, options: .atomic)
            if fm.fileExists(atPath: prompt.fileURL.path),
               isPathInsideVault(prompt.fileURL),
               prompt.fileURL.resolvingSymlinksInPath().standardizedFileURL != movedURL.resolvingSymlinksInPath().standardizedFileURL {
                try? fm.removeItem(at: prompt.fileURL)
            }
            destinationURL = movedURL
        } else {
            guard isPathInsideVault(destinationURL) else {
                throw VaultFolderError.invalidFolderName(prompt.folder)
            }
            try Data(content.utf8).write(to: destinationURL, options: .atomic)
        }

        let vaultKey = vaultURL.resolvingSymlinksInPath().standardizedFileURL.path
        PromptFileReadCache.shared.invalidatePath(vaultKey: vaultKey, path: prompt.fileURL.resolvingSymlinksInPath().standardizedFileURL.path)
        PromptFileReadCache.shared.invalidatePath(vaultKey: vaultKey, path: destinationURL.resolvingSymlinksInPath().standardizedFileURL.path)

        let relPath = cleanFolder.isEmpty
            ? destinationURL.lastPathComponent
            : "\(cleanFolder)/\(destinationURL.lastPathComponent)"

        return PromptItem(
            id: relPath,
            title: prompt.title,
            folder: cleanFolder,
            tags: prompt.tags,
            isFavorite: prompt.isFavorite,
            body: prompt.body,
            fileURL: destinationURL,
            updatedAt: Date(),
            extraFrontmatter: prompt.extraFrontmatter
        )
    }

    public func deletePrompt(_ prompt: PromptItem) throws {
        let fm = FileManager.default
        guard isPathInsideVault(prompt.fileURL) else {
            throw VaultFolderError.invalidFolderName(prompt.id)
        }
        let vaultKey = vaultURL.resolvingSymlinksInPath().standardizedFileURL.path
        PromptFileReadCache.shared.invalidatePath(vaultKey: vaultKey, path: prompt.fileURL.resolvingSymlinksInPath().standardizedFileURL.path)
        guard fm.fileExists(atPath: prompt.fileURL.path) else { return }
        #if os(macOS)
        do {
            try fm.trashItem(at: prompt.fileURL, resultingItemURL: nil)
            return
        } catch let error as CocoaError where error.code == .featureUnsupported {
            // Only fall back to permanent deletion on volumes that have no Trash
        } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFeatureUnsupportedError {
            // Same fallback via NSError bridge
        }
        #endif
        try fm.removeItem(at: prompt.fileURL)
    }

    // MARK: - Skill Profiles stored as plain JSON inside Vault/.rune/profiles.json

    public func loadProfiles() -> [SkillProfile] {
        (try? loadProfilesStrict()) ?? []
    }

    public func loadProfilesStrict() throws -> [SkillProfile] {
        guard FileManager.default.fileExists(atPath: profilesFileURL.path) else { return [] }
        let data = try Data(contentsOf: profilesFileURL)
        if data.isEmpty { return [] }
        let decoder = RuneDateCoding.makeISO8601Decoder()
        return try decoder.decode([SkillProfile].self, from: data)
    }

    public func saveProfiles(_ profiles: [SkillProfile]) throws {
        try FileManager.default.createDirectory(at: runeMetadataDirectory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(profiles)
        data.append(Data("\n".utf8))
        try data.write(to: profilesFileURL, options: .atomic)
    }

    // MARK: - Helpers

    private func seedStarterPrompts() throws {
        try StarterPackCatalog.install(packIDs: StarterPackCatalog.recommendedPackIDs, into: self)
    }

    private func isPathInsideVault(_ candidateURL: URL) -> Bool {
        let vaultPath = vaultURL.resolvingSymlinksInPath().standardizedFileURL.path
        let candidatePath = candidateURL.resolvingSymlinksInPath().standardizedFileURL.path
        return candidatePath == vaultPath || candidatePath.hasPrefix(vaultPath + "/")
    }

    private func sanitizeFolder(_ folder: String) -> String {
        folder
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }
            .joined(separator: "/")
    }

    private func slugify(_ text: String) -> String {
        let lower = text.lowercased()
        let allowed = CharacterSet.alphanumerics
        var slug = ""
        var prevHyphen = false
        for scalar in lower.unicodeScalars {
            if allowed.contains(scalar) {
                slug.unicodeScalars.append(scalar)
                prevHyphen = false
            } else if !prevHyphen && !slug.isEmpty {
                slug.append("-")
                prevHyphen = true
            }
        }
        while slug.hasSuffix("-") { slug.removeLast() }
        return slug.isEmpty ? "prompt" : String(slug.prefix(64))
    }
}
