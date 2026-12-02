import SwiftUI
import AppKit
import RuneCore

/// Prompts as one centered column: title, the search field, sort/select controls, pinned quick-copies,
/// then rows grouped by day (for date-based sorts) or flat (for Most Used and A–Z).
/// Serves the Prompts, Pinned, Folder, and Tag sections.
struct PromptsLibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var copiedID: String?
    @State private var showBatchTagPopover = false
    @State private var batchTagDraft = ""
    @State private var showBatchNewFolderSheet = false
    @State private var showBatchDeleteConfirm = false

    private var query: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var activeMountedVault: MountedVault? {
        guard case .mountedVault(let vaultID) = model.section else { return nil }
        return model.mountedVault(forID: vaultID)
    }

    private var activeMountedTeamSkills: [TeamSkillCandidate] {
        guard let vault = activeMountedVault else { return [] }
        return model.teamSkills(forMountedVaultID: vault.id)
    }

    private func selectedCount(in snapshot: PromptLibrarySnapshot) -> Int {
        guard !model.selectedPromptIDs.isEmpty else { return 0 }
        return model.selectedPromptIDs.reduce(0) { partial, id in
            partial + (snapshot.visibleItemIDs.contains(id) ? 1 : 0)
        }
    }

    var body: some View {
        let snapshot = model.promptLibrarySnapshot
        let currentSelectedCount = selectedCount(in: snapshot)
        let currentMountedVault = activeMountedVault
        let currentTeamSkills = activeMountedTeamSkills

        ZStack(alignment: .bottom) {
            if snapshot.isSectionEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        pageTitleBlock(snapshot: snapshot, activeMountedVault: currentMountedVault)

                        if !currentTeamSkills.isEmpty {
                            TeamSkillsSectionView(candidates: currentTeamSkills)
                                .padding(.top, 24)
                        }

                        emptyState(snapshot: snapshot, activeMountedVault: currentMountedVault)

                        // With nothing saved yet, writing the first prompt comes before connecting apps
                        if snapshot.isLibraryEmpty, model.section == .prompts, model.shouldShowCompanionCard {
                            CompanionSkillCard()
                                .transition(.opacity)
                        }
                    }
                    .frame(maxWidth: RuneMetrics.columnWidth - 48, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.top, 16)
                    .padding(.bottom, 64)
                    .frame(maxWidth: .infinity)
                }
                .hideScrollEdgeEffectOnTahoe()
            } else {
                VirtualizedPromptScrollView(
                    entries: snapshot.entries,
                    scrollResetToken: model.section,
                    bottomPadding: model.isSelectingPrompts ? 124 : 64,
                    isSelectingPrompts: model.isSelectingPrompts,
                    selectedPromptIDs: model.selectedPromptIDs,
                    selectedCount: currentSelectedCount,
                    copiedID: copiedID,
                    showsSourceAvatars: model.showsSourceAvatars,
                    header: PromptsLibraryHeaderView(
                        snapshot: snapshot,
                        activeMountedVault: currentMountedVault,
                        copiedID: copiedID,
                        onCopyPrompt: { copy($0) }
                    )
                    .environment(model),
                    footer: PromptsLibraryFooterView(
                        isEmpty: snapshot.entries.isEmpty,
                        query: query,
                        teamSkills: currentTeamSkills,
                        emptyContent: {
                            emptyState(snapshot: snapshot, activeMountedVault: currentMountedVault)
                        }
                    )
                    .environment(model),
                    makeRowView: { state in
                        PromptRow(
                            state: state,
                            onPrimaryAction: {
                                let prompt = state.data.prompt
                                if model.isSelectingPrompts && !prompt.isFromMountedVault && !prompt.isReadOnly {
                                    model.togglePromptSelection(prompt.id)
                                } else {
                                    model.openPrompt(prompt.id)
                                }
                            },
                            onCopy: { copy(state.data.prompt) },
                            onTogglePin: { model.toggleFavorite(state.data.prompt) }
                        )
                    },
                    makeContextMenu: { prompt in
                        buildContextMenu(for: prompt)
                    }
                )
            }

            if model.isSelectingPrompts {
                floatingBatchBar(selectedCount: currentSelectedCount)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: model.isSelectingPrompts)
        .background {
            if model.isSelectingPrompts {
                Button("") {
                    model.clearPromptSelection()
                }
                .keyboardShortcut(.cancelAction)
                .hidden()
            }
        }
        .onAppear {
            model.loadUsageAndFoldersIfNeeded()
        }
        .onChange(of: model.section) { _, _ in
            if model.isSelectingPrompts {
                model.clearPromptSelection()
            }
        }
        .sheet(isPresented: $showBatchNewFolderSheet) {
            BatchNewFolderSheet { folderPath in
                model.batchMoveSelectedPrompts(toFolder: folderPath)
            }
        }
        .alert(
            "Move \(currentSelectedCount) \(currentSelectedCount == 1 ? "prompt" : "prompts") to Trash?",
            isPresented: $showBatchDeleteConfirm
        ) {
            Button("Cancel", role: .cancel) {}
            Button("Move to Trash", role: .destructive) {
                model.batchDeleteSelectedPrompts()
            }
        } message: {
            Text("You can restore them from the macOS Trash at any time.")
        }
    }

    // MARK: - Shared Title Header Block (for Empty-Section Branch)

    @ViewBuilder
    private func pageTitleBlock(snapshot: PromptLibrarySnapshot, activeMountedVault: MountedVault?) -> some View {
        Text(model.sectionTitle)
            .font(RuneType.display(38))
            .tracking(-0.7)
            .foregroundStyle(RuneColors.ink)
            .lineLimit(2)

        if !snapshot.subtitle.isEmpty {
            Text(snapshot.subtitle)
                .font(.system(size: 14.5))
                .foregroundStyle(RuneColors.ink3)
                .padding(.top, 8)
        }

        if let vault = activeMountedVault, let syncError = vault.lastSyncError, !syncError.isEmpty {
            HStack(spacing: 8) {
                VaultSyncDotView(state: model.syncState(forMountedVaultID: vault.id), size: 7)
                Text(syncError)
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink2)
                    .lineLimit(2)
                Spacer(minLength: 8)
                if vault.isGitBacked {
                    Button("Retry Sync") {
                        Task { await model.syncMountedVault(id: vault.id) }
                    }
                    .buttonStyle(RuneChipButtonStyle(height: 26, horizontalPadding: 10))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(RuneColors.whisperSurface))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(RuneColors.line, lineWidth: 1))
            .padding(.top, 14)
        }
    }

    // MARK: - Lazy Right-Click NSMenu

    private func buildContextMenu(for prompt: PromptItem) -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        let resolved = model.resolvedDestination(for: prompt)

        menu.addActionItem(title: "Open") { [model] in
            model.openPrompt(prompt.id)
        }
        menu.addActionItem(title: "Copy Prompt") {
            copy(prompt)
        }
        menu.addActionItem(title: "Send to \(resolved.displayName)") {
            launchPromptFromLibrary(prompt, destinationID: nil)
        }

        // Send to… submenu
        let sendSubmenu = NSMenu()
        sendSubmenu.autoenablesItems = false
        let installedHarnesses = model.installedBuiltInHarnesses
        let customApps = model.destinationPayload.customDesktopDestinations
        let customWeb = model.destinationPayload.customWebDestinations

        if !installedHarnesses.isEmpty {
            sendSubmenu.addItem(.sectionHeader(title: "Desktop Apps"))
            for harness in installedHarnesses {
                sendSubmenu.addActionItem(
                    title: harness.displayName,
                    systemImage: resolved.id == harness.id ? nil : harness.systemImage,
                    isChecked: resolved.id == harness.id
                ) {
                    launchPromptFromLibrary(prompt, destinationID: harness.id)
                }
            }
        }

        if !customApps.isEmpty || !customWeb.isEmpty {
            if !sendSubmenu.items.isEmpty { sendSubmenu.addItem(.separator()) }
            sendSubmenu.addItem(.sectionHeader(title: "Custom Destinations"))
            for app in customApps {
                sendSubmenu.addActionItem(
                    title: app.name,
                    systemImage: resolved.id == app.id ? nil : "app",
                    isChecked: resolved.id == app.id
                ) {
                    launchPromptFromLibrary(prompt, destinationID: app.id)
                }
            }
            for web in customWeb {
                let sym = web.iconSymbol.isEmpty ? "globe" : web.iconSymbol
                sendSubmenu.addActionItem(
                    title: web.name,
                    systemImage: resolved.id == web.id ? nil : sym,
                    isChecked: resolved.id == web.id
                ) {
                    launchPromptFromLibrary(prompt, destinationID: web.id)
                }
            }
        }

        if !sendSubmenu.items.isEmpty { sendSubmenu.addItem(.separator()) }
        sendSubmenu.addItem(.sectionHeader(title: "Web AI"))
        for web in WebDestinationCatalog.allWebTargets {
            sendSubmenu.addActionItem(
                title: web.displayName,
                systemImage: resolved.id == web.id ? nil : web.systemImage,
                isChecked: resolved.id == web.id
            ) {
                launchPromptFromLibrary(prompt, destinationID: web.id)
            }
        }
        sendSubmenu.addItem(.separator())
        sendSubmenu.addActionItem(title: "Manage Destinations…") { [model] in
            model.openSettings(tab: .destinations)
        }

        let sendToItem = NSMenuItem(title: "Send to…", action: nil, keyEquivalent: "")
        sendToItem.submenu = sendSubmenu
        menu.addItem(sendToItem)

        menu.addItem(.separator())

        if prompt.isFromMountedVault {
            menu.addActionItem(title: "Copy to Personal Vault") { [model] in
                model.copyMountedPromptToPersonalVault(prompt)
            }
            if !prompt.isReadOnly {
                menu.addActionItem(title: prompt.isFavorite ? "Unpin" : "Pin") { [model] in
                    model.toggleFavorite(prompt)
                }
            }
            menu.addItem(.separator())
            menu.addActionItem(title: "Share / Export…") { [model] in
                model.exportTarget = .prompt(prompt)
            }
            menu.addActionItem(title: "Reveal in Finder") { [model] in
                model.revealInFinder(prompt.fileURL)
            }
        } else {
            menu.addActionItem(title: "Duplicate") { [model] in
                model.duplicatePrompt(prompt)
            }
            menu.addActionItem(title: prompt.isFavorite ? "Unpin" : "Pin") { [model] in
                model.toggleFavorite(prompt)
            }
            menu.addItem(.separator())

            let moveSubmenu = NSMenu()
            moveSubmenu.autoenablesItems = false
            moveSubmenu.addActionItem(title: "Vault Root", isEnabled: !prompt.folder.isEmpty) { [model] in
                model.movePrompt(prompt.id, toFolder: "")
            }
            let folders = model.allFolderPaths
            if !folders.isEmpty {
                moveSubmenu.addItem(.separator())
                for folderPath in folders {
                    moveSubmenu.addActionItem(title: folderPath, isEnabled: prompt.folder != folderPath) { [model] in
                        model.movePrompt(prompt.id, toFolder: folderPath)
                    }
                }
            }
            let moveItem = NSMenuItem(title: "Move to Folder", action: nil, keyEquivalent: "")
            moveItem.submenu = moveSubmenu
            menu.addItem(moveItem)

            menu.addActionItem(title: "Share / Export…") { [model] in
                model.exportTarget = .prompt(prompt)
            }
            menu.addActionItem(title: "Reveal in Finder") { [model] in
                model.revealInFinder(prompt.fileURL)
            }
            menu.addItem(.separator())
            menu.addActionItem(title: "Move to Trash") { [model] in
                model.deletePrompt(prompt)
            }
        }

        return menu
    }

    // MARK: - Floating Batch Bar

    private func floatingBatchBar(selectedCount: Int) -> some View {
        let bottomInset: CGFloat = 20
        let hasSelection = selectedCount > 0

        return HStack(spacing: 8) {
            Text("\(selectedCount) selected")
                .font(RuneType.control)
                .monospacedDigit()
                .foregroundStyle(hasSelection ? RuneColors.ink : RuneColors.ink3)
                .padding(.leading, 8)
                .padding(.trailing, 4)

            Spacer(minLength: 4)

            Menu {
                Button("Vault Root") {
                    model.batchMoveSelectedPrompts(toFolder: "")
                }
                if !model.allFolderPaths.isEmpty {
                    Divider()
                    ForEach(model.allFolderPaths, id: \.self) { folderPath in
                        Button(folderPath) {
                            model.batchMoveSelectedPrompts(toFolder: folderPath)
                        }
                    }
                }
                Divider()
                Button("New Folder…") {
                    showBatchNewFolderSheet = true
                }
            } label: {
                BatchMenuPillLabel(title: "Move to Folder…", systemImage: "folder", isEnabled: hasSelection)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .disabled(!hasSelection)

            Button {
                batchTagDraft = ""
                showBatchTagPopover = true
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "tag")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("Add Tag…")
                }
            }
            .buttonStyle(RunePillButtonStyle(height: 32, horizontalPadding: 11))
            .disabled(!hasSelection)
            .popover(isPresented: $showBatchTagPopover, arrowEdge: .top) {
                BatchAddTagPopover(
                    text: $batchTagDraft,
                    suggestions: Array(model.allTagSummaries.prefix(8)),
                    onCancel: { showBatchTagPopover = false },
                    onApply: { tag in
                        model.batchAddTagToSelectedPrompts(tag)
                        showBatchTagPopover = false
                    }
                )
            }

            Button {
                let chosen = model.selectedPrompts
                guard !chosen.isEmpty else { return }
                let label = "\(chosen.count) \(chosen.count == 1 ? "Prompt" : "Prompts")"
                model.exportTarget = .prompts(chosen, label: label)
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("Export Pack")
                }
            }
            .buttonStyle(RunePillButtonStyle(height: 32, horizontalPadding: 11))
            .disabled(!hasSelection)

            Button {
                if selectedCount > 1 {
                    showBatchDeleteConfirm = true
                } else {
                    model.batchDeleteSelectedPrompts()
                }
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(RunePillButtonStyle(height: 32, horizontalPadding: 10, foreground: RuneColors.ink2))
            .disabled(!hasSelection)
            .help("Move selected prompts to Trash")
            .accessibilityLabel("Move to Trash")

            Button("Done") {
                model.clearPromptSelection()
            }
            .buttonStyle(RuneCTAButtonStyle(height: 32, horizontalPadding: 14))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .runeFloating(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: BottomBarClearanceKey.self, value: proxy.size.height + bottomInset)
            }
        }
        .frame(maxWidth: RuneMetrics.columnWidth - 48)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .padding(.top, 36)
        .padding(.bottom, bottomInset)
        .background(
            LinearGradient(
                stops: [
                    .init(color: RuneColors.paper.opacity(0), location: 0),
                    .init(color: RuneColors.paper, location: 0.45),
                    .init(color: RuneColors.paper, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .allowsHitTesting(false)
        )
    }

    // MARK: - Empty State

    @ViewBuilder
    private func emptyState(snapshot: PromptLibrarySnapshot, activeMountedVault: MountedVault?) -> some View {
        if !query.isEmpty {
            RuneEmptyState(
                artwork: .search,
                reservedHeight: nil,
                title: "No prompts match “\(query)”",
                message: "Try a different keyword, a tag, or a folder name."
            ) {
                Button("Clear search") {
                    model.searchQuery = ""
                    model.triggerOmnibarFocus()
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
            }
        } else if model.section == .pinned {
            RuneEmptyState(
                artwork: .pinned,
                title: "Nothing pinned yet",
                message: "Star a prompt and it waits for you here, one click from being copied."
            ) {
                Button(model.prompts.isEmpty ? "New prompt" : "Browse prompts") {
                    if model.prompts.isEmpty {
                        model.createNewPrompt()
                    } else {
                        model.go(to: .prompts)
                    }
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
            }
        } else if case .tag(let tagName) = model.section {
            RuneEmptyState(
                artwork: .tag,
                title: "No prompts tagged #\(tagName)",
                message: "Add #\(tagName) to a prompt to collect it here."
            ) {
                Button("All prompts") {
                    model.go(to: .prompts)
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
            }
        } else if case .folder(let folderPath) = model.section {
            RuneEmptyState(
                artwork: .folder,
                title: "“\((folderPath as NSString).lastPathComponent)” is empty",
                message: "Start one here, or drag prompts onto it."
            ) {
                Button("New prompt") {
                    model.createNewPrompt(inFolder: folderPath)
                }
                .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 16))
            }
        } else if let vault = activeMountedVault {
            let isMissing = model.syncState(forMountedVaultID: vault.id) == .missingOnDisk
            RuneEmptyState(
                artwork: .folder,
                title: isMissing ? "“\(vault.name)” is not on this Mac" : "No prompts in “\(vault.name)” yet",
                message: isMissing
                    ? "The folder at \(vault.path) wasn’t found. Clone it here or update its path in vault settings."
                    : "Markdown files placed in this mounted vault appear here automatically."
            ) {
                HStack(spacing: 8) {
                    if !isMissing {
                        Button("Reveal in Finder") {
                            model.revealInFinder(vault.resolvedURL())
                        }
                        .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
                    }
                    Button("Vault Settings…") {
                        model.editingMountedVault = vault
                        model.showMountedVaultSheet = true
                    }
                    .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
                }
            }
        } else {
            RuneEmptyState(
                artwork: .prompts,
                reservedHeight: model.section == .prompts && model.shouldShowCompanionCard ? 300 : 160,
                title: "Your prompts will live here",
                message: "Write your first one, or begin with a starter pack and make it yours."
            ) {
                HStack(spacing: 8) {
                    Button("New prompt") {
                        model.createNewPrompt()
                    }
                    .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 16))

                    Button("Starter packs…") {
                        model.showStarterPacksSheet = true
                    }
                    .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))

                    Button("Import…") {
                        model.openBulkIngest()
                    }
                    .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
                }
            }
        }
    }

    // MARK: - Actions

    private func copy(_ prompt: PromptItem) {
        guard model.quickCopy(prompt) else { return }
        withAnimation(.easeOut(duration: 0.12)) {
            copiedID = prompt.id
        }
        Task {
            try? await Task.sleep(for: .seconds(1.3))
            if copiedID == prompt.id {
                withAnimation(.easeOut(duration: 0.16)) {
                    copiedID = nil
                }
            }
        }
    }

    private func launchPromptFromLibrary(_ prompt: PromptItem, destinationID: String?) {
        if let firstMissing = model.missingVariables(for: prompt).first {
            model.pendingVariableFocus = firstMissing.name
            model.openPrompt(prompt.id)
            return
        }
        model.launchPrompt(prompt, destinationID: destinationID)
    }
}

