import SwiftUI
import RuneCore

/// Shared brand mark for an `MCPHarness`, delegating to `RuntimeIconView` with a subtle distinction
/// between Claude Desktop and Claude Code when shown side by side.
struct MCPHarnessIconView: View {
    let harness: MCPHarness
    var size: CGFloat = 15
    var isActive: Bool = true

    var body: some View {
        RuntimeIconView(runtime: harness.agentRuntime, size: size, isActive: isActive)
    }
}

/// Square status tile matching `SkillTile` proportions for MCP server rows.
struct MCPServerTile: View {
    let isEnabled: Bool
    let transport: MCPTransportKind
    var size: CGFloat = RuneMetrics.tile

    private var symbolName: String {
        switch transport {
        case .stdio: return "terminal"
        case .http, .sse: return "globe"
        case .unknown: return "puzzlepiece.extension"
        }
    }

    var body: some View {
        let tint: Color = isEnabled ? RuneColors.statusOn : RuneColors.ink4

        Image(systemName: symbolName)
            .font(.system(size: size * 0.42, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(isEnabled ? tint.opacity(0.13) : RuneColors.wash)
            )
            .accessibilityHidden(true)
    }
}

/// MCP Servers as one centered editorial column, filterable by AI harness and grouped into Enabled / Paused.
struct MCPLibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isSearchFocused: Bool

    @State private var collapsed: Set<String> = []
    @State private var showLoadInfo = false
    @State private var editingServerName: String?
    @State private var serverPendingRemoval: MCPServerRecord?
    @State private var measuringServerIDs: Set<String> = []

    private enum MCPGroupKind: String, Hashable {
        case enabled = "Enabled"
        case paused = "Paused"
    }

    private struct IdentifiableServerName: Identifiable {
        let name: String
        var id: String { name }
    }

    private var query: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var items: [MCPServerRecord] {
        model.filteredMCPServers
    }

    private var searchPlaceholder: String {
        if let harness = model.selectedMCPHarnessFilter {
            return "Search \(harness.displayName) MCP servers…"
        }
        return "Search MCP servers…"
    }

    private var groups: [(kind: MCPGroupKind, items: [MCPServerRecord])] {
        let enabledItems = items.filter { isEnabledInCurrentScope($0) }
        let pausedItems = items.filter { !isEnabledInCurrentScope($0) }
        var result: [(MCPGroupKind, [MCPServerRecord])] = []
        if !enabledItems.isEmpty { result.append((.enabled, enabledItems)) }
        if !pausedItems.isEmpty { result.append((.paused, pausedItems)) }
        return result
    }

    private var hasAnyEnabledInView: Bool {
        items.contains { isEnabledInCurrentScope($0) }
    }

    var body: some View {
        let stats = model.activeMCPStats

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    Text("MCP Servers")
                        .font(RuneType.display(38))
                        .tracking(-0.7)
                        .foregroundStyle(RuneColors.ink)

                    Spacer(minLength: 8)

                    if !model.mcpServers.isEmpty {
                        moreMenu
                    }
                }

                if model.mcpServers.isEmpty {
                    Text("Tools and data sources connected to your AI apps")
                        .font(.system(size: 14.5))
                        .foregroundStyle(RuneColors.ink3)
                        .padding(.top, 8)
                } else {
                    contextLoadSubtitle(stats: stats)
                        .padding(.top, 8)
                }

                if !model.mcpServers.isEmpty {
                    harnessFilterBar
                        .padding(.top, 20)
                }

