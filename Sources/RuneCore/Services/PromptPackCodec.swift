import Foundation

public enum PromptPackCodecError: LocalizedError, Equatable, Sendable {
    case unsupportedVersion(Int)
    case invalidRelativePath(String)
    case invalidBase64Content(String)
    case duplicateCaseInsensitivePath(String)
    case packageTooLarge(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedVersion(let version):
            return "This .runepack file uses format version \(version), which requires a newer version of Rune."
        case .invalidRelativePath(let path):
            return "Blocked unsafe file path inside skill pack: “\(path)”."
        case .invalidBase64Content(let path):
            return "Could not decode base64 file content for “\(path)”."
        case .duplicateCaseInsensitivePath(let path):
            return "Blocked conflicting file paths differing only by letter case: “\(path)”."
        case .packageTooLarge(let reason):
            return "Skill pack exceeds Rune’s safety limits: \(reason)."
        }
    }
}

public enum PromptPackCodec {
    /// Builds a portable `RunePackBundle` from prompts and/or skills.
    /// For skills, reads `SKILL.md` and all non-hidden files under the skill directory and stores them as base64 in `filesBase64`.
    public static func makeBundle(
        prompts: [PromptItem] = [],
        skills: [Skill] = [],
        name: String,
        description: String = "",
        author: String? = nil
    ) -> RunePackBundle {
        let kind: RunePackBundle.BundleKind
        if !prompts.isEmpty && !skills.isEmpty {
            kind = .mixed
        } else if !skills.isEmpty {
            kind = .skill
        } else {
            kind = .prompts
        }

        let promptEntries: [RunePackBundle.PromptEntry] = prompts.map { prompt in
            let trimmedSource = prompt.extraFrontmatter["source"]?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let source = (trimmedSource?.isEmpty == false) ? trimmedSource : nil
            // Only export portable built-in destination IDs so private custom URLs/IDs never leak in shared packs.
            let portableTarget: String? = prompt.defaultDestinationID.flatMap { id in
                AIDestinationIDHelpers.isPortableBuiltInID(id) ? id : nil
            }
            return RunePackBundle.PromptEntry(
                title: prompt.title,
                folder: prompt.folder,
                tags: prompt.tags,
                isFavorite: prompt.isFavorite,
                source: source,
                target: portableTarget,
                body: prompt.body
            )
        }

        let skillEntries: [RunePackBundle.SkillEntry] = skills.map { skill in
            let filesBase64 = collectBase64Files(for: skill)
            let rawSlug = skill.folderName.trimmingCharacters(in: .whitespacesAndNewlines)
            let slug = sanitizedSkillSlug(rawSlug.isEmpty ? skill.name : rawSlug)
            return RunePackBundle.SkillEntry(
                slug: slug,
                name: skill.name,
                description: skill.description,
                filesBase64: filesBase64
            )
        }

        let cleanAuthor = author?.trimmingCharacters(in: .whitespacesAndNewlines)
        return RunePackBundle(
            version: RunePackBundle.currentVersion,
            kind: kind,
            name: name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Rune Pack" : name,
            description: description,
            author: (cleanAuthor?.isEmpty == false) ? cleanAuthor : nil,
            createdAt: Date(),
            prompts: promptEntries,
            skills: skillEntries
        )
    }

    public static func encode(_ bundle: RunePackBundle) throws -> Data {
        let encoder = RunePackBundle.makeJSONEncoder()
        var data = try encoder.encode(bundle)
        data.append(Data("\n".utf8))
        return data
    }

    public static func decode(_ data: Data) throws -> RunePackBundle {
        let decoder = RunePackBundle.makeJSONDecoder()
        let bundle = try decoder.decode(RunePackBundle.self, from: data)
        guard bundle.version >= 1 && bundle.version <= RunePackBundle.currentVersion else {
            throw PromptPackCodecError.unsupportedVersion(bundle.version)
        }
        return bundle
    }