// MARK: - Persistent Header & Footer Inside Virtualized Scroll View

/// Owns `@FocusState` locally inside the persistent header `NSHostingView` so `⌘K` and tag-chip
/// completion reliably focus `RuneSearchField` without ever getting recycled during scrolling.
private struct PromptsLibraryHeaderView: View {
    @Environment(AppModel.self) private var model
    @FocusState private var isSearchFocused: Bool

    let snapshot: PromptLibrarySnapshot
    let activeMountedVault: MountedVault?
    let copiedID: String?
    let onCopyPrompt: (PromptItem) -> Void

    private var query: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var allVisibleSelected: Bool {
        !snapshot.items.isEmpty && snapshot.visibleItemIDs.isSubset(of: model.selectedPromptIDs)
    }

    var body: some View {
        @Bindable var model = model

        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(model.sectionTitle)
                    .font(RuneType.display(38))
                    .tracking(-0.7)
                    .foregroundStyle(RuneColors.ink)
                    .lineLimit(2)

                if !snapshot.subtitle.isEmpty {
                    Text(snapshot.subtitle)
                        .font(.system(size: 14.5))
                        .foregroundStyle(RuneColors.ink3)
                        .padding(.top, 8)
                }

                if let vault = activeMountedVault, let syncError = vault.lastSyncError, !syncError.isEmpty {
                    HStack(spacing: 8) {
                        VaultSyncDotView(state: model.syncState(forMountedVaultID: vault.id), size: 7)
                        Text(syncError)
                            .font(RuneType.rowMeta)
                            .foregroundStyle(RuneColors.ink2)
                            .lineLimit(2)
                        Spacer(minLength: 8)
                        if vault.isGitBacked {
                            Button("Retry Sync") {
                                Task { await model.syncMountedVault(id: vault.id) }
                            }
                            .buttonStyle(RuneChipButtonStyle(height: 26, horizontalPadding: 10))
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(RuneColors.whisperSurface))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(RuneColors.line, lineWidth: 1))
                    .padding(.top, 14)
                }

                if !snapshot.isLibraryEmpty, model.section == .prompts, !model.isSelectingPrompts, model.shouldShowCompanionCard {
                    CompanionSkillCard()
                        .padding(.top, 24)
                        .transition(.opacity)
                }

                RuneSearchField(
                    text: $model.searchQuery,
                    placeholder: "Search prompts, or # for tags…",
                    isFocused: $isSearchFocused
                )
                .padding(.top, 26)

                if !snapshot.tagSuggestions.isEmpty {
                    tagSuggestionChips
                        .padding(.top, 12)
                }

                if query.isEmpty, model.section == .prompts, !model.pinnedPrompts.isEmpty, !model.isSelectingPrompts {
                    quickCopies
                        .padding(.top, 10)
                }

                controlsRow
                    .padding(.top, 12)
            }
            .padding(.horizontal, 12)