                if query.isEmpty && items.isEmpty {
                    emptyState
                } else {
                    browser
                }
            }
            .frame(maxWidth: RuneMetrics.columnWidth - 48, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 16)
            .padding(.bottom, 64)
            .frame(maxWidth: .infinity)
        }
        .hideScrollEdgeEffectOnTahoe()
        .onAppear {
            if model.mcpServers.isEmpty {
                model.reloadMCPServers()
            }
            consumePendingSearchFocus()
        }
        .onChange(of: model.focusOmnibarTick) { _, _ in
            consumePendingSearchFocus()
        }
        .sheet(
            item: Binding(
                get: { editingServerName.map(IdentifiableServerName.init(name:)) },
                set: { editingServerName = $0?.name }
            )
        ) { target in
            MCPServerEditorSheet(editingServerName: target.name)
                .environment(model)
        }
        .alert(
            "Remove “\(serverPendingRemoval?.name ?? "")”?",
            isPresented: Binding(
                get: { serverPendingRemoval != nil },
                set: { if !$0 { serverPendingRemoval = nil } }
            )
        ) {
            Button("Remove", role: .destructive) {
                if let target = serverPendingRemoval {
                    model.removeMCPServerEverywhere(target.name)
                }
                serverPendingRemoval = nil
            }
            Button("Cancel", role: .cancel) {
                serverPendingRemoval = nil
            }
        } message: {
            Text("This removes “\(serverPendingRemoval?.name ?? "")” from every AI app’s config file and from Rune’s local paused stash. One-time .bak-rune backups are never deleted.")
        }
    }

    // MARK: - Context Load Header & Popover

    private func contextLoadSummaryText(stats: MCPStats) -> String {
        let bandPhrase = stats.loadBand.loadPhrase
        let scopeName = model.selectedMCPHarnessFilter?.displayName ?? "Claude"

        if stats.enabledInClaudeCount == 0 {
            return "\(bandPhrase) · 0 active in \(scopeName)"
        }
        let serverWord = stats.enabledInClaudeCount == 1 ? "server" : "servers"
        return "\(bandPhrase) · \(stats.enabledInClaudeCount) \(serverWord) active in \(scopeName) (~\(stats.estimatedClaudeTokens.formatted()) tok)"
    }

    private func contextLoadSubtitle(stats: MCPStats) -> some View {
        Button {
            showLoadInfo.toggle()
        } label: {
            HStack(spacing: 8) {
                ContextLoadMeter(band: stats.loadBand)
                Text(contextLoadSummaryText(stats: stats))
                    .font(.system(size: 14.5))
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink2)
                Image(systemName: "info.circle")
                    .font(.system(size: 12.5))
                    .foregroundStyle(RuneColors.ink4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Learn how enabled MCP servers affect startup chat space")
        .popover(isPresented: $showLoadInfo, arrowEdge: .bottom) {
            contextLoadPopover(stats: stats)
        }
    }

    private func contextLoadPopover(stats: MCPStats) -> some View {
        let measuredCount = model.mcpServers.filter { !$0.isEstimateHeuristic }.count

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ContextLoadMeter(band: stats.loadBand)
                Text(stats.loadBand.loadPhrase)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)
                Spacer()
                Text("~\(stats.estimatedClaudeTokens.formatted()) tok")
                    .font(RuneType.caption)
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)
            }

            Text("Every enabled MCP server injects its tool definitions at the start of new chats. Pausing servers you don’t need saves context space and keeps configs safely in ~/.agents/mcp-stash.json.")
                .font(RuneType.rowMeta)
                .lineSpacing(3)
                .foregroundStyle(RuneColors.ink2)
                .fixedSize(horizontal: false, vertical: true)

            Rectangle().fill(RuneColors.line).frame(height: 1)

            VStack(alignment: .leading, spacing: 6) {
                loadBandLegendRow(band: .light, detail: "Up to 800 tokens — light startup footprint")
                loadBandLegendRow(band: .moderate, detail: "801–2,000 tokens — fine for focused workflows")
                loadBandLegendRow(band: .heavy, detail: "Over 2,000 tokens — pause unused servers or use a Profile")
            }

            Rectangle().fill(RuneColors.line).frame(height: 1)

            Text(
                measuredCount > 0
                    ? "\(measuredCount) of \(model.mcpServers.count) servers use exact measured tool counts; others use local heuristics. Open any stdio server to measure its exact tools."
                    : "Token counts use zero-execution local heuristics. Open any stdio server and click “Measure exact tools” to inspect its live schema."
            )
            .font(RuneType.caption)
            .foregroundStyle(RuneColors.ink3)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 350)
        .background(RuneColors.raised)
    }

    private func loadBandLegendRow(band: ContextLoadBand, detail: String) -> some View {
        HStack(spacing: 8) {
            ContextLoadMeter(band: band, compact: true)
            Text(band.label)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(RuneColors.ink)
                .frame(width: 64, alignment: .leading)
            Text(detail)
                .font(RuneType.caption)
                .foregroundStyle(RuneColors.ink3)
        }
    }

    // MARK: - Harness Filter Chips

    private var harnessFilterBar: some View {
        RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            Button {
                model.selectedMCPHarnessFilter = nil
            } label: {
                HStack(spacing: 5) {
                    Text("All")
                    Text("\(model.mcpServers.count)")
                        .font(RuneType.caption)
                        .monospacedDigit()
                        .foregroundStyle(model.selectedMCPHarnessFilter == nil ? RuneColors.ink2 : RuneColors.ink4)
                }
            }
            .buttonStyle(RuneChipButtonStyle(isSelected: model.selectedMCPHarnessFilter == nil, height: 30, horizontalPadding: 11))

            ForEach(MCPHarness.allCases) { harness in
                let isSelected = model.selectedMCPHarnessFilter == harness
                let configuredCount = model.mcpServers.filter { $0.state(in: harness) != .notConfigured }.count
                Button {
                    model.selectedMCPHarnessFilter = isSelected ? nil : harness
                } label: {
                    HStack(spacing: 6) {
                        MCPHarnessIconView(harness: harness, size: 13, isActive: isSelected || configuredCount > 0)
                        Text(harness.displayName)
                        if configuredCount > 0 {
                            Text("\(configuredCount)")
                                .font(RuneType.caption)
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? RuneColors.ink2 : RuneColors.ink4)
                        }
                    }
                }
                .buttonStyle(RuneChipButtonStyle(isSelected: isSelected, height: 30, horizontalPadding: 10))
                .help("Filter MCP servers configured in \(harness.displayName)")
            }
        }
    }

    // MARK: - More Menu

    private var moreMenu: some View {
        Menu {
            Button("Add MCP Server…") {
                model.openAddMCPSheet()
            }
            Button("Add Rune MCP Server") {
                model.installRuneMCPServerPreset()
            }
            if hasAnyEnabledInView {
                Divider()
                Button("Pause All Shown Servers") {
                    model.pauseAllVisibleMCPServers()
                }
            }
            Divider()
            Button("Reload from Disk") {
                model.reloadMCPServers()
                model.showToast("Reloaded MCP server configurations")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(RuneColors.ink3)
                .frame(width: 32, height: 32)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More MCP server actions")
        .accessibilityLabel("More MCP server actions")
    }

    // MARK: - Search & List

    @ViewBuilder
    private var browser: some View {
        @Bindable var model = model

        RuneSearchField(
            text: $model.searchQuery,
            placeholder: searchPlaceholder,
            isFocused: $isSearchFocused
        )
        .padding(.top, 20)

        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(RuneColors.line)
                .frame(height: 1)
                .padding(.bottom, 28)

            list
        }
        .padding(.horizontal, -12)
        .padding(.top, 20)
    }

    @ViewBuilder
    private var list: some View {
        if items.isEmpty {
            emptyState
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.kind) { index, group in
                    let isCollapsed = collapsed.contains(group.kind.rawValue)

                    Button {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                            if isCollapsed {
                                collapsed.remove(group.kind.rawValue)
                            } else {
                                collapsed.insert(group.kind.rawValue)
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text(group.kind.rawValue)
                            Text("\(group.items.count)")
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.ink4)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(RuneColors.ink4)
                                .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                            Spacer(minLength: 0)
                        }
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                        .padding(.horizontal, 12)
                        .padding(.bottom, 6)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.top, index == 0 ? 0 : 24)
                    .help(isCollapsed ? "Show \(group.kind.rawValue.lowercased()) servers" : "Hide \(group.kind.rawValue.lowercased()) servers")

                    if !isCollapsed {
                        ForEach(group.items) { server in
                            let enabledInScope = isEnabledInCurrentScope(server)
                            MCPServerRow(
                                server: server,
                                isEnabledInScope: enabledInScope,
                                activeHarnessFilter: model.selectedMCPHarnessFilter,
                                isMeasuring: measuringServerIDs.contains(server.id),
                                onOpen: { model.openMCPServer(server.id) },
                                onQuickToggle: { model.toggleMCPServerQuick(server) },
                                onToggleHarness: { harness in
                                    let current = server.isEnabled(in: harness)
                                    model.setMCPServerEnabled(server.name, in: harness, enabled: !current)
                                }
                            )
                            .id("\(group.kind.rawValue)/\(server.id)")
                            .contextMenu {
                                Button("Open") { model.openMCPServer(server.id) }
                                Button("Edit…") { editingServerName = server.name }
                                if server.transport == .stdio {
                                    Button("Measure Exact Tools") {
                                        measureServer(server)
                                    }
                                    .disabled(measuringServerIDs.contains(server.id))
                                }
                                Divider()
                                ForEach(MCPHarness.allCases) { harness in
                                    let enabled = server.isEnabled(in: harness)
                                    Button(enabled ? "Pause in \(harness.displayName)" : "Enable in \(harness.displayName)") {
                                        model.setMCPServerEnabled(server.name, in: harness, enabled: !enabled)
                                    }
                                }
                                Divider()
                                Button("Remove from All Apps…", role: .destructive) {
                                    serverPendingRemoval = server
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // MARK: - Empty States

    @ViewBuilder
    private var emptyState: some View {
        if model.mcpServers.isEmpty {
            RuneEmptyState(
                artwork: .skills,
                reservedHeight: 170,
                title: "No MCP servers yet",
                message: "Connect tools like GitHub, Postgres, or Rune’s own vault server, and pause them per AI app without losing secrets."
            ) {
                HStack(spacing: 8) {
                    Button("Add MCP server") {
                        model.openAddMCPSheet()
                    }
                    .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 16))

                    Button("Add Rune MCP") {
                        model.installRuneMCPServerPreset()
                    }
                    .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
                }
            }
        } else if !query.isEmpty {
            RuneEmptyState(
                artwork: .search,
                reservedHeight: nil,
                title: "No servers match “\(query)”",
                message: "Try a server name, command, or environment variable."
            ) {
                Button("Clear search") {
                    model.searchQuery = ""
                    isSearchFocused = true
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
            }
        } else if let harness = model.selectedMCPHarnessFilter {
            RuneEmptyState(
                artwork: .skillMode(.off),
                reservedHeight: 220,
                title: "No MCP servers in \(harness.displayName)",
                message: "Servers configured in \(harness.displayConfigPath) will appear here, or you can enable any existing server in \(harness.displayName)."
            ) {
                HStack(spacing: 8) {
                    Button("Show all harnesses") {
                        model.selectedMCPHarnessFilter = nil
                    }
                    .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))

                    Button("Add MCP server") {
                        model.openAddMCPSheet()
                    }
                    .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 16))
                }
            }
        }
    }

    // MARK: - Helpers

    private func isEnabledInCurrentScope(_ server: MCPServerRecord) -> Bool {
        if let harness = model.selectedMCPHarnessFilter {
            return server.isEnabled(in: harness)
        }
        return server.isEnabledAnywhere
    }

    private func measureServer(_ server: MCPServerRecord) {
        Task {
            measuringServerIDs.insert(server.id)
            _ = await model.measureMCPServer(server)
            measuringServerIDs.remove(server.id)
        }
    }

    private func consumePendingSearchFocus() {
        guard model.pendingSearchFocus else { return }
        model.pendingSearchFocus = false
        isSearchFocused = true
    }
}

