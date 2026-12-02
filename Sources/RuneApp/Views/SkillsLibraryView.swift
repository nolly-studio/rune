import SwiftUI
import RuneCore

/// Skills as one centered column, grouped by what they cost a session: On, Limited, Off.
/// The rail picks which of those to show and which profile is on.
/// The mode switch appears on the row you point at, so changing a skill never needs a second page.
struct SkillsLibraryView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isSearchFocused: Bool
    @State private var collapsed: Set<String> = []
    @State private var showLoadInfo = false
    @State private var showUpdatesPopover = false
    @State private var skillPendingUninstall: Skill?
    @State private var updatingSkillIDs: Set<String> = []
    @State private var isUpdatingAll = false

    private var query: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var items: [Skill] {
        model.filteredSkills
    }

    private var showsCompanionCard: Bool {
        model.skillFilter == .all && model.shouldShowCompanionCard
    }

    private var pageTitle: String {
        model.skillFilter == .all ? "Skills" : model.skillFilter.rawValue
    }

    private var searchPlaceholder: String {
        model.skillFilter == .all ? "Search skills…" : "Search \(model.skillFilter.rawValue.lowercased()) skills…"
    }

    private var groups: [(tone: SkillTone, items: [Skill])] {
        [SkillTone.on, .limited, .off].compactMap { tone in
            let matches = items.filter { $0.tone == tone }
            return matches.isEmpty ? nil : (tone, matches)
        }
    }

    var body: some View {
        let stats = model.skillStats

        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .center, spacing: 12) {
                    Text(pageTitle)
                        .font(RuneType.display(38))
                        .tracking(-0.7)
                        .foregroundStyle(RuneColors.ink)

                    Spacer(minLength: 8)

                    if model.isCheckingSkillUpdates {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.72)
                            Text("Checking updates…")
                                .font(RuneType.caption)
                                .foregroundStyle(RuneColors.ink3)
                        }
                    } else if model.availableSkillUpdatesCount > 0 {
                        updatesAvailablePill
                    }

                    if !model.skills.isEmpty {
                        bulkMenu
                    }
                }

                if model.skills.isEmpty {
                    Text("How your AI tools learn to work like you")
                        .font(.system(size: 14.5))
                        .foregroundStyle(RuneColors.ink3)
                        .padding(.top, 8)
                } else {
                    contextLoadSubtitle(stats: stats)
                        .padding(.top, 8)

                    if model.skillAuditReport?.hasActionableIssues == true {
                        SkillAuditBanner()
                            .padding(.top, 14)
                    }
                }

                if showsCompanionCard, !model.skills.isEmpty {
                    CompanionSkillCard(library: .skills)
                        .padding(.top, 24)
                        .transition(.opacity)
                }

                if query.isEmpty, items.isEmpty {
                    emptyState

                    // With no skills yet, finding a first one comes before connecting apps
                    if showsCompanionCard, model.skills.isEmpty {
                        CompanionSkillCard(library: .skills)
                            .transition(.opacity)
                    }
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
        .onAppear { consumePendingSearchFocus() }
        .onChange(of: model.focusOmnibarTick) { _, _ in consumePendingSearchFocus() }
        .alert(
            "Uninstall “\(skillPendingUninstall?.name ?? "")”?",
            isPresented: Binding(
                get: { skillPendingUninstall != nil },
                set: { if !$0 { skillPendingUninstall = nil } }
            )
        ) {
            Button("Uninstall", role: .destructive) {
                if let target = skillPendingUninstall {
                    model.uninstallSkill(target)
                }
                skillPendingUninstall = nil
            }
            Button("Cancel", role: .cancel) {
                skillPendingUninstall = nil
            }
        } message: {
            Text("This unlinks the skill from your AI tools and moves its canonical folder to Trash. Any protected local folders are left untouched.")
        }
    }

    /// Search and the list: only once there is something to search or list.
    @ViewBuilder
    private var browser: some View {
        @Bindable var model = model

        RuneSearchField(
            text: $model.searchQuery,
            placeholder: searchPlaceholder,
            isFocused: $isSearchFocused
        )
        .padding(.top, 26)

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
    private var emptyState: some View {
        if model.skills.isEmpty {
            RuneEmptyState(
                artwork: .skills,
                reservedHeight: showsCompanionCard ? 300 : 160,
                title: "No skills yet",
                message: "A skill teaches your AI tools one thing you do well. Switch it on and they use it when it fits."
            ) {
                HStack(spacing: 8) {
                    Button("Browse skills.sh") {
                        model.openSkillDirectory()
                    }
                    .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 16))

                    Button("Create a skill") {
                        model.openSkillBuilder()
                    }
                    .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
                }
            }
        } else if !query.isEmpty {
            RuneEmptyState(
                artwork: .search,
                reservedHeight: nil,
                title: "No skills match “\(query)”",
                message: "Try a different keyword."
            ) {
                Button("Clear search") {
                    model.searchQuery = ""
                    isSearchFocused = true
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
            }
        } else {
            switch model.skillFilter {
            case .all, .on:
                modeEmptyState(.on, title: "Nothing is on", message: "Turn a skill on and Claude uses it whenever it fits.")
            case .limited:
                modeEmptyState(.limited, title: "Nothing is limited", message: "Limited skills load only when called.")
            case .off:
                modeEmptyState(.off, title: "Nothing is off", message: "Every skill you have is ready to use.")
            }
        }
    }

    private func modeEmptyState(_ tone: SkillTone, title: String, message: String) -> some View {
        RuneEmptyState(artwork: .skillMode(tone), title: title, message: message) {
            Button("Show all skills") {
                model.skillFilter = .all
            }
            .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
        }
    }

    // MARK: - Context Load Header & Popover

    private func contextLoadSummaryText(stats: SkillStats) -> String {
        let mcp = model.mcpStats
        let hasClaudeMCPs = mcp.enabledInClaudeCount > 0
        let totalTokens = hasClaudeMCPs ? model.combinedStartupTokens : stats.estimatedTokens
        let band = hasClaudeMCPs ? model.combinedLoadBand : stats.loadBand
        let bandPhrase = band.loadPhrase

        if stats.onCount == 0 && stats.limitedCount == 0 && !hasClaudeMCPs {
            return "\(bandPhrase) · 0 active"
        }

        var parts: [String] = []
        if stats.onCount > 0 || stats.limitedCount > 0 {
            let activeSegment = stats.limitedCount > 0
                ? "\(stats.onCount) active, \(stats.limitedCount) limited"
                : "\(stats.onCount) \(stats.onCount == 1 ? "skill" : "skills")"
            parts.append(activeSegment)
        } else if hasClaudeMCPs {
            parts.append("0 skills")
        }

        if hasClaudeMCPs {
            parts.append("\(mcp.enabledInClaudeCount) \(mcp.enabledInClaudeCount == 1 ? "MCP" : "MCPs")")
        }

        let joined = parts.joined(separator: " + ")
        if totalTokens > 0 {
            return "\(bandPhrase) · \(joined) (~\(totalTokens.formatted()) tok)"
        }
        return "\(bandPhrase) · \(joined)"
    }

    private func contextLoadSubtitle(stats: SkillStats) -> some View {
        let band = model.mcpStats.enabledInClaudeCount > 0 ? model.combinedLoadBand : stats.loadBand
        return Button {
            showLoadInfo.toggle()
        } label: {
            HStack(spacing: 8) {
                ContextLoadMeter(band: band)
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
        .help("Learn how active skills and MCP servers affect startup chat space")
        .popover(isPresented: $showLoadInfo, arrowEdge: .bottom) {
            contextLoadPopover(stats: stats)
        }
    }

    private func contextLoadPopover(stats: SkillStats) -> some View {
        let mcp = model.mcpStats
        let hasClaudeMCPs = mcp.enabledInClaudeCount > 0
        let totalTokens = hasClaudeMCPs ? model.combinedStartupTokens : stats.estimatedTokens
        let band = hasClaudeMCPs ? model.combinedLoadBand : stats.loadBand

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ContextLoadMeter(band: band)
                Text(band.loadPhrase)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)
                Spacer()
                Text("~\(totalTokens.formatted()) tok")
                    .font(RuneType.caption)
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)
            }

            Text("Active skills and enabled MCP tool schemas are loaded at the start of every Claude session. Keeping load Light leaves more room for your work.")
                .font(RuneType.rowMeta)
                .lineSpacing(3)
                .foregroundStyle(RuneColors.ink2)
                .fixedSize(horizontal: false, vertical: true)

            if hasClaudeMCPs {
                Rectangle().fill(RuneColors.line).frame(height: 1)

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Active skills (\(stats.activeCount))")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink2)
                        Spacer()
                        Text("~\(stats.estimatedTokens.formatted()) tok")
                            .font(RuneType.caption)
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink3)
                    }
                    HStack {
                        Text("Claude MCP servers (\(mcp.enabledInClaudeCount))")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink2)
                        Spacer()
                        Text("~\(mcp.estimatedClaudeTokens.formatted()) tok")
                            .font(RuneType.caption)
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink3)
                    }
                }

                Button("Manage MCP Servers…") {
                    showLoadInfo = false
                    model.go(to: .mcps)
                }
                .buttonStyle(RuneChipButtonStyle(height: 26, horizontalPadding: 10))
            }

            Rectangle().fill(RuneColors.line).frame(height: 1)

            VStack(alignment: .leading, spacing: 6) {
                loadBandLegendRow(band: .light, detail: "Up to 800 tokens — ideal for everyday work")
                loadBandLegendRow(band: .moderate, detail: "801–2,000 tokens — fine for larger workflows")
                loadBandLegendRow(band: .heavy, detail: "Over 2,000 tokens — consider pausing unused skills or MCPs")
            }

            Rectangle().fill(RuneColors.line).frame(height: 1)

            Text(SkillMode.runtimeScopeNote)
                .font(RuneType.caption)
                .foregroundStyle(RuneColors.ink3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(16)
        .frame(width: 340)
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

    // MARK: - Updates Pill & Popover

    private var updatesAvailablePill: some View {
        let count = model.availableSkillUpdatesCount
        return Button {
            showUpdatesPopover.toggle()
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(RuneColors.statusOn)
                    .frame(width: 6, height: 6)
                Text("\(count) \(count == 1 ? "update" : "updates") available")
                    .monospacedDigit()
            }
        }
        .buttonStyle(RunePillButtonStyle(height: 28, horizontalPadding: 11))
        .help("Review and install available skill updates")
        .popover(isPresented: $showUpdatesPopover, arrowEdge: .bottom) {
            updatesPopover
        }
    }

    private var updatesPopover: some View {
        let updates = model.availableSkillUpdates

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Available updates")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)
                Spacer()
                if updates.count > 1 {
                    Button(isUpdatingAll ? "Updating…" : "Update All") {
                        Task {
                            isUpdatingAll = true
                            await model.updateAllSkills()
                            isUpdatingAll = false
                            if model.availableSkillUpdatesCount == 0 {
                                showUpdatesPopover = false
                            }
                        }
                    }
                    .buttonStyle(RuneCTAButtonStyle(height: 26, horizontalPadding: 10, fontSize: 12))
                    .disabled(isUpdatingAll)
                }
            }

            Rectangle().fill(RuneColors.line).frame(height: 1)

            ForEach(updates) { status in
                if let skill = model.skills.first(where: { $0.name == status.skillName || $0.folderName == status.skillName }) {
                    let isUpdating = updatingSkillIDs.contains(skill.id) || isUpdatingAll
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(skill.name)
                                .font(.system(size: 13.5, weight: .medium))
                                .foregroundStyle(RuneColors.ink)
                                .lineLimit(1)
                            Text(status.source)
                                .font(RuneType.caption)
                                .foregroundStyle(RuneColors.ink3)
                                .lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        Button(isUpdating ? "Updating…" : "Update") {
                            Task {
                                updatingSkillIDs.insert(skill.id)
                                await model.updateSkill(skill)
                                updatingSkillIDs.remove(skill.id)
                                if model.availableSkillUpdatesCount == 0 {
                                    showUpdatesPopover = false
                                }
                            }
                        }
                        .buttonStyle(RunePillButtonStyle(height: 28, horizontalPadding: 11))
                        .disabled(isUpdating)
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 320)
        .background(RuneColors.raised)
    }

    // MARK: - Bulk actions

    private var bulkMenu: some View {
        let shown = items.filter(\.isInClaude).count
        return Menu {
            Button("Browse skills.sh…") {
                model.openSkillDirectory()
            }
            Button("Create a Skill…") {
                model.openSkillBuilder()
            }
            Divider()
            Button("Run Health Audit…") {
                model.openSkillAudit()
            }
            Button(model.isCheckingSkillUpdates ? "Checking for Updates…" : "Check for Updates") {
                Task { await model.checkSkillUpdates() }
            }
            .disabled(model.isCheckingSkillUpdates)
            if shown > 0 {
                Divider()
                Section(shown == 1 ? "Set the 1 shown skill to" : "Set the \(shown) shown skills to") {
                    ForEach(SkillMode.allCases) { mode in
                        Button(mode.label) {
                            model.setBulkVisibleSkillModes(mode)
                        }
                    }
                }
            }
            Divider()
            Button("Reload from Disk") {
                model.reloadAll()
                model.showToast("Reloaded skills and prompts")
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
        .help("More skill actions")
        .accessibilityLabel("More skill actions")
    }

    // MARK: - List

    @ViewBuilder
    private var list: some View {
        if items.isEmpty {
            emptyState
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(groups.enumerated()), id: \.element.tone) { index, group in
                    let isCollapsed = collapsed.contains(group.tone.label)
                    // A single-mode view already says which group this is in its title
                    if model.skillFilter == .all {
                        Button {
                            withAnimation(.easeOut(duration: 0.14)) {
                                if isCollapsed {
                                    collapsed.remove(group.tone.label)
                                } else {
                                    collapsed.insert(group.tone.label)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text(group.tone.label)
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
                        .help(isCollapsed ? "Show \(group.tone.label.lowercased()) skills" : "Hide \(group.tone.label.lowercased()) skills")
                    }

                    if !isCollapsed || model.skillFilter != .all {
                        ForEach(group.items) { skill in
                            let hasUpdate = model.updateStatus(for: skill)?.hasUpdate == true
                            SkillRow(
                                skill: skill,
                                hasUpdateAvailable: hasUpdate,
                                onOpen: { model.openSkill(skill.id) },
                                onSetMode: { model.setSkillMode($0, for: skill) }
                            )
                            .equatable()
                            // A skill that changes group is a new row; the lazy stack otherwise
                            // carries its old tone and status along
                            .id("\(group.tone.label)/\(skill.id)")
                            .contextMenu {
                                Button("Open") { model.openSkill(skill.id) }
                                Button("Copy as Prompt") { model.copySkillAsPrompt(skill) }
                                Button("Share / Export…") { model.presentExport(.skill(skill)) }
                                if skill.isInClaude {
                                    Divider()
                                    ForEach(SkillMode.allCases) { mode in
                                        Button("Set \(mode.label)") {
                                            model.setSkillMode(mode, for: skill)
                                        }
                                    }
                                }
                                Divider()
                                Button("Reveal SKILL.md in Finder") {
                                    model.revealInFinder(skill.markdownFileURL)
                                }
                                Divider()
                                Button("Uninstall Skill…", role: .destructive) {
                                    skillPendingUninstall = skill
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func consumePendingSearchFocus() {
        guard model.pendingSearchFocus else { return }
        model.pendingSearchFocus = false
        isSearchFocused = true
    }
}

// MARK: - Rows

private struct SkillRow: View, Equatable {
    let skill: Skill
    var hasUpdateAvailable: Bool = false
    let onOpen: () -> Void
    let onSetMode: (SkillMode) -> Void

    @State private var isHovered = false

    nonisolated static func == (lhs: SkillRow, rhs: SkillRow) -> Bool {
        lhs.skill == rhs.skill && lhs.hasUpdateAvailable == rhs.hasUpdateAvailable
    }

    var body: some View {
        let showsSegment = isHovered && skill.isInClaude

        HStack(spacing: 10) {
            Button(action: onOpen) {
                HStack(spacing: 14) {
                    SkillTile(tone: skill.tone)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(skill.name)
                                .font(RuneType.rowTitle)
                                .foregroundStyle(skill.tone == .off ? RuneColors.ink2 : RuneColors.ink)
                                .lineLimit(1)

                            if hasUpdateAvailable {
                                Text("Update")
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(RuneColors.statusOn)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(RuneColors.statusOn.opacity(0.13))
                                    )
                            }
                        }
                        Text(skill.description.isEmpty ? "No description" : skill.description)
                            .font(RuneType.rowMeta)
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if !showsSegment {
                        Text(skill.statusText)
                            .font(RuneType.rowMeta)
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink3)
                            .fixedSize()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(skill.name), \(skill.description.isEmpty ? "No description" : skill.description)")
            .accessibilityValue(skill.isInClaude ? skill.mode.friendlyTitle : "Not linked")
            .accessibilityAction(named: "Set On") { if skill.isInClaude { onSetMode(.on) } }
            .accessibilityAction(named: "Set Off") { if skill.isInClaude { onSetMode(.off) } }

            if showsSegment {
                SkillModeSegment(selected: skill.mode, onSelect: onSetMode)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: RuneMetrics.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: RuneMetrics.rowRadius, style: .continuous)
                .fill(isHovered ? RuneColors.wash : .clear)
        )
        .contentShape(RoundedRectangle(cornerRadius: RuneMetrics.rowRadius, style: .continuous))
        .onHover { isHovered = $0 }
    }
}
