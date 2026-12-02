import Foundation

public enum MCPConfigStoreError: LocalizedError, Sendable {
    case emptyServerName
    case invalidJSONConfig(URL)
    case invalidStashedEntry(String, MCPHarness)
    case serverNotFound(String)
    case writeFailed(URL)

    public var errorDescription: String? {
        switch self {
        case .emptyServerName:
            return "MCP server name cannot be empty."
        case .invalidJSONConfig(let url):
            return "Could not read \(url.path) as a JSON object. No changes were written."
        case .invalidStashedEntry(let name, let harness):
            return "Could not restore stashed MCP server “\(name)” for \(harness.displayName)."
        case .serverNotFound(let name):
            return "MCP server “\(name)” is not configured in any AI harness."
        case .writeFailed(let url):
            return "Could not write MCP configuration file at \(url.path)."
        }
    }
}

private struct MCPStashEntry: Codable, Equatable, Sendable {
    var rawJSON: String?
    var rawTOML: String?
    var stashedAt: Date
}

private struct MCPStashPayload: Codable, Equatable, Sendable {
    static let currentVersion = 1
    var version: Int
    /// `entries[harness.rawValue][serverName]`
    var entries: [String: [String: MCPStashEntry]]

    init(version: Int = Self.currentVersion, entries: [String: [String: MCPStashEntry]] = [:]) {
        self.version = version
        self.entries = entries
    }
}

/// Manages MCP server configurations across Claude Desktop, Claude Code, Cursor, Codex, and Gemini.
/// Uses a local 0o600 stash (`~/.agents/mcp-stash.json`) so pausing a server removes it from live
/// harness configs losslessly (preserving unknown JSON keys & Codex TOML comments/tables).
public struct MCPConfigStore: Sendable {
    public let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    // MARK: - Paths & Backups (Public for Settings & DirectoryWatcher)

    public func configFileURL(for harness: MCPHarness) -> URL {
        homeDirectory.appendingPathComponent(harness.relativeConfigPath, isDirectory: false)
    }

    public func backupFileURL(for harness: MCPHarness) -> URL {
        URL(fileURLWithPath: configFileURL(for: harness).path + ".bak-rune", isDirectory: false)
    }

    public func hasBackupFile(for harness: MCPHarness) -> Bool {
        FileManager.default.fileExists(atPath: backupFileURL(for: harness).path)
    }

    public var stashFileURL: URL {
        homeDirectory.appendingPathComponent(".agents/mcp-stash.json", isDirectory: false)
    }

    public var metricsCacheFileURL: URL {
        tokenEstimator.cacheFileURL
    }

    public var tokenEstimator: MCPTokenEstimator {
        MCPTokenEstimator(homeDirectory: homeDirectory)
    }

    // MARK: - Loading Summary Records (Secret-Free)

