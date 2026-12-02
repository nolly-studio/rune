import SwiftUI
import AppKit
import RuneCore

/// A prompt as a full-focus page: path, serif title, chips, the text at reading size.
/// Variables and Copy live in a floating bar so they stay put while the text scrolls.
/// Edit (⌘E) swaps the text for the Markdown composer without leaving the page.
struct PromptFocusView: View {
    @Environment(AppModel.self) private var model
    let prompt: PromptItem

    @State private var titleDraft = ""
    @State private var folderDraft = ""
    @State private var tagsList: [String] = []
    @State private var bodyDraft = ""
    @State private var isEditing = false
    @State private var showFolderPopover = false
    @State private var newFolderDraft = ""
    @State private var showVariableBuilder = false
    @State private var variableBuilderSelection = ""
    @State private var renderContext = PromptRenderContext()
    @State private var isAddingTag = false
    @State private var newTagDraft = ""
    @State private var hasPendingAutoSave = false
    @State private var composerMode: ComposerLayoutMode = .write
    @State private var isMonospacePrompt = false
    @State private var editorController = MarkdownEditorController()
    @State private var copiedRecently = false
    @State private var saveTask: Task<Void, Never>?
    @State private var editorAnalysisTask: Task<Void, Never>?
    @State private var cachedVariables: [PromptVariable] = []
    @State private var cachedHeadings: [MarkdownHeadingItem] = []
    @State private var cachedWordCount: Int = 0
    @State private var cachedEstimatedTokens: Int = 0
    @State private var previewBodyDraft = ""
    @State private var jumpTarget: String?
    @State private var isFillingVariables = false
    @State private var requestedVariable: String?
    @State private var barHeight: CGFloat = 66
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focusedVariable: String?
    @FocusState private var isNewTagFocused: Bool
    @FocusState private var isNewFolderFocused: Bool

    private var displayTitle: String {
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Untitled Prompt" : trimmed
    }

    private static func fastWordCount(in text: String) -> Int {
        var count = 0
        var inWord = false
        for scalar in text.unicodeScalars {
            if scalar.properties.isWhitespace {
                inWord = false
            } else if !inWord {
                count += 1
                inWord = true
            }
        }
        return count
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            if isEditing {
                composer
            } else {
                reader
            }
            floatingBar
        }
        .background(RuneColors.paper)
        .toolbar { toolbarContent }
        .background {
            // Window-level shortcuts that must work wherever the cursor is
            Group {
                Button("") { handleEscape() }
                    .keyboardShortcut(.cancelAction)
                if !prompt.isReadOnly {
                    Button("") { persistNow(silent: false) }
                        .keyboardShortcut("s", modifiers: .command)
                }
                if isEditing && !prompt.isReadOnly {
                    Button("") { openVariableBuilder() }
                        .keyboardShortcut("v", modifiers: [.command, .shift])
                }
            }
            .hidden()
        }
        .onAppear {
            loadDraft(from: prompt)
            renderContext = model.currentRenderContext()
            consumePendingVariableFocus()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            renderContext = model.currentRenderContext()
        }
        .onChange(of: prompt.id) { _, _ in
            renderContext = model.currentRenderContext()
            // Moving this prompt to another folder changes its id, while title/body/folder/tags already match the draft.
            // Switching to a different prompt (even two "Untitled Prompt" drafts) has different folder/tags or content.
            if prompt.body == bodyDraft && prompt.title == displayTitle && prompt.folder == folderDraft && prompt.tags == tagsList {
                return
            }
            saveTask?.cancel()
            loadDraft(from: prompt)
        }
        .onChange(of: prompt) { _, updated in
            guard !isEditing, !hasPendingAutoSave else { return }
            titleDraft = updated.title
            folderDraft = updated.folder
            tagsList = updated.tags
            bodyDraft = updated.body
            syncDerivedEditorStateImmediately(for: updated.body)
        }
        .onChange(of: composerMode) { _, mode in
            if mode == .split {
                syncDerivedEditorStateImmediately(for: bodyDraft)
            }
        }
        .onChange(of: model.pendingVariableFocus) { _, _ in
            consumePendingVariableFocus()
        }
        .onDisappear {
            saveTask?.cancel()
            editorAnalysisTask?.cancel()
            if hasPendingAutoSave {
                persistNow(silent: true)
            }
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            RuneBackButton(title: model.sectionTitle) { leave() }
        }
        .hideGlassBackgroundOnTahoe()

        RuneToolbarFlexibleSpace()

