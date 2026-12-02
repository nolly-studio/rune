import Foundation

// MARK: - Export Options & Token Summary

public struct SetupBundleExportOptions: Equatable, Sendable {
    public var name: String
    public var description: String
    public var author: String?
    public var profile: SkillProfile
    public var skills: [Skill]
    public var prompts: [PromptItem]
    public var mcpServers: [MCPServerRecord]
    public var includeMCPTemplates: Bool
    public var excludedSkillIDs: Set<String>

    public init(
        name: String,
        description: String = "",
        author: String? = nil,
        profile: SkillProfile,
        skills: [Skill],
        prompts: [PromptItem] = [],
        mcpServers: [MCPServerRecord] = [],
        includeMCPTemplates: Bool = true,
        excludedSkillIDs: Set<String> = []
    ) {
        self.name = name
        self.description = description
        self.author = author
        self.profile = profile
        self.skills = skills
        self.prompts = prompts
        self.mcpServers = mcpServers
        self.includeMCPTemplates = includeMCPTemplates
        self.excludedSkillIDs = excludedSkillIDs
    }
}

public struct SetupBundleTokenEstimate: Equatable, Sendable {
    public let skillTokens: Int
    public let mcpTokens: Int
    public let totalTokens: Int
    public let loadBand: ContextLoadBand

    public init(
        skillTokens: Int,
        mcpTokens: Int,
        totalTokens: Int,
        loadBand: ContextLoadBand
    ) {
        self.skillTokens = skillTokens
        self.mcpTokens = mcpTokens
        self.totalTokens = totalTokens
        self.loadBand = loadBand
    }
}

// MARK: - Import Planning Models

public enum SkillImportStatus: Equatable, Hashable, Sendable {
    case newInstall
    case alreadyInstalledIdentical
    case alreadyInstalledConflict(existingSlug: String)
}

public enum SkillImportDecision: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case installNew
    case installAlongside
    case reuseExisting
    case skip

    public var id: String { rawValue }

    public var displayLabel: String {
        switch self {
        case .installNew: return "Install"
        case .installAlongside: return "Install alongside"
        case .reuseExisting: return "Reuse existing"
        case .skip: return "Skip"
        }
    }
}

public struct SkillImportItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let entry: RunePackBundle.SkillEntry
    public let sanitizedSlug: String
    public let status: SkillImportStatus
    public let existingSkillName: String?
    public let defaultDecision: SkillImportDecision
    public let profileMode: SkillMode?
    public let safetyReport: SkillSafetyReport?
    public let scriptFiles: [String]
    public let safetyError: String?
    public let estimatedTokens: Int

    public init(
        id: String,
        entry: RunePackBundle.SkillEntry,
        sanitizedSlug: String,
        status: SkillImportStatus,
        existingSkillName: String? = nil,
        defaultDecision: SkillImportDecision,
        profileMode: SkillMode? = nil,
        safetyReport: SkillSafetyReport? = nil,
        scriptFiles: [String] = [],
        safetyError: String? = nil,
        estimatedTokens: Int = 0
    ) {
        self.id = id
        self.entry = entry
        self.sanitizedSlug = sanitizedSlug
        self.status = status
        self.existingSkillName = existingSkillName
        self.defaultDecision = defaultDecision
        self.profileMode = profileMode
        self.safetyReport = safetyReport
        self.scriptFiles = scriptFiles
        self.safetyError = safetyError
        self.estimatedTokens = estimatedTokens
    }

    public var isBlocked: Bool {
        safetyError != nil
    }

    public var hasScripts: Bool {
        !scriptFiles.isEmpty || (safetyReport?.hasScripts ?? false)
    }

    public var availableDecisions: [SkillImportDecision] {
        guard !isBlocked else { return [.skip] }
        switch status {
        case .newInstall:
            return [.installNew, .skip]
        case .alreadyInstalledIdentical:
            return [.reuseExisting, .installAlongside, .skip]
        case .alreadyInstalledConflict:
            return [.reuseExisting, .installAlongside, .skip]
        }
    }
}

public struct ProfileImportPreview: Equatable, Sendable {
    public let originalName: String
    public let suggestedName: String
    public let hasNameConflict: Bool
    public let modes: [String: SkillMode]
    public let defaultUnlistedMode: SkillMode
    public let mcpStates: [String: [String: Bool]]?
    public var applyImmediately: Bool

    public init(
        originalName: String,
        suggestedName: String,
        hasNameConflict: Bool,
        modes: [String: SkillMode],
        defaultUnlistedMode: SkillMode,
        mcpStates: [String: [String: Bool]]? = nil,
        applyImmediately: Bool = false
    ) {
        self.originalName = originalName
        self.suggestedName = suggestedName
        self.hasNameConflict = hasNameConflict
        self.modes = modes
        self.defaultUnlistedMode = defaultUnlistedMode
        self.mcpStates = mcpStates
        self.applyImmediately = applyImmediately
    }
}