    /// Loads all live and stashed MCP servers across all 5 supported harnesses.
    /// Exposes ONLY `envKeys` and `secretEnvKeys` on `MCPServerRecord` — never raw secret values.
    /// Attaches cached measurements if present, otherwise static heuristics (never auto-spawns servers).
    public func loadServers() throws -> [MCPServerRecord] {
        let stash = readStash()
        let metricsCache = tokenEstimator.loadCache()

        var liveByHarness: [MCPHarness: [String: MCPServerDefinition]] = [:]
        var stashedByHarness: [MCPHarness: [String: MCPServerDefinition]] = [:]
        var allServerNames = Set<String>()

        for harness in MCPHarness.allCases {
            let live = readLiveDefinitionsLenient(for: harness)
            liveByHarness[harness] = live
            allServerNames.formUnion(live.keys)

            var stashedDefs: [String: MCPServerDefinition] = [:]
            if let harnessStash = stash.entries[harness.rawValue] {
                for (name, entry) in harnessStash {
                    allServerNames.insert(name)
                    if let def = parseDefinition(from: entry, name: name, harness: harness) {
                        stashedDefs[name] = def
                    } else {
                        stashedDefs[name] = MCPServerDefinition(name: name, transport: .unknown)
                    }
                }
            }
            stashedByHarness[harness] = stashedDefs
        }

        var records: [MCPServerRecord] = []
        records.reserveCapacity(allServerNames.count)

        for name in allServerNames {
            var states: [MCPHarness: MCPHarnessInstallState] = [:]
            var primaryDef: MCPServerDefinition?
            var fallbackStashedDef: MCPServerDefinition?
            var mergedEnvKeys = Set<String>()

            for harness in MCPHarness.allCases {
                if let liveDef = liveByHarness[harness]?[name] {
                    states[harness] = .enabled
                    if primaryDef == nil {
                        primaryDef = liveDef
                    }
                    mergedEnvKeys.formUnion(liveDef.env.keys)
                } else if let stashedDef = stashedByHarness[harness]?[name] {
                    states[harness] = .disabledStashed
                    if fallbackStashedDef == nil {
                        fallbackStashedDef = stashedDef
                    }
                    mergedEnvKeys.formUnion(stashedDef.env.keys)
                } else {
                    states[harness] = .notConfigured
                }
            }

            let chosenDef = primaryDef ?? fallbackStashedDef ?? MCPServerDefinition(name: name, transport: .unknown)
            let sortedEnvKeys = mergedEnvKeys.sorted()
            let secretKeys = Set(sortedEnvKeys.filter { SecretScrubber.isSecretKey($0) })

            let fingerprint = chosenDef.fingerprint
            let measured = metricsCache[fingerprint]
            let estimatedTokens: Int
            let measuredToolCount: Int?
            let isHeuristic: Bool

            if let measured {
                measuredToolCount = measured.toolCount
                estimatedTokens = measured.estimatedTokens
                isHeuristic = false
            } else {
                measuredToolCount = nil
                estimatedTokens = MCPTokenEstimator.heuristicTokens(
                    name: name,
                    command: chosenDef.command,
                    args: chosenDef.args,
                    url: chosenDef.url
                )
                isHeuristic = true
            }

            records.append(
                MCPServerRecord(
                    name: name,
                    transport: chosenDef.transport,
                    command: chosenDef.command,
                    args: chosenDef.args,
                    url: chosenDef.url,
                    envKeys: sortedEnvKeys,
                    secretEnvKeys: secretKeys,
                    harnessStates: states,
                    measuredToolCount: measuredToolCount,
                    estimatedTokens: estimatedTokens,
                    isEstimateHeuristic: isHeuristic
                )
            )
        }

        return records.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    // MARK: - Raw Local Definition Access (EditorSheet & Local Click-to-Reveal)

    /// Reads the full local `MCPServerDefinition` (including env values & headers) for one harness,
    /// checking live config first and then the local stash.
    public func readRawServerDefinition(name: String, harness: MCPHarness) throws -> MCPServerDefinition? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let live = try readLiveDefinitionsStrict(for: harness)
        if let found = live[trimmed] {
            return found
        }

        let stash = readStash()
        if let entry = stash.entries[harness.rawValue]?[trimmed] {
            return parseDefinition(from: entry, name: trimmed, harness: harness)
        }
        return nil
    }

