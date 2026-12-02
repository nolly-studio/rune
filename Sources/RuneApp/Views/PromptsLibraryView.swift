import SwiftUI
import RuneCore

/// Prompts as one centered column: title, the search field, sort/select controls, pinned quick-copies,
/// then rows grouped by day (for date-based sorts) or flat (for Most Used and A–Z).
/// Serves the Prompts, Pinned, Folder, and Tag sections.
struct PromptsLibraryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var isSearchFocused: Bool

    @State private var copiedID: String?
    @State private var showBatchTagPopover = false
    @State private var batchTagDraft = ""
    @State private var showBatchNewFolderSheet = false
    @State private var showBatchDeleteConfirm = false

    private var query: String {
        model.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isFolderSection: Bool {
        if case .folder = model.section { return true }
        return false
    }

    private var activeMountedVault: MountedVault? {
        guard case .mountedVault(let vaultID) = model.section else { return nil }
        return model.mountedVault(forID: vaultID)
    }

    private var activeMountedTeamSkills: [TeamSkillCandidate] {
        guard let vault = activeMountedVault else { return [] }
        return model.teamSkills(forMountedVaultID: vault.id)
    }

    private var isReadOnlyMountedSection: Bool {
        activeMountedVault?.accessMode == .readOnly
    }

    private var items: [PromptItem] {
        model.sortedFilteredPrompts
    }

    private var visibleItemIDs: Set<String> {
        Set(items.map(\.id))
    }

    private var allVisibleSelected: Bool {
        !items.isEmpty && visibleItemIDs.isSubset(of: model.selectedPromptIDs)
    }

    /// Nothing here at all, as opposed to nothing matching a search.
    private var isSectionEmpty: Bool {
        query.isEmpty && items.isEmpty
    }

    private var isLibraryEmpty: Bool {
        isSectionEmpty && model.prompts.isEmpty
    }

    private var selectedCount: Int {
        model.selectedPrompts.count
    }

    private func effectiveDate(for prompt: PromptItem) -> Date {
        if model.promptSortOrder == .recentlyUsed, let record = model.usageRecords[prompt.id] {
            return record.lastUsedAt
        }
        return prompt.updatedAt
    }

    private var dayGroups: [(label: String, items: [PromptItem])] {
        var groups: [(label: String, items: [PromptItem])] = []
        for prompt in items {
            let label = RuneDates.dayLabel(for: effectiveDate(for: prompt))
            if groups.last?.label == label {
                groups[groups.count - 1].items.append(prompt)
            } else {
                groups.append((label, [prompt]))
            }
        }
        return groups
    }

    private var subtitle: String {
        let count = items.count
        let noun = count == 1 ? "prompt" : "prompts"
        if isSectionEmpty {
            switch model.section {
            case .prompts, .skills, .mcps: return "Everything you reuse with AI, in one place"
            case .pinned: return "The prompts you reach for most"
            case .mountedVault: return "No prompts in this mounted vault yet"
            case .folder, .tag: return ""
            }
        }
        switch model.section {
        case .pinned:
            return "\(count) \(noun) you reach for most"
        case .folder(let folderPath):
            if let inherited = model.folderDefaultDestination(for: folderPath) {
                return "\(count) \(noun) in this folder · Sends to \(inherited.displayName)"
            }
            return "\(count) \(noun) in this folder"
        case .tag:
            return "\(count) \(noun) with this tag"
        case .mountedVault(let vaultID):
            guard let vault = model.mountedVault(forID: vaultID) else {
                return "\(count) \(noun) in mounted vault"
            }
            var parts = ["\(count) \(noun)"]
            parts.append(vault.accessMode == .readOnly ? "Read-only" : "Read & write")
            if let branch = vault.gitBranch, !branch.isEmpty {
                parts.append(branch)
            }
            let state = model.syncState(forMountedVaultID: vaultID)
            switch state {
            case .syncing: parts.append("Syncing…")
            case .upToDate: parts.append("Up to date")
            case .dirtyLocal: parts.append("Local edits")
            case .diverged: parts.append("Branch diverged")
            case .missingOnDisk: parts.append("Missing on disk")
            case .error: parts.append("Sync error")
            case .localOnly: parts.append("Local folder")
            case .idle: break
            }
            return parts.joined(separator: " · ")
        case .prompts, .skills, .mcps:
            let folders = model.allFolderPaths.count
            let total = model.prompts.count
            let promptWord = total == 1 ? "prompt" : "prompts"
            if folders == 0 {
                return "\(total) \(promptWord)"
            }
            return "\(total) \(promptWord) across \(folders) \(folders == 1 ? "folder" : "folders")"
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(model.sectionTitle)
                        .font(RuneType.display(38))
                        .tracking(-0.7)
                        .foregroundStyle(RuneColors.ink)
                        .lineLimit(2)

                    if !subtitle.isEmpty {
                        Text(subtitle)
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

                    if !isLibraryEmpty, model.section == .prompts, !model.isSelectingPrompts, model.shouldShowCompanionCard {
                        CompanionSkillCard()
                            .padding(.top, 24)
                            .transition(.opacity)
                    }

                    if isSectionEmpty {
                        if !activeMountedTeamSkills.isEmpty {
                            TeamSkillsSectionView(candidates: activeMountedTeamSkills)
                                .padding(.top, 24)
                        }
                        emptyState

                        // With nothing saved yet, writing the first prompt comes before connecting apps
                        if isLibraryEmpty, model.section == .prompts, model.shouldShowCompanionCard {
                            CompanionSkillCard()
                                .transition(.opacity)
                        }
                    } else {
                        browser

                        if query.isEmpty, !activeMountedTeamSkills.isEmpty {
                            TeamSkillsSectionView(candidates: activeMountedTeamSkills)
                                .padding(.top, 28)
                        }
                    }
                }
                .frame(maxWidth: RuneMetrics.columnWidth - 48, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 16)
                .padding(.bottom, model.isSelectingPrompts ? 124 : 64)
                .frame(maxWidth: .infinity)
            }
            .hideScrollEdgeEffectOnTahoe()

            if model.isSelectingPrompts {
                floatingBatchBar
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
            model.loadUsageAndFolders()
            consumePendingSearchFocus()
        }
        .onChange(of: model.focusOmnibarTick) { _, _ in consumePendingSearchFocus() }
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
            "Move \(selectedCount) \(selectedCount == 1 ? "prompt" : "prompts") to Trash?",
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

    /// Search, sort and the list: only once there is something to search, sort or list.
    @ViewBuilder
    private var browser: some View {
        @Bindable var model = model

        RuneSearchField(
            text: $model.searchQuery,
            placeholder: "Search prompts, or # for tags…",
            isFocused: $isSearchFocused
        )
        .padding(.top, 26)

        if !tagSuggestions.isEmpty {
            tagSuggestionChips
                .padding(.top, 12)
        }

        if query.isEmpty, model.section == .prompts, !model.pinnedPrompts.isEmpty, !model.isSelectingPrompts {
            quickCopies
                .padding(.top, 10)
        }

        controlsRow
            .padding(.top, 12)

        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(RuneColors.line)
                .frame(height: 1)
                .padding(.bottom, 24)

            list
        }
        .padding(.horizontal, -12)
        .padding(.top, 16)
    }

    // MARK: - Controls Row (Sort + Select)

    private var controlsRow: some View {
        HStack(spacing: 8) {
            SortOrderMenu(selection: Binding(
                get: { model.promptSortOrder },
                set: { model.promptSortOrder = $0 }
            ))

            Spacer(minLength: 8)

            if model.isSelectingPrompts {
                if !items.isEmpty {
                    Button(allVisibleSelected ? "Deselect all" : "Select all") {
                        if allVisibleSelected {
                            model.selectedPromptIDs.subtract(visibleItemIDs)
                        } else {
                            model.selectedPromptIDs.formUnion(visibleItemIDs)
                        }
                    }
                    .buttonStyle(RuneChipButtonStyle(height: 30, horizontalPadding: 10))
                }

                Button("Done") {
                    model.clearPromptSelection()
                }
                .buttonStyle(RuneChipButtonStyle(isSelected: true, height: 30, horizontalPadding: 11))
            } else if !items.isEmpty && !isReadOnlyMountedSection {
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

    // MARK: - Tag suggestions

    private var tagSuggestions: [TagSummary] {
        Array(model.tagSuggestions.prefix(24))
    }

    private var tagSuggestionChips: some View {
        RuneFlowLayout(horizontalSpacing: 4, verticalSpacing: 4) {
            ForEach(tagSuggestions) { tag in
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

    // MARK: - Pinned quick copies

    private var quickCopies: some View {
        HStack(spacing: 2) {
            ForEach(model.pinnedPrompts.prefix(3)) { prompt in
                Button {
                    copy(prompt)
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

    // MARK: - List

    @ViewBuilder
    private var list: some View {
        if items.isEmpty {
            emptyState
        } else if !query.isEmpty {
            LazyVStack(alignment: .leading, spacing: 0) {
                RuneGroupLabel(text: "\(items.count) \(items.count == 1 ? "result" : "results")")
                ForEach(items) { prompt in
                    row(prompt)
                }
            }
        } else if model.promptSortOrder.usesDayGroups {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(Array(dayGroups.enumerated()), id: \.element.label) { index, group in
                    RuneGroupLabel(text: group.label)
                        .padding(.top, index == 0 ? 0 : 24)
                    ForEach(group.items) { prompt in
                        row(prompt)
                    }
                }
            }
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                RuneGroupLabel(
                    text: model.promptSortOrder == .mostUsed ? "Most used" : "Alphabetical",
                    count: items.count
                )
                ForEach(items) { prompt in
                    row(prompt)
                }
            }
        }
    }

    private func row(_ prompt: PromptItem) -> some View {
        let isSelected = model.selectedPromptIDs.contains(prompt.id)
        let usageRecord = model.usageRecords[prompt.id]
        let dragCount = (model.isSelectingPrompts && isSelected && selectedCount > 1) ? selectedCount : 1
        let mountedVault = model.mountedVault(for: prompt)
        let mountedSyncState = mountedVault.map { model.syncState(forMountedVaultID: $0.id) }

        return PromptRow(
            prompt: prompt,
            showsFolder: !isFolderSection,
            isCopied: copiedID == prompt.id,
            isSelecting: model.isSelectingPrompts && !prompt.isReadOnly,
            isSelected: isSelected,
            sortOrder: model.promptSortOrder,
            usageRecord: usageRecord,
            displayDate: effectiveDate(for: prompt),
            mountedVault: mountedVault,
            mountedSyncState: mountedSyncState,
            onPrimaryAction: {
                if model.isSelectingPrompts && !prompt.isReadOnly {
                    model.togglePromptSelection(prompt.id)
                } else {
                    model.openPrompt(prompt.id)
                }
            },
            onCopy: { copy(prompt) },
            onTogglePin: { model.toggleFavorite(prompt) }
        )
        .draggable(prompt.id) {
            HStack(spacing: 8) {
                Image(systemName: dragCount > 1 ? "doc.on.doc" : "doc.text")
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink3)
                Text(dragCount > 1 ? "\(dragCount) prompts" : prompt.title)
                    .font(RuneType.control)
                    .foregroundStyle(RuneColors.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 32)
            .runeRaised(Capsule(style: .continuous))
        }
        .contextMenu {
            let resolved = model.resolvedDestination(for: prompt)
            Button("Open") { model.openPrompt(prompt.id) }
            Button("Copy Prompt") { copy(prompt) }
            Button("Send to \(resolved.displayName)") {
                launchPromptFromLibrary(prompt, destinationID: nil)
            }
            Menu("Send to…") {
                DestinationLaunchMenuItems(
                    activeDestinationID: resolved.id,
                    onLaunchID: { destinationID in
                        launchPromptFromLibrary(prompt, destinationID: destinationID)
                    }
                )
            }
            Divider()
            if prompt.isFromMountedVault {
                Button("Copy to Personal Vault") {
                    model.copyMountedPromptToPersonalVault(prompt)
                }
                if !prompt.isReadOnly {
                    Button(prompt.isFavorite ? "Unpin" : "Pin") { model.toggleFavorite(prompt) }
                }
                Divider()
                Button("Share / Export…") {
                    model.exportTarget = .prompt(prompt)
                }
                Button("Reveal in Finder") { model.revealInFinder(prompt.fileURL) }
            } else {
                Button("Duplicate") { model.duplicatePrompt(prompt) }
                Button(prompt.isFavorite ? "Unpin" : "Pin") { model.toggleFavorite(prompt) }
                Divider()
                Menu("Move to Folder") {
                    Button("Vault Root") {
                        model.movePrompt(prompt.id, toFolder: "")
                    }
                    .disabled(prompt.folder.isEmpty)

                    if !model.allFolderPaths.isEmpty {
                        Divider()
                        ForEach(model.allFolderPaths, id: \.self) { folderPath in
                            Button(folderPath) {
                                model.movePrompt(prompt.id, toFolder: folderPath)
                            }
                            .disabled(prompt.folder == folderPath)
                        }
                    }
                }
                Button("Share / Export…") {
                    model.exportTarget = .prompt(prompt)
                }
                Button("Reveal in Finder") { model.revealInFinder(prompt.fileURL) }
                Divider()
                Button("Move to Trash", role: .destructive) { model.deletePrompt(prompt) }
            }
        }
    }

    // MARK: - Floating Batch Bar

    private var floatingBatchBar: some View {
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
    private var emptyState: some View {
        if !query.isEmpty {
            RuneEmptyState(
                artwork: .search,
                reservedHeight: nil,
                title: "No prompts match “\(query)”",
                message: "Try a different keyword, a tag, or a folder name."
            ) {
                Button("Clear search") {
                    model.searchQuery = ""
                    isSearchFocused = true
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

    private func consumePendingSearchFocus() {
        guard model.pendingSearchFocus else { return }
        model.pendingSearchFocus = false
        isSearchFocused = true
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

// MARK: - Row

private struct PromptRow: View {
    let prompt: PromptItem
    let showsFolder: Bool
    let isCopied: Bool
    let isSelecting: Bool
    let isSelected: Bool
    let sortOrder: PromptSortOrder
    let usageRecord: PromptUsageRecord?
    let displayDate: Date
    let mountedVault: MountedVault?
    let mountedSyncState: VaultSyncState?
    let onPrimaryAction: () -> Void
    let onCopy: () -> Void
    let onTogglePin: () -> Void

    @State private var isHovered = false

    private var showsUsageBadge: Bool {
        (sortOrder == .mostUsed || sortOrder == .recentlyUsed) && (usageRecord?.useCount ?? 0) > 0
    }

    private var sources: [PromptSource] {
        prompt.sources
    }

    private var meta: String {
        let count = prompt.variables.count
        var parts: [String] = []
        if let byline = PromptAttribution.byline(for: sources) {
            parts.append(byline)
        }
        if showsFolder && !prompt.folder.isEmpty {
            parts.append(prompt.folder)
        }
        if count > 0 {
            parts.append("\(count) \(count == 1 ? "variable" : "variables")")
        }
        if showsUsageBadge, let uses = usageRecord?.useCount {
            parts.append("Used \(uses)×")
        }
        return parts.isEmpty ? "No variables" : parts.joined(separator: " · ")
    }

    var body: some View {
        let showsActions = !isSelecting && (isHovered || isCopied)

        HStack(spacing: 10) {
            Button(action: onPrimaryAction) {
                HStack(spacing: 14) {
                    if isSelecting {
                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 18, weight: .medium))
                            .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink4)
                            .frame(width: 22)
                            .accessibilityHidden(true)
                    }

                    PromptAvatar(sources: sources, title: prompt.title)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 7) {
                            Text(prompt.title)
                                .font(RuneType.rowTitle)
                                .foregroundStyle(RuneColors.ink)
                                .lineLimit(1)
                            if let mountedVault {
                                VaultBadgeView(
                                    vault: mountedVault,
                                    syncState: mountedSyncState,
                                    compact: true
                                )
                            }
                        }
                        Text(meta)
                            .font(RuneType.rowMeta)
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if !showsActions {
                        HStack(spacing: 8) {
                            if prompt.isFavorite {
                                Image(systemName: "star.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(RuneColors.ink4)
                                    .accessibilityHidden(true)
                            }
                            Text(RuneDates.timeLabel(for: displayDate))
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
            .accessibilityLabel("\(prompt.title), \(meta)")
            .accessibilityAddTraits(isSelecting && isSelected ? .isSelected : [])
            .accessibilityAction(named: "Copy", onCopy)
            .accessibilityAction(named: prompt.isFavorite ? "Unpin" : "Pin", onTogglePin)

            if showsActions {
                HStack(spacing: 4) {
                    if !prompt.isReadOnly {
                        Button(action: onTogglePin) {
                            Image(systemName: prompt.isFavorite ? "star.fill" : "star")
                                .font(.system(size: 13.5, weight: .medium))
                        }
                        .buttonStyle(RuneGhostIconButtonStyle(size: 30, isActive: prompt.isFavorite))
                        .help(prompt.isFavorite ? "Unpin" : "Pin")
                        .accessibilityLabel(prompt.isFavorite ? "Unpin prompt" : "Pin prompt")
                    }

                    Button(action: onCopy) {
                        HStack(spacing: 6) {
                            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11.5, weight: .medium))
                            Text(isCopied ? "Copied" : "Copy")
                        }
                        .frame(minWidth: 52)
                    }
                    .buttonStyle(CopyPillStyle(isCopied: isCopied))
                    .help("Copy, or fill in what is required")
                }
            }
        }
        .padding(.horizontal, 12)
        .frame(height: RuneMetrics.rowHeight)
        .background(
            RoundedRectangle(cornerRadius: RuneMetrics.rowRadius, style: .continuous)
                .fill(
                    isSelecting && isSelected
                        ? RuneColors.active
                        : (isHovered ? RuneColors.wash : .clear)
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: RuneMetrics.rowRadius, style: .continuous))
        .onHover { isHovered = $0 }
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
