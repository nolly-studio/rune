import Foundation

public enum SkillStoreError: LocalizedError, Sendable {
    case missingCanonicalSource(String)
    case protectedLocalFolder(URL)
    case invalidSettingsJSON(URL)

    public var errorDescription: String? {
        switch self {
        case .missingCanonicalSource(let name):
            return "Skill “\(name)” is not stored in ~/.agents/skills, so it cannot be symlinked automatically."
        case .protectedLocalFolder(let url):
            return "“\(url.lastPathComponent)” is a local folder (not a symlink). Open it in Finder to move or delete it safely."
        case .invalidSettingsJSON(let url):
            return "Could not read \(url.path) as a JSON object. No changes were written."
        }
    }
}

public struct SkillStore: Sendable {
    public let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    public var canonicalSkillsDirectory: URL {
        homeDirectory.appendingPathComponent(".agents/skills", isDirectory: true)
    }

    public var claudeSettingsURL: URL {
        homeDirectory.appendingPathComponent(".claude/settings.json", isDirectory: false)
    }

    public var claudeSettingsBackupURL: URL {
        homeDirectory.appendingPathComponent(".claude/settings.json.bak-rune", isDirectory: false)
    }

    public func runtimeSkillsDirectory(for runtime: AgentRuntime) -> URL {
        homeDirectory.appendingPathComponent(runtime.relativeSkillsPath, isDirectory: true)
    }

    public func loadSkills() throws -> [Skill] {
        let fm = FileManager.default
        let overrides = readClaudeSkillOverrides()
        let lockFile = SkillLockStore(homeDirectory: homeDirectory).loadLockFile()

        // Collect all skill folders across canonical ~/.agents/skills and every agent runtime
        var folderMap: [String: (canonicalURL: URL?, agentStates: [AgentRuntime: AgentLinkState], fallbackURL: URL?)] = [:]

        // 1. Canonical ~/.agents/skills
        if let entries = try? fm.contentsOfDirectory(at: canonicalSkillsDirectory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
            for url in entries {
                let name = url.lastPathComponent
                let skillFile = url.appendingPathComponent("SKILL.md")
                guard fm.fileExists(atPath: skillFile.path) else { continue }
                folderMap[name] = (
                    canonicalURL: url,
                    agentStates: Dictionary(uniqueKeysWithValues: AgentRuntime.allCases.map { ($0, AgentLinkState.notInstalled) }),
                    fallbackURL: url
                )
            }
        }

        // 2. Scan each agent runtime directory
        for runtime in AgentRuntime.allCases {
            let dir = runtimeSkillsDirectory(for: runtime)
            guard let entries = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) else {
                continue
            }
            for entry in entries {
                let folderName = entry.lastPathComponent
                let skillFile = entry.appendingPathComponent("SKILL.md")
                guard fm.fileExists(atPath: skillFile.path) else { continue }

                let linkState = inspectLinkState(at: entry, fm: fm)

                if var existing = folderMap[folderName] {
                    existing.agentStates[runtime] = linkState
                    if existing.fallbackURL == nil {
                        existing.fallbackURL = entry
                    }
                    folderMap[folderName] = existing
                } else {
                    var states = Dictionary(uniqueKeysWithValues: AgentRuntime.allCases.map { ($0, AgentLinkState.notInstalled) })
                    states[runtime] = linkState
                    folderMap[folderName] = (
                        canonicalURL: nil,
                        agentStates: states,
                        fallbackURL: entry
                    )
                }
            }
        }

        // 3. Build Skill models
        var results: [Skill] = []
        results.reserveCapacity(folderMap.count)

