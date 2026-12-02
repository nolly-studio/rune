import Foundation

/// High-level vault & skill operations shared by the bundled `rune` CLI and `rune mcp` server.
/// Keeps Markdown files and `.rune/` sidecar state (`usage.json`, `variable-state.json`, `destinations.json`)
/// atomically synchronized whenever an AI harness tags, moves, renames, saves, or audits prompts.
public struct RuneVaultAgentService: Sendable {
    public static let appBundleIdentifier = "com.jordangilliam.rune"
    public static let vaultPathDefaultsKey = "rune.vaultPath.v1"

    public let vaultURL: URL
    public let homeDirectory: URL

    public init(
        vaultURL: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.vaultURL = vaultURL
        self.homeDirectory = homeDirectory
    }

    /// Resolves the active Rune vault in precedence order:
    /// 1. Explicit `--vault` path
    /// 2. `RUNE_VAULT` environment variable
    /// 3. Rune's saved UserDefaults vault path (`com.jordangilliam.rune`)
    /// 4. `PromptVaultStore.defaultVaultURL`
    public static func resolveVaultURL(
        explicitPath: String? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        if let explicit = explicitPath?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            let expanded = (explicit as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        if let envPath = environment["RUNE_VAULT"]?.trimmingCharacters(in: .whitespacesAndNewlines), !envPath.isEmpty {
            let expanded = (envPath as NSString).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }
        let defaults: UserDefaults? = (Bundle.main.bundleIdentifier == appBundleIdentifier)
            ? .standard
            : UserDefaults(suiteName: appBundleIdentifier)
        if let saved = defaults?.string(forKey: vaultPathDefaultsKey)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !saved.isEmpty {
            return URL(fileURLWithPath: saved, isDirectory: true)
        }
        return PromptVaultStore.defaultVaultURL(homeDirectory: homeDirectory)
    }

    private var vaultStore: PromptVaultStore { PromptVaultStore(vaultURL: vaultURL) }
    private var usageStore: UsageTrackerStore { UsageTrackerStore(vaultStore: vaultStore) }
    private var variableStore: VariableStateStore { VariableStateStore(vaultStore: vaultStore) }
    private var destinationStore: DestinationStore { DestinationStore(vaultStore: vaultStore) }
    private var skillStore: SkillStore { SkillStore(homeDirectory: homeDirectory) }

    // MARK: - Response DTOs

    public struct PromptSummaryDTO: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let folder: String
        public let tags: [String]
        public let isFavorite: Bool
        public let target: String?
        public let source: String?
        public let variables: [String]
        public let useCount: Int
        public let lastUsedAt: Date?
        public let updatedAt: Date
    }

    public struct PromptDetailDTO: Codable, Equatable, Sendable {
        public let id: String
        public let title: String
        public let folder: String
        public let tags: [String]
        public let isFavorite: Bool
        public let target: String?
        public let source: String?
        public let variables: [VariableDTO]
        public let body: String
        public let renderedBody: String?
        public let useCount: Int
        public let lastUsedAt: Date?
        public let updatedAt: Date
    }

    public struct VariableDTO: Codable, Equatable, Sendable {
        public let name: String
        public let kind: String
        public let defaultValue: String
        public let options: [String]?
    }

    public struct TagDuplicateHintDTO: Codable, Equatable, Sendable {
        public let tags: [String]
        public let reason: String
    }

    public struct VaultStatsDTO: Codable, Equatable, Sendable {
        public let vaultPath: String
        public let promptCount: Int
        public let pinnedCount: Int
        public let folderCount: Int
        public let folders: [String]
        public let tags: [TagSummary]
        public let similarTagGroups: [TagDuplicateHintDTO]
        public let topUsedPrompts: [PromptSummaryDTO]
        public let unusedPrompts: [PromptSummaryDTO]
        public let skillCount: Int
        public let claudeActiveSkillCount: Int
        public let claudeEstimatedTokens: Int
        public let claudeContextLoadBand: String
    }

    public struct MoveResultDTO: Codable, Equatable, Sendable {
        public let moved: [MovedPromptDTO]
        public let notFound: [String]
    }

    public struct MovedPromptDTO: Codable, Equatable, Sendable {
        public let oldID: String
        public let newID: String
        public let folder: String
    }

    public struct RenameFolderResultDTO: Codable, Equatable, Sendable {
        public let oldFolder: String
        public let newFolder: String
        public let remappedPromptCount: Int
    }