public struct MCPImportSelection: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { entry.name }
    public let entry: RunePackBundle.MCPServerEntry
    public let targetHarnesses: [MCPHarness]
    public let envValues: [String: String]

    public init(
        entry: RunePackBundle.MCPServerEntry,
        targetHarnesses: [MCPHarness],
        envValues: [String: String]
    ) {
        self.entry = entry
        self.targetHarnesses = targetHarnesses
        self.envValues = envValues
    }
}

public struct MCPImportItem: Identifiable, Equatable, Sendable {
    public var id: String { entry.name }
    public let entry: RunePackBundle.MCPServerEntry
    public var isSelected: Bool
    public var targetHarnesses: [MCPHarness]
    public var envValues: [String: String]

    public init(
        entry: RunePackBundle.MCPServerEntry,
        isSelected: Bool = false,
        targetHarnesses: [MCPHarness],
        envValues: [String: String]
    ) {
        self.entry = entry
        self.isSelected = isSelected
        self.targetHarnesses = targetHarnesses
        self.envValues = envValues
    }

    public var requiredEnvKeys: [String] {
        entry.envPlaceholders.keys.sorted()
    }

    public var missingEnvKeys: [String] {
        requiredEnvKeys.filter {
            (envValues[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    public func toSelection() -> MCPImportSelection {
        MCPImportSelection(
            entry: entry,
            targetHarnesses: targetHarnesses,
            envValues: envValues
        )
    }
}

public struct SetupBundleImportPlan: Equatable, Sendable {
    public let bundle: RunePackBundle
    public let skills: [SkillImportItem]
    public let promptCandidates: [IngestCandidate]
    public let profilePreview: ProfileImportPreview?
    public let mcpItems: [MCPImportItem]

    public init(
        bundle: RunePackBundle,
        skills: [SkillImportItem],
        promptCandidates: [IngestCandidate],
        profilePreview: ProfileImportPreview?,
        mcpItems: [MCPImportItem]
    ) {
        self.bundle = bundle
        self.skills = skills
        self.promptCandidates = promptCandidates
        self.profilePreview = profilePreview
        self.mcpItems = mcpItems
    }

    public var hasScriptWarnings: Bool {
        skills.contains(where: \.hasScripts)
    }

    public var blockedSkillCount: Int {
        skills.filter(\.isBlocked).count
    }

    public var conflictSkillCount: Int {
        skills.filter {
            if case .alreadyInstalledConflict = $0.status { return true }
            return false
        }.count
    }

    public var totalScriptFilesCount: Int {
        skills.reduce(0) { $0 + $1.scriptFiles.count }
    }

    public var defaultSkillDecisions: [String: SkillImportDecision] {
        Dictionary(uniqueKeysWithValues: skills.map { ($0.id, $0.defaultDecision) })
    }

    public var estimatedProfileTokens: Int {
        skills.reduce(0) { total, item in
            guard !item.isBlocked else { return total }
            let mode = item.profileMode ?? profilePreview?.defaultUnlistedMode ?? .on
            switch mode {
            case .on:
                return total + item.estimatedTokens
            case .nameOnly:
                let chars = item.entry.name.count + 4
                return total + max(1, Int((Double(chars) / 4.0).rounded()))
            case .userInvocableOnly, .off:
                return total
            }
        }
    }
}

// MARK: - Setup Bundle Builder

public enum SetupBundleBuilder {
    /// Returns true if the decoded `.runepack` bundle represents a v2 Setup Bundle.
    public static func isSetupBundle(_ bundle: RunePackBundle) -> Bool {
        bundle.kind == .setup || bundle.profile != nil || !bundle.mcpServers.isEmpty
    }

    /// Returns true if a `Skill` is Rune's built-in `save-to-rune` companion skill, which is never exported.
    public static func isCompanionSkill(_ skill: Skill) -> Bool {
        if isCompanionSkillIdentifier(skill.folderName)
            || isCompanionSkillIdentifier(skill.id)
            || isCompanionSkillIdentifier(skill.name) {
            return true
        }
        return RuneCompanionSkill.isManaged(skill.rawMarkdown)
    }

    /// Returns true if a skill slug or key identifies Rune's built-in `save-to-rune` companion skill.
    public static func isCompanionSkillIdentifier(_ raw: String) -> Bool {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return false }
        if trimmed == RuneCompanionSkill.slug {
            return true
        }
        return PromptPackCodec.sanitizedSkillSlug(trimmed) == RuneCompanionSkill.slug
    }

    /// Builds a portable `.runepack` v2 Setup Bundle with companion skills excluded and all MCP secrets scrubbed.
    public static func buildBundle(options: SetupBundleExportOptions) -> RunePackBundle {
        let excludedIDs = options.excludedSkillIDs
        var excludedKeys = Set(excludedIDs.map { $0.lowercased() })

        var includedSkills: [Skill] = []
        includedSkills.reserveCapacity(options.skills.count)

        for skill in options.skills {
            if isCompanionSkill(skill) {
                excludedKeys.insert(skill.id.lowercased())
                excludedKeys.insert(skill.folderName.lowercased())
                excludedKeys.insert(skill.name.lowercased())
                continue
            }

            let isExcluded = excludedIDs.contains(skill.id)
                || excludedIDs.contains(skill.folderName)
                || excludedIDs.contains(skill.name)
            if isExcluded {
                excludedKeys.insert(skill.id.lowercased())
                excludedKeys.insert(skill.folderName.lowercased())
                excludedKeys.insert(skill.name.lowercased())
                continue
            }

            includedSkills.append(skill)
        }

        let includedSkillKeys: Set<String> = {
            var keys = Set<String>()
            for skill in includedSkills {
                keys.insert(skill.id.lowercased())
                keys.insert(skill.folderName.lowercased())
                keys.insert(skill.name.lowercased())
            }
            return keys
        }()

        // Filter profile modes: always strip `save-to-rune` and explicitly excluded skills.
        // When skills are supplied, also omit mode entries for skills not in the exported bundle.
        var filteredModes: [String: SkillMode] = [:]
        for (skillKey, mode) in options.profile.modes {
            let lowered = skillKey.lowercased()
            if isCompanionSkillIdentifier(skillKey) || excludedKeys.contains(lowered) {
                continue
            }
            if !options.skills.isEmpty && !includedSkillKeys.contains(lowered) {
                continue
            }
            filteredModes[skillKey] = mode
        }

        let trimmedName = options.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackProfileName = options.profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedName: String
        if !trimmedName.isEmpty {
            resolvedName = trimmedName
        } else if !fallbackProfileName.isEmpty {
            resolvedName = fallbackProfileName
        } else {
            resolvedName = "Rune Setup"
        }

        let resolvedProfileName = fallbackProfileName.isEmpty ? resolvedName : fallbackProfileName

        // Reuse PromptPackCodec.makeBundle for prompt target sanitization (AIDestinationIDHelpers.isPortableBuiltInID)
        // and skill file safety limits (maxSkillFilesPerPack, maxSkillFileBytes, maxSkillTotalBytes).
        let baseBundle = PromptPackCodec.makeBundle(
            prompts: options.prompts,
            skills: includedSkills,
            name: resolvedName,
            description: options.description.trimmingCharacters(in: .whitespacesAndNewlines),
            author: options.author
        )

        // Enforce PromptPackCodec.maxSkillTotalBytes per skill entry as an additional guard.
        let safeSkillEntries: [RunePackBundle.SkillEntry] = baseBundle.skills.map { entry in
            enforceTotalBytesLimit(on: entry)
        }

        let mcpEntries: [RunePackBundle.MCPServerEntry]
        let filteredMCPStates: [String: [String: Bool]]?

        if options.includeMCPTemplates {
            var seenServerNames = Set<String>()
            var entries: [RunePackBundle.MCPServerEntry] = []
            for server in options.mcpServers {
                guard seenServerNames.insert(server.name).inserted else { continue }
                let profileEnabledHarnesses: [MCPHarness] = {
                    guard let map = options.profile.mcpStates?[server.name] else { return [] }
                    return MCPHarness.allCases.filter { map[$0.rawValue] == true }
                }()
                let combinedHarnesses = preferredHarnesses(
                    for: server,
                    profileHarnesses: profileEnabledHarnesses
                )
                entries.append(
                    makeScrubbedMCPEntry(
                        from: server,
                        rawEnv: nil,
                        harnessesOverride: combinedHarnesses,
                        notes: nil
                    )
                )
            }
            mcpEntries = entries

            if let rawMCPStates = options.profile.mcpStates {
                if options.mcpServers.isEmpty {
                    filteredMCPStates = rawMCPStates
                } else {
                    let includedServerNames = Set(entries.map(\.name))
                    let kept = rawMCPStates.filter { includedServerNames.contains($0.key) }
                    filteredMCPStates = kept.isEmpty ? nil : kept
                }
            } else {
                filteredMCPStates = nil
            }
        } else {
            mcpEntries = []
            filteredMCPStates = nil
        }

        let profileEntry = RunePackBundle.ProfileEntry(
            name: resolvedProfileName,
            modes: filteredModes,
            defaultUnlistedMode: options.profile.defaultUnlistedMode,
            mcpStates: filteredMCPStates
        )

        return RunePackBundle(
            version: RunePackBundle.currentVersion,
            kind: .setup,
            name: resolvedName,
            description: baseBundle.description,
            author: baseBundle.author,
            createdAt: baseBundle.createdAt,
            prompts: baseBundle.prompts,
            skills: safeSkillEntries,
            profile: profileEntry,
            mcpServers: mcpEntries
        )
    }

    /// Converts an `MCPServerRecord` (plus optional raw env dictionary) into a strictly scrubbed `MCPServerEntry`.
    /// Every environment variable key is mapped to `${KEY}` and zero raw secret values are preserved.
    public static func makeScrubbedMCPEntry(
        from server: MCPServerRecord,
        rawEnv: [String: String]? = nil,
        harnessesOverride: [MCPHarness]? = nil,
        notes: String? = nil
    ) -> RunePackBundle.MCPServerEntry {
        var placeholderInput: [String: String] = [:]
        for key in server.envKeys {
            let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanKey.isEmpty else { continue }
            placeholderInput[cleanKey] = ""
        }
        if let rawEnv {
            for key in rawEnv.keys {
                let cleanKey = key.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !cleanKey.isEmpty else { continue }
                placeholderInput[cleanKey] = ""
            }
        }

        let scrubbedEnv = SecretScrubber.scrubEnvToPlaceholders(placeholderInput)
        let sanitizedArgs = server.args.map(scrubInlineSecretArg)
        let sanitizedURL = server.url.map(scrubInlineSecretURL)

        let harnesses = harnessesOverride ?? preferredHarnesses(for: server, profileHarnesses: [])
        let cleanNotes = notes?.trimmingCharacters(in: .whitespacesAndNewlines)

        return RunePackBundle.MCPServerEntry(
            name: server.name,
            transport: server.transport,
            command: server.command,
            args: sanitizedArgs,
            url: sanitizedURL,
            envPlaceholders: scrubbedEnv,
            harnesses: harnesses.map(\.rawValue),
            notes: (cleanNotes?.isEmpty == false) ? cleanNotes : nil
        )
    }

    /// Estimates startup context token overhead for a profile's included skills and optional MCP servers.
    public static func estimatedStartupTokens(
        profile: SkillProfile,
        skills: [Skill],
        excludedSkillIDs: Set<String> = [],
        mcpServers: [MCPServerRecord] = [],
        includeMCPTemplates: Bool = false
    ) -> SetupBundleTokenEstimate {
        var skillChars = 0
        for skill in skills {
            if isCompanionSkill(skill) { continue }
            if excludedSkillIDs.contains(skill.id)
                || excludedSkillIDs.contains(skill.folderName)
                || excludedSkillIDs.contains(skill.name) {
                continue
            }
            let effectiveMode = profile.mode(forSkillNamed: skill.name)
            switch effectiveMode {
            case .on:
                skillChars += skill.descriptionCharCount
            case .nameOnly:
                skillChars += skill.name.count + 4
            case .userInvocableOnly, .off:
                break
            }
        }
        let skillTokens = skillChars == 0 ? 0 : max(1, Int((Double(skillChars) / 4.0).rounded()))

        let mcpTokens: Int
        if includeMCPTemplates {
            mcpTokens = mcpServers.reduce(0) { total, server in
                let enabledInClaude: Bool = {
                    if let map = profile.mcpStates?[server.name] {
                        return map[MCPHarness.claudeCode.rawValue] == true
                            || map[MCPHarness.claudeDesktop.rawValue] == true
                    }
                    return server.isEnabled(in: .claudeCode)
                        || server.isEnabled(in: .claudeDesktop)
                        || !server.isEnabledAnywhere
                }()
                return total + (enabledInClaude ? max(0, server.estimatedTokens) : 0)
            }
        } else {
            mcpTokens = 0
        }

        let totalTokens = skillTokens + mcpTokens
        return SetupBundleTokenEstimate(
            skillTokens: skillTokens,
            mcpTokens: mcpTokens,
            totalTokens: totalTokens,
            loadBand: ContextLoadBand.forTotalTokens(totalTokens)
        )
    }

    // MARK: - Shareable Markdown Summary Card

    /// Formats a v2 Setup Bundle into a crisp README / Slack / X-ready Markdown summary card.
    /// Never prints secret values — only env variable names / placeholders.
    public static func formatSetupSummaryForShare(bundle: RunePackBundle) -> String {
        var lines: [String] = []

        let title = bundle.name.trimmingCharacters(in: .whitespacesAndNewlines)
        lines.append("## \(title.isEmpty ? "Rune Setup Bundle" : title)")

        var metaParts: [String] = []
        if let author = bundle.author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
            metaParts.append("By \(author)")
        }
        metaParts.append("Rune Setup Bundle (.runepack v\(bundle.version))")
        lines.append("_\(metaParts.joined(separator: " · "))_")

        let cleanDesc = bundle.description.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanDesc.isEmpty {
            lines.append("")
            lines.append(cleanDesc)
        }

        // Skills & Profile Modes table
        let profile = bundle.profile
        if !bundle.skills.isEmpty || (profile?.modes.isEmpty == false) {
            lines.append("")
            if let profile {
                let profileTitle = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
                let heading = profileTitle.isEmpty || profileTitle.caseInsensitiveCompare(title) == .orderedSame
                    ? "### Skills (\(bundle.skills.count))"
                    : "### Profile: \(profileTitle) · Skills (\(bundle.skills.count))"
                lines.append(heading)
            } else {
                lines.append("### Skills (\(bundle.skills.count))")
            }

            lines.append("")
            lines.append("| Skill | Mode | Summary |")
            lines.append("| --- | --- | --- |")

            if !bundle.skills.isEmpty {
                for entry in bundle.skills {
                    let mode = profileMode(for: entry, in: profile) ?? profile?.defaultUnlistedMode ?? .on
                    var summary = sanitizeMarkdownCell(entry.description)
                    if let decoded = try? PromptPackCodec.decodeSkillFiles(from: entry) {
                        let safety = SkillSafetyReport.analyze(files: decoded)
                        if safety.hasScripts {
                            let scriptNote = "Includes \(safety.scriptFiles.count) \(safety.scriptFiles.count == 1 ? "script" : "scripts")"
                            summary = summary.isEmpty ? scriptNote : "\(summary) (\(scriptNote))"
                        }
                    }
                    let cellName = sanitizeMarkdownCell(entry.name.isEmpty ? entry.slug : entry.name)
                    lines.append("| `\(cellName)` | \(mode.label) | \(summary.isEmpty ? "—" : summary) |")
                }
            } else if let profile {
                for key in profile.modes.keys.sorted() {
                    guard !isCompanionSkillIdentifier(key), let mode = profile.modes[key] else { continue }
                    lines.append("| `\(sanitizeMarkdownCell(key))` | \(mode.label) | — |")
                }
            }

            if let profile {
                lines.append("")
                lines.append("_Unlisted skills default to: \(profile.defaultUnlistedMode.label)_")
            }
        }

        // Companion Prompts
        if !bundle.prompts.isEmpty {
            lines.append("")
            lines.append("### Prompts (\(bundle.prompts.count))")
            lines.append("")
            for prompt in bundle.prompts {
                let promptTitle = prompt.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let displayTitle = promptTitle.isEmpty ? "Untitled Prompt" : promptTitle
                var details: [String] = []
                let folder = prompt.folder.trimmingCharacters(in: .whitespacesAndNewlines)
                if !folder.isEmpty {
                    details.append(folder)
                }
                let cleanTags = prompt.tags
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
                    .filter { !$0.isEmpty }
                if !cleanTags.isEmpty {
                    details.append(cleanTags.map { "#\($0)" }.joined(separator: " "))
                }
                if details.isEmpty {
                    lines.append("- **\(displayTitle)**")
                } else {
                    lines.append("- **\(displayTitle)** _(\(details.joined(separator: " · ")))_")
                }
            }
        }

        // MCP Servers (keys only — never secret values)
        if !bundle.mcpServers.isEmpty {
            lines.append("")
            lines.append("### MCP Servers (\(bundle.mcpServers.count))")
            lines.append("")
            for server in bundle.mcpServers {
                var parts: [String] = []
                let harnessLabels = server.harnesses.compactMap { MCPHarness(rawValue: $0)?.displayName }
                if !harnessLabels.isEmpty {
                    parts.append("Harnesses: \(harnessLabels.joined(separator: ", "))")
                }
                let envKeys = server.envPlaceholders.keys
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .sorted()
                if !envKeys.isEmpty {
                    let formattedVars = envKeys.map { "`\($0)`" }.joined(separator: ", ")
                    parts.append("Env vars: \(formattedVars)")
                }
                let suffix = parts.isEmpty ? "" : " — \(parts.joined(separator: " · "))"
                lines.append("- **`\(server.name)`** (`\(server.transport.displayLabel)`)\(suffix)")
            }
        }

        lines.append("")
        lines.append("_Import this `.runepack` file in Rune to review and install locally. All MCP environment secrets are scrubbed to `${VAR}` placeholders._")

        return lines.joined(separator: "\n")
    }

    // MARK: - Import Planner

    /// Inspects a decoded `.runepack` Setup Bundle against local skills and profiles to produce a safe pre-commit review plan.
    public static func planImport(
        for bundle: RunePackBundle,
        existingSkills: [Skill],
        existingProfiles: [SkillProfile]
    ) -> SetupBundleImportPlan {
        // 1. Skills diff & safety inspection
        var seenItemIDs = Set<String>()
        let skillItems: [SkillImportItem] = bundle.skills.enumerated().map { idx, entry in
            let rawSlug = entry.slug.trimmingCharacters(in: .whitespacesAndNewlines)
            let sanitizedSlug = PromptPackCodec.sanitizedSkillSlug(rawSlug.isEmpty ? entry.name : rawSlug)
            let itemID = seenItemIDs.insert(sanitizedSlug).inserted
                ? sanitizedSlug
                : "\(sanitizedSlug)-\(idx + 1)"

            let mode = profileMode(for: entry, in: bundle.profile)
            let descChars = entry.description.trimmingCharacters(in: .whitespacesAndNewlines).count
            let estimatedTokens = descChars == 0 ? 0 : max(1, Int((Double(descChars) / 4.0).rounded()))

            if isCompanionSkillIdentifier(sanitizedSlug) || isCompanionSkillIdentifier(entry.name) {
                return SkillImportItem(
                    id: itemID,
                    entry: entry,
                    sanitizedSlug: sanitizedSlug,
                    status: .alreadyInstalledConflict(existingSlug: RuneCompanionSkill.slug),
                    existingSkillName: RuneCompanionSkill.slug,
                    defaultDecision: .skip,
                    profileMode: mode,
                    safetyReport: nil,
                    scriptFiles: [],
                    safetyError: "Blocked bundled skill “\(sanitizedSlug)” because it conflicts with Rune’s companion skill.",
                    estimatedTokens: estimatedTokens
                )
            }

            let decodedFiles: [String: Data]
            do {
                decodedFiles = try PromptPackCodec.decodeSkillFiles(from: entry)
            } catch {
                return SkillImportItem(
                    id: itemID,
                    entry: entry,
                    sanitizedSlug: sanitizedSlug,
                    status: .newInstall,
                    existingSkillName: nil,
                    defaultDecision: .skip,
                    profileMode: mode,
                    safetyReport: nil,
                    scriptFiles: [],
                    safetyError: error.localizedDescription,
                    estimatedTokens: estimatedTokens
                )
            }

            let safety = SkillSafetyReport.analyze(files: decodedFiles)
            let scriptPaths = decodedFiles.keys.sorted().filter {
                SkillSafetyReport.isScriptRelativePath($0) || safety.scriptFiles.contains($0)
            }

            if let existing = findMatchingExistingSkill(
                sanitizedSlug: sanitizedSlug,
                entryName: entry.name,
                in: existingSkills
            ) {
                let identical = isSkillContentIdentical(decodedFiles: decodedFiles, to: existing)
                let status: SkillImportStatus = identical
                    ? .alreadyInstalledIdentical
                    : .alreadyInstalledConflict(existingSlug: existing.folderName)
                // Default safely to reusing the existing skill so local customizations are never silently overwritten.
                return SkillImportItem(
                    id: itemID,
                    entry: entry,
                    sanitizedSlug: sanitizedSlug,
                    status: status,
                    existingSkillName: existing.name,
                    defaultDecision: .reuseExisting,
                    profileMode: mode,
                    safetyReport: safety,
                    scriptFiles: scriptPaths,
                    safetyError: nil,
                    estimatedTokens: estimatedTokens
                )
            } else {
                return SkillImportItem(
                    id: itemID,
                    entry: entry,
                    sanitizedSlug: sanitizedSlug,
                    status: .newInstall,
                    existingSkillName: nil,
                    defaultDecision: .installNew,
                    profileMode: mode,
                    safetyReport: safety,
                    scriptFiles: scriptPaths,
                    safetyError: nil,
                    estimatedTokens: estimatedTokens
                )
            }
        }

        // 2. Companion prompts -> IngestCandidates (filtering non-portable target IDs)
        let promptCandidates: [IngestCandidate] = bundle.prompts.enumerated().compactMap { idx, entry in
            let body = entry.body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return nil }
            let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let folder = entry.folder.trimmingCharacters(in: .whitespacesAndNewlines)
            let source = (entry.source ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let rawTarget = (entry.target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let portableTarget = AIDestinationIDHelpers.isPortableBuiltInID(rawTarget) ? rawTarget : ""
            return IngestCandidate(
                id: "setup-prompt-\(idx)-\(PromptPackCodec.sanitizedFilenameStem(from: title, fallback: "prompt"))",
                title: title.isEmpty ? "Imported Prompt \(idx + 1)" : title,
                folder: folder,
                tags: entry.tags,
                source: source,
                target: portableTarget,
                body: body,
                isIncluded: true
            )
        }

        // 3. Profile preview with automatic name disambiguation
        let profilePreview: ProfileImportPreview? = bundle.profile.map { profileEntry in
            let rawName = profileEntry.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let baseName = rawName.isEmpty ? bundle.name.trimmingCharacters(in: .whitespacesAndNewlines) : rawName
            let cleanBase = baseName.isEmpty ? "Imported Setup" : baseName
            let (suggestedName, hasConflict) = disambiguateProfileName(cleanBase, existingProfiles: existingProfiles)
            let cleanModes = profileEntry.modes.filter { !isCompanionSkillIdentifier($0.key) }

            return ProfileImportPreview(
                originalName: cleanBase,
                suggestedName: suggestedName,
                hasNameConflict: hasConflict,
                modes: cleanModes,
                defaultUnlistedMode: profileEntry.defaultUnlistedMode,
                mcpStates: profileEntry.mcpStates,
                applyImmediately: false
            )
        }

        // 4. MCP templates — ALWAYS unchecked by default (`isSelected = false`) for explicit opt-in security
        let mcpItems: [MCPImportItem] = bundle.mcpServers.map { entry in
            let parsedHarnesses = entry.harnesses.compactMap(MCPHarness.init(rawValue:))
            let targetHarnesses = parsedHarnesses.isEmpty ? [.claudeCode] : parsedHarnesses
            var envValues: [String: String] = [:]
            for key in entry.envPlaceholders.keys {
                let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty else { continue }
                envValues[trimmed] = ""
            }
            return MCPImportItem(
                entry: entry,
                isSelected: false,
                targetHarnesses: targetHarnesses,
                envValues: envValues
            )
        }

        return SetupBundleImportPlan(
            bundle: bundle,
            skills: skillItems,
            promptCandidates: promptCandidates,
            profilePreview: profilePreview,
            mcpItems: mcpItems
        )
    }

    // MARK: - Private Helpers

    private static func preferredHarnesses(
        for server: MCPServerRecord,
        profileHarnesses: [MCPHarness]
    ) -> [MCPHarness] {
        let union = Set(server.enabledHarnesses).union(profileHarnesses)
        if !union.isEmpty {
            return MCPHarness.allCases.filter { union.contains($0) }
        }
        let configured = MCPHarness.allCases.filter { harness in
            if let state = server.harnessStates[harness] {
                return state != .notConfigured
            }
            return false
        }
        return configured
    }

    private static func enforceTotalBytesLimit(on entry: RunePackBundle.SkillEntry) -> RunePackBundle.SkillEntry {
        var kept: [String: String] = [:]
        var totalBytes = 0

        // Always prioritize SKILL.md first
        if let skillMD = entry.filesBase64["SKILL.md"],
           let data = Data(base64Encoded: skillMD, options: .ignoreUnknownCharacters),
           data.count <= PromptPackCodec.maxSkillFileBytes {
            kept["SKILL.md"] = skillMD
            totalBytes += data.count
        }

        for path in entry.filesBase64.keys.sorted() where path != "SKILL.md" {
            guard kept.count < PromptPackCodec.maxSkillFilesPerPack,
                  let encoded = entry.filesBase64[path],
                  let data = Data(base64Encoded: encoded, options: .ignoreUnknownCharacters),
                  data.count <= PromptPackCodec.maxSkillFileBytes else {
                continue
            }
            if totalBytes + data.count <= PromptPackCodec.maxSkillTotalBytes {
                kept[path] = encoded
                totalBytes += data.count
            }
        }

        return RunePackBundle.SkillEntry(
            slug: entry.slug,
            name: entry.name,
            description: entry.description,
            filesBase64: kept
        )
    }

    private static func scrubInlineSecretArg(_ arg: String) -> String {
        guard let eqIdx = arg.firstIndex(of: "=") else { return arg }
        let rawKey = String(arg[..<eqIdx])
        let rawValue = String(arg[arg.index(after: eqIdx)...])
        guard !rawValue.isEmpty, !(rawValue.hasPrefix("${") && rawValue.hasSuffix("}")) else {
            return arg
        }
        let cleanKey = rawKey.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard SecretScrubber.isSecretKey(cleanKey) else { return arg }
        let placeholderName = cleanKey
            .uppercased()
            .replacingOccurrences(of: "-", with: "_")
        return "\(rawKey)=\(SecretScrubber.placeholder(forKey: placeholderName))"
    }

    private static func scrubInlineSecretURL(_ rawURL: String) -> String {
        guard var components = URLComponents(string: rawURL),
              let queryItems = components.queryItems,
              !queryItems.isEmpty else {
            return rawURL
        }
        var didModify = false
        let scrubbedItems: [URLQueryItem] = queryItems.map { item in
            guard SecretScrubber.isSecretKey(item.name),
                  let val = item.value,
                  !val.isEmpty,
                  !(val.hasPrefix("${") && val.hasSuffix("}")) else {
                return item
            }
            didModify = true
            let placeholderKey = item.name
                .uppercased()
                .replacingOccurrences(of: "-", with: "_")
            return URLQueryItem(name: item.name, value: SecretScrubber.placeholder(forKey: placeholderKey))
        }
        guard didModify else { return rawURL }
        components.queryItems = scrubbedItems
        return components.string ?? rawURL
    }

    private static func profileMode(
        for entry: RunePackBundle.SkillEntry,
        in profile: RunePackBundle.ProfileEntry?
    ) -> SkillMode? {
        guard let profile else { return nil }
        if let exact = profile.modes[entry.name] { return exact }
        if let bySlug = profile.modes[entry.slug] { return bySlug }
        if let ci = profile.modes.first(where: {
            $0.key.caseInsensitiveCompare(entry.name) == .orderedSame
                || $0.key.caseInsensitiveCompare(entry.slug) == .orderedSame
        }) {
            return ci.value
        }
        return nil
    }

    private static func findMatchingExistingSkill(
        sanitizedSlug: String,
        entryName: String,
        in existingSkills: [Skill]
    ) -> Skill? {
        if let exactSlug = existingSkills.first(where: {
            $0.folderName.caseInsensitiveCompare(sanitizedSlug) == .orderedSame
                || $0.id.caseInsensitiveCompare(sanitizedSlug) == .orderedSame
        }) {
            return exactSlug
        }
        let trimmedName = entryName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return nil }
        return existingSkills.first(where: {
            $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame
        })
    }

    private static func isSkillContentIdentical(
        decodedFiles: [String: Data],
        to existingSkill: Skill
    ) -> Bool {
        guard !decodedFiles.isEmpty else { return false }
        let bundledHash = SkillLockStore.computeContentHash(files: decodedFiles)

        let existingDir = existingSkill.markdownFileURL.deletingLastPathComponent()
        if FileManager.default.fileExists(atPath: existingSkill.markdownFileURL.path),
           let existingDirHash = SkillLockStore.computeDirectoryHash(at: existingDir) {
            return existingDirHash == bundledHash
        }

        // Fallback for in-memory Skill fixtures whose files are not materialized on disk
        if decodedFiles.count == 1, let bundledSkillMD = decodedFiles["SKILL.md"] {
            let bundledText = String(decoding: bundledSkillMD, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let existingText = existingSkill.rawMarkdown
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return bundledText == existingText
        }
        return false
    }

    private static func disambiguateProfileName(
        _ baseName: String,
        existingProfiles: [SkillProfile]
    ) -> (suggestedName: String, hasConflict: Bool) {
        let existingLower = Set(
            existingProfiles.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        )
        guard existingLower.contains(baseName.lowercased()) else {
            return (baseName, false)
        }
        var suffix = 2
        while existingLower.contains("\(baseName) (\(suffix))".lowercased()) {
            suffix += 1
        }
        return ("\(baseName) (\(suffix))", true)
    }

    private static func sanitizeMarkdownCell(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "|", with: "\\|")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - PromptPackCodec v2 Setup Helpers

extension PromptPackCodec {
    /// Returns true if the decoded `.runepack` bundle is a v2 Setup Bundle.
    public static func isSetupBundle(_ bundle: RunePackBundle) -> Bool {
        SetupBundleBuilder.isSetupBundle(bundle)
    }

    /// Builds a v2 Setup Bundle from `SetupBundleExportOptions`.
    public static func makeSetupBundle(options: SetupBundleExportOptions) -> RunePackBundle {
        SetupBundleBuilder.buildBundle(options: options)
    }

    /// Formats a v2 Setup Bundle as a shareable Markdown summary card.
    public static func formatSetupSummaryForShare(bundle: RunePackBundle) -> String {
        SetupBundleBuilder.formatSetupSummaryForShare(bundle: bundle)
    }

    /// Plans a safe, reviewable import for a v2 Setup Bundle against current local skills and profiles.
    public static func planSetupBundleImport(
        for bundle: RunePackBundle,
        existingSkills: [Skill],
        existingProfiles: [SkillProfile]
    ) -> SetupBundleImportPlan {
        SetupBundleBuilder.planImport(
            for: bundle,
            existingSkills: existingSkills,
            existingProfiles: existingProfiles
        )
    }
}
