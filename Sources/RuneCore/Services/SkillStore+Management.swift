import Foundation

extension SkillStore {
    // MARK: - Naming & Frontmatter Utilities

    /// Converts a human-readable skill name into a clean lowercase kebab-case slug.
    public static func slugifySkillName(_ raw: String) -> String {
        let folded = raw
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()

        var result = ""
        var lastWasHyphen = false
        for scalar in folded.unicodeScalars {
            let isAlnum = (scalar.value >= 97 && scalar.value <= 122) || (scalar.value >= 48 && scalar.value <= 57)
            if isAlnum {
                result.append(Character(scalar))
                lastWasHyphen = false
            } else if !lastWasHyphen && !result.isEmpty {
                result.append("-")
                lastWasHyphen = true
            }
        }

        while result.hasSuffix("-") {
            result.removeLast()
        }

        if result.count > 64 {
            result = String(result.prefix(64))
            while result.hasSuffix("-") {
                result.removeLast()
            }
        }

        return result.isEmpty ? "custom-skill" : result
    }

    public func slugifySkillName(_ raw: String) -> String {
        Self.slugifySkillName(raw)
    }

    /// Strips YAML frontmatter cleanly so a skill's instructions can be pasted directly into ChatGPT, Claude Web, or Claude Projects.
    public static func plainInstructionsBody(from rawMarkdown: String) -> String {
        FrontmatterParser.parse(rawMarkdown)
            .body
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public static func plainInstructionsBody(for skill: Skill) -> String {
        plainInstructionsBody(from: skill.rawMarkdown)
    }

    public func plainInstructionsBody(for skill: Skill) -> String {
        Self.plainInstructionsBody(for: skill)
    }

    // MARK: - Supporting Files Discovery

    /// Scans a skill directory (resolving symlinks) for all bundled supporting files excluding root `SKILL.md`.
    public static func scanSupportingFiles(in skillDir: URL) -> [SkillSupportingFile] {
        let fm = FileManager.default
        let resolvedDir = skillDir.resolvingSymlinksInPath().standardizedFileURL
        guard let enumerator = fm.enumerator(
            at: resolvedDir,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let basePath = resolvedDir.path.hasSuffix("/") ? resolvedDir.path : resolvedDir.path + "/"
        var files: [SkillSupportingFile] = []

        for case let fileURL as URL in enumerator {
            guard let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true else {
                continue
            }

            let resolvedFilePath = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
            guard resolvedFilePath.hasPrefix(basePath) else { continue }
            let relativePath = String(resolvedFilePath.dropFirst(basePath.count))
            guard !relativePath.isEmpty else { continue }

            // Exclude the top-level SKILL.md itself
            if relativePath.caseInsensitiveCompare("SKILL.md") == .orderedSame {
                continue
            }

            let byteCount = values.fileSize ?? 0
            let hasExecBit = hasExecutablePermission(atPath: resolvedFilePath, fm: fm)
            let isScriptPath = SkillSafetyReport.isScriptRelativePath(relativePath)
            let isExecutableOrScript = isScriptPath || hasExecBit
            let category = classifySupportingFile(
                relativePath: relativePath,
                isExecutableOrScript: isExecutableOrScript
            )

            files.append(
                SkillSupportingFile(
                    relativePath: relativePath,
                    fileURL: fileURL,
                    category: category,
                    byteCount: byteCount,
                    isExecutableOrScript: isExecutableOrScript
                )
            )
        }

        return files.sorted { lhs, rhs in
            let lhsRank = categorySortRank(lhs.category)
            let rhsRank = categorySortRank(rhs.category)
            if lhsRank != rhsRank { return lhsRank < rhsRank }
            return lhs.relativePath.localizedCaseInsensitiveCompare(rhs.relativePath) == .orderedAscending
        }
    }

    public func scanSupportingFiles(in skillDir: URL) -> [SkillSupportingFile] {
        Self.scanSupportingFiles(in: skillDir)
    }

    // MARK: - Skill Creation, Promotion & File Attachment

    @discardableResult
    public func createSkill(
        name: String,
        slug: String = "",
        description: String,
        body: String,
        runtimes: [AgentRuntime] = [.claude],
        supportingFiles: [URL] = []
    ) throws -> Skill {
        let fm = FileManager.default
        try fm.createDirectory(at: canonicalSkillsDirectory, withIntermediateDirectories: true)

        let rawSlugSource = slug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? name : slug
        let baseSlug = Self.slugifySkillName(rawSlugSource)
        let finalSlug = uniqueSkillSlug(startingFrom: baseSlug, fm: fm)

        let skillDir = canonicalSkillsDirectory.appendingPathComponent(finalSlug, isDirectory: true)
        try fm.createDirectory(at: skillDir, withIntermediateDirectories: true)

        let markdown = Self.renderSkillMarkdown(
            name: finalSlug,
            description: description,
            body: body
        )
        let skillFileURL = skillDir.appendingPathComponent("SKILL.md", isDirectory: false)
        try Data(markdown.utf8).write(to: skillFileURL, options: .atomic)

        if !supportingFiles.isEmpty {
            let refsDir = skillDir.appendingPathComponent("references", isDirectory: true)
            try fm.createDirectory(at: refsDir, withIntermediateDirectories: true)
            for sourceURL in supportingFiles {
                guard fm.fileExists(atPath: sourceURL.path) else { continue }
                let destURL = uniqueDestinationURL(for: sourceURL.lastPathComponent, in: refsDir, fm: fm)
                try fm.copyItem(at: sourceURL, to: destURL)
            }
        }

        // Link requested agent runtimes via relative symlinks
        var createdStub = Skill(
            id: finalSlug,
            folderName: finalSlug,
            name: finalSlug,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            markdownFileURL: skillFileURL,
            displaySourcePath: "~/.agents/skills/\(finalSlug)",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: Dictionary(uniqueKeysWithValues: AgentRuntime.allCases.map { ($0, AgentLinkState.notInstalled) }),
            rawMarkdown: markdown
        )

        for runtime in runtimes {
            try setAgentEnabled(runtime, enabled: true, for: createdStub)
            createdStub.agentStates[runtime] = .symlinked
        }

        let reloaded = try loadSkills()
        if let found = reloaded.first(where: { $0.folderName == finalSlug }) {
            return found
        }

        createdStub.supportingFiles = Self.scanSupportingFiles(in: skillDir)
        return createdStub
    }

    @discardableResult
    public func promotePromptToSkill(
        _ prompt: PromptItem,
        slug: String = "",
        description: String,
        runtimes: [AgentRuntime] = [.claude]
    ) throws -> Skill {
        let trimmedDesc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveDescription = trimmedDesc.isEmpty
            ? "Use when working on \(prompt.title)."
            : trimmedDesc

        return try createSkill(
            name: prompt.title,
            slug: slug.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? Self.slugifySkillName(prompt.title)
                : slug,
            description: effectiveDescription,
            body: prompt.body,
            runtimes: runtimes,
            supportingFiles: []
        )
    }

    @discardableResult
    public func addSupportingFile(
        from sourceURL: URL,
        to skill: Skill,
        subfolder: String = "references"
    ) throws -> SkillSupportingFile {
        let fm = FileManager.default
        let skillDir = skill.markdownFileURL.deletingLastPathComponent().resolvingSymlinksInPath()
        let cleanSubfolder = sanitizeSubfolder(subfolder)

        let targetDir = cleanSubfolder.isEmpty
            ? skillDir
            : skillDir.appendingPathComponent(cleanSubfolder, isDirectory: true)
        try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

        let destURL = uniqueDestinationURL(for: sourceURL.lastPathComponent, in: targetDir, fm: fm)
        try fm.copyItem(at: sourceURL, to: destURL)

        let relativePath = cleanSubfolder.isEmpty
            ? destURL.lastPathComponent
            : "\(cleanSubfolder)/\(destURL.lastPathComponent)"
        let byteCount = (try? destURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let hasExecBit = Self.hasExecutablePermission(atPath: destURL.path, fm: fm)
        let isScript = SkillSafetyReport.isScriptRelativePath(relativePath) || hasExecBit
        let category = Self.classifySupportingFile(relativePath: relativePath, isExecutableOrScript: isScript)

        return SkillSupportingFile(
            relativePath: relativePath,
            fileURL: destURL,
            category: category,
            byteCount: byteCount,
            isExecutableOrScript: isScript
        )
    }

    // MARK: - Safe Uninstall

    /// Unlinks symlinks across runtimes (never deleting `.localFolder`), moves canonical `~/.agents/skills/<folder>`
    /// to Trash, clears any Claude override, and removes the lockfile entry.
    public func uninstallSkill(_ skill: Skill) throws {
        let fm = FileManager.default

        if !skill.hasCanonicalSource {
            var unlinkedAny = false
            var protectedURL: URL?

            for runtime in AgentRuntime.allCases {
                let entryURL = runtimeSkillsDirectory(for: runtime).appendingPathComponent(skill.folderName)
                switch inspectLinkState(at: entryURL, fm: fm) {
                case .symlinked:
                    try fm.removeItem(at: entryURL)
                    unlinkedAny = true
                case .localFolder:
                    if protectedURL == nil {
                        protectedURL = entryURL
                    }
                case .notInstalled:
                    break
                }
            }

            if !unlinkedAny, let protectedURL {
                throw SkillStoreError.protectedLocalFolder(protectedURL)
            }
        } else {
            // 1. Unlink every symlinked runtime; leave any .localFolder untouched
            for runtime in AgentRuntime.allCases {
                let entryURL = runtimeSkillsDirectory(for: runtime).appendingPathComponent(skill.folderName)
                if inspectLinkState(at: entryURL, fm: fm) == .symlinked {
                    try fm.removeItem(at: entryURL)
                }
            }

            // 2. Move canonical skill folder to Trash (fallback to removeItem on volumes without Trash)
            let canonicalDir = canonicalSkillsDirectory.appendingPathComponent(skill.folderName, isDirectory: true)
            if fm.fileExists(atPath: canonicalDir.path) {
                #if os(macOS)
                do {
                    try fm.trashItem(at: canonicalDir, resultingItemURL: nil)
                } catch let error as CocoaError where error.code == .featureUnsupported {
                    try fm.removeItem(at: canonicalDir)
                } catch let error as NSError where error.domain == NSCocoaErrorDomain && error.code == NSFeatureUnsupportedError {
                    try fm.removeItem(at: canonicalDir)
                }
                #else
                try fm.removeItem(at: canonicalDir)
                #endif
            }
        }

        // 3. Remove any Claude override entry cleanly without disturbing unrelated settings.json keys
        let existingOverrides = readClaudeSkillOverrides()
        var overrideClears: [String: SkillMode] = [:]
        if existingOverrides[skill.name] != nil {
            overrideClears[skill.name] = .on
        }
        if existingOverrides[skill.folderName] != nil {
            overrideClears[skill.folderName] = .on
        }
        if !overrideClears.isEmpty {
            try setClaudeModes(overrideClears)
        }

        // 4. Remove lockfile entry cleanly while preserving all other skills and top-level keys
        let lockStore = SkillLockStore(homeDirectory: homeDirectory)
        try lockStore.removeEntry(forSlug: skill.folderName)
        if skill.name != skill.folderName {
            try lockStore.removeEntry(forSlug: skill.name)
        }
    }

    // MARK: - Private Helpers

    public static func renderSkillMarkdown(name: String, description: String, body: String) -> String {
        let baseDoc = SkillFrontmatterDocument.parse("", fallbackName: name)
        let edits = SkillMetadataEdits(description: description.trimmingCharacters(in: .whitespacesAndNewlines))
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)

        // When description is empty, still emit a valid frontmatter header with safely-quoted name: and description:
        if edits.description.isEmpty {
            let safeName = name.contains(":") || name.contains("\"") || name.contains("#") || name.hasPrefix(" ") || name.hasSuffix(" ")
                ? "\"\(name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\""))\""
                : name
            var lines = ["---", "name: \(safeName)", "description: \"\"", "---"]
            if !trimmedBody.isEmpty {
                lines.append("")
                lines.append(trimmedBody)
            }
            return lines.joined(separator: "\n") + "\n"
        }

        let rendered = baseDoc.applying(edits: edits, body: trimmedBody)
        return rendered.hasSuffix("\n") ? rendered : rendered + "\n"
    }