    public struct BatchUpdateResultDTO: Codable, Equatable, Sendable {
        public let updated: [PromptSummaryDTO]
        public let notFound: [String]
    }

    public struct SkillSummaryDTO: Codable, Equatable, Sendable {
        public let slug: String
        public let name: String
        public let description: String
        public let claudeMode: String
        public let linkedRuntimes: [String]
        public let estimatedTokens: Int
        public let loadBand: String
        public let hasScripts: Bool
        public let path: String
    }

    // MARK: - Queries

    public func listPrompts(
        folder: String? = nil,
        tag: String? = nil,
        favoritesOnly: Bool = false,
        unusedOnly: Bool = false,
        sort: PromptSortOrder = .recentlyUsed
    ) throws -> [PromptSummaryDTO] {
        let prompts = try vaultStore.loadPrompts()
        let usage = usageStore.load()
        var filtered = SearchEngine.filterPrompts(
            prompts,
            query: "",
            folder: folder,
            tag: tag,
            favoritesOnly: favoritesOnly,
            sort: sort,
            usage: usage
        )
        if unusedOnly {
            filtered = filtered.filter { (usage[$0.id]?.useCount ?? 0) == 0 }
        }
        return filtered.map { summarize($0, usage: usage) }
    }

    public func searchPrompts(
        query: String,
        folder: String? = nil,
        tag: String? = nil,
        favoritesOnly: Bool = false,
        limit: Int = 25
    ) throws -> [PromptSummaryDTO] {
        let prompts = try vaultStore.loadPrompts()
        let usage = usageStore.load()
        let matched = SearchEngine.filterPrompts(
            prompts,
            query: query,
            folder: folder,
            tag: tag,
            favoritesOnly: favoritesOnly,
            sort: .recentlyUsed,
            usage: usage
        )
        let capped = max(1, min(limit, 200))
        return matched.prefix(capped).map { summarize($0, usage: usage) }
    }

    public func readPrompt(
        idOrTitle: String,
        values: [String: String] = [:],
        render: Bool = false
    ) throws -> PromptDetailDTO {
        let prompts = try vaultStore.loadPrompts()
        let usage = usageStore.load()
        let prompt = try resolveSinglePrompt(idOrTitle, in: prompts)
        let renderedBody: String? = render
            ? prompt.rendered(with: values, context: PromptRenderContext())
            : nil
        return detail(prompt, usage: usage, renderedBody: renderedBody)
    }

    public func listFolders() throws -> [String] {
        let prompts = try vaultStore.loadPrompts()
        return vaultStore.allFolderPaths(prompts: prompts)
    }

    public func vaultStats() throws -> VaultStatsDTO {
        let prompts = try vaultStore.loadPrompts()
        let usage = usageStore.load()
        let folders = vaultStore.allFolderPaths(prompts: prompts)
        let tags = vaultStore.buildTagSummaries(prompts: prompts)
        let skills = (try? skillStore.loadSkills()) ?? []
        let stats = SkillStats.compute(from: skills)

        let topUsed = prompts
            .filter { (usage[$0.id]?.useCount ?? 0) > 0 }
            .sorted { lhs, rhs in
                let l = usage[lhs.id]?.useCount ?? 0
                let r = usage[rhs.id]?.useCount ?? 0
                if l != r { return l > r }
                return (usage[lhs.id]?.lastUsedAt ?? .distantPast) > (usage[rhs.id]?.lastUsedAt ?? .distantPast)
            }
            .prefix(10)
            .map { summarize($0, usage: usage) }

        let unused = prompts
            .filter { (usage[$0.id]?.useCount ?? 0) == 0 }
            .sorted { $0.updatedAt < $1.updatedAt }
            .prefix(20)
            .map { summarize($0, usage: usage) }

        return VaultStatsDTO(
            vaultPath: vaultURL.path,
            promptCount: prompts.count,
            pinnedCount: prompts.filter(\.isFavorite).count,
            folderCount: folders.count,
            folders: folders,
            tags: tags,
            similarTagGroups: detectSimilarTags(tags),
            topUsedPrompts: Array(topUsed),
            unusedPrompts: Array(unused),
            skillCount: skills.count,
            claudeActiveSkillCount: stats.onCount,
            claudeEstimatedTokens: stats.estimatedTokens,
            claudeContextLoadBand: stats.loadBand.rawValue
        )
    }

