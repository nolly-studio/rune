import SwiftUI
import RuneCore

/// Full-focus detail page for one MCP server: endpoint readout, per-harness toggles,
/// live tool measurement, masked local environment variables with click-to-reveal, and edit/remove actions.
struct MCPServerFocusView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let server: MCPServerRecord

    @State private var rawDefinition: MCPServerDefinition?
    @State private var mergedEnvMap: [String: String] = [:]
    @State private var mergedHeadersMap: [String: String] = [:]
    @State private var cachedMetrics: MCPMeasuredMetrics?
    @State private var revealedEnvKeys: Set<String> = []
    @State private var revealedHeaderKeys: Set<String> = []
    @State private var isMeasuring = false
    @State private var showEditSheet = false
    @State private var harnessPendingRemoval: MCPHarness?
    @State private var showRemoveAllAlert = false
    @State private var copiedEndpoint = false
    @State private var copyFeedbackTask: Task<Void, Never>?

    private var activeEnvEntries: [(key: String, value: String, isSecret: Bool)] {
        let allKeys = Set(server.envKeys).union(mergedEnvMap.keys).sorted()
        return allKeys.map { key in
            (
                key: key,
                value: mergedEnvMap[key] ?? "",
                isSecret: SecretScrubber.isSecretKey(key) || server.secretEnvKeys.contains(key)
            )
        }
    }

    private var activeHeaderEntries: [(key: String, value: String, isSecret: Bool)] {
        mergedHeadersMap.keys.sorted().map { key in
            (
                key: key,
                value: mergedHeadersMap[key] ?? "",
                isSecret: SecretScrubber.isSecretKey(key)
            )
        }
    }

    private var loadBand: ContextLoadBand {
        ContextLoadBand.forTotalTokens(server.estimatedTokens)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                eyebrowHeader

                Text(server.name)
                    .font(RuneType.display(36))
                    .tracking(-0.65)
                    .foregroundStyle(RuneColors.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 10)

                if !server.endpointSummary.isEmpty {
                    endpointCard
                        .padding(.top, 16)
                }

                harnessSection
                    .padding(.top, 32)

                measurementSection
                    .padding(.top, 28)

                environmentSection
                    .padding(.top, 28)

                if !activeHeaderEntries.isEmpty {
                    headersSection
                        .padding(.top, 28)
                }

                removeFooterSection
                    .padding(.top, 36)
            }
            .frame(maxWidth: RuneMetrics.readingWidth - 48, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 36)
            .padding(.bottom, 64)
            .frame(maxWidth: .infinity)
        }
        .hideScrollEdgeEffectOnTahoe()
        .background(RuneColors.paper)
        .toolbar { toolbarContent }
        .background {
            Button("") { model.closeFocus() }
                .keyboardShortcut(.cancelAction)
                .hidden()
        }
        .onAppear {
            loadLocalDetails()
        }
        .onChange(of: server) { _, _ in
            loadLocalDetails()
        }
        .onChange(of: server.id) { _, _ in
            revealedEnvKeys = []
            revealedHeaderKeys = []
            copiedEndpoint = false
            loadLocalDetails()
        }
        .onDisappear {
            revealedEnvKeys = []
            revealedHeaderKeys = []
            copyFeedbackTask?.cancel()
        }
        .sheet(isPresented: $showEditSheet, onDismiss: {
            loadLocalDetails()
        }) {
            MCPServerEditorSheet(editingServerName: server.name)
                .environment(model)
        }
        .alert(
            "Remove “\(server.name)” from \(harnessPendingRemoval?.displayName ?? "")?",
            isPresented: Binding(
                get: { harnessPendingRemoval != nil },
                set: { if !$0 { harnessPendingRemoval = nil } }
            )
        ) {
            Button("Remove", role: .destructive) {
                if let harness = harnessPendingRemoval {
                    model.removeMCPServer(server.name, from: harness)
                }
                harnessPendingRemoval = nil
            }
            Button("Cancel", role: .cancel) {
                harnessPendingRemoval = nil
            }
        } message: {
            Text("This deletes the server entry from \(harnessPendingRemoval?.displayConfigPath ?? "this app") and from Rune’s local paused stash for that app. Other AI apps are unaffected.")
        }
        .alert("Remove “\(server.name)” from all AI apps?", isPresented: $showRemoveAllAlert) {
            Button("Remove Everywhere", role: .destructive) {
                model.removeMCPServerEverywhere(server.name)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This permanently removes “\(server.name)” from every harness configuration file and Rune’s local stash. Use Pause instead if you plan to re-enable it later.")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            RuneBackButton(title: "MCP Servers") { model.closeFocus() }
        }
        .hideGlassBackgroundOnTahoe()

        RuneToolbarFlexibleSpace()

        if server.transport == .stdio {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    triggerMeasurement()
                } label: {
                    HStack(spacing: 6) {
                        if isMeasuring {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.72)
                        } else {
                            Image(systemName: "gauge.with.dots.needle.33percent")
                                .font(.system(size: 11.5, weight: .semibold))
                        }
                        Text(isMeasuring ? "Measuring…" : "Measure exact tools")
                    }
                }
                .buttonStyle(RunePillButtonStyle())
                .disabled(isMeasuring)
                .help("Spawn this stdio server once locally, query tools/list, and cache the exact token footprint")
            }
            .hideGlassBackgroundOnTahoe()
        }

        ToolbarItem(placement: .primaryAction) {
            Button {
                showEditSheet = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "pencil")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text("Edit")
                }
            }
            .buttonStyle(RunePillButtonStyle())
            .keyboardShortcut("e", modifiers: .command)
            .help("Edit server command, URL, environment variables, and target apps (⌘E)")
        }
        .hideGlassBackgroundOnTahoe()

        ToolbarItem(placement: .primaryAction) {
            Menu {
                if !server.endpointSummary.isEmpty {
                    Button(server.transport == .stdio ? "Copy Command" : "Copy URL") {
                        copyEndpoint()
                    }
                }
                if !server.configuredHarnesses.isEmpty {
                    Menu("Reveal Config in Finder") {
                        ForEach(server.configuredHarnesses) { harness in
                            Button(harness.displayName) {
                                model.revealInFinder(model.mcpConfigStore.configFileURL(for: harness))
                            }
                        }
                    }
                }
                Divider()
                Button("Reload from Disk") {
                    model.reloadMCPServers()
                    loadLocalDetails()
                }
                Divider()
                Button("Remove from All Apps…", role: .destructive) {
                    showRemoveAllAlert = true
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(RuneColors.ink3)
                    .frame(width: 32, height: 32)
                    .contentShape(Circle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
        }
        .hideGlassBackgroundOnTahoe()
    }

    // MARK: - Hero Header & Endpoint

    private var eyebrowHeader: some View {
        let enabledCount = server.enabledHarnesses.count
        let enabledLabel = enabledCount == 0
            ? "Paused everywhere"
            : "Enabled in \(enabledCount) \(enabledCount == 1 ? "app" : "apps")"

        return HStack(spacing: 8) {
            Text(server.transport.displayLabel)
                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                .foregroundStyle(RuneColors.ink2)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Capsule(style: .continuous).fill(RuneColors.washStrong))

            Text("·")
                .foregroundStyle(RuneColors.ink4)

            Text(enabledLabel)
                .font(RuneType.rowMeta)
                .foregroundStyle(enabledCount > 0 ? RuneColors.statusOn : RuneColors.ink3)

            Text("·")
                .foregroundStyle(RuneColors.ink4)

            Text(server.isEstimateHeuristic ? "\(server.tokenBadgeText) (estimate)" : "\(server.tokenBadgeText) (measured)")
                .font(RuneType.rowMeta)
                .monospacedDigit()
                .foregroundStyle(RuneColors.ink3)

            Spacer(minLength: 0)
        }
    }

    private var endpointCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Text(server.endpointSummary)
                    .font(RuneType.mono)
                    .foregroundStyle(RuneColors.ink)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                Button {
                    copyEndpoint()
                } label: {
                    Image(systemName: copiedEndpoint ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(copiedEndpoint ? RuneColors.statusOn : RuneColors.ink3)
                }
                .buttonStyle(RuneGhostIconButtonStyle(size: 26))
                .help(server.transport == .stdio ? "Copy command" : "Copy endpoint URL")
                .accessibilityLabel(server.transport == .stdio ? "Copy command" : "Copy endpoint URL")
            }

            if let cwd = rawDefinition?.cwd, !cwd.isEmpty {
                HStack(spacing: 6) {
                    Text("Working dir:")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink4)
                    Text(cwd)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(RuneColors.ink3)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(RuneColors.codeBlockSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(RuneColors.line, lineWidth: 1)
                )
        )
    }

    // MARK: - Per-Harness Matrix

    private var harnessSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            sectionHeading(
                title: "AI Apps",
                subtitle: "Pause an app to move this server into Rune’s 0600 local stash without losing its configuration or secrets."
            )
            .padding(.bottom, 12)

            hairline

            ForEach(MCPHarness.allCases) { harness in
                let state = server.state(in: harness)
                harnessRow(harness: harness, state: state)
                hairline
            }
        }
    }

    private func harnessRow(harness: MCPHarness, state: MCPHarnessInstallState) -> some View {
        let configURL = model.mcpConfigStore.configFileURL(for: harness)
        let configExists = FileManager.default.fileExists(atPath: configURL.path)

        return HStack(spacing: 14) {
            MCPHarnessIconView(harness: harness, size: 18, isActive: state.isEnabled)
                .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text(harness.displayName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(RuneColors.ink)

                    Text(statusLabel(for: state))
                        .font(RuneType.caption)
                        .foregroundStyle(statusTint(for: state))
                }

                Text(harness.displayConfigPath)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(RuneColors.ink4)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                if configExists {
                    Button {
                        model.revealInFinder(configURL)
                    } label: {
                        Image(systemName: "arrow.up.forward")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(RuneGhostIconButtonStyle(size: 26))
                    .help("Reveal \(harness.configFileName) in Finder")
                    .accessibilityLabel("Reveal \(harness.displayName) config in Finder")
                }

                if state != .notConfigured {
                    Button {
                        harnessPendingRemoval = harness
                    } label: {
                        Image(systemName: "trash")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .buttonStyle(RuneGhostIconButtonStyle(size: 26))
                    .help("Remove “\(server.name)” from \(harness.displayName)")
                    .accessibilityLabel("Remove from \(harness.displayName)")

                    Button {
                        model.setMCPServerEnabled(server.name, in: harness, enabled: !state.isEnabled)
                    } label: {
                        RuneMiniSwitch(isOn: state.isEnabled)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 4)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(state.isEnabled ? "Pause in \(harness.displayName)" : "Restore from stash into \(harness.displayName)")
                    .accessibilityLabel("\(harness.displayName) toggle")
                    .accessibilityValue(state.isEnabled ? "Enabled" : "Paused")
                } else {
                    Button("Enable") {
                        model.setMCPServerEnabled(server.name, in: harness, enabled: true)
                    }
                    .buttonStyle(RunePillButtonStyle(height: 28, horizontalPadding: 11))
                    .help("Clone “\(server.name)” into \(harness.displayName) (\(harness.displayConfigPath))")
                }
            }
        }
        .padding(.vertical, 14)
    }

    private func statusLabel(for state: MCPHarnessInstallState) -> String {
        switch state {
        case .enabled: return "Enabled"
        case .disabledStashed: return "Paused (stashed)"
        case .notConfigured: return "Not configured"
        }
    }

    private func statusTint(for state: MCPHarnessInstallState) -> Color {
        switch state {
        case .enabled: return RuneColors.statusOn
        case .disabledStashed: return RuneColors.statusLimited
        case .notConfigured: return RuneColors.ink4
        }
    }

    // MARK: - Startup Token Footprint & Measurement

    private var measurementSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading(
                title: "Startup Context Footprint",
                subtitle: server.isEstimateHeuristic
                    ? "Estimated locally using Rune’s built-in heuristic table. Measure live to inspect exact tool schemas."
                    : "Measured locally via JSON-RPC tools/list and cached by command fingerprint."
            )

            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    ContextLoadMeter(band: loadBand)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(server.tokenBadgeText)
                            .font(.system(size: 14.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink)

                        if let metrics = cachedMetrics {
                            Text("\(metrics.schemaCharCount.formatted()) schema chars · measured \(RuneDates.dayLabel(for: metrics.measuredAt)) at \(RuneDates.timeLabel(for: metrics.measuredAt))")
                                .font(RuneType.caption)
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.ink3)
                        } else {
                            Text(server.transport == .stdio
                                ? "Heuristic estimate · no process has been launched"
                                : "Heuristic estimate for remote \(server.transport.displayLabel) server")
                                .font(RuneType.caption)
                                .foregroundStyle(RuneColors.ink3)
                        }
                    }

                    Spacer(minLength: 8)

                    if server.transport == .stdio {
                        Button {
                            triggerMeasurement()
                        } label: {
                            HStack(spacing: 6) {
                                if isMeasuring {
                                    ProgressView()
                                        .controlSize(.small)
                                        .scaleEffect(0.72)
                                }
                                Text(isMeasuring ? "Measuring…" : (cachedMetrics == nil ? "Measure exact tools" : "Re-measure"))
                            }
                        }
                        .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 12))
                        .disabled(isMeasuring)
                    }
                }

                if let metrics = cachedMetrics, !metrics.toolNames.isEmpty {
                    Rectangle().fill(RuneColors.line).frame(height: 1)

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Discovered tools (\(metrics.toolNames.count))")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)

                        RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                            ForEach(metrics.toolNames, id: \.self) { toolName in
                                Text(toolName)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(RuneColors.ink2)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .fill(RuneColors.raised)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                                    .strokeBorder(RuneColors.line, lineWidth: 0.75)
                                            )
                                    )
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(RuneColors.whisperSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(RuneColors.line, lineWidth: 1)
                    )
            )
        }
    }

    // MARK: - Masked Environment Variables & Headers

    private var environmentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading(
                title: "Environment Variables",
                subtitle: "Secret values are masked by default and read directly from local config only when revealed."
            )

            if activeEnvEntries.isEmpty {
                Text("No environment variables configured.")
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink4)
                    .padding(.vertical, 6)
            } else {
                maskedKeyValueTable(
                    entries: activeEnvEntries,
                    revealedKeys: $revealedEnvKeys
                )
            }
        }
    }

    private var headersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading(
                title: "HTTP Headers",
                subtitle: "Authorization and token headers are masked until you choose to reveal them."
            )

            maskedKeyValueTable(
                entries: activeHeaderEntries,
                revealedKeys: $revealedHeaderKeys
            )
        }
    }

    private func maskedKeyValueTable(
        entries: [(key: String, value: String, isSecret: Bool)],
        revealedKeys: Binding<Set<String>>
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(entries.enumerated()), id: \.element.key) { index, entry in
                let isRevealed = !entry.isSecret || revealedKeys.wrappedValue.contains(entry.key)
                let shownValue = entry.value.isEmpty
                    ? "(empty)"
                    : (isRevealed ? entry.value : SecretScrubber.maskedValue)

                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Text(entry.key)
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(RuneColors.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if entry.isSecret {
                            Text("Secret")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(RuneColors.statusLimited)
                                .padding(.horizontal, 5.5)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(RuneColors.statusLimited.opacity(0.13))
                                )
                        }
                    }
                    .frame(minWidth: 160, alignment: .leading)

                    Spacer(minLength: 8)

                    Group {
                        if isRevealed {
                            Text(shownValue)
                                .textSelection(.enabled)
                        } else {
                            Text(shownValue)
                        }
                    }
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(entry.value.isEmpty ? RuneColors.ink4 : (isRevealed ? RuneColors.ink2 : RuneColors.ink3))
                    .lineLimit(1)
                    .truncationMode(.middle)

                    if entry.isSecret {
                        Button {
                            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.12)) {
                                if revealedKeys.wrappedValue.contains(entry.key) {
                                    revealedKeys.wrappedValue.remove(entry.key)
                                } else {
                                    revealedKeys.wrappedValue.insert(entry.key)
                                }
                            }
                        } label: {
                            Image(systemName: isRevealed ? "eye.slash" : "eye")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .buttonStyle(RuneGhostIconButtonStyle(size: 26))
                        .help(isRevealed ? "Mask value" : "Reveal value locally")
                        .accessibilityLabel(isRevealed ? "Hide \(entry.key)" : "Reveal \(entry.key)")
                    }

                    if !entry.value.isEmpty {
                        Button {
                            model.copyTextToClipboard(entry.value, toast: "Copied \(entry.key)")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.system(size: 11, weight: .medium))
                        }
                        .buttonStyle(RuneGhostIconButtonStyle(size: 26))
                        .help("Copy value of \(entry.key)")
                        .accessibilityLabel("Copy \(entry.key)")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 10)

                if index + 1 < entries.count {
                    Rectangle().fill(RuneColors.line).frame(height: 1)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(RuneColors.whisperSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(RuneColors.line, lineWidth: 1)
                )
        )
    }

    // MARK: - Footer Danger Row

    private var removeFooterSection: some View {
        VStack(alignment: .leading, spacing: 0) {
            hairline

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remove server")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                    Text("Deletes this server from all AI apps and Rune’s local paused stash.")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }

                Spacer(minLength: 8)

                Button("Edit…") {
                    showEditSheet = true
                }
                .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 12))

                Button("Remove…") {
                    showRemoveAllAlert = true
                }
                .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 12, foreground: Color.red.opacity(0.85)))
            }
            .padding(.top, 16)
        }
    }

    // MARK: - Helpers

    private var hairline: some View {
        Rectangle().fill(RuneColors.line).frame(height: 1)
    }

    private func sectionHeading(title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RuneColors.ink)
            Text(subtitle)
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func loadLocalDetails() {
        let allDefs = model.readAllRawMCPDefinitions(name: server.name)
        let primary = model.readRawMCPDefinition(name: server.name)
        rawDefinition = primary

        var env: [String: String] = [:]
        var headers: [String: String] = [:]
        // Populate from stashed harnesses first, then enabled harnesses, then primary so live values win.
        for harness in MCPHarness.allCases where !server.isEnabled(in: harness) {
            if let def = allDefs[harness] {
                for (k, v) in def.env { env[k] = v }
                for (k, v) in def.headers { headers[k] = v }
            }
        }
        for harness in MCPHarness.allCases where server.isEnabled(in: harness) {
            if let def = allDefs[harness] {
                for (k, v) in def.env { env[k] = v }
                for (k, v) in def.headers { headers[k] = v }
            }
        }
        if let primary {
            for (k, v) in primary.env { env[k] = v }
            for (k, v) in primary.headers { headers[k] = v }
        }
        mergedEnvMap = env
        mergedHeadersMap = headers
        cachedMetrics = model.cachedMCPMetrics(for: server)
    }

    private func triggerMeasurement() {
        guard !isMeasuring else { return }
        Task {
            isMeasuring = true
            _ = await model.measureMCPServer(server)
            loadLocalDetails()
            isMeasuring = false
        }
    }

    private func copyEndpoint() {
        guard !server.endpointSummary.isEmpty else { return }
        model.copyTextToClipboard(
            server.endpointSummary,
            toast: server.transport == .stdio ? "Copied server command" : "Copied server URL"
        )
        copiedEndpoint = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            copiedEndpoint = false
        }
    }
}