    private func uniqueSkillSlug(startingFrom base: String, fm: FileManager) -> String {
        var candidate = base
        var suffix = 2
        while fm.fileExists(atPath: canonicalSkillsDirectory.appendingPathComponent(candidate).path) {
            candidate = "\(base)-\(suffix)"
            suffix += 1
        }
        return candidate
    }

    private func uniqueDestinationURL(for filename: String, in directory: URL, fm: FileManager) -> URL {
        let safeName = filename.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveName = safeName.isEmpty ? "reference.md" : safeName
        var candidate = directory.appendingPathComponent(effectiveName, isDirectory: false)
        if !fm.fileExists(atPath: candidate.path) {
            return candidate
        }
        let stem = candidate.deletingPathExtension().lastPathComponent
        let ext = candidate.pathExtension
        var index = 2
        while fm.fileExists(atPath: candidate.path) {
            let nextName = ext.isEmpty ? "\(stem)-\(index)" : "\(stem)-\(index).\(ext)"
            candidate = directory.appendingPathComponent(nextName, isDirectory: false)
            index += 1
        }
        return candidate
    }

    private func sanitizeSubfolder(_ raw: String) -> String {
        raw.replacingOccurrences(of: "\\", with: "/")
            .split(separator: "/")
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }
            .joined(separator: "/")
    }

    private static func hasExecutablePermission(atPath path: String, fm: FileManager) -> Bool {
        guard let attrs = try? fm.attributesOfItem(atPath: path),
              let perms = attrs[.posixPermissions] as? NSNumber else {
            return false
        }
        return (perms.intValue & 0o111) != 0
    }

    private static func classifySupportingFile(
        relativePath: String,
        isExecutableOrScript: Bool
    ) -> SkillSupportingFile.Category {
        let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
        let components = normalized.split(separator: "/").map { $0.lowercased() }
        let ext = (normalized as NSString).pathExtension.lowercased()

        if let first = components.first {
            if first == "scripts" || first == "script" || first == "bin" {
                return .script
            }
            if first == "references" || first == "reference" || first == "docs" {
                return isExecutableOrScript ? .script : .reference
            }
            if first == "assets" || first == "asset" || first == "images" || first == "resources" {
                return isExecutableOrScript ? .script : .asset
            }
        }

        if isExecutableOrScript {
            return .script
        }

        let referenceExtensions: Set<String> = [
            "md", "markdown", "txt", "rst", "adoc", "json", "yaml", "yml", "toml", "csv", "xml"
        ]
        if referenceExtensions.contains(ext) {
            return .reference
        }

        let assetExtensions: Set<String> = [
            "png", "jpg", "jpeg", "gif", "svg", "webp", "pdf", "ico", "icns",
            "mp3", "wav", "mp4", "mov", "woff", "woff2", "ttf", "otf"
        ]
        if assetExtensions.contains(ext) {
            return .asset
        }

        return .other
    }

    private static func categorySortRank(_ category: SkillSupportingFile.Category) -> Int {
        switch category {
        case .reference: return 0
        case .script: return 1
        case .asset: return 2
        case .other: return 3
        }
    }
}