            Rectangle()
                .fill(RuneColors.line)
                .frame(height: 1)
                .padding(.horizontal, 12)
                .padding(.top, 16)
                .padding(.bottom, 24)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { consumePendingSearchFocus() }
        .onChange(of: model.focusOmnibarTick) { _, _ in consumePendingSearchFocus() }
    }

    private var controlsRow: some View {
        HStack(spacing: 8) {
            SortOrderMenu(selection: Binding(
                get: { model.promptSortOrder },
                set: { model.promptSortOrder = $0 }
            ))

            Spacer(minLength: 8)

            if model.isSelectingPrompts {
                if !snapshot.items.isEmpty {
                    Button(allVisibleSelected ? "Deselect all" : "Select all") {
                        if allVisibleSelected {
                            model.selectedPromptIDs.subtract(snapshot.visibleItemIDs)
                        } else {
                            model.selectedPromptIDs.formUnion(snapshot.visibleItemIDs)
                        }
                    }
                    .buttonStyle(RuneChipButtonStyle(height: 30, horizontalPadding: 10))
                }

                Button("Done") {
                    model.clearPromptSelection()
                }
                .buttonStyle(RuneChipButtonStyle(isSelected: true, height: 30, horizontalPadding: 11))
            } else if !snapshot.items.isEmpty && activeMountedVault == nil {
                Button {
                    model.selectedPromptIDs.removeAll()
                    model.isSelectingPrompts = true
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle")
                            .font(.system(size: 12, weight: .medium))
                        Text("Select")
                    }
                }
                .buttonStyle(RuneChipButtonStyle(height: 30, horizontalPadding: 11))
                .help("Select multiple prompts to move, tag, export, or delete")
            }
        }
    }

    private var tagSuggestionChips: some View {
        RuneFlowLayout(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(snapshot.tagSuggestions) { tag in
                Button {
                    model.searchQuery = PromptSearchQuery(model.searchQuery).completing(with: tag.name)
                    isSearchFocused = true
                } label: {
                    HStack(spacing: 5) {
                        Text("#\(tag.name)")
                        Text("\(tag.count)")
                            .font(RuneType.caption)
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink4)
                    }
                }
                .buttonStyle(RuneChipButtonStyle(height: 28, horizontalPadding: 10))
                .help("\(tag.count) \(tag.count == 1 ? "prompt" : "prompts") tagged #\(tag.name)")
            }
        }
        .padding(.horizontal, -4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tags")
    }

    private var quickCopies: some View {
        HStack(spacing: 2) {
            ForEach(model.pinnedPrompts.prefix(3)) { prompt in
                Button {
                    onCopyPrompt(prompt)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: copiedID == prompt.id ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(copiedID == prompt.id ? RuneColors.statusOn : RuneColors.ink4)
                            .frame(width: 14)
                        Text(prompt.title)
                    }
                }
                .buttonStyle(RuneChipButtonStyle(horizontalPadding: 10))
                .help("Copy, or fill in what is required")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, -4)
    }

    private func consumePendingSearchFocus() {
        guard model.pendingSearchFocus else { return }
        model.pendingSearchFocus = false
        isSearchFocused = true
    }
}

