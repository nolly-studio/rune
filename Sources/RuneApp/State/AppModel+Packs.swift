import Foundation
import AppKit
import UniformTypeIdentifiers
import RuneCore

extension AppModel {
    private static var runePackContentType: UTType {
        UTType(RunePackBundle.utTypeIdentifier)
            ?? UTType(filenameExtension: RunePackBundle.fileExtension, conformingTo: .json)
            ?? .json
    }

    private static var markdownContentType: UTType {
        UTType(filenameExtension: "md", conformingTo: .plainText) ?? .plainText
    }

    // MARK: - Starter Packs

    func installStarterPacks(_ packIDs: Set<String>) {
        guard !packIDs.isEmpty else { return }
        markInternalWrite()

        do {
            let added = try StarterPackCatalog.install(packIDs: packIDs, into: vaultStore)
            prompts = try vaultStore.loadPrompts()
            refreshFolderTree()
            if added > 0 {
                showToast("Added \(added) starter \(added == 1 ? "prompt" : "prompts")")
            } else {
                showToast("Selected starter prompts are already in your vault")
            }
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func installStarterPrompt(_ prompt: StarterPackPrompt) {
        markInternalWrite()

        do {
            let added = try StarterPackCatalog.install(prompts: [prompt], into: vaultStore)
            prompts = try vaultStore.loadPrompts()
            refreshFolderTree()
            showToast(added > 0 ? "Added “\(prompt.title)”" : "“\(prompt.title)” is already in your vault")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Share & Export

    func presentExport(_ target: ExportTarget) {
        exportTarget = target
    }

    func resolvedPrompts(for target: ExportTarget) -> [PromptItem] {
        switch target {
        case .prompt(let prompt):
            return [prompt]
        case .prompts(let items, _):
            return items
        case .folder(let folder):
            return prompts.filter { prompt in
                prompt.folder == folder || prompt.folder.hasPrefix(folder + "/")
            }
        case .skill:
            return []
        case .setupBundle(_, _, let items, _):
            return items
        }
    }

    func exportableItemCount(for target: ExportTarget) -> Int {
        switch target {
        case .skill:
            return 1
        case .setupBundle(_, let skills, let items, let mcpServers):
            return max(1, skills.count + items.count + mcpServers.count)
        case .prompt, .prompts, .folder:
            return resolvedPrompts(for: target).count
        }
    }

    func makeRunePackBundle(for target: ExportTarget) -> RunePackBundle {
        switch target {
        case .prompt(let prompt):
            return PromptPackCodec.makeBundle(
                prompts: [prompt],
                skills: [],
                name: prompt.title,
                description: "Exported prompt from Rune",
                author: nil
            )
        case .prompts(let items, let label):
            return PromptPackCodec.makeBundle(
                prompts: items,
                skills: [],
                name: label,
                description: "\(items.count) \(items.count == 1 ? "prompt" : "prompts") exported from Rune",
                author: nil
            )
        case .folder(let folder):
            let items = resolvedPrompts(for: .folder(folder))
            return PromptPackCodec.makeBundle(
                prompts: items,
                skills: [],
                name: folder,
                description: "\(items.count) \(items.count == 1 ? "prompt" : "prompts") from folder “\(folder)”",
                author: nil
            )
        case .skill(let skill):
            return PromptPackCodec.makeBundle(
                prompts: [],
                skills: [skill],
                name: skill.name,
                description: skill.description,
                author: nil
            )
        case .setupBundle(let profile, let skills, let items, let mcpServers):
            let base = PromptPackCodec.makeBundle(
                prompts: items,
                skills: skills,
                name: profile.name,
                description: "Setup bundle exported from Rune",
                author: nil
            )
            let profileEntry = RunePackBundle.ProfileEntry(
                name: profile.name,
                modes: profile.modes,
                defaultUnlistedMode: profile.defaultUnlistedMode,
                mcpStates: profile.mcpStates
            )
            let mcpEntries = mcpServers.map { server in
                let placeholders = Dictionary(
                    uniqueKeysWithValues: server.envKeys.map { ($0, SecretScrubber.placeholder(forKey: $0)) }
                )
                return RunePackBundle.MCPServerEntry(
                    name: server.name,
                    transport: server.transport,
                    command: server.command,
                    args: server.args,
                    url: server.url,
                    envPlaceholders: placeholders,
                    harnesses: server.enabledHarnesses.map(\.rawValue)
                )
            }
            return RunePackBundle(
                version: RunePackBundle.currentVersion,
                kind: .setup,
                name: base.name,
                description: base.description,
                author: base.author,
                createdAt: base.createdAt,
                prompts: base.prompts,
                skills: base.skills,
                profile: profileEntry,
                mcpServers: mcpEntries
            )
        }
    }

    func makeTemporaryShareURL(for target: ExportTarget) throws -> URL {
        let bundle = makeRunePackBundle(for: target)
        let data = try PromptPackCodec.encode(bundle)

        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-share-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let fileURL = dir.appendingPathComponent(
            "\(target.suggestedFileStem).\(RunePackBundle.fileExtension)",
            isDirectory: false
        )
        try data.write(to: fileURL, options: .atomic)
        return fileURL
    }

    func copyChatShareSnippet(for target: ExportTarget) {
        let snippet: String
        switch target {
        case .prompt(let prompt):
            snippet = PromptPackCodec.formatForChatShare(prompt: prompt)
        case .prompts(let items, let label):
            snippet = PromptPackCodec.formatForChatShare(prompts: items, title: label)
        case .folder(let folder):
            let items = resolvedPrompts(for: .folder(folder))
            snippet = PromptPackCodec.formatForChatShare(prompts: items, title: folder)
        case .skill(let skill):
            snippet = PromptPackCodec.formatForChatShare(skill: skill)
        case .setupBundle(let profile, let skills, let items, let mcpServers):
            var lines: [String] = ["## \(profile.name) Setup"]
            if !skills.isEmpty {
                lines.append("**Skills (\(skills.count)):** " + skills.map(\.name).joined(separator: ", "))
            }
            if !items.isEmpty {
                lines.append("**Prompts (\(items.count)):** " + items.map(\.title).joined(separator: ", "))
            }
            if !mcpServers.isEmpty {
                lines.append("**MCP Servers (\(mcpServers.count)):** " + mcpServers.map(\.name).joined(separator: ", "))
            }
            snippet = lines.joined(separator: "\n")
        }

        guard !snippet.isEmpty else {
            showToast("Nothing to copy for this selection")
            return
        }

        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(snippet, forType: .string)
        showToast("Copied Markdown snippet for sharing")
    }

    func saveRunePack(for target: ExportTarget) {
        guard exportableItemCount(for: target) > 0 else {
            showToast("Nothing to export for this selection")
            return
        }

        let bundle = makeRunePackBundle(for: target)
        let data: Data
        do {
            data = try PromptPackCodec.encode(bundle)
        } catch {
            errorBannerMessage = error.localizedDescription
            return
        }

        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.runePackContentType]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = "\(target.suggestedFileStem).\(RunePackBundle.fileExtension)"
        panel.prompt = "Save Pack"
        panel.message = "Save a portable .runepack file teammates can drag straight into Rune."

        guard panel.runModal() == .OK, let url = panel.url else { return }

        do {
            try data.write(to: url, options: .atomic)
            showToast("Saved \(url.lastPathComponent)")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func exportMarkdown(for target: ExportTarget) {
        switch target {
        case .prompt(let prompt):
            let panel = NSSavePanel()
            panel.allowedContentTypes = [Self.markdownContentType]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = "\(target.suggestedFileStem).md"
            panel.prompt = "Export Markdown"
            panel.message = "Save “\(prompt.title)” as a plain Markdown file."

            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                let markdown = PromptPackCodec.serializeMarkdown(for: prompt)
                try Data(markdown.utf8).write(to: url, options: .atomic)
                showToast("Exported \(url.lastPathComponent)")
            } catch {
                errorBannerMessage = error.localizedDescription
            }

        case .skill(let skill):
            let panel = NSSavePanel()
            panel.allowedContentTypes = [Self.markdownContentType]
            panel.canCreateDirectories = true
            panel.nameFieldStringValue = "\(target.suggestedFileStem)-SKILL.md"
            panel.prompt = "Export Markdown"
            panel.message = "Save “\(skill.name)” instructions as a Markdown file."

            guard panel.runModal() == .OK, let url = panel.url else { return }
            do {
                let normalized = skill.rawMarkdown.hasSuffix("\n") ? skill.rawMarkdown : skill.rawMarkdown + "\n"
                try Data(normalized.utf8).write(to: url, options: .atomic)
                showToast("Exported \(url.lastPathComponent)")
            } catch {
                errorBannerMessage = error.localizedDescription
            }

        case .prompts, .folder, .setupBundle:
            let items = resolvedPrompts(for: target)
            guard !items.isEmpty else {
                showToast("No prompts to export")
                return
            }

            let panel = NSOpenPanel()
            panel.canChooseDirectories = true
            panel.canChooseFiles = false
            panel.canCreateDirectories = true
            panel.allowsMultipleSelection = false
            panel.prompt = "Export Here"
            panel.message = "Choose a destination folder for \(items.count) Markdown \(items.count == 1 ? "file" : "files")."

            guard panel.runModal() == .OK, let directoryURL = panel.url else { return }
            do {
                let exportedCount = try PromptPackCodec.exportMarkdownFiles(prompts: items, to: directoryURL)
                showToast("Exported \(exportedCount) Markdown \(exportedCount == 1 ? "file" : "files")")
            } catch {
                errorBannerMessage = error.localizedDescription
            }
        }
    }

    // MARK: - Skill Pack Install

    @discardableResult
    func installSkillEntriesFromPack(
        _ entries: [RunePackBundle.SkillEntry],
        runtimes: [AgentRuntime]? = nil
    ) -> Bool {
        guard !entries.isEmpty else { return false }
        markInternalWrite()

        let effectiveRuntimes = runtimes ?? (detectedRuntimes.isEmpty ? [.claude] : detectedRuntimes)
        let fm = FileManager.default
        var installedCount = 0

        do {
            try fm.createDirectory(at: skillStore.canonicalSkillsDirectory, withIntermediateDirectories: true)

            for entry in entries {
                let rawSlug = entry.slug.trimmingCharacters(in: .whitespacesAndNewlines)
                let baseSlug = PromptPackCodec.sanitizedSkillSlug(rawSlug.isEmpty ? entry.name : rawSlug)
                guard baseSlug != RuneCompanionSkill.slug else {
                    throw NSError(
                        domain: "RunePack",
                        code: 1,
                        userInfo: [NSLocalizedDescriptionKey: "Blocked pack skill “\(baseSlug)” because it conflicts with Rune’s companion skill."]
                    )
                }

                // Never silently overwrite an existing installed skill — disambiguate with a unique suffix
                var slug = baseSlug
                var suffix = 2
                while fm.fileExists(atPath: skillStore.canonicalSkillsDirectory.appendingPathComponent(slug).path)
                    || (try? fm.attributesOfItem(atPath: skillStore.canonicalSkillsDirectory.appendingPathComponent(slug).path)) != nil {
                    slug = "\(baseSlug)-\(suffix)"
                    suffix += 1
                }

                let decodedFiles = try PromptPackCodec.decodeSkillFiles(from: entry)

                let tempDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(".rune-pack-\(UUID().uuidString)", isDirectory: true)
                try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
                defer {
                    if fm.fileExists(atPath: tempDir.path) {
                        try? fm.removeItem(at: tempDir)
                    }
                }

                for relativePath in decodedFiles.keys.sorted() {
                    guard let data = decodedFiles[relativePath] else { continue }
                    let destinationURL = tempDir.appendingPathComponent(relativePath, isDirectory: false)
                    let parentDir = destinationURL.deletingLastPathComponent()
                    try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)
                    try data.write(to: destinationURL, options: .atomic)
                }

                let skillMDURL = tempDir.appendingPathComponent("SKILL.md", isDirectory: false)
                if !fm.fileExists(atPath: skillMDURL.path) {
                    let fallback = SkillStore.renderSkillMarkdown(
                        name: entry.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? slug : entry.name,
                        description: entry.description,
                        body: "# \(entry.name)"
                    )
                    try Data(fallback.utf8).write(to: skillMDURL, options: .atomic)
                }

                let skillDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(slug, isDirectory: true)
                try fm.moveItem(at: tempDir, to: skillDir)

                for runtime in effectiveRuntimes {
                    let runtimeDir = skillStore.runtimeSkillsDirectory(for: runtime)
                    try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
                    let linkURL = runtimeDir.appendingPathComponent(slug, isDirectory: false)
                    // Only create symlink if nothing (not even a broken symlink or local folder) exists at path
                    let existingAttributes = try? fm.attributesOfItem(atPath: linkURL.path)
                    if existingAttributes == nil {
                        let relativeTarget = runtime.symlinkRelativeTarget(folderName: slug)
                        try fm.createSymbolicLink(atPath: linkURL.path, withDestinationPath: relativeTarget)
                    }
                }

                installedCount += 1
            }

            skills = try skillStore.loadSkills()
            onWatcherInputsChanged?()
            showToast("Installed \(installedCount) \(installedCount == 1 ? "skill" : "skills") from pack")
            return true
        } catch {
            if let reloaded = try? skillStore.loadSkills() {
                skills = reloaded
            }
            errorBannerMessage = error.localizedDescription
            return false
        }
    }
}