    /// Formats a prompt into a clean Markdown snippet ready to paste into Slack, Notion, or email without YAML frontmatter.
    public static func formatForChatShare(prompt: PromptItem) -> String {
        var lines: [String] = []
        let cleanTitle = prompt.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty {
            lines.append("### \(cleanTitle)")
        }

        var metaParts: [String] = []
        let cleanFolder = prompt.folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanFolder.isEmpty {
            metaParts.append(cleanFolder)
        }
        let cleanTags = prompt.tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
            .filter { !$0.isEmpty }
        if !cleanTags.isEmpty {
            metaParts.append(cleanTags.map { "#\($0)" }.joined(separator: " "))
        }
        if !metaParts.isEmpty {
            lines.append("_\(metaParts.joined(separator: " · "))_")
        }

        let cleanBody = prompt.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanBody.isEmpty {
            if !lines.isEmpty {
                lines.append("")
            }
            lines.append(cleanBody)
        }

        if let source = prompt.extraFrontmatter["source"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !source.isEmpty {
            if !lines.isEmpty {
                lines.append("")
            }
            lines.append("_Source: \(source)_")
        }

        return lines.joined(separator: "\n")
    }

    /// Formats a collection of prompts into one clean Markdown snippet ready for chat or docs.
    public static func formatForChatShare(prompts: [PromptItem], title: String? = nil) -> String {
        guard !prompts.isEmpty else { return "" }
        if prompts.count == 1 {
            return formatForChatShare(prompt: prompts[0])
        }

        var sections: [String] = []
        if let title = title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            sections.append("## \(title)")
        }
        let formattedItems = prompts
            .map { formatForChatShare(prompt: $0) }
            .filter { !$0.isEmpty }
        sections.append(formattedItems.joined(separator: "\n\n---\n\n"))
        return sections.joined(separator: "\n\n")
    }

    /// Formats a skill into a clean Markdown snippet with YAML frontmatter stripped cleanly.
    public static func formatForChatShare(skill: Skill) -> String {
        let parsed = FrontmatterParser.parse(skill.rawMarkdown)
        var lines: [String] = []

        let displayName = skill.name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !displayName.isEmpty {
            lines.append("### \(displayName)")
        }

        let cleanDesc = skill.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanDesc.isEmpty {
            lines.append("_\(cleanDesc)_")
        }

        let cleanBody = parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanBody.isEmpty {
            if !lines.isEmpty {
                lines.append("")
            }
            lines.append(cleanBody)
        }

        return lines.joined(separator: "\n")
    }

    /// Serializes a single prompt to standard Rune Markdown with YAML frontmatter.
    public static func serializeMarkdown(for prompt: PromptItem) -> String {
        FrontmatterParser.serialize(
            title: prompt.title,
            tags: prompt.tags,
            isFavorite: prompt.isFavorite,
            extraFields: prompt.extraFrontmatter,
            body: prompt.body
        )
    }

    /// Writes prompts as `.md` files into `directoryURL`, preserving sanitized subfolders and avoiding filename collisions.
    /// Returns the number of exported Markdown files.
    @discardableResult
    public static func exportMarkdownFiles(prompts: [PromptItem], to directoryURL: URL) throws -> Int {
        let fm = FileManager.default
        try fm.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        var exportedCount = 0
        for prompt in prompts {
            let cleanFolder = sanitizeFolderPath(prompt.folder)
            let targetDir = cleanFolder.isEmpty
                ? directoryURL
                : directoryURL.appendingPathComponent(cleanFolder, isDirectory: true)
            try fm.createDirectory(at: targetDir, withIntermediateDirectories: true)

            let baseStem = sanitizedFilenameStem(from: prompt.title, fallback: "prompt")
            var fileURL = targetDir.appendingPathComponent("\(baseStem).md", isDirectory: false)
            var counter = 2
            while fm.fileExists(atPath: fileURL.path) {
                fileURL = targetDir.appendingPathComponent("\(baseStem)-\(counter).md", isDirectory: false)
                counter += 1
            }

            let markdown = serializeMarkdown(for: prompt)
            try Data(markdown.utf8).write(to: fileURL, options: .atomic)
            exportedCount += 1
        }

        return exportedCount
    }

    public static let maxSkillFilesPerPack = 80
    public static let maxSkillFileBytes = 2 * 1024 * 1024
    public static let maxSkillTotalBytes = 16 * 1024 * 1024