private struct PromptsLibraryFooterView<EmptyContent: View>: View {
    let isEmpty: Bool
    let query: String
    let teamSkills: [TeamSkillCandidate]
    @ViewBuilder let emptyContent: () -> EmptyContent

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if isEmpty {
                emptyContent()
            }
            if query.isEmpty, !teamSkills.isEmpty {
                TeamSkillsSectionView(candidates: teamSkills)
                    .padding(.top, 28)
            }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Sort Menu Pill

private struct SortOrderMenu: View {
    @Binding var selection: PromptSortOrder
    @State private var isHovered = false

    var body: some View {
        Menu {
            ForEach(PromptSortOrder.allCases) { order in
                Button {
                    selection = order
                } label: {
                    HStack {
                        Label(order.label, systemImage: order.systemImage)
                        if selection == order {
                            Image(systemName: "checkmark")
                        }
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: selection.systemImage)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink3)
                Text(selection.label)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink2)
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(RuneColors.ink4)
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .runeRaised(Capsule(style: .continuous), hovered: isHovered)
            .contentShape(Capsule(style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHovered = $0 }
        .help("Sort prompts")
        .accessibilityLabel("Sort prompts: \(selection.label)")
    }
}

private struct BatchMenuPillLabel: View {
    let title: String
    let systemImage: String
    let isEnabled: Bool
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .font(.system(size: 11.5, weight: .medium))
            Text(title)
            Image(systemName: "chevron.down")
                .font(.system(size: 8.5, weight: .semibold))
                .foregroundStyle(RuneColors.ink4)
        }
        .font(RuneType.control)
        .foregroundStyle(RuneColors.ink)
        .lineLimit(1)
        .padding(.horizontal, 11)
        .frame(height: 32)
        .runeRaised(Capsule(style: .continuous), hovered: isHovered && isEnabled)
        .opacity(isEnabled ? 1 : 0.45)
        .contentShape(Capsule(style: .continuous))
        .onHover { isHovered = $0 }
    }
}

// MARK: - Batch Popovers & Sheets

private struct BatchAddTagPopover: View {
    @Binding var text: String
    let suggestions: [TagSummary]
    let onCancel: () -> Void
    let onApply: (String) -> Void
    @FocusState private var isFocused: Bool

