import AppKit
import Foundation
import RuneCore

extension AppModel {
    var mcpConfigStore: MCPConfigStore {
        MCPConfigStore(homeDirectory: skillStore.homeDirectory)
    }

    var mcpStats: MCPStats {
        let rev = mcpRevision
        if let cached = derivedCache.mcpStats, cached.rev == rev {
            return cached.value
        }
        let stats = MCPStats.compute(from: mcpServers)
        derivedCache.mcpStats = (rev, stats)
        return stats
    }

    var activeMCPStats: MCPStats {
        let rev = mcpRevision
        let harness = selectedMCPHarnessFilter
        if let cached = derivedCache.activeMCPStats, cached.rev == rev, cached.harness == harness {
            return cached.value
        }
        let stats: MCPStats
        if let harness {
            stats = MCPStats.compute(from: mcpServers, in: harness)
        } else {
            stats = mcpStats
        }
        derivedCache.activeMCPStats = (rev, harness, stats)
        return stats
    }

    var enabledMCPServerCount: Int {
        let rev = mcpRevision
        if let cached = derivedCache.enabledMCPCount, cached.rev == rev {
            return cached.value
        }
        let count = mcpServers.filter(\.isEnabledAnywhere).count
        derivedCache.enabledMCPCount = (rev, count)
        return count
    }

    var filteredMCPServers: [MCPServerRecord] {
        let key = AppModelDerivedCache.FilteredMCPKey(
            mcpRev: mcpRevision,
            query: searchQuery,
            harnessFilter: selectedMCPHarnessFilter
        )
        if let cached = derivedCache.filteredMCPServers, cached.key == key {
            return cached.value
        }
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        let result = mcpServers.filter { server in
            if let harness = selectedMCPHarnessFilter {
                guard server.state(in: harness) != .notConfigured else {
                    return false
                }
            }

            guard !trimmedQuery.isEmpty else { return true }
            if server.name.lowercased().contains(trimmedQuery) { return true }
            if server.endpointSummary.lowercased().contains(trimmedQuery) { return true }
            if server.transport.displayLabel.lowercased().contains(trimmedQuery) { return true }
            if server.envKeys.contains(where: { $0.lowercased().contains(trimmedQuery) }) { return true }
            if server.configuredHarnesses.contains(where: { $0.displayName.lowercased().contains(trimmedQuery) }) {
                return true
            }
            return false
        }
        derivedCache.filteredMCPServers = (key, result)
        return result
    }

    /// Harnesses whose configuration directory or config file already exists on this Mac.
    var detectedMCPHarnesses: [MCPHarness] {
        let fm = FileManager.default
        let home = skillStore.homeDirectory
        return MCPHarness.allCases.filter { harness in
            let configURL = mcpConfigStore.configFileURL(for: harness)
            if fm.fileExists(atPath: configURL.path) { return true }
            switch harness {
            case .claudeDesktop:
                return fm.fileExists(atPath: configURL.deletingLastPathComponent().path)
            case .claudeCode:
                return fm.fileExists(atPath: home.appendingPathComponent(".claude").path)
            case .cursor:
                return fm.fileExists(atPath: home.appendingPathComponent(".cursor").path)
            case .codex:
                return fm.fileExists(atPath: home.appendingPathComponent(".codex").path)
            case .gemini:
                return fm.fileExists(atPath: home.appendingPathComponent(".gemini").path)
            }
        }
    }

    // MARK: - Reload & Navigation

