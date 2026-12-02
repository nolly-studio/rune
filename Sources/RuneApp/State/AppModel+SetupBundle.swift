import Foundation
import AppKit
import UniformTypeIdentifiers
import RuneCore

extension AppModel {
    private static var setupBundleContentType: UTType {
        UTType(RunePackBundle.utTypeIdentifier)
            ?? UTType(filenameExtension: RunePackBundle.fileExtension, conformingTo: .json)
            ?? .json
    }

    // MARK: - Setup Bundle Export

    func openSetupBundleExport(for profile: SkillProfile) {
        pendingSetupBundleProfile = profile
    }

    @discardableResult
    func saveSetupBundle(_ bundle: RunePackBundle, suggestedStem: String) -> Bool {
        let data: Data
        do {
            data = try PromptPackCodec.encode(bundle)
        } catch {
            errorBannerMessage = error.localizedDescription
            return false
        }

        let cleanStem = PromptPackCodec.sanitizedFilenameStem(
            from: suggestedStem.isEmpty ? bundle.name : suggestedStem,
            fallback: "setup-bundle"
        )

        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.setupBundleContentType]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(cleanStem).\(RunePackBundle.fileExtension)"
        panel.prompt = "Save Setup Bundle"
        panel.message = "Save a portable .runepack v2 setup bundle. All MCP environment secrets are scrubbed to placeholders."

        guard panel.runModal() == .OK, let url = panel.url else { return false }

