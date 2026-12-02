import SwiftUI
import AppKit
import RuneCore

/// A skill as a full-focus page: what it is, how Claude Code sees it, and where it is linked.
/// Edit (⌘E) opens the SKILL.md composer with structured properties and a raw YAML mode.
struct SkillFocusView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let skill: Skill

    private enum SourceMode: String, CaseIterable, Identifiable {
        case body = "Body"
        case raw = "Raw"
        var id: String { rawValue }
    }

    private enum PendingExit {
        case reader
        case library
    }

    @State private var isEditingSource = false
    @State private var sourceMode: SourceMode = .body
    @State private var parsedDoc = SkillFrontmatterDocument.parse("")
    @State private var metadataEdits = SkillMetadataEdits(description: "")
    @State private var bodyDraft = ""
    @State private var rawDraft = ""
    @State private var isPropertiesExpanded = false
    @State private var composerMode: ComposerLayoutMode = .write
    @State private var isMonospaceSource = false
    @State private var editorController = MarkdownEditorController()
    @State private var showUnsavedChangesAlert = false
    @State private var showUninstallAlert = false
    @State private var pendingExit: PendingExit = .reader
    @State private var jumpTarget: String?
    @State private var isDetailsExpanded = false
    @State private var expandedPreviewPaths: Set<String> = []
    @State private var copiedAsPrompt = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var isUpdatingSkill = false

    private var assembledMarkdown: String {
        switch sourceMode {
        case .body:
            return parsedDoc.applying(edits: metadataEdits, body: bodyDraft)
        case .raw:
            return rawDraft
        }
    }

    private var hasUnsavedChanges: Bool {
        guard isEditingSource else { return false }
        let current = assembledMarkdown.replacingOccurrences(of: "\r\n", with: "\n")
        let original = skill.rawMarkdown.replacingOccurrences(of: "\r\n", with: "\n")
        return current != original
    }

    private var rawValidation: SkillFrontmatterValidation {
        guard isEditingSource && sourceMode == .raw else {
            return SkillFrontmatterValidation()
        }
        return SkillFrontmatterDocument.validate(raw: rawDraft, originalName: skill.name)
    }

    private var canSave: Bool {
        !rawValidation.hasErrors
    }

    private var headings: [MarkdownHeadingItem] {
        MarkdownOutlineExtractor.headings(from: isEditingSource ? assembledMarkdown : skill.rawMarkdown, stripFrontmatter: true)
    }

    private var draftStats: (lines: Int, words: Int, chars: Int, descChars: Int) {
        let activeText = sourceMode == .body ? bodyDraft : rawDraft
        let lines = max(1, activeText.components(separatedBy: "\n").count)
        let words = activeText.split { $0.isWhitespace || $0.isNewline }.count
        let chars = activeText.count
        let descChars: Int
        if sourceMode == .body {
            descChars = metadataEdits.description.trimmingCharacters(in: .whitespacesAndNewlines).count
        } else {
            descChars = (FrontmatterParser.parse(rawDraft).fields["description"] ?? "").count
        }
        return (lines, words, chars, descChars)
    }

    var body: some View {
        Group {
            if isEditingSource {
                composer
            } else {
                reader
            }
        }
        .background(RuneColors.paper)
        .toolbar { toolbarContent }
        .background {
            Group {
                Button("") { requestExit(to: isEditingSource ? .reader : .library) }
                    .keyboardShortcut(.cancelAction)
                Button("") { saveDraft() }
                    .keyboardShortcut("s", modifiers: .command)
            }
            .hidden()
        }
        .onChange(of: skill.id) { _, _ in
            isEditingSource = false
            isPropertiesExpanded = false
            isDetailsExpanded = false
            expandedPreviewPaths = []
            copiedAsPrompt = false
            sourceMode = .body
            composerMode = .write
            loadComposerState(from: skill.rawMarkdown)
        }
        .onAppear {
            loadComposerState(from: skill.rawMarkdown)
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
        }
        .alert("Uninstall “\(skill.name)”?", isPresented: $showUninstallAlert) {
            Button("Uninstall", role: .destructive) {
                model.uninstallSkill(skill)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(
                skill.hasCanonicalSource
                    ? "This unlinks “\(skill.name)” from your AI tools and moves its canonical folder to Trash. Any protected local folders are left untouched."
                    : "This unlinks symlinked copies of “\(skill.name)”. Protected local folders won’t be deleted automatically."
            )
        }
        .alert("Unsaved changes to \(skill.name)", isPresented: $showUnsavedChangesAlert) {
            if canSave {
                Button("Save") {
                    finishEditing()
                    completeExit()
                }
            }
            Button("Discard Changes", role: .destructive) {
                loadComposerState(from: skill.rawMarkdown)
                isEditingSource = false
                isPropertiesExpanded = false
                completeExit()
            }
            Button("Keep Editing", role: .cancel) {}
        } message: {
            Text(canSave
                ? "Save your edits to SKILL.md first?"
                : "The YAML frontmatter has an error. Discard your edits, or keep editing to fix it.")
        }
    }

    // MARK: - Toolbar

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            RuneBackButton(title: "Skills") { requestExit(to: .library) }
        }
        .hideGlassBackgroundOnTahoe()

        RuneToolbarFlexibleSpace()

        if isEditingSource {
            ToolbarItem(placement: .primaryAction) {
                HStack(spacing: 7) {
                    Circle()
                        .fill(
                            rawValidation.hasErrors
                                ? Color.red.opacity(0.85)
                                : (hasUnsavedChanges ? RuneColors.statusLimited : RuneColors.statusOn)
                        )
                        .frame(width: 6, height: 6)
                    Text(rawValidation.hasErrors ? "YAML error" : (hasUnsavedChanges ? "Unsaved" : "Saved"))
                        .font(RuneType.rowMeta)
                        .foregroundStyle(rawValidation.hasErrors ? Color.red.opacity(0.85) : RuneColors.ink3)
                }
                .padding(.trailing, 4)
                .accessibilityElement(children: .combine)
            }
            .hideGlassBackgroundOnTahoe()

            ToolbarItem(placement: .primaryAction) {
                sourceModeToggle
            }
            .hideGlassBackgroundOnTahoe()

            ToolbarItem(placement: .primaryAction) {
                ComposerModeToggle(mode: $composerMode)
                    .help("Write alone, or split with a live preview")
            }
            .hideGlassBackgroundOnTahoe()

            if hasUnsavedChanges {
                ToolbarItem(placement: .primaryAction) {
                    Button("Discard") {
                        loadComposerState(from: skill.rawMarkdown)
                    }
                    .buttonStyle(RuneChipButtonStyle())
                    .help("Revert all unsaved edits")
                }
                .hideGlassBackgroundOnTahoe()
            }

            ToolbarItem(placement: .primaryAction) {
                Button {
                    finishEditing()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text(hasUnsavedChanges ? "Save & Done" : "Done")
                    }
                }
                .buttonStyle(RunePillButtonStyle())
                .disabled(!canSave)
                .keyboardShortcut("e", modifiers: .command)
                .help(canSave ? "Save and return to the reader (⌘E)" : "Fix the YAML frontmatter error before saving")
            }
            .hideGlassBackgroundOnTahoe()
        } else {
            ToolbarItem(placement: .primaryAction) {
                Button {
                    triggerCopyAsPrompt()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: copiedAsPrompt ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(copiedAsPrompt ? RuneColors.statusOn : RuneColors.ink)
                        Text(copiedAsPrompt ? "Copied" : "Copy as Prompt")
                    }
                }
                .buttonStyle(RunePillButtonStyle())
                .help("Copy instructions without YAML frontmatter for ChatGPT, Claude Web, or Claude Projects")
            }
            .hideGlassBackgroundOnTahoe()

            ToolbarItem(placement: .primaryAction) {
                Button {
                    enterEditMode(expandProperties: false)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "pencil")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("Edit")
                    }
                }
                .buttonStyle(RunePillButtonStyle())
                .keyboardShortcut("e", modifiers: .command)
                .help("Edit SKILL.md (⌘E or double-click the text)")
            }
            .hideGlassBackgroundOnTahoe()

            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button("Copy as Prompt") {
                        triggerCopyAsPrompt()
                    }
                    Button("Share / Export…") {
                        model.presentExport(.skill(skill))
                    }
                    Button("Reveal SKILL.md in Finder") {
                        model.revealInFinder(skill.markdownFileURL)
                    }
                    if model.updateStatus(for: skill)?.hasUpdate == true {
                        Button("Update Skill from Registry") {
                            Task {
                                isUpdatingSkill = true
                                await model.updateSkill(skill)
                                isUpdatingSkill = false
                            }
                        }
                        .disabled(isUpdatingSkill)
                    }
                    if !headings.isEmpty {
                        Menu("Jump To") {
                            ForEach(headings) { heading in
                                Button(String(repeating: "    ", count: max(0, heading.level - 1)) + heading.text) {
                                    jumpTarget = heading.scrollAnchorID
                                }
                            }
                        }
                    }
                    Divider()
                    Button("Reload from Disk") {
                        model.reloadAll()
                        model.showToast("Reloaded skills and prompts")
                    }
                    Divider()
                    Button("Uninstall Skill…", role: .destructive) {
                        showUninstallAlert = true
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
    }

    // MARK: - Reader

    private var reader: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 10) {
                        Button {
                            model.revealInFinder(skill.markdownFileURL)
                        } label: {
                            HStack(spacing: 5) {
                                Text("\(skill.displaySourcePath) / SKILL.md")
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
                        .help("Reveal SKILL.md in Finder")

                        if let lock = skill.lockEntry {
                            Text("·")
                                .foregroundStyle(RuneColors.ink4)
                            Text("From \(lock.source)")
                                .font(RuneType.rowMeta)
                                .foregroundStyle(RuneColors.ink3)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        if model.updateStatus(for: skill)?.hasUpdate == true {
                            Button(isUpdatingSkill ? "Updating…" : "Update available") {
                                Task {
                                    isUpdatingSkill = true
                                    await model.updateSkill(skill)
                                    isUpdatingSkill = false
                                }
                            }
                            .buttonStyle(RunePillButtonStyle(height: 26, horizontalPadding: 10))
                            .disabled(isUpdatingSkill)
                        }
                    }

                    Text(skill.name)
                        .font(RuneType.display(36))
                        .tracking(-0.65)
                        .foregroundStyle(RuneColors.ink)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)

                    if !skill.description.isEmpty {
                        Text(skill.description)
                            .font(.system(size: 16))
                            .lineSpacing(6.5)
                            .foregroundStyle(RuneColors.ink2)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 12)
                    }

                    settings
                        .padding(.top, 36)

                    MarkdownReaderView(markdown: skill.rawMarkdown, bodySize: 16, stripFrontmatter: true)
                        .contentShape(Rectangle())
                        .onTapGesture(count: 2) {
                            enterEditMode(expandProperties: false)
                        }
                        .padding(.top, 44)
                }
                .frame(maxWidth: RuneMetrics.readingWidth - 48, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.top, 36)
                .padding(.bottom, 64)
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

    /// The two things you change, then one line of facts that opens into the detail behind them.
    private var settings: some View {
        VStack(alignment: .leading, spacing: 0) {
            hairline

            HStack(spacing: 24) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("In Claude Code")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                    Text(skill.isInClaude ? skill.mode.shortSummary(skillName: skill.name) : "Not linked yet.")
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if skill.isInClaude {
                    SkillModeSegment(selected: skill.mode, large: true) { newMode in
                        model.setSkillMode(newMode, for: skill)
                    }
                } else if skill.hasCanonicalSource {
                    Button("Link to Claude") {
                        model.toggleAgent(.claude, for: skill)
                    }
                    .buttonStyle(RuneCTAButtonStyle())
                }
            }
            .padding(.vertical, 20)

            hairline

            HStack(spacing: 24) {
                Text("Linked to")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                    .fixedSize()
                Spacer(minLength: 0)
                linkedApps
            }
            .frame(minHeight: 72)

            hairline

            details

            hairline
        }
    }

    private var hairline: some View {
        Rectangle().fill(RuneColors.line).frame(height: 1)
    }

    /// Only the apps that have it, plus one button for the rest.
    private var linkedApps: some View {
        let linked = AgentRuntime.allCases.filter { (skill.agentStates[$0] ?? .notInstalled).isInstalled }
        let others = AgentRuntime.allCases.filter { !linked.contains($0) }

        return HStack(spacing: 6) {
            ForEach(linked) { runtime in
                let state = skill.agentStates[runtime] ?? .notInstalled
                RuntimeChip(
                    runtime: runtime,
                    state: state,
                    hasCanonicalSource: skill.hasCanonicalSource,
                    helpText: runtimeHelpText(runtime: runtime, state: state)
                ) {
                    model.toggleAgent(runtime, for: skill)
                }
            }

            if !others.isEmpty {
                Menu {
                    ForEach(others) { runtime in
                        Button("Link to \(runtime.displayName)") {
                            model.toggleAgent(runtime, for: skill)
                        }
                    }
                    .disabled(!skill.hasCanonicalSource)
                    if !skill.hasCanonicalSource {
                        Divider()
                        Text("Not in ~/.agents/skills, so it can't be linked")
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .semibold))
                        if linked.isEmpty {
                            Text("Link an app")
                                .font(.system(size: 13.5))
                        }
                    }
                    .foregroundStyle(RuneColors.ink3)
                    .padding(.horizontal, linked.isEmpty ? 12 : 0)
                    .frame(minWidth: 32)
                    .frame(height: 32)
                    .overlay(Capsule(style: .continuous).strokeBorder(RuneColors.line, lineWidth: 1))
                    .contentShape(Capsule(style: .continuous))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Link to another app")
                .accessibilityLabel("Link to another app")
            }
        }
    }

    // MARK: - Details

    private var detailsSummary: String {
        var parts: [String] = []
        if skill.isInClaude {
            parts.append(skill.sessionTokens > 0 ? "~\(skill.sessionTokens) tokens per chat" : "No startup cost")
        }
        let files = skill.supportingFiles.count
        if files > 0 {
            parts.append("\(files) \(files == 1 ? "file" : "files")")
        }
        return parts.joined(separator: " · ")
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                    isDetailsExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text("Details")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                    Spacer(minLength: 12)

                    // Never folded away: scripts are worth knowing about before anything is opened
                    if skill.hasExecutableScripts {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                            Text("Includes scripts")
                        }
                        .foregroundStyle(RuneColors.statusLimited)
                        Text("·")
                            .foregroundStyle(RuneColors.ink4)
                            .opacity(detailsSummary.isEmpty ? 0 : 1)
                    }
                    Text(detailsSummary)
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink3)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(RuneColors.ink4)
                        .rotationEffect(.degrees(isDetailsExpanded ? 90 : 0))
                        .frame(width: 16)
                }
                .font(RuneType.rowMeta)
                .frame(minHeight: 60)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(isDetailsExpanded ? "Hide" : "Show") details, \(detailsSummary)")

            if isDetailsExpanded {
                VStack(alignment: .leading, spacing: 32) {
                    if skill.isInClaude {
                        startupDetail
                    }
                    filesDetail
                }
                .padding(.top, 8)
                .padding(.bottom, 28)
            }
        }
    }

    private var startupDetail: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("What Claude reads when a chat starts")
                    .foregroundStyle(RuneColors.ink3)
                Spacer(minLength: 12)
                ContextLoadMeter(band: skill.loadBand, compact: true)
                Text(skill.loadBand.label)
                    .foregroundStyle(RuneColors.ink3)
            }
            .font(RuneType.rowMeta)

            Text(skill.injectionPreview.snippet)
                .font(RuneType.mono)
                .lineSpacing(6)
                .foregroundStyle(RuneColors.ink2)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var filesDetail: some View {
        let files = skill.supportingFiles

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text("Files")
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink3)
                Spacer(minLength: 8)
                Button {
                    pickReferenceFile()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Add file")
                    }
                }
                .buttonStyle(RuneChipButtonStyle(height: 28, horizontalPadding: 10))
                .padding(.trailing, -10)
                .help("Copy a reference document into this skill’s references/ folder")
            }

            if files.isEmpty {
                Text("Guides, examples or notes kept alongside SKILL.md.")
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink4)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(files) { file in
                        supportingFileRow(file)
                    }
                }
                .padding(.horizontal, -10)
            }
        }
    }

    private func supportingFileRow(_ file: SkillSupportingFile) -> some View {
        let canPreview = isTextPreviewable(file)
        let isPreviewOpen = expandedPreviewPaths.contains(file.relativePath)

        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Button {
                    guard canPreview else {
                        model.revealInFinder(file.fileURL)
                        return
                    }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        if isPreviewOpen {
                            expandedPreviewPaths.remove(file.relativePath)
                        } else {
                            expandedPreviewPaths.insert(file.relativePath)
                        }
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: iconName(for: file))
                            .font(.system(size: 12))
                            .foregroundStyle(file.isExecutableOrScript ? RuneColors.statusLimited : RuneColors.ink3)
                            .frame(width: 16)

                        Text(file.relativePath)
                            .font(.system(size: 13, design: .monospaced))
                            .foregroundStyle(RuneColors.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if file.isExecutableOrScript {
                            Text("Script")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(RuneColors.statusLimited)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(RuneColors.statusLimited.opacity(0.14))
                                )
                        }

                        Spacer(minLength: 6)

                        Text(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file))
                            .font(RuneType.caption)
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink3)

                        if canPreview {
                            Image(systemName: isPreviewOpen ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(RuneColors.ink4)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(canPreview ? "Click to preview file contents" : "Reveal in Finder")

                Button {
                    model.revealInFinder(file.fileURL)
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                        .font(.system(size: 12))
                }
                .buttonStyle(RuneGhostIconButtonStyle(size: 24))
                .help("Reveal in Finder")
                .accessibilityLabel("Reveal \(file.relativePath) in Finder")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)

            if canPreview && isPreviewOpen {
                let snippet = loadTextPreview(for: file)
                ScrollView {
                    Text(snippet)
                        .font(.system(size: 12, design: .monospaced))
                        .lineSpacing(3.5)
                        .foregroundStyle(RuneColors.ink2)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
                .frame(maxHeight: 220)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(RuneColors.codeBlockSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(RuneColors.line, lineWidth: 1)
                        )
                )
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
        }
    }

    private func triggerCopyAsPrompt() {
        model.copySkillAsPrompt(skill)
        copiedAsPrompt = true
        copyFeedbackTask?.cancel()
        copyFeedbackTask = Task {
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            copiedAsPrompt = false
        }
    }

    private func pickReferenceFile() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Add Reference"
        panel.message = "Choose files to copy into \(skill.name)’s references/ folder."
        if panel.runModal() == .OK {
            for url in panel.urls {
                model.addSupportingFile(to: skill, from: url, subfolder: "references")
            }
            isDetailsExpanded = true
        }
    }

    private func iconName(for file: SkillSupportingFile) -> String {
        if file.isExecutableOrScript || file.category == .script {
            return "terminal"
        }
        switch file.category {
        case .reference: return "doc.text"
        case .script: return "terminal"
        case .asset: return "photo"
        case .other: return "doc"
        }
    }

    private func isTextPreviewable(_ file: SkillSupportingFile) -> Bool {
        guard file.byteCount <= 512 * 1024 else { return false }
        let ext = file.fileURL.pathExtension.lowercased()
        let allowed: Set<String> = [
            "md", "markdown", "txt", "json", "yaml", "yml", "toml", "csv", "xml",
            "html", "css", "js", "mjs", "cjs", "ts", "mts", "sh", "bash", "zsh",
            "py", "rb", "swift", "rs", "go", "sql", "graphql", "env", "ini", "cfg"
        ]
        return allowed.contains(ext) || file.category == .reference
    }

    private func loadTextPreview(for file: SkillSupportingFile) -> String {
        guard let raw = try? String(contentsOf: file.fileURL, encoding: .utf8) else {
            return "(Binary or non-UTF-8 file — use Reveal in Finder to open.)"
        }
        let maxChars = 12_000
        if raw.count > maxChars {
            return String(raw.prefix(maxChars)) + "\n\n… (truncated preview — reveal in Finder for full file)"
        }
        return raw.isEmpty ? "(Empty file)" : raw
    }

    // MARK: - Composer

    private var composer: some View {
        GeometryReader { geo in
            let canSplit = geo.size.width >= 900
            let effectiveMode: ComposerLayoutMode = canSplit ? composerMode : .write
            let columnWidth: CGFloat? = effectiveMode == .split ? nil : RuneMetrics.readingWidth - 48
            let sidePadding: CGFloat = effectiveMode == .split ? 32 : 24
            let stats = draftStats

            VStack(spacing: 0) {
                composerHeader(
                    maxWidth: columnWidth,
                    horizontalPadding: sidePadding,
                    note: "\(stats.lines.formatted()) lines · \(stats.words.formatted()) words"
                        + (stats.descChars > 0 ? " · description ~\(max(1, Int((Double(stats.descChars) / 4.0).rounded()))) tok" : "")
                )

                if sourceMode == .raw && !rawValidation.issues.isEmpty {
                    rawValidationBanner
                    Rectangle().fill(RuneColors.line).frame(height: 1)
                }

                if effectiveMode == .split {
                    HStack(spacing: 0) {
                        VStack(spacing: 0) {
                            if sourceMode == .body {
                                collapsiblePropertiesSection(maxWidth: nil, horizontalPadding: sidePadding)
                            }
                            activeMarkdownEditor(maxContentWidth: nil, minHorizontalPadding: sidePadding, topPadding: 18)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        Rectangle().fill(RuneColors.line).frame(width: 1)

                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                Text("Live preview")
                                    .font(RuneType.caption)
                                    .foregroundStyle(RuneColors.ink3)
                                MarkdownReaderView(markdown: assembledMarkdown, bodySize: 15.5, stripFrontmatter: true)
                            }
                            .padding(.horizontal, 32)
                            .padding(.top, 20)
                            .padding(.bottom, 64)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .hideScrollEdgeEffectOnTahoe()
                    }
                } else {
                    VStack(spacing: 0) {
                        if sourceMode == .body {
                            collapsiblePropertiesSection(maxWidth: columnWidth, horizontalPadding: sidePadding)
                        }
                        activeMarkdownEditor(maxContentWidth: columnWidth, minHorizontalPadding: sidePadding, topPadding: 18)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    /// Skill name and the formatting strip, held to the same column as the editor below.
    private func composerHeader(maxWidth: CGFloat?, horizontalPadding: CGFloat, note: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                Text(skill.name)
                    .font(RuneType.display(36))
                    .tracking(-0.65)
                    .foregroundStyle(RuneColors.ink)
                    .lineLimit(1)

                MarkdownFormattingBar(
                    controller: editorController,
                    showVariableAction: false,
                    isMonospace: sourceMode == .body ? $isMonospaceSource : nil,
                    trailingNote: note
                )
                .padding(.top, 18)
                .padding(.bottom, 8)
            }
            .frame(maxWidth: maxWidth ?? .infinity, alignment: .leading)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, maxWidth == nil ? 24 : 36)
            .frame(maxWidth: .infinity)

            Rectangle().fill(RuneColors.line).frame(height: 1)
        }
    }

    // MARK: - Leaving

    /// Escape and Back both come through here so unsaved edits are never dropped silently.
    private func requestExit(to destination: PendingExit) {
        pendingExit = destination
        if isEditingSource && hasUnsavedChanges {
            showUnsavedChangesAlert = true
        } else {
            isEditingSource = false
            isPropertiesExpanded = false
            completeExit()
        }
    }

    private func completeExit() {
        if pendingExit == .library {
            model.closeFocus()
        }
        pendingExit = .reader
    }

    // MARK: - Composer State Synchronization

    private func loadComposerState(from markdown: String) {
        let doc = SkillFrontmatterDocument.parse(markdown, fallbackName: skill.folderName)
        parsedDoc = doc
        metadataEdits = doc.initialEdits
        bodyDraft = doc.body
        rawDraft = markdown
    }

    private func enterEditMode(expandProperties: Bool = false) {
        loadComposerState(from: skill.rawMarkdown)
        sourceMode = .body
        isPropertiesExpanded = expandProperties
        isEditingSource = true
    }

    private func switchSourceMode(to target: SourceMode) {
        guard target != sourceMode else { return }
        switch target {
        case .raw:
            rawDraft = parsedDoc.applying(edits: metadataEdits, body: bodyDraft)
            sourceMode = .raw
        case .body:
            let validation = SkillFrontmatterDocument.validate(raw: rawDraft, originalName: skill.name)
            guard !validation.hasErrors else { return }
            let reparsed = SkillFrontmatterDocument.parse(rawDraft, fallbackName: skill.folderName)
            parsedDoc = reparsed
            metadataEdits = reparsed.initialEdits
            bodyDraft = reparsed.body
            sourceMode = .body
        }
    }

    private func saveDraft() {
        guard canSave, hasUnsavedChanges else { return }
        let output = assembledMarkdown
        let normalizedSaved = output.hasSuffix("\n") ? output : output + "\n"
        if model.saveSkillMarkdown(output, for: skill) {
            loadComposerState(from: normalizedSaved)
        }
    }

    private func finishEditing() {
        guard canSave else { return }
        if hasUnsavedChanges {
            guard model.saveSkillMarkdown(assembledMarkdown, for: skill) else { return }
        }
        isEditingSource = false
        isPropertiesExpanded = false
    }

    private var sourceModeToggle: some View {
        HStack(spacing: 2) {
            ForEach(SourceMode.allCases) { option in
                let isSelected = sourceMode == option
                let blocked = (option == .body && sourceMode == .raw && rawValidation.hasErrors)
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        switchSourceMode(to: option)
                    }
                } label: {
                    Text(option.rawValue)
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(
                            blocked
                                ? RuneColors.inkTertiary.opacity(0.45)
                                : (isSelected ? RuneColors.inkPrimary : RuneColors.inkSecondary)
                        )
                        .padding(.horizontal, 11)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(isSelected ? RuneColors.segmentedThumb : .clear)
                                .shadow(color: isSelected ? .black.opacity(0.06) : .clear, radius: 1.5, x: 0, y: 0.5)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(blocked)
                .help(
                    option == .body
                        ? (blocked ? "Fix YAML error before returning to structured Body mode" : "Edit Markdown body with safe structured Properties")
                        : "Inspect or edit the full raw SKILL.md including YAML frontmatter"
                )
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(RuneColors.segmentedTrack)
        )
    }

    @ViewBuilder
    private func activeMarkdownEditor(
        maxContentWidth: CGFloat?,
        minHorizontalPadding: CGFloat,
        topPadding: CGFloat
    ) -> some View {
        if sourceMode == .body {
            StyledMarkdownEditor(
                text: $bodyDraft,
                placeholder: "Write skill instructions in Markdown…",
                isMonospace: isMonospaceSource,
                maxContentWidth: maxContentWidth,
                minHorizontalPadding: minHorizontalPadding,
                topPadding: topPadding,
                bottomOverscroll: 160,
                autoFocus: true,
                controller: editorController
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RuneColors.canvas)
        } else {
            StyledMarkdownEditor(
                text: $rawDraft,
                placeholder: "---\nname: \(skill.folderName)\ndescription: ...\n---\n",
                isMonospace: true,
                highlightFrontmatter: true,
                maxContentWidth: maxContentWidth,
                minHorizontalPadding: minHorizontalPadding,
                topPadding: topPadding,
                bottomOverscroll: 160,
                autoFocus: true,
                controller: editorController
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RuneColors.canvas)
        }
    }

    // MARK: - Obsidian-Style Collapsible Structured Skill Properties Strip

    private func collapsiblePropertiesSection(maxWidth: CGFloat?, horizontalPadding: CGFloat) -> some View {
        let descCount = metadataEdits.description.trimmingCharacters(in: .whitespacesAndNewlines).count
        let descTok = max(0, Int((Double(descCount) / 4.0).rounded()))
        let metadataDirty = metadataEdits != parsedDoc.initialEdits

        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                // Collapsed / Toggle Row (always 1 calm horizontal line)
                Button {
                    withAnimation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 1.0)) {
                        isPropertiesExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(RuneColors.inkTertiary)
                            .rotationEffect(.degrees(isPropertiesExpanded ? 90 : 0))
                            .frame(width: 10)

                        Text("Properties")
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(RuneColors.inkPrimary)

                        if metadataDirty {
                            Circle()
                                .fill(RuneColors.statusLimited)
                                .frame(width: 5, height: 5)
                        }

                        // The summary stays in the row and only fades, so nothing in the row shifts sideways.
                        HStack(spacing: 8) {
                            Text("·")
                                .foregroundStyle(RuneColors.inkTertiary.opacity(0.6))

                            Text(parsedDoc.name)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(RuneColors.inkSecondary)
                                .lineLimit(1)

                            Text("·")
                                .foregroundStyle(RuneColors.inkTertiary.opacity(0.6))

                            Text("\(descCount.formatted()) ch description")
                                .font(.system(size: 12.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.inkTertiary)
                                .lineLimit(1)

                            if !parsedDoc.preservedKeys.isEmpty {
                                Text("·")
                                    .foregroundStyle(RuneColors.inkTertiary.opacity(0.6))
                                Text("\(parsedDoc.preservedKeys.count) preserved")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(RuneColors.inkTertiary)
                                    .lineLimit(1)
                            }
                        }
                        .opacity(isPropertiesExpanded ? 0 : 1)
                        .accessibilityHidden(isPropertiesExpanded)

                        Spacer(minLength: 8)

                        ZStack(alignment: .trailing) {
                            Text("Edit")
                                .opacity(isPropertiesExpanded ? 0 : 1)
                                .animation(Self.labelSwapAnimation(appearing: !isPropertiesExpanded), value: isPropertiesExpanded)
                            Text("Hide")
                                .opacity(isPropertiesExpanded ? 1 : 0)
                                .animation(Self.labelSwapAnimation(appearing: isPropertiesExpanded), value: isPropertiesExpanded)
                        }
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(RuneColors.inkTertiary)
                        .accessibilityElement()
                        .accessibilityLabel(isPropertiesExpanded ? "Hide" : "Edit")
                    }
                    .padding(.vertical, 10)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Expanded Structured Metadata Controls. The fields stay where they belong and the
                // clipped container grows over them, so they are never drawn above the toggle row.
                VStack(alignment: .leading, spacing: 0) {
                    if isPropertiesExpanded {
                        VStack(alignment: .leading, spacing: 12) {
                            // 1. Locked Identifier (`name`)
                            HStack(spacing: 10) {
                                Text("name")
                                    .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(RuneColors.inkTertiary)
                                    .frame(width: 96, alignment: .leading)

                                HStack(spacing: 5) {
                                    Image(systemName: "lock")
                                        .font(.system(size: 9, weight: .medium))
                                        .foregroundStyle(RuneColors.inkTertiary)
                                    Text(parsedDoc.name)
                                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(RuneColors.inkPrimary)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(RuneColors.whisperSurface)
                                )

                                Text("Runtime identifier · rename in Raw mode")
                                    .font(.system(size: 12.5))
                                    .foregroundStyle(RuneColors.inkTertiary)
                                    .lineLimit(1)

                                Spacer()
                            }

                            // 2. Description (safely serialized as valid YAML on save)
                            VStack(alignment: .leading, spacing: 5) {
                                HStack {
                                    Text("description")
                                        .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                        .foregroundStyle(RuneColors.inkSecondary)
                                    Spacer()
                                    Text("\(descCount.formatted()) ch · ~\(descTok.formatted()) tok")
                                        .font(.system(size: 12.5, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(RuneColors.inkTertiary)
                                }

                                TextField(
                                    "Describe when Claude and other agents should activate this skill…",
                                    text: $metadataEdits.description,
                                    axis: .vertical
                                )
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .lineSpacing(3.5)
                                .foregroundStyle(RuneColors.inkPrimary)
                                .lineLimit(2...6)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(RuneColors.whisperSurface)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(RuneColors.hairline, lineWidth: 0.75)
                                        )
                                )
                            }

                            // 3. Optional Safe Scalar Fields (shown only when present in this SKILL.md)
                            if metadataEdits.shortDescription != nil {
                                propertyTextField(
                                    key: "metadata.short-description",
                                    placeholder: "Short one-line summary",
                                    text: Binding(
                                        get: { metadataEdits.shortDescription ?? "" },
                                        set: { metadataEdits.shortDescription = $0 }
                                    )
                                )
                            }

                            if metadataEdits.argumentHint != nil || metadataEdits.license != nil || metadataEdits.compatibility != nil {
                                HStack(spacing: 10) {
                                    if metadataEdits.argumentHint != nil {
                                        propertyTextField(
                                            key: "argument-hint",
                                            placeholder: "[argument]",
                                            text: Binding(
                                                get: { metadataEdits.argumentHint ?? "" },
                                                set: { metadataEdits.argumentHint = $0 }
                                            )
                                        )
                                    }
                                    if metadataEdits.license != nil {
                                        propertyTextField(
                                            key: "license",
                                            placeholder: "MIT",
                                            text: Binding(
                                                get: { metadataEdits.license ?? "" },
                                                set: { metadataEdits.license = $0 }
                                            )
                                        )
                                    }
                                    if metadataEdits.compatibility != nil {
                                        propertyTextField(
                                            key: "compatibility",
                                            placeholder: "Requirements",
                                            text: Binding(
                                                get: { metadataEdits.compatibility ?? "" },
                                                set: { metadataEdits.compatibility = $0 }
                                            )
                                        )
                                    }
                                }
                            }

                            // 4. Optional Boolean Flags (shown only when present in this SKILL.md)
                            if metadataEdits.disableModelInvocation != nil || metadataEdits.userInvocable != nil {
                                HStack(spacing: 20) {
                                    if metadataEdits.disableModelInvocation != nil {
                                        let isOn = metadataEdits.disableModelInvocation ?? false
                                        Button {
                                            withAnimation(.easeOut(duration: 0.14)) {
                                                metadataEdits.disableModelInvocation = !isOn
                                            }
                                        } label: {
                                            HStack(spacing: 8) {
                                                Text("disable-model-invocation")
                                                    .font(.system(size: 12.5, design: .monospaced))
                                                    .foregroundStyle(RuneColors.inkSecondary)
                                                RuneMiniSwitch(isOn: isOn)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    if metadataEdits.userInvocable != nil {
                                        let isOn = metadataEdits.userInvocable ?? true
                                        Button {
                                            withAnimation(.easeOut(duration: 0.14)) {
                                                metadataEdits.userInvocable = !isOn
                                            }
                                        } label: {
                                            HStack(spacing: 8) {
                                                Text("user-invocable")
                                                    .font(.system(size: 12.5, design: .monospaced))
                                                    .foregroundStyle(RuneColors.inkSecondary)
                                                RuneMiniSwitch(isOn: isOn)
                                            }
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(.plain)
                                    }

                                    Spacer()
                                }
                            }

                            // 5. Preserved Complex / System YAML Keys Footer
                            if !parsedDoc.preservedKeys.isEmpty {
                                HStack(spacing: 6) {
                                    Text("Preserved:")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(RuneColors.inkTertiary)

                                    ForEach(parsedDoc.preservedKeys.prefix(4), id: \.self) { key in
                                        Text(key)
                                            .font(.system(size: 12.5, design: .monospaced))
                                            .foregroundStyle(RuneColors.inkSecondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2.5)
                                            .background(
                                                Capsule(style: .continuous)
                                                    .fill(RuneColors.whisperSurface)
                                            )
                                    }

                                    if parsedDoc.preservedKeys.count > 4 {
                                        Text("+\(parsedDoc.preservedKeys.count - 4)")
                                            .font(.system(size: 12.5, design: .monospaced))
                                            .foregroundStyle(RuneColors.inkTertiary)
                                    }

                                    Spacer()

                                    Button {
                                        withAnimation(.easeOut(duration: 0.14)) {
                                            switchSourceMode(to: .raw)
                                        }
                                    } label: {
                                        HStack(spacing: 3) {
                                            Text("Edit raw YAML")
                                                .font(.system(size: 12.5, weight: .medium))
                                            Image(systemName: "arrow.right")
                                                .font(.system(size: 8.5, weight: .semibold))
                                        }
                                        .foregroundStyle(RuneColors.inkSecondary)
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.top, 2)
                            }
                        }
                        .padding(.bottom, 14)
                        .transition(.opacity)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .clipped()
            }
            .frame(maxWidth: maxWidth ?? .infinity, alignment: .leading)
            .padding(.horizontal, horizontalPadding)
            .frame(maxWidth: .infinity, alignment: maxWidth != nil ? .center : .leading)

            Rectangle().fill(RuneColors.hairline).frame(height: 1)
        }
        .background(RuneColors.canvas)
    }

    /// The outgoing word clears before the incoming one appears, so "Edit" and "Hide" never smear together.
    private static func labelSwapAnimation(appearing: Bool) -> Animation {
        appearing ? .easeOut(duration: 0.12).delay(0.06) : .easeOut(duration: 0.08)
    }

    private func propertyTextField(key: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(key)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(RuneColors.inkTertiary)

            TextField(placeholder, text: text)
                .textFieldStyle(.plain)
                .font(.system(size: 12.5))
                .foregroundStyle(RuneColors.inkPrimary)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(RuneColors.whisperSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(RuneColors.hairline, lineWidth: 0.75)
                        )
                )
        }
    }

    // MARK: - Raw Mode YAML Validation Banner

    private var rawValidationBanner: some View {
        let isError = rawValidation.hasErrors
        let primaryIssue = rawValidation.errors.first ?? rawValidation.warnings.first

        return HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 11.5))
                .foregroundStyle(isError ? Color.red.opacity(0.85) : RuneColors.statusLimited)

            if let issue = primaryIssue {
                Text(issue.message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(RuneColors.inkPrimary)
                    .lineLimit(2)
            }

            if rawValidation.issues.count > 1 {
                Text("+\(rawValidation.issues.count - 1) more")
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(RuneColors.inkTertiary)
            }

            Spacer(minLength: 8)

            if isError {
                Button("Revert YAML") {
                    rawDraft = parsedDoc.applying(edits: metadataEdits, body: bodyDraft)
                }
                .buttonStyle(RuneElevatedButtonStyle(horizontalPadding: 11, verticalPadding: 5, fontSize: 11.5))
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(RuneColors.whisperSurface)
    }

    private func runtimeHelpText(runtime: AgentRuntime, state: AgentLinkState) -> String {
        switch state {
        case .symlinked:
            return "Symlinked in ~/\(runtime.relativeSkillsPath). Click to unlink."
        case .localFolder:
            return "Local folder in ~/\(runtime.relativeSkillsPath) (protected from accidental deletion)."
        case .notInstalled:
            return skill.hasCanonicalSource
                ? "Click to symlink from ~/.agents/skills into ~/\(runtime.relativeSkillsPath)."
                : "Not in ~/.agents/skills, so it cannot be symlinked automatically."
        }
    }
}

// MARK: - Runtime Chip

/// One runtime the skill can be symlinked into. Brand mark, name, and a state glyph.
private struct RuntimeChip: View {
    let runtime: AgentRuntime
    let state: AgentLinkState
    let hasCanonicalSource: Bool
    let helpText: String
    let action: () -> Void

    @State private var isHovered = false

    private var canToggle: Bool {
        switch state {
        case .symlinked: return true
        case .localFolder: return false
        case .notInstalled: return hasCanonicalSource
        }
    }

    var body: some View {
        let shape = Capsule(style: .continuous)

        Button(action: action) {
            HStack(spacing: 7) {
                RuntimeIconView(runtime: runtime, size: 15, isActive: state.isInstalled)

                Text(runtime.displayName)
                    .font(.system(size: 13.5, weight: state.isInstalled ? .medium : .regular))
                    .foregroundStyle(state.isInstalled || (isHovered && canToggle) ? RuneColors.ink : RuneColors.ink3)
                    .lineLimit(1)

                Group {
                    switch state {
                    case .symlinked:
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(RuneColors.statusOn)
                    case .localFolder:
                        Image(systemName: "lock.fill")
                            .font(.system(size: 9.5))
                            .foregroundStyle(RuneColors.ink4)
                    case .notInstalled:
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(RuneColors.ink4)
                    }
                }
                .frame(width: 11)
            }
            .padding(.leading, 10)
            .padding(.trailing, 11)
            .frame(height: 32)
            .background {
                if state.isInstalled {
                    shape
                        .fill(RuneColors.raised)
                        .overlay(shape.fill(isHovered && canToggle ? RuneColors.wash : .clear))
                        .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1))
                        .shadow(color: .black.opacity(0.04), radius: 1, x: 0, y: 1)
                } else {
                    shape
                        .fill(isHovered && canToggle ? RuneColors.wash : .clear)
                        .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1))
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(TactilePressStyle(scale: canToggle ? 0.97 : 1.0))
        .disabled(!canToggle)
        .onHover { isHovered = $0 }
        .help(helpText)
        .accessibilityValue(state.isInstalled ? "Linked" : "Not linked")
    }
}
