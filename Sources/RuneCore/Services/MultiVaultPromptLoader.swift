import Foundation

public enum MultiVaultLoaderError: LocalizedError, Equatable, Sendable {
    case reservedSkillSlug(String)
    case invalidTeamSkillDirectory(URL)
    case missingSkillMarkdown(URL)
    case unsafeSymlinkEscape(relativePath: String)

    public var errorDescription: String? {
        switch self {
        case .reservedSkillSlug(let slug):
            return "“\(slug)” is reserved for Rune’s built-in companion skill and cannot be overwritten by a team skill."
        case .invalidTeamSkillDirectory(let url):
            return "Team skill folder “\(url.lastPathComponent)” is missing or unreadable."
        case .missingSkillMarkdown(let url):
            return "Team skill folder “\(url.lastPathComponent)” does not contain a valid SKILL.md file."
        case .unsafeSymlinkEscape(let relativePath):
            return "Blocked installing team skill because “\(relativePath)” is a symbolic link pointing outside the skill folder."
        }
    }
}

/// Read-only prompt and team-skill loader for secondary / team mounted vaults, plus safe one-click
/// copy-to-personal-vault and install-team-skill workflows.
///
/// Guarantees:
/// - Never creates `.rune/` metadata directories inside mounted vaults.
/// - Namespaces prompt IDs with `PromptItem.namespacedID(vaultID:relativePath:)`.
/// - Excludes `.git/`, `node_modules/`, hidden directories, and top-level `skills/` (when team skills are enabled).
/// - Validates team skill folders against symlink escapes and `save-to-rune` collisions before copying.
public struct MultiVaultPromptLoader: Sendable {
    public init() {}

    // MARK: - Prompt Loading (Read-Only, Zero Sidecars)