    public func listSkills() throws -> [SkillSummaryDTO] {
        let skills = try skillStore.loadSkills()
        return skills.map { skill in
            let linked = AgentRuntime.allCases
                .filter { skill.agentStates[$0]?.isInstalled == true }
                .map(\.rawValue)
            return SkillSummaryDTO(
                slug: skill.folderName,
                name: skill.name,
                description: skill.description,
                claudeMode: skill.mode.rawValue,
                linkedRuntimes: linked,
                estimatedTokens: skill.estimatedSessionTokens,
                loadBand: skill.loadBand.rawValue,
                hasScripts: skill.hasExecutableScripts,
                path: skill.displaySourcePath
            )
        }
    }

    // MARK: - Mutations (with atomic `.rune/` metadata migration)

    public func savePrompt(
        id: String? = nil,
        title: String,
        body: String,
        folder: String? = nil,
        tags: [String]? = nil,
        isFavorite: Bool? = nil,
        source: String? = nil,
        target: String? = nil
    ) throws -> PromptDetailDTO {
        try vaultStore.ensureVaultReady(seedIfEmpty: false)
        let prompts = try vaultStore.loadPrompts()
        let usage = usageStore.load()

        if let id, !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var existing = try resolveSinglePrompt(id, in: prompts)
            let oldID = existing.id
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty { existing.title = trimmedTitle }
            existing.body = body
            if let folder { existing.folder = folder }
            if let tags { existing.tags = cleanTags(tags) }
            if let isFavorite { existing.isFavorite = isFavorite }
            if let source {
                let clean = source.trimmingCharacters(in: .whitespacesAndNewlines)
                if clean.isEmpty {
                    existing.extraFrontmatter.removeValue(forKey: "source")
                } else {
                    existing.extraFrontmatter["source"] = clean
                }
            }
            if let target {
                existing.defaultDestinationID = try validateTarget(target)
            }
            let saved = try vaultStore.savePrompt(existing)
            if saved.id != oldID {
                try migratePromptMetadata(from: oldID, to: saved.id)
            }
            return detail(saved, usage: usageStore.load(), renderedBody: nil)
        }

        var extra: [String: String] = [:]
        if let source = source?.trimmingCharacters(in: .whitespacesAndNewlines), !source.isEmpty {
            extra["source"] = source
        }
        if let target, let validatedTarget = try validateTarget(target) {
            extra["target"] = validatedTarget
        }