    /// Validates relative file paths and decodes base64 payloads for a `RunePackBundle.SkillEntry`.
    public static func decodeSkillFiles(from entry: RunePackBundle.SkillEntry) throws -> [String: Data] {
        guard entry.filesBase64.count <= maxSkillFilesPerPack else {
            throw PromptPackCodecError.packageTooLarge("contains more than \(maxSkillFilesPerPack) files")
        }
        var decoded: [String: Data] = [:]
        var seenLowercase = Set<String>()
        var totalBytes = 0

        for rawPath in entry.filesBase64.keys.sorted() {
            guard let base64String = entry.filesBase64[rawPath] else { continue }
            let cleanPath = try validateSafeRelativePath(rawPath)
            guard seenLowercase.insert(cleanPath.lowercased()).inserted else {
                throw PromptPackCodecError.duplicateCaseInsensitivePath(cleanPath)
            }
            // Reject obviously oversized base64 payloads before decoding into memory
            guard base64String.utf8.count <= (maxSkillFileBytes * 4 / 3) + 1024 else {
                throw PromptPackCodecError.packageTooLarge("“\(cleanPath)” exceeds 2 MB")
            }
            guard let data = Data(base64Encoded: base64String, options: .ignoreUnknownCharacters) else {
                throw PromptPackCodecError.invalidBase64Content(cleanPath)
            }
            guard data.count <= maxSkillFileBytes else {
                throw PromptPackCodecError.packageTooLarge("“\(cleanPath)” exceeds 2 MB")
            }
            totalBytes += data.count
            guard totalBytes <= maxSkillTotalBytes else {
                throw PromptPackCodecError.packageTooLarge("total size exceeds 16 MB")
            }
            decoded[cleanPath] = data
        }
        return decoded
    }

    public static func sanitizedFilenameStem(from name: String, fallback: String = "rune-pack") -> String {
        let lower = name.lowercased()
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
        while slug.hasSuffix("-") {
            slug.removeLast()
        }
        return slug.isEmpty ? fallback : String(slug.prefix(64))
    }

    public static func sanitizedSkillSlug(_ raw: String) -> String {
        sanitizedFilenameStem(from: raw, fallback: "skill")
    }

    // MARK: - Private helpers

    private static func collectBase64Files(for skill: Skill) -> [String: String] {
        let fm = FileManager.default
        let resolvedDir = skill.markdownFileURL
            .deletingLastPathComponent()
            .resolvingSymlinksInPath()
            .standardizedFileURL

        var filesBase64: [String: String] = [:]

        if fm.fileExists(atPath: resolvedDir.path),
           let enumerator = fm.enumerator(
            at: resolvedDir,
            includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles]
           ) {
            let rootPrefix = resolvedDir.path.hasSuffix("/") ? resolvedDir.path : resolvedDir.path + "/"
            for case let fileURL as URL in enumerator {
                let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
                if values?.isDirectory == true { continue }

                let standardizedPath = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
                guard standardizedPath.hasPrefix(rootPrefix) else { continue }
                let relativePath = String(standardizedPath.dropFirst(rootPrefix.count))

                let components = relativePath.split(separator: "/")
                guard !components.isEmpty,
                      !components.contains(where: { $0.hasPrefix(".") || $0 == ".." }) else {
                    continue
                }

                if filesBase64.count < maxSkillFilesPerPack,
                   let data = try? Data(contentsOf: fileURL),
                   data.count <= maxSkillFileBytes {
                    filesBase64[relativePath] = data.base64EncodedString()
                }
            }
        }

        if filesBase64["SKILL.md"] == nil {
            if let data = try? Data(contentsOf: skill.markdownFileURL) {
                filesBase64["SKILL.md"] = data.base64EncodedString()
            } else if !skill.rawMarkdown.isEmpty {
                filesBase64["SKILL.md"] = Data(skill.rawMarkdown.utf8).base64EncodedString()
            }
        }

        return filesBase64
    }

    private static func sanitizeFolderPath(_ folder: String) -> String {
        folder
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
            .joined(separator: "/")
    }

    private static func validateSafeRelativePath(_ rawPath: String) throws -> String {
        let normalized = rawPath
            .replacingOccurrences(of: "\\", with: "/")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty,
              !normalized.hasPrefix("/"),
              !normalized.hasPrefix("~") else {
            throw PromptPackCodecError.invalidRelativePath(rawPath)
        }

        let parts = normalized.split(separator: "/", omittingEmptySubsequences: false)
        guard !parts.isEmpty else {
            throw PromptPackCodecError.invalidRelativePath(rawPath)
        }

        for part in parts {
            let segment = String(part)
            if segment.isEmpty || segment == "." || segment == ".." || segment.hasPrefix(".") {
                throw PromptPackCodecError.invalidRelativePath(rawPath)
            }
        }

        return parts.map(String.init).joined(separator: "/")
    }
}