    public func loadPrompts(
        from vault: MountedVault,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [PromptItem] {
        let fm = FileManager.default
        let vaultURL = vault.resolvedURL(homeDirectory: homeDirectory)
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: vaultURL.path, isDirectory: &isDir), isDir.boolValue else {
            return []
        }

        let resolvedVaultURL = vaultURL.resolvingSymlinksInPath().standardizedFileURL
        let canonicalVaultPath = Self.stripTrailingSlash(resolvedVaultURL.path)

        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let enumerator = fm.enumerator(
            at: resolvedVaultURL,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let isReadOnly = (vault.accessMode == .readOnly)
        var prompts: [PromptItem] = []

        for case let entryURL as URL in enumerator {
            let name = entryURL.lastPathComponent
            let values = try? entryURL.resourceValues(forKeys: Set(keys))
            let isDirectory = values?.isDirectory ?? false
            let isSymlink = values?.isSymbolicLink ?? false

            // Guard against hidden entries, `.git`, and `node_modules` at any depth.
            if name.hasPrefix(".") || name == "node_modules" {
                if isDirectory {
                    enumerator.skipDescendants()
                }
                continue
            }

            let lexicalPath = Self.stripTrailingSlash(entryURL.standardizedFileURL.path)
            guard lexicalPath.hasPrefix(canonicalVaultPath + "/") else {
                if isDirectory { enumerator.skipDescendants() }
                continue
            }
            let relativePath = String(lexicalPath.dropFirst(canonicalVaultPath.count + 1))

            // When `includeTeamSkills` is on, skip top-level `skills/` so `SKILL.md` files aren't loaded as prompts.
            if vault.includeTeamSkills && isDirectory && relativePath.caseInsensitiveCompare("skills") == .orderedSame {
                enumerator.skipDescendants()
                continue
            }

            // Never follow symlinks that point outside the mounted vault root.
            if isSymlink {
                let targetPath = Self.stripTrailingSlash(entryURL.resolvingSymlinksInPath().standardizedFileURL.path)
                guard targetPath == canonicalVaultPath || targetPath.hasPrefix(canonicalVaultPath + "/") else {
                    if isDirectory { enumerator.skipDescendants() }
                    continue
                }
            }

            guard !isDirectory else { continue }
            guard entryURL.pathExtension.lowercased() == "md" else { continue }
            guard let raw = try? String(contentsOf: entryURL, encoding: .utf8) else { continue }

            let folder = (relativePath as NSString).deletingLastPathComponent
            let parsed = FrontmatterParser.parse(raw)

            let defaultTitle = entryURL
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

            let modDate = values?.contentModificationDate ?? Date()

            var extra = parsed.fields
            extra.removeValue(forKey: "title")
            extra.removeValue(forKey: "tags")
            extra.removeValue(forKey: "favorite")
            extra.removeValue(forKey: "pinned")

            let namespacedID = PromptItem.namespacedID(vaultID: vault.id, relativePath: relativePath)

            prompts.append(
                PromptItem(
                    id: namespacedID,
                    title: title,
                    folder: folder == "." ? "" : folder,
                    tags: tags,
                    isFavorite: isFavorite,
                    body: parsed.body,
                    fileURL: entryURL,
                    updatedAt: modDate,
                    extraFrontmatter: extra,
                    vaultID: vault.id,
                    isReadOnly: isReadOnly
                )
            )
        }

        return prompts.sorted {
            if $0.isFavorite != $1.isFavorite { return $0.isFavorite && !$1.isFavorite }
            return $0.updatedAt > $1.updatedAt
        }
    }

    public func loadPromptsByVaultID(
        from vaults: [MountedVault],
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [String: [PromptItem]] {
        var result: [String: [PromptItem]] = [:]
        for vault in vaults where vault.isEnabled {
            result[vault.id] = loadPrompts(from: vault, homeDirectory: homeDirectory)
        }
        return result
    }

    // MARK: - Team Skills Discovery

    public func loadTeamSkills(
        from vault: MountedVault,
        installedSkillStore: SkillStore = SkillStore(),
        installedSkills preloadedInstalledSkills: [Skill]? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [TeamSkillCandidate] {
        guard vault.includeTeamSkills else { return [] }

        let fm = FileManager.default
        let vaultURL = vault.resolvedURL(homeDirectory: homeDirectory)
        var isVaultDir: ObjCBool = false
        guard fm.fileExists(atPath: vaultURL.path, isDirectory: &isVaultDir), isVaultDir.boolValue else {
            return []
        }

        let canonicalVaultURL = vaultURL.resolvingSymlinksInPath().standardizedFileURL
        let skillsDirURL = canonicalVaultURL.appendingPathComponent("skills", isDirectory: true)
        var isSkillsDir: ObjCBool = false
        guard fm.fileExists(atPath: skillsDirURL.path, isDirectory: &isSkillsDir), isSkillsDir.boolValue else {
            return []
        }
        guard Self.isPath(skillsDirURL.resolvingSymlinksInPath(), insideRoot: canonicalVaultURL) else {
            return []
        }

        let installedSkills = preloadedInstalledSkills ?? ((try? installedSkillStore.loadSkills()) ?? [])
        let installedFolderSlugs = Set(installedSkills.map { $0.folderName.lowercased() })
        let installedNames = Set(installedSkills.map { $0.name.lowercased() })

        guard let entries = try? fm.contentsOfDirectory(
            at: skillsDirURL,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        var candidates: [TeamSkillCandidate] = []
        for entryURL in entries {
            let slug = entryURL.lastPathComponent
            guard !slug.hasPrefix(".") else { continue }

            // Ensure the skill folder does not escape the mounted vault via symlinks.
            let resolvedEntryURL = entryURL.resolvingSymlinksInPath().standardizedFileURL
            guard Self.isPath(resolvedEntryURL, insideRoot: canonicalVaultURL) else {
                continue
            }

            var isSkillDir: ObjCBool = false
            guard fm.fileExists(atPath: resolvedEntryURL.path, isDirectory: &isSkillDir), isSkillDir.boolValue else {
                continue
            }

            let skillMDURL = entryURL.appendingPathComponent("SKILL.md", isDirectory: false)
            var isMDDir: ObjCBool = false
            guard fm.fileExists(atPath: skillMDURL.path, isDirectory: &isMDDir), !isMDDir.boolValue else {
                continue
            }
            guard Self.isPath(skillMDURL.resolvingSymlinksInPath(), insideRoot: resolvedEntryURL) else {
                continue
            }
            guard let raw = try? String(contentsOf: skillMDURL, encoding: .utf8) else {
                continue
            }

            let parsed = FrontmatterParser.parse(raw)
            let skillName = (parsed.fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines))
                .flatMap { $0.isEmpty ? nil : $0 } ?? slug
            let description = parsed.fields["description"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            let supportingFiles = SkillStore.scanSupportingFiles(in: resolvedEntryURL)
            let hasExecutableScripts = supportingFiles.contains(where: \.isExecutableOrScript)

            let normalizedSlug = SkillStore.slugifySkillName(slug).lowercased()
            let alreadyInstalledLocally = installedFolderSlugs.contains(slug.lowercased()) ||
                installedFolderSlugs.contains(normalizedSlug) ||
                installedNames.contains(skillName.lowercased())

            candidates.append(
                TeamSkillCandidate(
                    vaultID: vault.id,
                    vaultName: vault.name,
                    slug: slug,
                    name: skillName,
                    description: description,
                    directoryURL: entryURL,
                    markdownFileURL: skillMDURL,
                    supportingFiles: supportingFiles,
                    hasExecutableScripts: hasExecutableScripts,
                    alreadyInstalledLocally: alreadyInstalledLocally
                )
            )
        }

        return candidates.sorted {
            $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    public func loadAllTeamSkills(
        from vaults: [MountedVault],
        installedSkillStore: SkillStore = SkillStore(),
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> [TeamSkillCandidate] {
        let preloadedSkills = (try? installedSkillStore.loadSkills()) ?? []
        var all: [TeamSkillCandidate] = []
        for vault in vaults where vault.isEnabled && vault.includeTeamSkills {
            all.append(
                contentsOf: loadTeamSkills(
                    from: vault,
                    installedSkillStore: installedSkillStore,
                    installedSkills: preloadedSkills,
                    homeDirectory: homeDirectory
                )
            )
        }
        return all.sorted {
            if $0.vaultName.caseInsensitiveCompare($1.vaultName) != .orderedSame {
                return $0.vaultName.localizedCaseInsensitiveCompare($1.vaultName) == .orderedAscending
            }
            return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
        }
    }

    // MARK: - One-Click Copy Prompt to Personal Vault

    @discardableResult
    public func copyPromptToPersonalVault(
        _ prompt: PromptItem,
        vaultName: String,
        into primaryStore: PromptVaultStore
    ) throws -> PromptItem {
        var extra = prompt.extraFrontmatter
        let existingSource = extra["source"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if existingSource.isEmpty {
            let trimmedVaultName = vaultName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedVaultName.isEmpty {
                extra["source"] = "From \(trimmedVaultName)"
            }
        }

        return try primaryStore.createPrompt(
            title: prompt.title,
            folder: prompt.folder,
            tags: prompt.tags,
            isFavorite: false,
            extraFrontmatter: extra,
            body: prompt.body
        )
    }

    // MARK: - Safe One-Click Install Team Skill

    @discardableResult
    public func installTeamSkill(
        _ candidate: TeamSkillCandidate,
        into skillStore: SkillStore,
        runtimes: [AgentRuntime] = [.claude]
    ) throws -> Skill {
        let fm = FileManager.default

        // 1. Block `save-to-rune` companion skill collision before touching disk.
        let rawSlugSource = candidate.slug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? candidate.name
            : candidate.slug
        let baseSlug = SkillStore.slugifySkillName(rawSlugSource)
        if baseSlug.caseInsensitiveCompare(RuneCompanionSkill.slug) == .orderedSame ||
            candidate.slug.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(RuneCompanionSkill.slug) == .orderedSame ||
            candidate.name.trimmingCharacters(in: .whitespacesAndNewlines)
                .caseInsensitiveCompare(RuneCompanionSkill.slug) == .orderedSame {
            throw MultiVaultLoaderError.reservedSkillSlug(RuneCompanionSkill.slug)
        }

        // 2. Verify source directory & SKILL.md exist and are valid.
        let sourceDir = candidate.directoryURL
        var isSourceDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceDir.path, isDirectory: &isSourceDir), isSourceDir.boolValue else {
            throw MultiVaultLoaderError.invalidTeamSkillDirectory(sourceDir)
        }
        let canonicalSourceRoot = sourceDir.resolvingSymlinksInPath().standardizedFileURL

        let sourceSkillMD = sourceDir.appendingPathComponent("SKILL.md", isDirectory: false)
        var isMDDir: ObjCBool = false
        guard fm.fileExists(atPath: sourceSkillMD.path, isDirectory: &isMDDir), !isMDDir.boolValue else {
            throw MultiVaultLoaderError.missingSkillMarkdown(sourceDir)
        }

        // 3. Recursively validate EVERY item inside the team skill folder against symlink escapes.
        let validatedFiles = try collectValidatedFiles(
            in: canonicalSourceRoot,
            relativePrefix: "",
            canonicalRoot: canonicalSourceRoot,
            fm: fm
        )
        guard validatedFiles.contains(where: { $0.relativePath.caseInsensitiveCompare("SKILL.md") == .orderedSame }) else {
            throw MultiVaultLoaderError.missingSkillMarkdown(sourceDir)
        }

        // 4. Pick a unique slug inside `~/.agents/skills/` (never colliding with existing skills or `save-to-rune`).
        try fm.createDirectory(at: skillStore.canonicalSkillsDirectory, withIntermediateDirectories: true)
        let uniqueSlug = uniqueAvailableSkillSlug(
            startingFrom: baseSlug,
            in: skillStore.canonicalSkillsDirectory,
            fm: fm
        )

        // 5. Stage atomically in a temporary folder, then move into `~/.agents/skills/<uniqueSlug>`.
        let stagingDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(
            ".rune-team-stage-\(UUID().uuidString)",
            isDirectory: true
        )
        try fm.createDirectory(at: stagingDir, withIntermediateDirectories: true)
        defer {
            if fm.fileExists(atPath: stagingDir.path) {
                try? fm.removeItem(at: stagingDir)
            }
        }

        for entry in validatedFiles {
            let destFile = stagingDir.appendingPathComponent(entry.relativePath, isDirectory: false)
            try fm.createDirectory(at: destFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try Data(contentsOf: entry.resolvedSourceURL)
            try data.write(to: destFile, options: .atomic)
            if let perms = entry.posixPermissions {
                try? fm.setAttributes([.posixPermissions: perms], ofItemAtPath: destFile.path)
            }
        }

        let finalDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(uniqueSlug, isDirectory: true)
        try fm.moveItem(at: stagingDir, to: finalDir)

        // 6. Symlink into the requested AI tool runtimes.
        let installedMDURL = finalDir.appendingPathComponent("SKILL.md", isDirectory: false)
        let rawMarkdown = (try? String(contentsOf: installedMDURL, encoding: .utf8)) ?? ""
        let stub = Skill(
            id: uniqueSlug,
            folderName: uniqueSlug,
            name: candidate.name,
            description: candidate.description,
            markdownFileURL: installedMDURL,
            displaySourcePath: "~/.agents/skills/\(uniqueSlug)",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: Dictionary(uniqueKeysWithValues: AgentRuntime.allCases.map { ($0, AgentLinkState.notInstalled) }),
            rawMarkdown: rawMarkdown
        )

        for runtime in runtimes {
            try skillStore.setAgentEnabled(runtime, enabled: true, for: stub)
        }

        let reloaded = try skillStore.loadSkills()
        if let installed = reloaded.first(where: { $0.folderName == uniqueSlug }) {
            return installed
        }
        return stub
    }

    // MARK: - Private Security & Path Helpers

    private struct ValidatedSkillFile {
        let relativePath: String
        let resolvedSourceURL: URL
        let posixPermissions: NSNumber?
    }

    private func collectValidatedFiles(
        in directoryURL: URL,
        relativePrefix: String,
        canonicalRoot: URL,
        fm: FileManager
    ) throws -> [ValidatedSkillFile] {
        let entries = try fm.contentsOfDirectory(
            at: directoryURL,
            includingPropertiesForKeys: nil,
            options: []
        )

        var files: [ValidatedSkillFile] = []

        for entryURL in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            let name = entryURL.lastPathComponent
            if name == ".DS_Store" || name == ".git" {
                continue
            }

            let relPath = relativePrefix.isEmpty ? name : "\(relativePrefix)/\(name)"
            let attrs = try fm.attributesOfItem(atPath: entryURL.path)
            let fileType = attrs[.type] as? FileAttributeType

            if fileType == .typeSymbolicLink {
                // Validate both the raw lexical destination and the fully resolved target stay inside canonicalRoot.
                let rawDest = try fm.destinationOfSymbolicLink(atPath: entryURL.path)
                let lexicalTarget = URL(
                    fileURLWithPath: rawDest,
                    relativeTo: entryURL.deletingLastPathComponent()
                ).standardizedFileURL
                let resolvedTarget = entryURL.resolvingSymlinksInPath().standardizedFileURL

                guard Self.isPath(lexicalTarget, insideRoot: canonicalRoot),
                      Self.isPath(resolvedTarget, insideRoot: canonicalRoot) else {
                    throw MultiVaultLoaderError.unsafeSymlinkEscape(relativePath: relPath)
                }

                // Target must exist and be a regular file (disallow symlinked directories to prevent cycles).
                var isTargetDir: ObjCBool = false
                guard fm.fileExists(atPath: resolvedTarget.path, isDirectory: &isTargetDir), !isTargetDir.boolValue else {
                    throw MultiVaultLoaderError.unsafeSymlinkEscape(relativePath: relPath)
                }

                let targetAttrs = try? fm.attributesOfItem(atPath: resolvedTarget.path)
                files.append(
                    ValidatedSkillFile(
                        relativePath: relPath,
                        resolvedSourceURL: resolvedTarget,
                        posixPermissions: targetAttrs?[.posixPermissions] as? NSNumber
                    )
                )
            } else if fileType == .typeDirectory {
                let resolvedDir = entryURL.resolvingSymlinksInPath().standardizedFileURL
                guard Self.isPath(resolvedDir, insideRoot: canonicalRoot) else {
                    throw MultiVaultLoaderError.unsafeSymlinkEscape(relativePath: relPath)
                }
                let nested = try collectValidatedFiles(
                    in: entryURL,
                    relativePrefix: relPath,
                    canonicalRoot: canonicalRoot,
                    fm: fm
                )
                files.append(contentsOf: nested)
            } else if fileType == .typeRegular {
                let resolvedFile = entryURL.resolvingSymlinksInPath().standardizedFileURL
                guard Self.isPath(resolvedFile, insideRoot: canonicalRoot) else {
                    throw MultiVaultLoaderError.unsafeSymlinkEscape(relativePath: relPath)
                }
                files.append(
                    ValidatedSkillFile(
                        relativePath: relPath,
                        resolvedSourceURL: resolvedFile,
                        posixPermissions: attrs[.posixPermissions] as? NSNumber
                    )
                )
            }
        }

        return files
    }

    private func uniqueAvailableSkillSlug(
        startingFrom base: String,
        in canonicalSkillsDir: URL,
        fm: FileManager
    ) -> String {
        var candidate = base
        var suffix = 2
        while true {
            let candidatePath = canonicalSkillsDir.appendingPathComponent(candidate).path
            let exists = fm.fileExists(atPath: candidatePath) || (try? fm.attributesOfItem(atPath: candidatePath)) != nil
            let isReserved = candidate.caseInsensitiveCompare(RuneCompanionSkill.slug) == .orderedSame
            if !exists && !isReserved {
                return candidate
            }
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
    }

    private static func isPath(_ candidate: URL, insideRoot root: URL) -> Bool {
        let rootPath = stripTrailingSlash(root.standardizedFileURL.path)
        let candidatePath = stripTrailingSlash(candidate.standardizedFileURL.path)
        return candidatePath == rootPath || candidatePath.hasPrefix(rootPath + "/")
    }

    private static func stripTrailingSlash(_ path: String) -> String {
        var copy = path
        while copy.count > 1 && copy.hasSuffix("/") {
            copy.removeLast()
        }
        return copy
    }
}