        let created = try vaultStore.createPrompt(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            folder: folder ?? "",
            tags: cleanTags(tags ?? []),
            isFavorite: isFavorite ?? false,
            extraFrontmatter: extra,
            body: body
        )
        return detail(created, usage: usage, renderedBody: nil)
    }

    public func tagPrompts(
        ids: [String],
        add: [String] = [],
        remove: [String] = [],
        replace: [String]? = nil
    ) throws -> BatchUpdateResultDTO {
        let prompts = try vaultStore.loadPrompts()
        let usage = usageStore.load()
        let addClean = cleanTags(add)
        let removeLower = Set(cleanTags(remove).map { $0.lowercased() })
        let replaceClean = replace.map(cleanTags)

        var updated: [PromptSummaryDTO] = []
        var notFound: [String] = []

        for rawID in ids {
            guard let match = findPrompt(rawID, in: prompts) else {
                notFound.append(rawID)
                continue
            }
            var copy = match
            if let replaceClean {
                copy.tags = replaceClean
            } else {
                var next = copy.tags.filter { !removeLower.contains(cleanSingleTag($0).lowercased()) }
                var seen = Set(next.map { cleanSingleTag($0).lowercased() })
                for tag in addClean {
                    if seen.insert(tag.lowercased()).inserted {
                        next.append(tag)
                    }
                }
                copy.tags = next
            }
            let saved = try vaultStore.savePrompt(copy)
            updated.append(summarize(saved, usage: usage))
        }

        return BatchUpdateResultDTO(updated: updated, notFound: notFound)
    }

    public func movePrompts(ids: [String], toFolder: String) throws -> MoveResultDTO {
        let prompts = try vaultStore.loadPrompts()
        var targets: [PromptItem] = []
        var notFound: [String] = []

        for rawID in ids {
            if let match = findPrompt(rawID, in: prompts) {
                targets.append(match)
            } else {
                notFound.append(rawID)
            }
        }

        let pairs = try vaultStore.batchMove(prompts: targets, toFolder: toFolder)
        var moved: [MovedPromptDTO] = []
        for (oldID, saved) in pairs {
            if oldID != saved.id {
                try migratePromptMetadata(from: oldID, to: saved.id)
            }
            moved.append(MovedPromptDTO(oldID: oldID, newID: saved.id, folder: saved.folder))
        }

        return MoveResultDTO(moved: moved, notFound: notFound)
    }

    public func createFolder(path: String) throws -> String {
        try vaultStore.ensureVaultReady(seedIfEmpty: false)
        return try vaultStore.createFolder(relativePath: path)
    }

    public func renameFolder(from oldFolder: String, to newFolder: String) throws -> RenameFolderResultDTO {
        let remap = try vaultStore.renameFolder(from: oldFolder, to: newFolder)

        // Atomically migrate usage, variable state, and folder default destinations
        if var usage = try? usageStore.loadStrict() {
            let migrated = usageStore.migrateFolderPrefix(from: oldFolder, to: newFolder, in: usage)
            if migrated != usage {
                usage = migrated
                try usageStore.save(usage)
            }
        }
        _ = try? variableStore.migrateFolderPrefix(from: oldFolder, to: newFolder)
        if var destPayload = try? destinationStore.loadStrict(),
           DestinationStore.migrateFolderPrefix(from: oldFolder, to: newFolder, in: &destPayload) {
            try destinationStore.save(destPayload)
        }

        return RenameFolderResultDTO(
            oldFolder: oldFolder,
            newFolder: newFolder,
            remappedPromptCount: remap.count
        )
    }

    public func setPromptMetadata(
        ids: [String],
        favorite: Bool? = nil,
        target: String? = nil,
        clearTarget: Bool = false,
        source: String? = nil,
        clearSource: Bool = false
    ) throws -> BatchUpdateResultDTO {
        let prompts = try vaultStore.loadPrompts()
        let usage = usageStore.load()
        let validatedTarget: String? = clearTarget ? nil : try target.flatMap(validateTarget)

        var updated: [PromptSummaryDTO] = []
        var notFound: [String] = []

        for rawID in ids {
            guard let match = findPrompt(rawID, in: prompts) else {
                notFound.append(rawID)
                continue
            }
            var copy = match
            if let favorite { copy.isFavorite = favorite }
            if clearTarget {
                copy.defaultDestinationID = nil
            } else if let validatedTarget {
                copy.defaultDestinationID = validatedTarget
            }
            if clearSource {
                copy.extraFrontmatter.removeValue(forKey: "source")
            } else if let source {
                let clean = source.trimmingCharacters(in: .whitespacesAndNewlines)
                if clean.isEmpty {
                    copy.extraFrontmatter.removeValue(forKey: "source")
                } else {
                    copy.extraFrontmatter["source"] = clean
                }
            }
            let saved = try vaultStore.savePrompt(copy)
            updated.append(summarize(saved, usage: usage))
        }

        return BatchUpdateResultDTO(updated: updated, notFound: notFound)
    }

    // MARK: - Helpers

    private func migratePromptMetadata(from oldID: String, to newID: String) throws {
        guard oldID != newID else { return }
        if let usage = try? usageStore.loadStrict() {
            let migrated = usageStore.migrateID(from: oldID, to: newID, in: usage)
            if migrated != usage {
                try usageStore.save(migrated)
            }
        }
        _ = try? variableStore.migratePromptID(from: oldID, to: newID)
    }

    private func resolveSinglePrompt(_ idOrTitle: String, in prompts: [PromptItem]) throws -> PromptItem {
        if let found = findPrompt(idOrTitle, in: prompts) {
            return found
        }
        throw NSError(
            domain: "RuneVaultAgentService",
            code: 404,
            userInfo: [NSLocalizedDescriptionKey: "Prompt “\(idOrTitle)” was not found in the vault."]
        )
    }

    private func findPrompt(_ idOrTitle: String, in prompts: [PromptItem]) -> PromptItem? {
        let trimmed = idOrTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exactID = prompts.first(where: { $0.id == trimmed }) {
            return exactID
        }
        if let caseInsensitiveID = prompts.first(where: { $0.id.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return caseInsensitiveID
        }
        if let exactTitle = prompts.first(where: { $0.title.caseInsensitiveCompare(trimmed) == .orderedSame }) {
            return exactTitle
        }
        let withMD = trimmed.hasSuffix(".md") ? trimmed : "\(trimmed).md"
        return prompts.first(where: { $0.fileURL.lastPathComponent.caseInsensitiveCompare(withMD) == .orderedSame })
    }

    private func validateTarget(_ raw: String) throws -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed.lowercased() == "clear" || trimmed.lowercased() == "none" {
            return nil
        }
        if AIDestinationIDHelpers.isPortableBuiltInID(trimmed) {
            return trimmed
        }
        if trimmed.hasPrefix("custom:") {
            return trimmed
        }
        if AIDestinationURLBuilder.validatedWebURL(from: trimmed) != nil {
            return trimmed
        }
        throw NSError(
            domain: "RuneVaultAgentService",
            code: 400,
            userInfo: [NSLocalizedDescriptionKey: "Invalid target “\(trimmed)”. Use a built-in destination (e.g. claude, chatgpt, perplexity, desktop:cursor, desktop:codex, web:gemini) or an https:// URL."]
        )
    }

    private func cleanSingleTag(_ raw: String) -> String {
        raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func cleanTags(_ tags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in tags {
            let clean = cleanSingleTag(raw)
            guard !clean.isEmpty, seen.insert(clean.lowercased()).inserted else { continue }
            result.append(clean)
        }
        return result
    }

    private func summarize(_ prompt: PromptItem, usage: [String: PromptUsageRecord]) -> PromptSummaryDTO {
        let rec = usage[prompt.id]
        return PromptSummaryDTO(
            id: prompt.id,
            title: prompt.title,
            folder: prompt.folder,
            tags: prompt.tags,
            isFavorite: prompt.isFavorite,
            target: prompt.defaultDestinationID,
            source: prompt.extraFrontmatter["source"],
            variables: prompt.variables.map(\.name),
            useCount: rec?.useCount ?? 0,
            lastUsedAt: rec?.lastUsedAt,
            updatedAt: prompt.updatedAt
        )
    }

    private func detail(_ prompt: PromptItem, usage: [String: PromptUsageRecord], renderedBody: String?) -> PromptDetailDTO {
        let rec = usage[prompt.id]
        let vars: [VariableDTO] = prompt.variables.map { v in
            switch v.kind {
            case .text:
                return VariableDTO(name: v.name, kind: "text", defaultValue: v.defaultValue, options: nil)
            case .multiline:
                return VariableDTO(name: v.name, kind: "multiline", defaultValue: v.defaultValue, options: nil)
            case .choice(let options):
                return VariableDTO(name: v.name, kind: "choice", defaultValue: v.defaultValue, options: options)
            case .dynamic(let token):
                return VariableDTO(name: v.name, kind: "dynamic:\(token.rawValue)", defaultValue: v.defaultValue, options: nil)
            }
        }
        return PromptDetailDTO(
            id: prompt.id,
            title: prompt.title,
            folder: prompt.folder,
            tags: prompt.tags,
            isFavorite: prompt.isFavorite,
            target: prompt.defaultDestinationID,
            source: prompt.extraFrontmatter["source"],
            variables: vars,
            body: prompt.body,
            renderedBody: renderedBody,
            useCount: rec?.useCount ?? 0,
            lastUsedAt: rec?.lastUsedAt,
            updatedAt: prompt.updatedAt
        )
    }

    /// Surfaces likely near-duplicate tags (hyphen/underscore differences or simple singular/plural pairs) for cleanup audits.
    private func detectSimilarTags(_ summaries: [TagSummary]) -> [TagDuplicateHintDTO] {
        var groups: [String: [String]] = [:]
        for summary in summaries {
            var stem = summary.name.lowercased()
                .replacingOccurrences(of: "_", with: "")
                .replacingOccurrences(of: "-", with: "")
                .replacingOccurrences(of: " ", with: "")
            if stem.count > 4 && stem.hasSuffix("s") && !stem.hasSuffix("ss") {
                stem.removeLast()
            }
            groups[stem, default: []].append(summary.name)
        }
        return groups.values
            .filter { $0.count >= 2 }
            .sorted { $0[0].localizedCaseInsensitiveCompare($1[0]) == .orderedAscending }
            .map { TagDuplicateHintDTO(tags: $0.sorted(), reason: "Singular/plural or separator variant") }
    }
}