        if isEditing {
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 7) {
                    RuneStatusDot(tone: hasPendingAutoSave ? .limited : .on, size: 6)
                    Text(hasPendingAutoSave ? "Saving…" : "Saved")
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                }
                .padding(.trailing, 4)
                .accessibilityElement(children: .combine)
            }
            .hideGlassBackgroundOnTahoe()

            ToolbarItem(placement: .primaryAction) {
                ComposerModeToggle(mode: $composerMode)
                    .help("Write alone, or split with a live preview")
            }
            .hideGlassBackgroundOnTahoe()
        }

        if !prompt.isReadOnly {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    model.toggleFavorite(currentPromptSnapshot())
                } label: {
                    Image(systemName: prompt.isFavorite ? "star.fill" : "star")
                        .font(.system(size: 15, weight: .medium))
                }
                .buttonStyle(RuneGhostIconButtonStyle(isActive: prompt.isFavorite))
                .help(prompt.isFavorite ? "Unpin prompt" : "Pin prompt")
                .accessibilityLabel(prompt.isFavorite ? "Unpin prompt" : "Pin prompt")
            }
            .hideGlassBackgroundOnTahoe()

            ToolbarItem(placement: .primaryAction) {
                Button {
                    if isEditing {
                        finishEditing()
                    } else {
                        isEditing = true
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isEditing ? "checkmark" : "pencil")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(isEditing ? "Done" : "Edit")
                    }
                }
                .buttonStyle(RunePillButtonStyle())
                .keyboardShortcut("e", modifiers: .command)
                .help(isEditing ? "Finish editing (⌘E)" : "Edit prompt (⌘E or double-click the text)")
            }
            .hideGlassBackgroundOnTahoe()
        }

        ToolbarItem(placement: .primaryAction) {
            Menu {
                if prompt.isReadOnly {
                    Button("Copy to Personal Vault") {
                        model.copyMountedPromptToPersonalVault(prompt)
                    }
                    Button("Share / Export…") {
                        model.presentExport(.prompt(currentPromptSnapshot()))
                    }
                    Button("Turn into Skill…") {
                        model.openSkillBuilder(promoting: currentPromptSnapshot())
                    }
                    Divider()
                    Button("Reveal in Finder") {
                        model.revealInFinder(prompt.fileURL)
                    }
                    if !cachedHeadings.isEmpty {
                        Menu("Jump To") {
                            ForEach(cachedHeadings) { heading in
                                Button(String(repeating: "    ", count: max(0, heading.level - 1)) + heading.text) {
                                    jumpTarget = heading.scrollAnchorID
                                }
                            }
                        }
                    }
                } else {
                    Button("Save Now") {
                        persistNow(silent: false)
                    }
                    if prompt.isFromMountedVault {
                        Button("Copy to Personal Vault") {
                            persistNow(silent: true)
                            model.copyMountedPromptToPersonalVault(currentPromptSnapshot())
                        }
                    } else {
                        Button("Duplicate Prompt") {
                            persistNow(silent: true)
                            model.duplicatePrompt(currentPromptSnapshot())
                        }
                    }
                    Button("Share / Export…") {
                        persistNow(silent: true)
                        model.presentExport(.prompt(currentPromptSnapshot()))
                    }
                    if !prompt.isFromMountedVault {
                        Menu("Default AI Destination") {
                            DestinationDefaultPickerMenuItems(
                                currentSelectionID: prompt.defaultDestinationID,
                                inheritTitle: inheritDestinationLabel,
                                onSelect: { newID in
                                    persistNow(silent: true)
                                    model.setPromptDefaultDestination(newID, for: currentPromptSnapshot())
                                }
                            )
                        }
                    }
                    Button("Turn into Skill…") {
                        persistNow(silent: true)
                        model.openSkillBuilder(promoting: currentPromptSnapshot())
                    }
                    Divider()
                    Button("Reveal in Finder") {
                        model.revealInFinder(prompt.fileURL)
                    }
                    if !isEditing && !cachedHeadings.isEmpty {
                        Menu("Jump To") {
                            ForEach(cachedHeadings) { heading in
                                Button(String(repeating: "    ", count: max(0, heading.level - 1)) + heading.text) {
                                    jumpTarget = heading.scrollAnchorID
                                }
                            }
                        }
                    }
                    if !prompt.isFromMountedVault {
                        Divider()
                        Button("Move to Trash", role: .destructive) {
                            model.deletePrompt(prompt)
                        }
                    }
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

    // MARK: - Reader

    private var reader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        if let mountedVault = model.mountedVault(for: prompt) {
                            VaultBadgeView(
                                vault: mountedVault,
                                syncState: model.syncState(forMountedVaultID: mountedVault.id),
                                showAccessLabel: false,
                                compact: true
                            )
                        }
                        pathButton
                    }

                    if prompt.isReadOnly {
                        readOnlyTeamBanner
                            .padding(.top, 14)
                    }

                    Text(displayTitle)
                        .font(RuneType.display(36))
                        .tracking(-0.65)
                        .foregroundStyle(RuneColors.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            if !prompt.isReadOnly { isEditing = true }
                        }
                        .padding(.top, 12)

                    metadata
                        .padding(.top, 20)

                    Rectangle()
                        .fill(RuneColors.line)
                        .frame(height: 1)
                        .padding(.top, 16)

                    MarkdownReaderView(
                        markdown: bodyDraft,
                        bodySize: 16.5,
                        variableValues: model.variableInputs[prompt.id] ?? [:],
                        isSelectable: prompt.isReadOnly,
                        renderContext: renderContext
                    )
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2) {
                        if !prompt.isReadOnly { isEditing = true }
                    }
                    .padding(.top, 28)
                }
                .frame(maxWidth: RuneMetrics.readingWidth - 48, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 36)
                .padding(.bottom, barHeight + 56)
                .frame(maxWidth: .infinity)
            }
            .hideScrollEdgeEffectOnTahoe()
            .onChange(of: jumpTarget) { _, target in
                guard let target else { return }
                withAnimation(.easeOut(duration: 0.22)) {
                    proxy.scrollTo(target, anchor: .top)
                }
                jumpTarget = nil
            }
        }
    }

    private var readOnlyTeamBanner: some View {
        let vaultName = model.mountedVault(for: prompt)?.name ?? "Mounted vault"
        return HStack(spacing: 12) {
            Image(systemName: "lock")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(RuneColors.ink3)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(RuneColors.wash))

            VStack(alignment: .leading, spacing: 1) {
                Text("Read-only team prompt")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)
                Text("Synced from \(vaultName). Copy it to your personal vault to customize.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                    .lineLimit(2)
            }

            Spacer(minLength: 8)

            Button("Copy to Personal Vault") {
                model.copyMountedPromptToPersonalVault(prompt)
            }
            .buttonStyle(RuneCTAButtonStyle(height: 30, horizontalPadding: 13, fontSize: 12))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(RuneColors.whisperSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(RuneColors.line, lineWidth: 1)
        )
    }

    private var pathButton: some View {
        Button {
            model.revealInFinder(prompt.fileURL)
        } label: {
            HStack(spacing: 5) {
                Text(prompt.relativePath.replacingOccurrences(of: "/", with: " / "))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink4)
            }
            .font(RuneType.rowMeta)
            .foregroundStyle(RuneColors.ink3)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Reveal Markdown file in Finder")
    }

    // MARK: - Chips (folder + tags)

    private var resolvedPromptDestination: ResolvedDestination {
        model.resolvedDestination(for: currentPromptSnapshot())
    }

    private var inheritDestinationLabel: String {
        let folder = folderDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !folder.isEmpty, let inherited = model.folderDefaultDestination(for: folder) {
            return "Inherit from folder (\(inherited.shortName))"
        }
        let globalResolved = model.resolvedDestination(for: nil)
        return "Inherit global (\(globalResolved.shortName))"
    }

    private var sources: [PromptSource] {
        prompt.sources
    }

    /// Everything about the prompt that is not the prompt, in one labelled block.
    private var metadata: some View {
        VStack(alignment: .leading, spacing: 8) {
            MetadataRow(label: "Folder") {
                RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    folderChip
                    destinationChipIfScoped
                }
            }

            if !prompt.isReadOnly || !tagsList.isEmpty {
                MetadataRow(label: "Tags") {
                    RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        tagChips
                    }
                }
            }

            if !sources.isEmpty {
                MetadataRow(label: sources.count == 1 ? "Source" : "Sources") {
                    RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(sources) { source in
                            PromptSourcePill(source: source)
                        }
                    }
                }
            }

            MetadataRow(label: "Edited") {
                Text("\(prompt.updatedAt.formatted(date: .abbreviated, time: .shortened)) · \(cachedWordCount.formatted()) \(cachedWordCount == 1 ? "word" : "words") · ~\(cachedEstimatedTokens.formatted()) tok")
                    .font(RuneType.rowMeta)
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink2)
                    .frame(height: 28)
            }
        }
    }

    private var chips: some View {
        RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            folderChip
            destinationChipIfScoped
            tagChips
        }
    }

    @ViewBuilder
    private var destinationChipIfScoped: some View {
        let resolvedDest = resolvedPromptDestination
        if prompt.defaultDestinationID != nil || resolvedDest.source.isPromptOrFolderScoped {
            destinationChip(resolved: resolvedDest)
        }
    }

    @ViewBuilder
    private var tagChips: some View {
        ForEach(tagsList, id: \.self) { tag in
            TagChip(
                tag: tag,
                onSelect: {
                    if !prompt.isReadOnly {
                        saveTask?.cancel()
                        persistNow(silent: true)
                    }
                    model.go(to: .tag(tag))
                },
                onRemove: prompt.isReadOnly ? nil : {
                    removeTag(tag)
                }
            )
        }

        if !prompt.isReadOnly {
            if isAddingTag {
                TextField("", text: $newTagDraft, prompt: Text("tag").foregroundStyle(RuneColors.ink4))
                    .textFieldStyle(.plain)
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink)
                    .focused($isNewTagFocused)
                    .frame(width: 96)
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(Capsule(style: .continuous).fill(RuneColors.wash))
                    .overlay(Capsule(style: .continuous).strokeBorder(RuneColors.ink.opacity(0.34), lineWidth: 1))
                    .onSubmit { commitNewTag() }
            } else {
                Button {
                    newTagDraft = ""
                    isAddingTag = true
                    isNewTagFocused = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Tag")
                    }
                    .font(RuneType.rowMeta)
                }
                .buttonStyle(RuneChipButtonStyle(height: 28, horizontalPadding: 10))
                .foregroundStyle(RuneColors.ink3)
                .help("Add a tag")
            }
        }
    }

    @ViewBuilder
    private var folderChip: some View {
        if prompt.isReadOnly || prompt.isFromMountedVault {
            HStack(spacing: 6) {
                Image(systemName: "folder")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink3)
                Text(folderDraft.isEmpty ? "Vault root" : folderDraft)
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink2)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(RuneColors.line, lineWidth: 1)
            )
        } else {
            Button {
                newFolderDraft = ""
                showFolderPopover.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "folder")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink3)
                    Text(folderDraft.isEmpty ? "Vault root" : folderDraft)
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink2)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(RuneColors.ink4)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(showFolderPopover ? RuneColors.ink.opacity(0.34) : RuneColors.line, lineWidth: 1)
                )
                .contentShape(Capsule(style: .continuous))
            }
            .buttonStyle(TactilePressStyle(scale: 0.98))
            .help("Move to another folder")
            .popover(isPresented: $showFolderPopover, arrowEdge: .bottom) {
                folderPickerPopover
            }
        }
    }

    @ViewBuilder
    private func destinationChip(resolved: ResolvedDestination) -> some View {
        let installedInfo = model.installedInfo(for: resolved.target)
        let isInherited = prompt.defaultDestinationID == nil

        if prompt.isReadOnly || prompt.isFromMountedVault {
            HStack(spacing: 6) {
                DestinationIconView(
                    resolved: resolved,
                    installedInfo: installedInfo,
                    size: 13,
                    tint: RuneColors.ink3
                )
                Text(isInherited ? "\(resolved.shortName) (folder)" : resolved.shortName)
                    .font(RuneType.rowMeta)
                    .foregroundStyle(isInherited ? RuneColors.ink3 : RuneColors.ink2)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .overlay(
                Capsule(style: .continuous)
                    .strokeBorder(RuneColors.line, lineWidth: 1)
            )
            .help(resolved.source.displayDescription)
        } else {
            Menu {
                DestinationDefaultPickerMenuItems(
                    currentSelectionID: prompt.defaultDestinationID,
                    inheritTitle: inheritDestinationLabel,
                    onSelect: { newID in
                        persistNow(silent: true)
                        model.setPromptDefaultDestination(newID, for: currentPromptSnapshot())
                    }
                )
            } label: {
                HStack(spacing: 6) {
                    DestinationIconView(
                        resolved: resolved,
                        installedInfo: installedInfo,
                        size: 13,
                        tint: RuneColors.ink3
                    )
                    Text(isInherited ? "\(resolved.shortName) (folder)" : resolved.shortName)
                        .font(RuneType.rowMeta)
                        .foregroundStyle(isInherited ? RuneColors.ink3 : RuneColors.ink2)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(RuneColors.ink4)
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(RuneColors.line, lineWidth: 1)
                )
                .contentShape(Capsule(style: .continuous))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("\(resolved.source.displayDescription) - click to change default AI destination")
        }
    }

    private var folderPickerPopover: some View {
        let existingFolders = model.allFolderPaths
        let canCreateNew = !cleanedNewFolderDraft.isEmpty

        return VStack(alignment: .leading, spacing: 10) {
            Text("Move to folder")
                .font(RuneType.rowTitle)
                .foregroundStyle(RuneColors.ink)

            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    folderPickerRow(label: "Vault root", path: "", depth: 0)

                    ForEach(existingFolders, id: \.self) { path in
                        let components = path.split(separator: "/").map(String.init)
                        let depth = max(0, components.count - 1)
                        let leaf = components.last ?? path
                        folderPickerRow(label: leaf, path: path, depth: depth)
                    }
                }
            }
            .frame(maxHeight: 220)

            Rectangle()
                .fill(RuneColors.line)
                .frame(height: 1)

            HStack(spacing: 6) {
                TextField(
                    "",
                    text: $newFolderDraft,
                    prompt: Text("New folder…").foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(RuneColors.ink)
                .focused($isNewFolderFocused)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(RuneColors.wash)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(isNewFolderFocused ? RuneColors.ink.opacity(0.34) : RuneColors.line, lineWidth: 0.75)
                        )
                )
                .onSubmit {
                    commitNewFolderMove()
                }

                Button("Move") {
                    commitNewFolderMove()
                }
                .buttonStyle(RuneCTAButtonStyle(height: 28, horizontalPadding: 11, fontSize: 12))
                .disabled(!canCreateNew)
            }
        }
        .padding(12)
        .frame(width: 268)
        .background(RuneColors.paper)
    }

    private func folderPickerRow(label: String, path: String, depth: Int) -> some View {
        let isSelected = folderDraft.trimmingCharacters(in: .whitespacesAndNewlines) == path

        return Button {
            selectFolder(path)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: path.isEmpty ? "tray" : "folder")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                    .frame(width: 14)

                Text(label)
                    .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink2)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer(minLength: 8)

                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(RuneColors.ink)
                }
            }
            .padding(.leading, 8 + CGFloat(depth) * 14)
            .padding(.trailing, 8)
            .frame(height: 30)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isSelected ? RuneColors.washStrong : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var cleanedNewFolderDraft: String {
        newFolderDraft
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }
            .joined(separator: "/")
    }

    // MARK: - Floating bar (variables + copy)

    /// One quiet row until you need to fill something in. The fields open above it on demand,
    /// and the text always keeps enough room below to scroll clear of the bar.
    private var floatingBar: some View {
        let variables = cachedVariables
        let showsFields = isFillingVariables && !variables.isEmpty
        let bottomInset: CGFloat = 16
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)

        return VStack(alignment: .leading, spacing: 0) {
            if showsFields {
                variableFields(variables)
                    .transition(.opacity)
            }

            HStack(spacing: 8) {
                if !variables.isEmpty {
                    if showsFields {
                        VariablePresetPicker(prompt: currentPromptSnapshot(), style: .bar)
                        Spacer(minLength: 8)
                    } else {
                        variableSlots(variables)
                    }
                }

                launchButton(height: 38)
                copyButton
            }
        }
        .padding(6)
        .runeFloating(shape)
        .background {
            GeometryReader { proxy in
                Color.clear.preference(key: BottomBarClearanceKey.self, value: proxy.size.height + bottomInset)
            }
        }
        // With nothing to fill in, the bar is only as wide as its buttons
        .fixedSize(horizontal: variables.isEmpty, vertical: false)
        .frame(maxWidth: RuneMetrics.readingWidth - 48)
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, bottomInset)
        .background(alignment: .bottom) {
            LinearGradient(
                stops: [
                    .init(color: RuneColors.paper.opacity(0), location: 0),
                    .init(color: RuneColors.paper, location: 0.6),
                    .init(color: RuneColors.paper, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 88)
            .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsFields)
        .onPreferenceChange(BottomBarClearanceKey.self) { height in
            barHeight = height
        }
    }

    private func variableFields(_ variables: [PromptVariable]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(variableSummaryLabel(for: variables))
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                Spacer(minLength: 8)
                Button {
                    closeVariables()
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(RuneGhostIconButtonStyle(size: 24))
                .help("Hide fields (esc)")
                .accessibilityLabel("Hide fields")
            }
            .padding(.leading, 8)
            .padding(.bottom, 4)

            // As tall as the fields need, up to a third of a small window, then it scrolls
            ViewThatFits(in: .vertical) {
                variableInputs(variables)
                ScrollView {
                    variableInputs(variables)
                }
                .hideScrollEdgeEffectOnTahoe()
            }
            .frame(maxHeight: 264)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.top, 2)
        .padding(.bottom, 8)
    }

    private func variableInputs(_ variables: [PromptVariable]) -> some View {
        VariableInputView(
            variables: variables,
            values: model.variableInputsBinding(for: prompt.id),
            style: .bar,
            renderContext: renderContext,
            recentValuesByVarName: model.recentValuesByVarName,
            focusedVariable: $focusedVariable,
            initiallyEditing: requestedVariable,
            onSubmit: { copyActivePrompt() },
            onRefreshContext: { renderContext = model.currentRenderContext() }
        )
    }

    /// Every variable as "name value" in one scrolling line. A dot marks what is still missing.
    private func variableSlots(_ variables: [PromptVariable]) -> some View {
        let values = model.variableInputs[prompt.id] ?? [:]
        return ScrollView(.horizontal) {
            HStack(spacing: 4) {
                ForEach(variables) { variable in
                    VariableSlot(
                        variable: variable,
                        value: values[variable.name] ?? "",
                        renderContext: renderContext
                    ) {
                        openVariables(focusing: variable.name)
                    }
                }
            }
            .padding(.trailing, 16)
        }
        .scrollIndicators(.never)
        .mask(
            HStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: 20)
            }
        )
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 38)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Variables")
    }

    private func openVariables(focusing name: String) {
        requestedVariable = name
        isFillingVariables = true
        // The field has to exist before it can take focus
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(60))
            focusedVariable = name
        }
    }

    private func closeVariables() {
        focusedVariable = nil
        requestedVariable = nil
        isFillingVariables = false
    }

    private func variableSummaryLabel(for variables: [PromptVariable]) -> String {
        let interactiveCount = variables.filter { !$0.isDynamic }.count
        let dynamicCount = variables.count - interactiveCount
        if interactiveCount > 0 && dynamicCount > 0 {
            return "\(interactiveCount) to fill in, \(dynamicCount) automatic"
        } else if dynamicCount > 0 {
            return "\(dynamicCount) filled in automatically"
        }
        return "\(interactiveCount) \(interactiveCount == 1 ? "variable" : "variables")"
    }

    private func launchButton(height: CGFloat) -> some View {
        let snapshot = currentPromptSnapshot()
        let resolved = model.resolvedDestination(for: snapshot)
        let installedInfo = model.installedInfo(for: resolved.target)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        return HStack(spacing: 0) {
            Button {
                if let firstMissing = model.missingVariables(for: snapshot).first {
                    model.pendingVariableFocus = firstMissing.name
                    consumePendingVariableFocus()
                    return
                }
                model.launchPrompt(snapshot)
            } label: {
                HStack(spacing: 7) {
                    DestinationIconView(
                        resolved: resolved,
                        installedInfo: installedInfo,
                        size: 15,
                        tint: RuneColors.ink
                    )
                    Text(resolved.shortName)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                        .lineLimit(1)
                    Text("⌘↵")
                        .font(.system(size: 12))
                        .tracking(0.4)
                        .foregroundStyle(RuneColors.ink4)
                }
                .padding(.leading, 12)
                .padding(.trailing, 10)
                .frame(height: height)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.return, modifiers: .command)
            .help("Open in \(resolved.displayName) (⌘↵) · \(resolved.source.displayDescription)")

            Rectangle()
                .fill(RuneColors.line)
                .frame(width: 1, height: height - 18)

            Menu {
                DestinationLaunchMenuItems(
                    activeDestinationID: resolved.id,
                    onLaunchID: { destinationID in
                        model.launchPrompt(snapshot, destinationID: destinationID)
                    }
                )

                Divider()

                Menu("Set Default for This Prompt") {
                    DestinationDefaultPickerMenuItems(
                        currentSelectionID: prompt.defaultDestinationID,
                        inheritTitle: inheritDestinationLabel,
                        onSelect: { newID in
                            persistNow(silent: true)
                            model.setPromptDefaultDestination(newID, for: snapshot)
                        }
                    )
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink3)
                    .frame(width: 30, height: height)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose AI destination or set prompt default")
            .accessibilityLabel("Choose AI destination")
        }
        .fixedSize()
        .runeRaised(shape)
    }

    private var copyButton: some View {
        Button {
            copyActivePrompt()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: copiedRecently ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 12.5, weight: .medium))
                Text(copiedRecently ? "Copied" : "Copy")
                if !copiedRecently {
                    Text("⌘⇧C")
                        .font(.system(size: 12))
                        .tracking(0.5)
                        .opacity(0.55)
                }
            }
            .frame(width: 122)
        }
        .buttonStyle(
            RuneCTAButtonStyle(
                height: 38,
                horizontalPadding: 0,
                cornerRadius: 12,
                fontSize: 14,
                tint: copiedRecently ? RuneColors.statusOn : nil
            )
        )
        .keyboardShortcut("c", modifiers: [.command, .shift])
        .help("Copy prompt (⌘⇧C)")
    }

    // MARK: - Composer

    private var composer: some View {
        GeometryReader { geo in
            let canSplit = geo.size.width >= 900
            let effectiveMode: ComposerLayoutMode = canSplit ? composerMode : .write
            let placeholder = "Write your prompt in Markdown. Use {{variable}} or {{variable:default}} for anything you fill in before copying."
            let note = "\(cachedWordCount.formatted()) words · ~\(cachedEstimatedTokens.formatted()) tok"

            if effectiveMode == .split {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        composerHeader(maxWidth: nil, note: note)
                        StyledMarkdownEditor(
                            text: $bodyDraft,
                            placeholder: placeholder,
                            isMonospace: isMonospacePrompt,
                            maxContentWidth: nil,
                            minHorizontalPadding: 32,
                            topPadding: 18,
                            bottomOverscroll: barHeight + 72,
                            autoFocus: true,
                            controller: editorController
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .onChange(of: bodyDraft) { _, updated in
                            scheduleAutoSave()
                            scheduleDerivedEditorStateUpdate(for: updated)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Rectangle().fill(RuneColors.line).frame(width: 1)

                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            Text("Live preview")
                                .font(RuneType.caption)
                                .foregroundStyle(RuneColors.ink3)
                            Text(displayTitle)
                                .font(RuneType.display(28))
                                .tracking(-0.45)
                                .foregroundStyle(RuneColors.ink)
                                .padding(.top, 10)
                            MarkdownReaderView(
                                markdown: previewBodyDraft,
                                bodySize: 15.5,
                                variableValues: model.variableInputs[prompt.id] ?? [:],
                                isSelectable: false,
                                renderContext: renderContext
                            )
                            .padding(.top, 20)
                        }
                        .padding(.horizontal, 32)
                        .padding(.top, 24)
                        .padding(.bottom, 200)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .hideScrollEdgeEffectOnTahoe()
                }
            } else {
                VStack(spacing: 0) {
                    composerHeader(maxWidth: RuneMetrics.readingWidth - 48, note: note)
                    StyledMarkdownEditor(
                        text: $bodyDraft,
                        placeholder: placeholder,
                        isMonospace: isMonospacePrompt,
                        maxContentWidth: RuneMetrics.readingWidth - 48,
                        minHorizontalPadding: 24,
                        topPadding: 18,
                        bottomOverscroll: barHeight + 72,
                        autoFocus: true,
                        controller: editorController
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .onChange(of: bodyDraft) { _, updated in
                        scheduleAutoSave()
                        scheduleDerivedEditorStateUpdate(for: updated)
                    }
                }
            }
        }
    }

    /// Title, chips and the formatting strip, held to the same column as the editor below.
    private func composerHeader(maxWidth: CGFloat?, note: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("", text: $titleDraft, prompt: Text("Prompt title").foregroundStyle(RuneColors.ink4))
                .textFieldStyle(.plain)
                .font(RuneType.display(36))
                .tracking(-0.65)
                .foregroundStyle(RuneColors.ink)
                .onChange(of: titleDraft) { _, _ in scheduleAutoSave() }

            chips
                .padding(.top, 16)

            MarkdownFormattingBar(
                controller: editorController,
                showVariableAction: true,
                isMonospace: $isMonospacePrompt,
                trailingNote: note,
                onRequestVariableBuilder: {
                    openVariableBuilder()
                }
            )
            .popover(isPresented: $showVariableBuilder, arrowEdge: .bottom) {
                VariableBuilderPopover(
                    selectedText: variableBuilderSelection,
                    onInsert: { placeholder in
                        showVariableBuilder = false
                        editorController.insertRawText(placeholder)
                    },
                    onCancel: {
                        showVariableBuilder = false
                    }
                )
            }
            .padding(.top, 22)

            Rectangle()
                .fill(RuneColors.line)
                .frame(height: 1)
                .padding(.top, 8)
        }
        .frame(maxWidth: maxWidth ?? .infinity, alignment: .leading)
        .padding(.horizontal, maxWidth == nil ? 32 : 24)
        .padding(.top, maxWidth == nil ? 24 : 36)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Persistence & Actions

    private func loadDraft(from item: PromptItem) {
        editorAnalysisTask?.cancel()
        titleDraft = item.title
        folderDraft = item.folder
        tagsList = item.tags
        isAddingTag = false
        showFolderPopover = false
        newFolderDraft = ""
        showVariableBuilder = false
        newTagDraft = ""
        bodyDraft = item.body
        syncDerivedEditorStateImmediately(for: item.body)
        hasPendingAutoSave = false
        composerMode = .write
        closeVariables()
        isEditing = !item.isReadOnly && item.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func syncDerivedEditorStateImmediately(for text: String) {
        editorAnalysisTask?.cancel()
        editorAnalysisTask = nil
        cachedVariables = PromptTemplateEngine.extractVariables(from: text)
        cachedHeadings = MarkdownOutlineExtractor.headings(from: text)
        cachedWordCount = Self.fastWordCount(in: text)
        cachedEstimatedTokens = max(0, Int((Double(text.count) / 4.0).rounded()))
        previewBodyDraft = text
    }

    private func scheduleDerivedEditorStateUpdate(for text: String) {
        editorAnalysisTask?.cancel()
        editorAnalysisTask = Task {
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            cachedVariables = PromptTemplateEngine.extractVariables(from: text)
            cachedHeadings = MarkdownOutlineExtractor.headings(from: text)
            cachedWordCount = Self.fastWordCount(in: text)
            cachedEstimatedTokens = max(0, Int((Double(text.count) / 4.0).rounded()))
            previewBodyDraft = text
        }
    }

    private func openVariableBuilder() {
        variableBuilderSelection = editorController.selectedText()
        showVariableBuilder = true
    }

    private func consumePendingVariableFocus() {
        guard let name = model.pendingVariableFocus else { return }
        model.pendingVariableFocus = nil
        openVariables(focusing: name)
    }

    /// Escape backs out one layer at a time: an open field, then edit mode, then the page.
    private func handleEscape() {
        if showVariableBuilder {
            showVariableBuilder = false
        } else if showFolderPopover {
            showFolderPopover = false
            newFolderDraft = ""
        } else if isAddingTag {
            isAddingTag = false
            newTagDraft = ""
        } else if isFillingVariables {
            closeVariables()
        } else if isEditing {
            finishEditing()
        } else {
            leave()
        }
    }

    private func finishEditing() {
        syncDerivedEditorStateImmediately(for: bodyDraft)
        persistNow(silent: true)
        isEditing = false
    }

    private func leave() {
        saveTask?.cancel()
        persistNow(silent: true)
        model.closeFocus()
    }

    private func removeTag(_ tag: String) {
        tagsList.removeAll { $0 == tag }
        persistNow(silent: true)
    }

    private func commitNewTag() {
        let cleaned = newTagDraft
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
            .filter { !$0.isEmpty }
        for tag in cleaned where !tagsList.contains(tag) {
            tagsList.append(tag)
        }
        newTagDraft = ""
        isAddingTag = false
        persistNow(silent: true)
    }

    private func selectFolder(_ path: String) {
        folderDraft = path.trimmingCharacters(in: .whitespacesAndNewlines)
        showFolderPopover = false
        newFolderDraft = ""
        persistNow(silent: true)
    }

    private func commitNewFolderMove() {
        let cleaned = cleanedNewFolderDraft
        guard !cleaned.isEmpty else { return }
        selectFolder(cleaned)
    }

    private func currentPromptSnapshot() -> PromptItem {
        PromptItem(
            id: prompt.id,
            title: displayTitle,
            folder: folderDraft.trimmingCharacters(in: .whitespacesAndNewlines),
            tags: tagsList,
            isFavorite: prompt.isFavorite,
            body: bodyDraft,
            fileURL: prompt.fileURL,
            updatedAt: Date(),
            extraFrontmatter: prompt.extraFrontmatter,
            vaultID: prompt.vaultID,
            isReadOnly: prompt.isReadOnly
        )
    }

    private func scheduleAutoSave() {
        guard !prompt.isReadOnly else { return }
        hasPendingAutoSave = true
        saveTask?.cancel()
        saveTask = Task {
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            persistNow(silent: true)
        }
    }

    private func persistNow(silent: Bool) {
        hasPendingAutoSave = false
        guard !prompt.isReadOnly else { return }
        let updated = currentPromptSnapshot()
        guard updated.title != prompt.title ||
              updated.body != prompt.body ||
              updated.folder != prompt.folder ||
              updated.tags != prompt.tags else {
            return
        }
        model.savePrompt(updated, silent: silent)
    }

    private func copyActivePrompt() {
        let snapshot = currentPromptSnapshot()
        if let firstMissing = model.missingVariables(for: snapshot).first {
            model.pendingVariableFocus = firstMissing.name
            consumePendingVariableFocus()
            return
        }
        model.copyPrompt(snapshot)
        withAnimation(.easeOut(duration: 0.14)) {
            copiedRecently = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.3))
            withAnimation(.easeOut(duration: 0.16)) {
                copiedRecently = false
            }
        }
    }
}