    func reloadMCPServers() {
        do {
            mcpServers = try mcpConfigStore.loadServers()
            if case .mcpServer(let id) = focus, !mcpServers.contains(where: { $0.id == id }) {
                focus = nil
            }
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func openMCPServer(_ id: String) {
        focus = .mcpServer(id)
    }

    func openAddMCPSheet() {
        showAddMCPSheet = true
    }

    // MARK: - Enable / Pause / Toggle

    func setMCPServerEnabled(_ serverName: String, in harness: MCPHarness, enabled: Bool) {
        let previousState = mcpServers.first(where: { $0.name == serverName })?.state(in: harness) ?? .notConfigured
        markInternalWrite()
        do {
            try mcpConfigStore.setServerEnabled(serverName, in: harness, enabled: enabled)
            mcpServers = try mcpConfigStore.loadServers()
            let verb = enabled ? "Enabled" : "Paused"
            showToast(
                "\(verb) “\(serverName)” in \(harness.displayName)",
                action: ToastAction(title: "Undo") { [weak self] in
                    guard let self else { return }
                    self.markInternalWrite()
                    do {
                        if previousState == .notConfigured {
                            try self.mcpConfigStore.removeServer(serverName, from: harness)
                        } else {
                            try self.mcpConfigStore.setServerEnabled(serverName, in: harness, enabled: previousState.isEnabled)
                        }
                        self.mcpServers = try self.mcpConfigStore.loadServers()
                        self.showToast("Restored “\(serverName)” in \(harness.displayName)")
                    } catch {
                        self.errorBannerMessage = error.localizedDescription
                    }
                }
            )
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    /// Quick row toggle in MCPLibraryView: toggles the active harness filter if set,
    /// otherwise pauses all enabled harnesses (or restores all stashed harnesses).
    func toggleMCPServerQuick(_ server: MCPServerRecord) {
        if let filterHarness = selectedMCPHarnessFilter {
            let currentlyEnabled = server.isEnabled(in: filterHarness)
            setMCPServerEnabled(server.name, in: filterHarness, enabled: !currentlyEnabled)
            return
        }

        let enabledHarnesses = server.enabledHarnesses
        if !enabledHarnesses.isEmpty {
            let snapshot: [String: [String: Bool]] = [
                server.name: Dictionary(uniqueKeysWithValues: enabledHarnesses.map { ($0.rawValue, false) })
            ]
            _ = applyMCPStatesWithUndo(
                snapshot,
                toastMessage: "Paused “\(server.name)” across \(enabledHarnesses.count) \(enabledHarnesses.count == 1 ? "app" : "apps")"
            )
        } else {
            let targets = server.stashedHarnesses.isEmpty ? [.claudeCode] : server.stashedHarnesses
            let snapshot: [String: [String: Bool]] = [
                server.name: Dictionary(uniqueKeysWithValues: targets.map { ($0.rawValue, true) })
            ]
            _ = applyMCPStatesWithUndo(
                snapshot,
                toastMessage: "Enabled “\(server.name)” in \(targets.count) \(targets.count == 1 ? "app" : "apps")"
            )
        }
    }

    func pauseAllVisibleMCPServers() {
        var states: [String: [String: Bool]] = [:]

        for server in filteredMCPServers {
            let targets: [MCPHarness]
            if let harness = selectedMCPHarnessFilter {
                targets = server.isEnabled(in: harness) ? [harness] : []
            } else {
                targets = server.enabledHarnesses
            }
            guard !targets.isEmpty else { continue }
            states[server.name] = Dictionary(uniqueKeysWithValues: targets.map { ($0.rawValue, false) })
        }

        guard !states.isEmpty else { return }
        let serverCount = states.count
        let label = "Paused \(serverCount) MCP \(serverCount == 1 ? "server" : "servers")"
        _ = applyMCPStatesWithUndo(states, toastMessage: label)
    }

    // MARK: - Create / Edit / Remove

    @discardableResult
    func saveMCPServerDefinition(
        _ definition: MCPServerDefinition,
        into harnesses: Set<MCPHarness>,
        previousName: String? = nil,
        previousEnabledHarnesses: Set<MCPHarness> = []
    ) -> Bool {
        let cleanName = definition.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !harnesses.isEmpty else { return false }

        var normalized = definition
        normalized.name = cleanName

        markInternalWrite()
        do {
            try mcpConfigStore.saveServerDefinition(normalized, into: harnesses)

            if let oldName = previousName, !oldName.isEmpty, oldName != cleanName {
                try mcpConfigStore.removeServerFromAllHarnesses(oldName)
            }

            // If editing an existing server and the user unchecked a previously enabled harness,
            // pause (stash) it safely instead of silently deleting it.
            if previousName == cleanName {
                let unchecked = previousEnabledHarnesses.subtracting(harnesses)
                for harness in unchecked {
                    try mcpConfigStore.setServerEnabled(cleanName, in: harness, enabled: false)
                }
            }

            mcpServers = try mcpConfigStore.loadServers()
            if let oldName = previousName, focus == .mcpServer(oldName) {
                focus = .mcpServer(cleanName)
            }

            let count = harnesses.count
            let actionWord = previousName == nil ? "Added" : "Saved"
            showToast("\(actionWord) “\(cleanName)” in \(count) \(count == 1 ? "app" : "apps")")
            return true
        } catch {
            errorBannerMessage = error.localizedDescription
            return false
        }
    }

    func removeMCPServer(_ serverName: String, from harness: MCPHarness) {
        markInternalWrite()
        do {
            try mcpConfigStore.removeServer(serverName, from: harness)
            mcpServers = try mcpConfigStore.loadServers()
            if case .mcpServer(let id) = focus, !mcpServers.contains(where: { $0.id == id }) {
                focus = nil
            }
            showToast("Removed “\(serverName)” from \(harness.displayName)")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func removeMCPServerEverywhere(_ serverName: String) {
        markInternalWrite()
        do {
            try mcpConfigStore.removeServerFromAllHarnesses(serverName)
            mcpServers = try mcpConfigStore.loadServers()
            if focus == .mcpServer(serverName) {
                focus = nil
            }
            showToast("Removed “\(serverName)” from all AI apps")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Local Raw Definitions & Rune Preset

    func readRawMCPDefinition(name: String, harness: MCPHarness? = nil) -> MCPServerDefinition? {
        if let harness {
            return try? mcpConfigStore.readRawServerDefinition(name: name, harness: harness)
        }
        return try? mcpConfigStore.readRawServerDefinition(name: name)
    }

    func readAllRawMCPDefinitions(name: String) -> [MCPHarness: MCPServerDefinition] {
        mcpConfigStore.readAllRawDefinitions(name: name)
    }

    func cachedMCPMetrics(for server: MCPServerRecord) -> MCPMeasuredMetrics? {
        let def = MCPServerDefinition(
            name: server.name,
            transport: server.transport,
            command: server.command,
            args: server.args,
            url: server.url
        )
        return mcpConfigStore.tokenEstimator.cachedMetrics(for: def.fingerprint)
    }

    func runeMCPServerPresetDefinition() -> MCPServerDefinition {
        let commandPath = bundledCLIURL?.path ?? "/Applications/Rune.app/Contents/MacOS/rune-cli"
        return MCPServerDefinition(
            name: "rune",
            transport: .stdio,
            command: commandPath,
            args: ["mcp", "--vault", vaultStore.vaultURL.path]
        )
    }

    @discardableResult
    func installRuneMCPServerPreset(into harnesses: Set<MCPHarness>? = nil) -> Bool {
        let targets: Set<MCPHarness>
        if let harnesses, !harnesses.isEmpty {
            targets = harnesses
        } else {
            let detected = detectedMCPHarnesses
            targets = Set(detected.isEmpty ? [.claudeCode, .claudeDesktop] : detected)
        }
        let preset = runeMCPServerPresetDefinition()
        return saveMCPServerDefinition(preset, into: targets)
    }

    // MARK: - Live Measurement (Opt-In Only)

    @discardableResult
    func measureMCPServer(_ server: MCPServerRecord) async -> MCPMeasuredMetrics? {
        guard server.transport == .stdio else {
            showToast("Live tool measurement is available for local stdio servers")
            return nil
        }

        let store = mcpConfigStore
        let rawDef = (try? store.readRawServerDefinition(name: server.name)) ?? MCPServerDefinition(
            name: server.name,
            transport: server.transport,
            command: server.command,
            args: server.args,
            url: server.url
        )

        guard let command = rawDef.command, !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            errorBannerMessage = MCPProbeError.emptyCommand.localizedDescription
            return nil
        }

        let estimator = store.tokenEstimator
        let name = server.name
        let args = rawDef.args
        let env = rawDef.env
        let cwd = rawDef.cwd

        do {
            let metrics = try await Task.detached(priority: .userInitiated) {
                try await estimator.measureStdioServer(
                    name: name,
                    command: command,
                    args: args,
                    env: env,
                    cwd: cwd,
                    timeoutSeconds: 4.0
                )
            }.value

            mcpServers = (try? store.loadServers()) ?? mcpServers
            let toolsLabel = metrics.toolCount == 1 ? "1 tool" : "\(metrics.toolCount) tools"
            showToast("\(name): \(toolsLabel) (~\(metrics.estimatedTokens.formatted()) tok)")
            return metrics
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    // MARK: - Profile Snapshot & Batch Apply Helpers

    func currentMCPStatesSnapshot() -> [String: [String: Bool]] {
        MCPServerRecord.currentStatesSnapshot(from: mcpServers)
    }

    @discardableResult
    func applyMCPStatesWithUndo(_ states: [String: [String: Bool]], toastMessage: String) -> MCPProfileApplyResult? {
        markInternalWrite()
        do {
            let result = try mcpConfigStore.applyMCPStates(states)
            mcpServers = try mcpConfigStore.loadServers()

            if !result.warnings.isEmpty {
                errorBannerMessage = result.warnings.joined(separator: " ")
            }

            if !result.appliedChanges.isEmpty {
                let previous = result.previousStates
                showToast(
                    toastMessage,
                    action: ToastAction(title: "Undo") { [weak self] in
                        guard let self else { return }
                        self.markInternalWrite()
                        do {
                            _ = try self.mcpConfigStore.applyMCPStates(previous)
                            self.mcpServers = try self.mcpConfigStore.loadServers()
                            self.showToast("Restored previous MCP server states")
                        } catch {
                            self.errorBannerMessage = error.localizedDescription
                        }
                    }
                )
            }
            return result
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    func copyTextToClipboard(_ text: String, toast: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        showToast(toast)
    }
}