        for (folderName, info) in folderMap {
            guard let sourceDir = info.canonicalURL ?? info.fallbackURL else { continue }
            let mdURL = sourceDir.appendingPathComponent("SKILL.md")
            guard let raw = try? String(contentsOf: mdURL, encoding: .utf8) else { continue }

            let parsed = FrontmatterParser.parse(raw)
            let skillName = (parsed.fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? folderName
            let description = parsed.fields["description"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let mode = overrides[skillName] ?? .on

            let displaySource: String
            if info.canonicalURL != nil {
                displaySource = "~/.agents/skills/\(folderName)"
            } else {
                displaySource = sourceDir.path.replacingOccurrences(of: homeDirectory.path, with: "~")
            }

            let supportingFiles = Self.scanSupportingFiles(in: sourceDir)
            let lockEntry = lockFile.skills[folderName] ?? lockFile.skills[skillName]

            results.append(
                Skill(
                    id: folderName,
                    folderName: folderName,
                    name: skillName,
                    description: description,
                    markdownFileURL: mdURL,
                    displaySourcePath: displaySource,
                    hasCanonicalSource: info.canonicalURL != nil,
                    mode: mode,
                    agentStates: info.agentStates,
                    rawMarkdown: raw,
                    supportingFiles: supportingFiles,
                    lockEntry: lockEntry
                )
            )
        }

        return results.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    public func readClaudeSkillOverrides() -> [String: SkillMode] {
        guard let data = try? Data(contentsOf: claudeSettingsURL),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawOverrides = json["skillOverrides"] as? [String: String] else {
            return [:]
        }
        var result: [String: SkillMode] = [:]
        for (key, value) in rawOverrides {
            if let mode = SkillMode(rawValue: value) {
                result[key] = mode
            }
        }
        return result
    }

    /// Safely updates `skillOverrides` inside `~/.claude/settings.json` while preserving every other key.
    public func setClaudeModes(_ changes: [String: SkillMode]) throws {
        let fm = FileManager.default
        let settingsDir = claudeSettingsURL.deletingLastPathComponent()
        try fm.createDirectory(at: settingsDir, withIntermediateDirectories: true)

        let resolvedSettingsURL: URL = {
            if inspectLinkState(at: claudeSettingsURL, fm: fm) == .symlinked {
                return claudeSettingsURL.resolvingSymlinksInPath()
            }
            return claudeSettingsURL
        }()

        var rootObject: [String: Any] = [:]
        if fm.fileExists(atPath: resolvedSettingsURL.path) {
            let existingData = try Data(contentsOf: resolvedSettingsURL)
            if !existingData.isEmpty {
                guard let parsed = try JSONSerialization.jsonObject(with: existingData) as? [String: Any] else {
                    throw SkillStoreError.invalidSettingsJSON(resolvedSettingsURL)
                }
                rootObject = parsed
            }
            // One-time safety backup before Rune ever writes to settings.json
            if !fm.fileExists(atPath: claudeSettingsBackupURL.path) {
                try? fm.copyItem(at: resolvedSettingsURL, to: claudeSettingsBackupURL)
            }
        }

        var overrides = (rootObject["skillOverrides"] as? [String: Any]) ?? [:]
        for (skillName, mode) in changes {
            if mode == .on {
                overrides.removeValue(forKey: skillName)
            } else {
                overrides[skillName] = mode.rawValue
            }
        }

        if overrides.isEmpty {
            rootObject.removeValue(forKey: "skillOverrides")
        } else {
            rootObject["skillOverrides"] = overrides
        }

        var outputData = try JSONSerialization.data(
            withJSONObject: rootObject,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        outputData.append(Data("\n".utf8))
        try fm.createDirectory(at: resolvedSettingsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try outputData.write(to: resolvedSettingsURL, options: .atomic)
    }

    /// Links or safely unlinks a canonical skill inside a given agent runtime directory.
    public func setAgentEnabled(_ runtime: AgentRuntime, enabled: Bool, for skill: Skill) throws {
        let fm = FileManager.default
        let runtimeDir = runtimeSkillsDirectory(for: runtime)
        let targetEntry = runtimeDir.appendingPathComponent(skill.folderName)

        if enabled {
            guard skill.hasCanonicalSource else {
                throw SkillStoreError.missingCanonicalSource(skill.name)
            }
            try fm.createDirectory(at: runtimeDir, withIntermediateDirectories: true)
            let relativeDestination = runtime.symlinkRelativeTarget(folderName: skill.folderName)
            let state = inspectLinkState(at: targetEntry, fm: fm)
            switch state {
            case .localFolder:
                return
            case .symlinked:
                let currentDest = try? fm.destinationOfSymbolicLink(atPath: targetEntry.path)
                if currentDest == relativeDestination && fm.fileExists(atPath: targetEntry.path) {
                    return
                }
                // Repair dangling or mismatched symlink cleanly
                try fm.removeItem(at: targetEntry)
                try fm.createSymbolicLink(atPath: targetEntry.path, withDestinationPath: relativeDestination)
            case .notInstalled:
                try fm.createSymbolicLink(atPath: targetEntry.path, withDestinationPath: relativeDestination)
            }
        } else {
            let state = inspectLinkState(at: targetEntry, fm: fm)
            switch state {
            case .notInstalled:
                return
            case .symlinked:
                try fm.removeItem(at: targetEntry)
            case .localFolder:
                throw SkillStoreError.protectedLocalFolder(targetEntry)
            }
        }
    }

    public func saveSkillMarkdown(_ markdown: String, for skill: Skill) throws {
        let normalized = markdown.hasSuffix("\n") ? markdown : markdown + "\n"
        try Data(normalized.utf8).write(to: skill.markdownFileURL, options: .atomic)
    }

    public var hasBackupFile: Bool {
        FileManager.default.fileExists(atPath: claudeSettingsBackupURL.path)
    }

    func inspectLinkState(at url: URL, fm: FileManager) -> AgentLinkState {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let type = attrs[.type] as? FileAttributeType else {
            return .notInstalled
        }
        return type == .typeSymbolicLink ? .symlinked : .localFolder
    }
}