    private var cleanedDraft: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add tag to selected")
                .font(RuneType.control)
                .foregroundStyle(RuneColors.ink)

            TextField(
                "",
                text: $text,
                prompt: Text("e.g. writing, review").foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(RuneType.label)
            .foregroundStyle(RuneColors.ink)
            .focused($isFocused)
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(RuneColors.wash))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isFocused ? RuneColors.ink.opacity(0.34) : RuneColors.line, lineWidth: 1)
            )
            .onSubmit {
                if !cleanedDraft.isEmpty {
                    onApply(cleanedDraft)
                }
            }
            .onExitCommand(perform: onCancel)

            if !suggestions.isEmpty {
                RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(suggestions) { tag in
                        Button("#\(tag.name)") {
                            onApply(tag.name)
                        }
                        .buttonStyle(RuneChipButtonStyle(height: 26, horizontalPadding: 9))
                    }
                }
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 12))
                Button("Add tag") {
                    onApply(cleanedDraft)
                }
                .buttonStyle(RuneCTAButtonStyle(height: 30, horizontalPadding: 13))
                .disabled(cleanedDraft.isEmpty)
            }
        }
        .padding(14)
        .frame(width: 276)
        .background(RuneColors.paper)
        .onAppear {
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }
}

private struct BatchNewFolderSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onCommit: (String) -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    private var canSubmit: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Move to new folder")
                .font(RuneType.display(24))
                .tracking(-0.35)
                .foregroundStyle(RuneColors.ink)

            Text("Creates the folder if needed and moves your selected prompts into it.")
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink3)
                .padding(.top, 6)

            TextField(
                "",
                text: $draft,
                prompt: Text("e.g. Work/Clients").foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 14.5))
            .foregroundStyle(RuneColors.ink)
            .focused($isFocused)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RuneColors.wash))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isFocused ? RuneColors.ink.opacity(0.34) : .clear, lineWidth: 1)
            )
            .onSubmit {
                if canSubmit { commit() }
            }
            .padding(.top, 18)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
                .keyboardShortcut(.cancelAction)

                Button("Move prompts") {
                    commit()
                }
                .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 16))
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .padding(.top, 22)
        }
        .padding(26)
        .frame(width: 400)
        .background(RuneColors.paper)
        .onAppear {
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }

    private func commit() {
        let cleaned = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        onCommit(cleaned)
        dismiss()
    }
}