        do {
            try data.write(to: url, options: .atomic)
            showToast("Saved \(url.lastPathComponent)")
            return true
        } catch {
            errorBannerMessage = error.localizedDescription
            return false
        }
    }

    func copySetupSummaryCard(_ bundle: RunePackBundle) {
        let card = SetupBundleBuilder.formatSetupSummaryForShare(bundle: bundle)
        guard !card.isEmpty else {
            showToast("Nothing to copy for this setup bundle")
            return
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(card, forType: .string)
        showToast("Copied Markdown setup card")
    }

    func makeTemporarySetupShareURL(_ bundle: RunePackBundle, suggestedStem: String) throws -> URL {
        let data = try PromptPackCodec.encode(bundle)
        let cleanStem = PromptPackCodec.sanitizedFilenameStem(
            from: suggestedStem.isEmpty ? bundle.name : suggestedStem,
            fallback: "setup-bundle"
        )

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-setup-share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let fileURL = dir.appendingPathComponent(
            "\(cleanStem).\(RunePackBundle.fileExtension)",
            isDirectory: false
        )
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    // MARK: - Setup Bundle Import

    @discardableResult
    func commitSetupBundleImport(
        plan: SetupBundleImportPlan,
        skillDecisions: [String: SkillImportDecision],
        promptCandidates: [IngestCandidate],
        mcpSelections: [MCPImportSelection],
        profileName: String,
        applyProfileNow: Bool,
        installMCPHandler: ((MCPImportSelection) throws -> Void)? = nil
    ) -> Bool {
        markInternalWrite()

        let fm = FileManager.default
        let effectiveRuntimes = detectedRuntimes.isEmpty ? [.claude] : detectedRuntimes
        let existingSkillNamesLower = Set(skills.map { $0.name.lowercased() })

        var installedSkillsCount = 0
        var reusedSkillsCount = 0
        var importedPromptsCount = 0
        var installedMCPCount = 0
        var skippedKeys = Set<String>()
        var resolvedNameByOriginalKey: [String: String] = [:]

        do {
            // 1. Install or reuse bundled skills
            let hasSkillsToWrite = plan.skills.contains { item in
                guard !item.isBlocked else { return false }
                let decision = skillDecisions[item.id] ?? skillDecisions[item.entry.slug] ?? item.defaultDecision
                return decision == .installNew || decision == .installAlongside
            }

            if hasSkillsToWrite {
                try fm.createDirectory(at: skillStore.canonicalSkillsDirectory, withIntermediateDirectories: true)
            }

            for item in plan.skills {
                let decision = item.isBlocked
                    ? .skip
                    : (skillDecisions[item.id] ?? skillDecisions[item.entry.slug] ?? item.defaultDecision)

                let originalKeys = [item.entry.name, item.entry.slug, item.sanitizedSlug]
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }

                switch decision {
                case .skip:
                    for key in originalKeys {
                        skippedKeys.insert(key.lowercased())
                    }

                case .reuseExisting:
                    reusedSkillsCount += 1
                    let resolved = item.existingSkillName
                        ?? skills.first(where: {
                            $0.folderName.caseInsensitiveCompare(item.sanitizedSlug) == .orderedSame
                                || $0.name.caseInsensitiveCompare(item.entry.name) == .orderedSame
                        })?.name
                        ?? item.entry.name
                    for key in originalKeys {
                        resolvedNameByOriginalKey[key.lowercased()] = resolved
                    }

                case .installNew, .installAlongside:
                    let baseSlug = item.sanitizedSlug
                    guard !SetupBundleBuilder.isCompanionSkillIdentifier(baseSlug) else {
                        for key in originalKeys {
                            skippedKeys.insert(key.lowercased())
                        }
                        continue
                    }

                    // Never silently overwrite an existing installed skill — disambiguate with a unique suffix
                    var slug = baseSlug
                    var suffix = 2
                    while fm.fileExists(atPath: skillStore.canonicalSkillsDirectory.appendingPathComponent(slug).path)
                        || (try? fm.attributesOfItem(atPath: skillStore.canonicalSkillsDirectory.appendingPathComponent(slug).path)) != nil {
                        slug = "\(baseSlug)-\(suffix)"
                        suffix += 1
                    }

                    let decodedFiles = try PromptPackCodec.decodeSkillFiles(from: item.entry)
                    let tempDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(
                        ".rune-setup-\(UUID().uuidString)",
                        isDirectory: true
                    )
                    try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                    defer {
                        if fm.fileExists(atPath: tempDir.path) {
                            try? fm.removeItem(at: tempDir)
                        }
                    }

                    for relativePath in decodedFiles.keys.sorted() {
                        guard let data = decodedFiles[relativePath] else { continue }
                        let destinationURL = tempDir.appendingPathComponent(relativePath, isDirectory: false)
                        try fm.createDirectory(at: destinationURL.deletingLastPathComponent(), withIntermediateDirectories: true)
                        try data.write(to: destinationURL, options: .atomic)
                    }

                    let skillMDURL = tempDir.appendingPathComponent("SKILL.md", isDirectory: false)
                    var resolvedSkillName = item.entry.name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if resolvedSkillName.isEmpty {
                        resolvedSkillName = slug
                    }

                    if fm.fileExists(atPath: skillMDURL.path),
                       let rawMD = try? String(contentsOf: skillMDURL, encoding: .utf8) {
                        let parsed = FrontmatterParser.parse(rawMD)
                        let frontmatterName = (parsed.fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines))
                            .flatMap { $0.isEmpty ? nil : $0 } ?? slug
                        if slug != baseSlug && existingSkillNamesLower.contains(frontmatterName.lowercased()) {
                            let updatedMD = Self.rewritingSkillFrontmatterName(in: rawMD, to: slug)
                            try Data(updatedMD.utf8).write(to: skillMDURL, options: .atomic)
                            resolvedSkillName = slug
                        } else {
                            resolvedSkillName = frontmatterName
                        }
                    } else {
                        let effectiveName = (slug != baseSlug && existingSkillNamesLower.contains(resolvedSkillName.lowercased()))
                            ? slug
                            : resolvedSkillName
                        let fallback = SkillStore.renderSkillMarkdown(
                            name: effectiveName,
                            description: item.entry.description,
                            body: "# \(effectiveName)"
                        )
                        try Data(fallback.utf8).write(to: skillMDURL, options: .atomic)
                        resolvedSkillName = effectiveName
                    }

                    let skillDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(slug, isDirectory: true)
                    try fm.moveItem(at: tempDir, to: skillDir)

                    for runtime in effectiveRuntimes {
                        let runtimeDir = skillStore.runtimeSkillsDirectory(for: runtime)
                        try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
                        let linkURL = runtimeDir.appendingPathComponent(slug, isDirectory: false)
                        let existingAttributes = try? fm.attributesOfItem(atPath: linkURL.path)
                        if existingAttributes == nil {
                            let relativeTarget = runtime.symlinkRelativeTarget(folderName: slug)
                            try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: relativeTarget)
                        }
                    }

                    for key in originalKeys {
                        resolvedNameByOriginalKey[key.lowercased()] = resolvedSkillName
                    }
                    installedSkillsCount += 1
                }
            }

            if installedSkillsCount > 0 {
                skills = try skillStore.loadSkills()
            }

            // 2. Import selected companion prompts
            let includedPrompts = promptCandidates.filter(\.isIncluded)
            if !includedPrompts.isEmpty {
                for item in includedPrompts {
                    let cleanFolder = item.folder.trimmingCharacters(in: .whitespacesAndNewlines)
                    var seenTags = Set<String>()
                    var mergedTags: [String] = []
                    for rawTag in item.tags {
                        let clean = rawTag
                            .trimmingCharacters(in: .whitespacesAndNewlines)
                            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                        guard !clean.isEmpty, seenTags.insert(clean.lowercased()).inserted else { continue }
                        mergedTags.append(clean)
                    }

                    var extra: [String: String] = [:]
                    let trimmedSource = item.source.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedSource.isEmpty {
                        extra["source"] = trimmedSource
                    }
                    let trimmedTarget = item.target.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedTarget.isEmpty, AIDestinationIDHelpers.isPortableBuiltInID(trimmedTarget) {
                        extra["target"] = trimmedTarget
                    }

                    _ = try vaultStore.createPrompt(
                        title: item.title,
                        folder: cleanFolder,
                        tags: mergedTags,
                        isFavorite: false,
                        extraFrontmatter: extra,
                        body: item.body
                    )
                    importedPromptsCount += 1
                }
                prompts = try vaultStore.loadPrompts()
                refreshFolderTree()
            }

            // 3. Install opted-in MCP server templates via injectable handler
            if let installMCPHandler {
                for selection in mcpSelections {
                    try installMCPHandler(selection)
                    installedMCPCount += 1
                }
            }

            // 4. Save imported SkillProfile (and optionally apply immediately)
            var createdProfile: SkillProfile?
            if let preview = plan.profilePreview {
                let cleanProfileName: String = {
                    let trimmed = profileName.trimmingCharacters(in: .whitespacesAndNewlines)
                    return trimmed.isEmpty ? preview.suggestedName : trimmed
                }()

                var finalModes: [String: SkillMode] = [:]
                for (rawKey, mode) in preview.modes {
                    let lowered = rawKey.lowercased()
                    if SetupBundleBuilder.isCompanionSkillIdentifier(rawKey) || skippedKeys.contains(lowered) {
                        continue
                    }
                    let targetKey = resolvedNameByOriginalKey[lowered] ?? rawKey
                    finalModes[targetKey] = mode
                }

                let importedProfile = SkillProfile(
                    name: cleanProfileName,
                    modes: finalModes,
                    defaultUnlistedMode: preview.defaultUnlistedMode,
                    mcpStates: preview.mcpStates
                )

                var updatedProfiles = profiles
                updatedProfiles.append(importedProfile)
                try vaultStore.saveProfiles(updatedProfiles)
                profiles = updatedProfiles
                createdProfile = importedProfile
            }

            onWatcherInputsChanged?()

            if let createdProfile, applyProfileNow {
                applyProfile(createdProfile)
            } else {
                var summaryParts: [String] = []
                if installedSkillsCount > 0 {
                    summaryParts.append("\(installedSkillsCount) \(installedSkillsCount == 1 ? "skill" : "skills")")
                } else if reusedSkillsCount > 0 {
                    summaryParts.append("\(reusedSkillsCount) reused")
                }
                if importedPromptsCount > 0 {
                    summaryParts.append("\(importedPromptsCount) \(importedPromptsCount == 1 ? "prompt" : "prompts")")
                }
                if installedMCPCount > 0 {
                    summaryParts.append("\(installedMCPCount) \(installedMCPCount == 1 ? "MCP" : "MCPs")")
                }
                let baseLabel = createdProfile.map { "Imported setup “\($0.name)”" } ?? "Imported setup bundle"
                if summaryParts.isEmpty {
                    showToast(baseLabel)
                } else {
                    showToast("\(baseLabel) · \(summaryParts.joined(separator: ", "))")
                }
            }

            return true
        } catch {
            // Keep in-memory state aligned with anything already persisted on disk
            if let reloadedSkills = try? skillStore.loadSkills() {
                skills = reloadedSkills
            }
            if let reloadedPrompts = try? vaultStore.loadPrompts() {
                prompts = reloadedPrompts
                refreshFolderTree()
            }
            profiles = vaultStore.loadProfiles()
            errorBannerMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Private Frontmatter Helper

    private static func rewritingSkillFrontmatterName(in rawMarkdown: String, to newName: String) -> String {
        let normalized = rawMarkdown.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let first = lines.first, first.trimmingCharacters(in: .whitespaces) == "---" else {
            return rawMarkdown
        }
        for idx in 1..<lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                break
            }
            if !lines[idx].hasPrefix(" "), !lines[idx].hasPrefix("\t"),
               let colon = lines[idx].firstIndex(of: ":") {
                let key = String(lines[idx][..<colon]).trimmingCharacters(in: .whitespaces)
                if key == "name" {
                    lines[idx] = "name: \(newName)"
                    return lines.joined(separator: "\n")
                }
            }
        }
        return rawMarkdown
    }
}