// MARK: - Row

private struct MCPServerRow: View {
    let server: MCPServerRecord
    let isEnabledInScope: Bool
    let activeHarnessFilter: MCPHarness?
    var isMeasuring: Bool = false
    let onOpen: () -> Void
    let onQuickToggle: () -> Void
    let onToggleHarness: (MCPHarness) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var visibleHarnesses: [MCPHarness] {
        if let filter = activeHarnessFilter {
            return [filter]
        }
        return server.configuredHarnesses
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    MCPServerTile(isEnabled: isEnabledInScope, transport: server.transport)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(server.name)
                                .font(RuneType.rowTitle)
                                .foregroundStyle(isEnabledInScope ? RuneColors.ink : RuneColors.ink2)
                                .lineLimit(1)

                            Text(server.transport.displayLabel)
                                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(RuneColors.ink3)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(RuneColors.washStrong)
                                )
                        }

                        Text(server.endpointSummary.isEmpty ? "No command or URL configured" : server.endpointSummary)
                            .font(RuneType.rowMeta)
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(server.name), \(server.transport.displayLabel), \(server.tokenBadgeText)")
            .accessibilityValue(isEnabledInScope ? "Enabled" : "Paused")
            .accessibilityAction(named: isEnabledInScope ? "Pause" : "Enable") { onQuickToggle() }

            // Per-harness quick pills
            if !visibleHarnesses.isEmpty {
                HStack(spacing: 4) {
                    ForEach(visibleHarnesses) { harness in
                        let enabled = server.isEnabled(in: harness)
                        Button {
                            onToggleHarness(harness)
                        } label: {
                            HStack(spacing: 4) {
                                MCPHarnessIconView(harness: harness, size: 12, isActive: enabled)
                                if visibleHarnesses.count <= 2 {
                                    Text(harness.shortName)
                                        .font(.system(size: 11.5, weight: enabled ? .medium : .regular))
                                        .foregroundStyle(enabled ? RuneColors.ink : RuneColors.ink3)
                                }
                            }
                            .padding(.horizontal, visibleHarnesses.count <= 2 ? 7 : 5)
                            .frame(height: 24)
                            .background {
                                let shape = Capsule(style: .continuous)
                                if enabled {
                                    shape
                                        .fill(RuneColors.raised)
                                        .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1))
                                } else {
                                    shape
                                        .fill(RuneColors.wash)
                                        .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 0.75))
                                }
                            }
                            .contentShape(Capsule(style: .continuous))
                        }
                        .buttonStyle(TactilePressStyle(scale: 0.96))
                        .help("\(harness.displayName): \(enabled ? "Enabled — click to pause" : "Paused — click to enable")")
                        .accessibilityLabel("\(harness.displayName), \(enabled ? "enabled" : "paused")")
                    }
                }
                .fixedSize()
            }

            // Right edge: token badge at rest, quick toggle on hover
            if isMeasuring {
                HStack(spacing: 5) {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                    Text("Measuring…")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }
                .fixedSize()
            } else if isHovered {
                Button(action: onQuickToggle) {
                    HStack(spacing: 6) {
                        RuneMiniSwitch(isOn: isEnabledInScope)
                        Text(isEnabledInScope ? "On" : "Paused")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isEnabledInScope ? RuneColors.ink : RuneColors.ink3)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 28)
                    .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(TactilePressStyle(scale: 0.97))
                .help(isEnabledInScope ? "Pause server (keeps config in local stash)" : "Enable server")
            } else {
                Text(server.tokenBadgeText)
                    .font(RuneType.rowMeta)
                    .monospacedDigit()
                    .foregroundStyle(server.isEstimateHeuristic ? RuneColors.ink3 : RuneColors.ink2)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 12)
        .frame(height: RuneMetrics.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: RuneMetrics.rowRadius, style: .continuous)
                .fill(isHovered ? RuneColors.wash : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: RuneMetrics.rowRadius, style: .continuous))
        .onHover { hovering in
            if reduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeOut(duration: 0.1)) {
                    isHovered = hovering
                }
            }
        }
    }
}