// MARK: - Pooled Prompt Row (Zero Regex, Zero Date Formatting, Zero Per-Row Hover/Menu)

private struct PromptRow: View, Equatable {
    let state: PromptRowRenderState
    let onPrimaryAction: () -> Void
    let onCopy: () -> Void
    let onTogglePin: () -> Void

    nonisolated static func == (lhs: PromptRow, rhs: PromptRow) -> Bool {
        lhs.state == rhs.state
    }

    var body: some View {
        let data = state.data
        let showsActions = !state.isSelecting && (state.isHovered || state.isCopied)

        HStack(spacing: 10) {
            Button(action: onPrimaryAction) {
                HStack(spacing: 14) {
                    if state.isSelecting {
                        Image(systemName: state.isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(state.isSelected ? RuneColors.ink : RuneColors.ink4)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                    }

                    PromptAvatar(
                        monogram: data.monogram,
                        avatarURLs: data.avatarURLs,
                        showsSourceAvatars: state.showsSourceAvatars
                    )
                    .equatable()

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text(data.title)
                                .font(RuneType.rowTitle)
                                .foregroundStyle(RuneColors.ink)
                                .lineLimit(1)
                            if let mountedVault = data.mountedVault {
                                VaultBadgeView(
                                    vault: mountedVault,
                                    syncState: data.mountedSyncState,
                                    compact: true
                                )
                            }
                        }
                        Text(data.meta)
                            .font(RuneType.rowMeta)
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if !showsActions {
                        HStack(spacing: 8) {
                            if data.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(RuneColors.ink4)
                                    .accessibilityHidden(true)
                            }
                            Text(data.timeLabel)
                                .font(RuneType.rowMeta)
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.ink3)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(data.title), \(data.meta)")
            .accessibilityAddTraits(state.isSelecting && state.isSelected ? .isSelected : [])
            .accessibilityAction(named: "Copy", onCopy)
            .accessibilityAction(named: data.isFavorite ? "Unpin" : "Pin", onTogglePin)

            if showsActions {
                HStack(spacing: 4) {
                    if !data.isReadOnly {
                        Button(action: onTogglePin) {
                            Image(systemName: data.isFavorite ? "star.fill" : "star")
                                .font(.system(size: 13.5, weight: .medium))
                        }
                        .buttonStyle(RuneGhostIconButtonStyle(size: 30, isActive: data.isFavorite))
                        .help(data.isFavorite ? "Unpin" : "Pin")
                        .accessibilityLabel(data.isFavorite ? "Unpin prompt" : "Pin prompt")
                    }

                    Button(action: onCopy) {
                        HStack(spacing: 6) {
                            Image(systemName: state.isCopied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11.5, weight: .medium))
                            Text(state.isCopied ? "Copied" : "Copy")
                        }
                        .frame(minWidth: 52)
                    }
                    .buttonStyle(CopyPillStyle(isCopied: state.isCopied))
                    .help("Copy, or fill in what is required")
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: RuneMetrics.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: RuneMetrics.rowRadius, style: .continuous)
                .fill(
                    state.isSelecting && state.isSelected
                        ? RuneColors.active
                        : (state.isHovered ? RuneColors.wash : .clear)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: RuneMetrics.rowRadius, style: .continuous))
        .draggable(data.id) {
            HStack(spacing: 8) {
                Image(systemName: state.dragCount > 1 ? "doc.on.doc" : "doc.text")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink3)
                Text(state.dragCount > 1 ? "\(state.dragCount) prompts" : data.title)
                    .font(RuneType.control)
                    .foregroundStyle(RuneColors.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .runeRaised(Capsule(style: .continuous))
        }
    }
}

/// Row-sized copy pill that turns green for a beat after copying.
private struct CopyPillStyle: ButtonStyle {
    let isCopied: Bool

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if isCopied {
                configuration.label
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ctaInk)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .background(Capsule(style: .continuous).fill(RuneColors.statusOn))
            } else {
                RunePillButtonStyle(height: 30, horizontalPadding: 12)
                    .makeBody(configuration: configuration)
                    .font(.system(size: 13, weight: .medium))
            }
        }
    }
}