// MARK: - Variable Slot

/// A variable at rest: its name and what it will be filled with.
private struct VariableSlot: View {
    let variable: PromptVariable
    let value: String
    let renderContext: PromptRenderContext
    let action: () -> Void

    @State private var isHovered = false

    private var resolved: String {
        let typed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        if case .dynamic(let token) = variable.kind {
            return PromptTemplateEngine.resolveDynamicValue(
                for: token,
                formatHint: variable.defaultValue,
                context: renderContext
            ).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return variable.defaultValue
    }

    private var isMissing: Bool { resolved.isEmpty }
    private var isTyped: Bool { !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)

        Button(action: action) {
            HStack(spacing: 6) {
                if isMissing {
                    Circle()
                        .fill(RuneColors.statusLimited)
                        .frame(width: 6, height: 6)
                }
                Text(variable.displayLabel)
                    .foregroundStyle(RuneColors.ink3)
                if !isMissing {
                    Text(resolved.replacingOccurrences(of: "\n", with: " "))
                        .foregroundStyle(isTyped ? RuneColors.ink : RuneColors.ink4)
                        .frame(maxWidth: 104, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
            .font(RuneType.rowMeta)
            .lineLimit(1)
            .truncationMode(.tail)
            .padding(.horizontal, 10)
            .frame(height: 38)
            .background(shape.fill(isHovered ? RuneColors.washStrong : RuneColors.wash))
            .contentShape(shape)
        }
        .buttonStyle(TactilePressStyle(scale: 0.98))
        .onHover { isHovered = $0 }
        .help(isMissing ? "Fill in \(variable.displayLabel)" : "\(variable.displayLabel): \(resolved)")
        .accessibilityLabel(isMissing ? "\(variable.displayLabel), required" : "\(variable.displayLabel), \(resolved)")
    }
}

// MARK: - Tag Chip

/// "#tag" where clicking filters by tag and hovering turns "#" into a remove button without shifting width.
private struct TagChip: View {
    let tag: String
    let onSelect: () -> Void
    let onRemove: (() -> Void)?

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 1) {
            ZStack {
                Text("#")
                    .opacity(isHovered && onRemove != nil ? 0 : 1)
                if isHovered, let onRemove {
                    Button(action: onRemove) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .frame(width: 14, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("Remove #\(tag)")
                    .accessibilityLabel("Remove tag \(tag)")
                }
            }
            .frame(width: 9)

            Button(action: onSelect) {
                Text(tag)
                    .lineLimit(1)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Show all prompts tagged #\(tag)")
            .accessibilityLabel("Filter by tag \(tag)")
        }
        .font(RuneType.rowMeta)
        .foregroundStyle(RuneColors.ink2)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Capsule(style: .continuous).fill(isHovered ? RuneColors.active : RuneColors.washStrong))
        .onHover { isHovered = $0 }
    }
}