    /// Reads the best available local `MCPServerDefinition` across all harnesses (preferring live configs over stashed).
    public func readRawServerDefinition(name: String) throws -> MCPServerDefinition? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Prefer enabled harness in canonical order first
        for harness in MCPHarness.allCases {
            let live = readLiveDefinitionsLenient(for: harness)
            if let found = live[trimmed] {
                return found
            }
        }
        let stash = readStash()
        for harness in MCPHarness.allCases {
            if let entry = stash.entries[harness.rawValue]?[trimmed],
               let def = parseDefinition(from: entry, name: trimmed, harness: harness) {
                return def
            }
        }
        return nil
    }

    /// Reads every available definition of `name` across all configured/stashed harnesses.
    public func readAllRawDefinitions(name: String) -> [MCPHarness: MCPServerDefinition] {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [:] }

        let stash = readStash()
        var result: [MCPHarness: MCPServerDefinition] = [:]
        for harness in MCPHarness.allCases {
            if let live = readLiveDefinitionsLenient(for: harness)[trimmed] {
                result[harness] = live
            } else if let entry = stash.entries[harness.rawValue]?[trimmed],
                      let def = parseDefinition(from: entry, name: trimmed, harness: harness) {
                result[harness] = def
            }
        }
        return result
    }

    // MARK: - Enable / Disable (Lossless Stash & Cross-Harness Clone)

    /// Enables or disables (stashes) an MCP server in a specific harness.
    /// - Disabling backs up the harness config once (`.bak-rune`), saves the exact raw JSON object
    ///   (or Codex TOML block) to `~/.agents/mcp-stash.json` (mode `0o600`), and removes it atomically.
    /// - Enabling restores verbatim from stash if available; otherwise clones the normalized definition
    ///   from another configured harness (converting JSON <-> TOML cleanly).
    public func setServerEnabled(_ serverName: String, in harness: MCPHarness, enabled: Bool) throws {
        let cleanName = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            throw MCPConfigStoreError.emptyServerName
        }

        if enabled {
            try enableServer(cleanName, in: harness)
        } else {
            try disableServer(cleanName, in: harness)
        }
    }

    private func disableServer(_ serverName: String, in harness: MCPHarness) throws {
        let fm = FileManager.default
        let configURL = configFileURL(for: harness)
        let resolvedURL = resolveTargetURL(for: configURL, fm: fm)

        guard fm.fileExists(atPath: resolvedURL.path) else {
            return
        }

        if harness.isTOML {
            let existingTOML = try String(contentsOf: resolvedURL, encoding: .utf8)
            let (updatedTOML, removedBlock) = MCPCodexTOMLPatcher.removeServer(named: serverName, from: existingTOML)
            guard let removedBlock else {
                return
            }

            createOneTimeBackupIfNeeded(for: harness, resolvedSourceURL: resolvedURL, fm: fm)

            var stash = readStash()
            var harnessMap = stash.entries[harness.rawValue] ?? [:]
            harnessMap[serverName] = MCPStashEntry(rawJSON: nil, rawTOML: removedBlock, stashedAt: Date())
            stash.entries[harness.rawValue] = harnessMap
            try writeStash(stash)

            try writeUTF8Atomically(updatedTOML, to: resolvedURL)
        } else {
            var rootObject = try readJSONRootObject(at: resolvedURL, fm: fm)
            guard var mcpServers = rootObject["mcpServers"] as? [String: Any],
                  let rawServerObj = mcpServers[serverName] else {
                return
            }

            let rawJSONData = try JSONSerialization.data(
                withJSONObject: rawServerObj,
                options: [.sortedKeys, .withoutEscapingSlashes]
            )
            guard let rawJSON = String(data: rawJSONData, encoding: .utf8) else {
                throw MCPConfigStoreError.invalidJSONConfig(resolvedURL)
            }

            createOneTimeBackupIfNeeded(for: harness, resolvedSourceURL: resolvedURL, fm: fm)

            var stash = readStash()
            var harnessMap = stash.entries[harness.rawValue] ?? [:]
            harnessMap[serverName] = MCPStashEntry(rawJSON: rawJSON, rawTOML: nil, stashedAt: Date())
            stash.entries[harness.rawValue] = harnessMap
            try writeStash(stash)

            mcpServers.removeValue(forKey: serverName)
            rootObject["mcpServers"] = mcpServers
            try writeJSONRootObject(rootObject, to: resolvedURL, fm: fm)
        }
    }

    private func enableServer(_ serverName: String, in harness: MCPHarness) throws {
        let fm = FileManager.default
        let configURL = configFileURL(for: harness)
        let resolvedURL = resolveTargetURL(for: configURL, fm: fm)

        // If already live in this harness, clean up any stale stash entry and return.
        if isServerLive(serverName, in: harness, resolvedURL: resolvedURL, fm: fm) {
            try removeStashEntryIfPresent(serverName: serverName, harness: harness)
            return
        }

        // 1. Check local stash for verbatim restore first.
        var stash = readStash()
        if let entry = stash.entries[harness.rawValue]?[serverName] {
            if harness.isTOML {
                guard let rawTOML = entry.rawTOML else {
                    throw MCPConfigStoreError.invalidStashedEntry(serverName, harness)
                }
                let existingTOML: String
                if fm.fileExists(atPath: resolvedURL.path) {
                    createOneTimeBackupIfNeeded(for: harness, resolvedSourceURL: resolvedURL, fm: fm)
                    existingTOML = try String(contentsOf: resolvedURL, encoding: .utf8)
                } else {
                    existingTOML = ""
                }
                let updated = MCPCodexTOMLPatcher.upsertRawServerBlock(rawTOML, named: serverName, in: existingTOML)
                try writeUTF8Atomically(updated, to: resolvedURL)
            } else {
                guard let rawJSON = entry.rawJSON,
                      let data = rawJSON.data(using: .utf8),
                      let restoredObject = try? JSONSerialization.jsonObject(with: data) else {
                    throw MCPConfigStoreError.invalidStashedEntry(serverName, harness)
                }
                let existed = fm.fileExists(atPath: resolvedURL.path)
                var rootObject = existed
                    ? try readJSONRootObject(at: resolvedURL, fm: fm)
                    : [:]
                if existed {
                    createOneTimeBackupIfNeeded(for: harness, resolvedSourceURL: resolvedURL, fm: fm)
                }
                var mcpServers = (rootObject["mcpServers"] as? [String: Any]) ?? [:]
                mcpServers[serverName] = restoredObject
                rootObject["mcpServers"] = mcpServers
                try writeJSONRootObject(rootObject, to: resolvedURL, fm: fm)
            }

            stash.entries[harness.rawValue]?.removeValue(forKey: serverName)
            if stash.entries[harness.rawValue]?.isEmpty == true {
                stash.entries.removeValue(forKey: harness.rawValue)
            }
            try writeStash(stash)
            return
        }

        // 2. Otherwise clone normalized definition from another configured harness (JSON <-> TOML).
        guard let sourceDef = try readRawServerDefinition(name: serverName) else {
            throw MCPConfigStoreError.serverNotFound(serverName)
        }
        try saveServerDefinition(sourceDef, into: harness)
    }

    // MARK: - Create / Update / Remove

    public func saveServerDefinition(_ definition: MCPServerDefinition, into harness: MCPHarness) throws {
        try saveServerDefinition(definition, into: Set([harness]))
    }

    public func saveServerDefinition(_ definition: MCPServerDefinition, into harnesses: [MCPHarness]) throws {
        try saveServerDefinition(definition, into: Set(harnesses))
    }

    /// Writes a normalized `MCPServerDefinition` into one or more target harnesses,
    /// creating parent directories, honoring symlinks, creating one-time `.bak-rune` backups,
    /// and clearing any stale stash entries for the target harnesses.
    public func saveServerDefinition(_ definition: MCPServerDefinition, into harnesses: Set<MCPHarness>) throws {
        let cleanName = definition.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            throw MCPConfigStoreError.emptyServerName
        }
        guard !harnesses.isEmpty else { return }

        var normalized = definition
        normalized.name = cleanName

        let fm = FileManager.default
        var stash = readStash()
        var stashModified = false

        for harness in MCPHarness.allCases where harnesses.contains(harness) {
            let configURL = configFileURL(for: harness)
            let resolvedURL = resolveTargetURL(for: configURL, fm: fm)

            if harness.isTOML {
                let existingTOML: String
                if fm.fileExists(atPath: resolvedURL.path) {
                    createOneTimeBackupIfNeeded(for: harness, resolvedSourceURL: resolvedURL, fm: fm)
                    existingTOML = try String(contentsOf: resolvedURL, encoding: .utf8)
                } else {
                    existingTOML = ""
                }
                let updated = MCPCodexTOMLPatcher.upsertServerDefinition(normalized, in: existingTOML)
                try writeUTF8Atomically(updated, to: resolvedURL)
            } else {
                let existed = fm.fileExists(atPath: resolvedURL.path)
                var rootObject = existed
                    ? try readJSONRootObject(at: resolvedURL, fm: fm)
                    : [:]
                if existed {
                    createOneTimeBackupIfNeeded(for: harness, resolvedSourceURL: resolvedURL, fm: fm)
                }
                var mcpServers = (rootObject["mcpServers"] as? [String: Any]) ?? [:]
                mcpServers[cleanName] = jsonObject(for: normalized, harness: harness)
                rootObject["mcpServers"] = mcpServers
                try writeJSONRootObject(rootObject, to: resolvedURL, fm: fm)
            }

            if stash.entries[harness.rawValue]?.removeValue(forKey: cleanName) != nil {
                if stash.entries[harness.rawValue]?.isEmpty == true {
                    stash.entries.removeValue(forKey: harness.rawValue)
                }
                stashModified = true
            }
        }

        if stashModified {
            try writeStash(stash)
        }
    }

    /// Permanently removes a server from both the live config and the local stash for one harness.
    public func removeServer(_ serverName: String, from harness: MCPHarness) throws {
        let cleanName = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else {
            throw MCPConfigStoreError.emptyServerName
        }

        let fm = FileManager.default
        let configURL = configFileURL(for: harness)
        let resolvedURL = resolveTargetURL(for: configURL, fm: fm)

        if fm.fileExists(atPath: resolvedURL.path) {
            if harness.isTOML {
                let existingTOML = try String(contentsOf: resolvedURL, encoding: .utf8)
                let (updatedTOML, removedBlock) = MCPCodexTOMLPatcher.removeServer(named: cleanName, from: existingTOML)
                if removedBlock != nil {
                    createOneTimeBackupIfNeeded(for: harness, resolvedSourceURL: resolvedURL, fm: fm)
                    try writeUTF8Atomically(updatedTOML, to: resolvedURL)
                }
            } else {
                var rootObject = try readJSONRootObject(at: resolvedURL, fm: fm)
                if var mcpServers = rootObject["mcpServers"] as? [String: Any],
                   mcpServers.removeValue(forKey: cleanName) != nil {
                    createOneTimeBackupIfNeeded(for: harness, resolvedSourceURL: resolvedURL, fm: fm)
                    rootObject["mcpServers"] = mcpServers
                    try writeJSONRootObject(rootObject, to: resolvedURL, fm: fm)
                }
            }
        }

        try removeStashEntryIfPresent(serverName: cleanName, harness: harness)
    }

    /// Permanently removes a server from every harness's live config and local stash.
    public func removeServerFromAllHarnesses(_ serverName: String) throws {
        for harness in MCPHarness.allCases {
            try removeServer(serverName, from: harness)
        }
    }

    // MARK: - Profile Batch Apply & Undo Snapshot

    /// Applies target `[serverName: [harnessRawValue: Bool]]` enablement states across harnesses.
    /// Captures exact `previousStates` for Undo, skips missing servers gracefully, and returns non-fatal warnings.
    public func applyMCPStates(_ states: [String: [String: Bool]]) throws -> MCPProfileApplyResult {
        let existingServers = try loadServers()
        let serversByName = Dictionary(
            existingServers.map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var previousStates: [String: [String: Bool]] = [:]
        var appliedChanges: [MCPProfileApplyChange] = []
        var missingServersSet = Set<String>()
        var warnings: [String] = []

        for serverName in states.keys.sorted() {
            guard let harnessTargets = states[serverName] else { continue }
            let currentRecord = serversByName[serverName]

            for harnessRaw in harnessTargets.keys.sorted() {
                guard let targetEnabled = harnessTargets[harnessRaw] else { continue }
                guard let harness = MCPHarness(rawValue: harnessRaw) else {
                    warnings.append("Unknown MCP harness “\(harnessRaw)” for server “\(serverName)”.")
                    continue
                }

                guard let currentRecord else {
                    if targetEnabled {
                        missingServersSet.insert(serverName)
                        warnings.append("MCP server “\(serverName)” is not configured on this Mac and was skipped for \(harness.displayName).")
                    }
                    continue
                }

                let currentEnabled = currentRecord.isEnabled(in: harness)
                var serverPrev = previousStates[serverName] ?? [:]
                serverPrev[harness.rawValue] = currentEnabled
                previousStates[serverName] = serverPrev

                guard currentEnabled != targetEnabled else { continue }

                do {
                    try setServerEnabled(serverName, in: harness, enabled: targetEnabled)
                    appliedChanges.append(
                        MCPProfileApplyChange(
                            serverName: serverName,
                            harness: harness,
                            previousEnabled: currentEnabled,
                            newEnabled: targetEnabled
                        )
                    )
                } catch {
                    warnings.append("Could not \(targetEnabled ? "enable" : "pause") “\(serverName)” in \(harness.displayName): \(error.localizedDescription)")
                }
            }
        }

        return MCPProfileApplyResult(
            previousStates: previousStates,
            appliedChanges: appliedChanges,
            missingServers: missingServersSet.sorted(),
            warnings: warnings
        )
    }

    // MARK: - Live Config Readers

    private func readLiveDefinitionsLenient(for harness: MCPHarness) -> [String: MCPServerDefinition] {
        (try? readLiveDefinitionsStrict(for: harness)) ?? [:]
    }

    private func readLiveDefinitionsStrict(for harness: MCPHarness) throws -> [String: MCPServerDefinition] {
        let fm = FileManager.default
        let resolvedURL = resolveTargetURL(for: configFileURL(for: harness), fm: fm)
        guard fm.fileExists(atPath: resolvedURL.path) else {
            return [:]
        }

        if harness.isTOML {
            let content = try String(contentsOf: resolvedURL, encoding: .utf8)
            return MCPCodexTOMLPatcher.parseServers(from: content)
        } else {
            let root = try readJSONRootObject(at: resolvedURL, fm: fm)
            guard let mcpServers = root["mcpServers"] as? [String: Any] else {
                return [:]
            }
            var result: [String: MCPServerDefinition] = [:]
            for (name, rawValue) in mcpServers {
                if let dict = rawValue as? [String: Any] {
                    result[name] = parseJSONServerDefinition(name: name, dict: dict)
                }
            }
            return result
        }
    }

    private func isServerLive(_ serverName: String, in harness: MCPHarness, resolvedURL: URL, fm: FileManager) -> Bool {
        guard fm.fileExists(atPath: resolvedURL.path) else { return false }
        if harness.isTOML {
            guard let content = try? String(contentsOf: resolvedURL, encoding: .utf8) else { return false }
            return MCPCodexTOMLPatcher.extractServerBlock(named: serverName, from: content) != nil
        } else {
            guard let root = try? readJSONRootObject(at: resolvedURL, fm: fm),
                  let mcpServers = root["mcpServers"] as? [String: Any] else {
                return false
            }
            return mcpServers[serverName] != nil
        }
    }

    // MARK: - JSON Serialization / Parsing Helpers

    private func readJSONRootObject(at resolvedURL: URL, fm: FileManager) throws -> [String: Any] {
        let data = try Data(contentsOf: resolvedURL)
        if data.isEmpty {
            return [:]
        }
        if let str = String(data: data, encoding: .utf8),
           str.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [:]
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw MCPConfigStoreError.invalidJSONConfig(resolvedURL)
        }
        return parsed
    }

    private func writeJSONRootObject(_ rootObject: [String: Any], to resolvedURL: URL, fm: FileManager) throws {
        var outputData = try JSONSerialization.data(
            withJSONObject: rootObject,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        outputData.append(Data("\n".utf8))
        try fm.createDirectory(at: resolvedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try outputData.write(to: resolvedURL, options: .atomic)
    }

    private func parseJSONServerDefinition(name: String, dict: [String: Any]) -> MCPServerDefinition {
        let command = (dict["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let args: [String] = {
            if let strArr = dict["args"] as? [String] {
                return strArr
            }
            if let anyArr = dict["args"] as? [Any] {
                return anyArr.map { "\($0)" }
            }
            return []
        }()

        let directURL = (dict["url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let httpURL = (dict["httpUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let serverURL = (dict["serverUrl"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let url = [directURL, httpURL, serverURL].compactMap { $0 }.first(where: { !$0.isEmpty })
        let usedHTTPURLKey = (directURL?.isEmpty ?? true) && !(httpURL?.isEmpty ?? true)

        let explicitType = (dict["type"] as? String) ?? (dict["transport"] as? String)
        let cwd = (dict["cwd"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let env = parseStringDictionary(dict["env"])
        let headers = parseStringDictionary(dict["headers"] ?? dict["httpHeaders"])

        let transport = MCPServerDefinition.inferTransport(
            explicitType: explicitType,
            command: command,
            url: url,
            usedHTTPURLKey: usedHTTPURLKey
        )

        return MCPServerDefinition(
            name: name,
            transport: transport,
            command: (command?.isEmpty == false) ? command : nil,
            args: args,
            url: url,
            env: env,
            headers: headers,
            cwd: (cwd?.isEmpty == false) ? cwd : nil
        )
    }

    private func parseStringDictionary(_ raw: Any?) -> [String: String] {
        guard let map = raw as? [String: Any] else { return [:] }
        var result: [String: String] = [:]
        result.reserveCapacity(map.count)
        for (key, value) in map {
            if let str = value as? String {
                result[key] = str
            } else if let num = value as? NSNumber {
                if CFGetTypeID(num) == CFBooleanGetTypeID() {
                    result[key] = num.boolValue ? "true" : "false"
                } else {
                    result[key] = num.stringValue
                }
            } else {
                result[key] = "\(value)"
            }
        }
        return result
    }

    private func jsonObject(for definition: MCPServerDefinition, harness: MCPHarness) -> [String: Any] {
        var obj: [String: Any] = [:]

        switch definition.transport {
        case .stdio:
            if let command = definition.command, !command.isEmpty {
                obj["command"] = command
            }
            obj["args"] = definition.args
            if let cwd = definition.cwd, !cwd.isEmpty {
                obj["cwd"] = cwd
            }
        case .http, .sse:
            if let url = definition.url, !url.isEmpty {
                obj["url"] = url
            }
            if harness == .claudeCode || definition.transport == .sse {
                obj["type"] = definition.transport.rawValue
            }
            if !definition.headers.isEmpty {
                obj["headers"] = definition.headers
            }
        case .unknown:
            if let command = definition.command, !command.isEmpty {
                obj["command"] = command
                obj["args"] = definition.args
            } else if let url = definition.url, !url.isEmpty {
                obj["url"] = url
            }
            if let cwd = definition.cwd, !cwd.isEmpty {
                obj["cwd"] = cwd
            }
            if !definition.headers.isEmpty {
                obj["headers"] = definition.headers
            }
        }

        if !definition.env.isEmpty {
            obj["env"] = definition.env
        }
        return obj
    }

    // MARK: - Stash Persistence (0o600 Atomic)

    private func readStash() -> MCPStashPayload {
        guard let data = try? Data(contentsOf: stashFileURL) else {
            return MCPStashPayload()
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(MCPStashPayload.self, from: data)) ?? MCPStashPayload()
    }

    private func writeStash(_ payload: MCPStashPayload) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(payload)
        data.append(Data("\n".utf8))
        try writePrivateFileAtomically(data, to: stashFileURL)
    }

    private func removeStashEntryIfPresent(serverName: String, harness: MCPHarness) throws {
        var stash = readStash()
        guard stash.entries[harness.rawValue]?.removeValue(forKey: serverName) != nil else {
            return
        }
        if stash.entries[harness.rawValue]?.isEmpty == true {
            stash.entries.removeValue(forKey: harness.rawValue)
        }
        try writeStash(stash)
    }

    private func parseDefinition(from entry: MCPStashEntry, name: String, harness: MCPHarness) -> MCPServerDefinition? {
        if harness.isTOML, let rawTOML = entry.rawTOML {
            return MCPCodexTOMLPatcher.parseSingleServerBlock(rawTOML, fallbackName: name)
        }
        if let rawJSON = entry.rawJSON,
           let data = rawJSON.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return parseJSONServerDefinition(name: name, dict: dict)
        }
        return nil
    }

    // MARK: - Symlink-Safe Atomic Writes & One-Time Backups

    private func isSymbolicLink(at url: URL, fm: FileManager) -> Bool {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let type = attrs[.type] as? FileAttributeType else {
            return false
        }
        return type == .typeSymbolicLink
    }

    private func resolveTargetURL(for url: URL, fm: FileManager) -> URL {
        guard isSymbolicLink(at: url, fm: fm) else {
            return url
        }
        if fm.fileExists(atPath: url.path) {
            return url.resolvingSymlinksInPath()
        }
        // Dangling symlink: resolve its declared destination so writing creates the target through the link
        if let dest = try? fm.destinationOfSymbolicLink(atPath: url.path) {
            if dest.hasPrefix("/") {
                return URL(fileURLWithPath: dest).standardizedFileURL
            }
            return url.deletingLastPathComponent().appendingPathComponent(dest).standardizedFileURL
        }
        return url.resolvingSymlinksInPath()
    }

    private func createOneTimeBackupIfNeeded(for harness: MCPHarness, resolvedSourceURL: URL, fm: FileManager) {
        let backupURL = backupFileURL(for: harness)
        guard fm.fileExists(atPath: resolvedSourceURL.path),
              !fm.fileExists(atPath: backupURL.path) else {
            return
        }
        try? fm.createDirectory(at: backupURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.copyItem(at: resolvedSourceURL, to: backupURL)
    }

    private func writeUTF8Atomically(_ text: String, to resolvedURL: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: resolvedURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: resolvedURL, options: .atomic)
    }

    /// Writes sensitive local files (such as `~/.agents/mcp-stash.json`) atomically with POSIX `0o600`
    /// permissions set before any secret bytes touch disk.
    private func writePrivateFileAtomically(_ data: Data, to destinationURL: URL) throws {
        let fm = FileManager.default
        let dir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let tmpURL = dir.appendingPathComponent(".\(destinationURL.lastPathComponent).\(UUID().uuidString).tmp")
        let mode600 = NSNumber(value: Int16(0o600))
        let created = fm.createFile(
            atPath: tmpURL.path,
            contents: nil,
            attributes: [.posixPermissions: mode600]
        )
        guard created else {
            throw MCPConfigStoreError.writeFailed(destinationURL)
        }

        do {
            try fm.setAttributes([.posixPermissions: mode600], ofItemAtPath: tmpURL.path)
            try data.write(to: tmpURL, options: [])
            if fm.fileExists(atPath: destinationURL.path) {
                _ = try fm.replaceItemAt(destinationURL, withItemAt: tmpURL)
            } else {
                try fm.moveItem(at: tmpURL, to: destinationURL)
            }
            try fm.setAttributes([.posixPermissions: mode600], ofItemAtPath: destinationURL.path)
        } catch {
            try? fm.removeItem(at: tmpURL)
            throw error
        }
    }
}
