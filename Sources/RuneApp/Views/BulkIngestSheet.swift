import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RuneCore

struct BulkIngestSheet: View {
    enum WizardStep: Int, CaseIterable, Identifiable {
        case add = 1
        case review = 2

        var id: Int { rawValue }

        var title: String {
            switch self {
            case .add: return "Add"
            case .review: return "Review"
            }
        }
    }

    enum InputSourceTab: String, CaseIterable, Identifiable {
        case paste = "Paste"
        case files = "Files"

        var id: String { rawValue }
    }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Namespace private var sourceTabNamespace
    @FocusState private var isPasteEditorFocused: Bool

    @State private var step: WizardStep = .add
    @State private var navigatingForward = true

    // Step 1: Add (Paste / Files) + Progressive AI Formatter Disclosure
    @State private var inputTab: InputSourceTab = .paste
    @State private var splitMode: IngestSplitMode = .auto
    @State private var rawInputText: String = ""
    @State private var stagedFileCandidates: [IngestCandidate] = []
    @State private var stagedPackSkills: [RunePackBundle.SkillEntry] = []
    @State private var stagedSetupBundle: RunePackBundle? = nil
    @State private var installBundledSkills: Bool = true
    @State private var isDropTargeted = false

    @State private var isAIPrepExpanded = false
    @State private var showFormatterPreview = false
    @State private var convertPlaceholders = true
    @State private var extractSources = true
    @State private var copiedFormatterPrompt = false
    @State private var copyFeedbackTask: Task<Void, Never>?

    // Step 2: Review & Inline Edit
    @State private var editableCandidates: [IngestCandidate] = []
    @State private var selectedCandidateID: String?
    @State private var defaultFolder: String = "Inbox"
    @State private var sharedTagsText: String = ""
    @State private var showDefaultsPopover = false
    @State private var disclosedSourceIDs: Set<String> = []
    @State private var tagsDraftByID: [String: String] = [:]
    @State private var lastParsedFingerprint: String = ""

    init(
        initialStep: WizardStep = .add,
        initialInputTab: InputSourceTab = .paste,
        initialRawText: String = "",
        initialStagedURLs: [URL] = [],
        initialAIPrepExpanded: Bool = false,
        initialShowFormatterPreview: Bool = false,
        initialCandidates: [IngestCandidate] = [],
        initialSelectedID: String? = nil,
        initialDefaultFolder: String = "Inbox"
    ) {
        let preStagedSetupBundle = initialStagedURLs.isEmpty ? nil : Self.extractFirstSetupBundle(from: initialStagedURLs)
        let preStaged = initialStagedURLs.isEmpty ? [] : BulkIngestParser.parseFiles(at: initialStagedURLs)
        let preStagedSkills = initialStagedURLs.isEmpty ? [] : Self.extractSkills(from: initialStagedURLs)
        _step = State(initialValue: initialStep)
        _inputTab = State(initialValue: (preStaged.isEmpty && preStagedSkills.isEmpty && preStagedSetupBundle == nil) ? initialInputTab : .files)
        _rawInputText = State(initialValue: initialRawText)
        _stagedFileCandidates = State(initialValue: preStaged)
        _stagedPackSkills = State(initialValue: preStagedSkills)
        _stagedSetupBundle = State(initialValue: preStagedSetupBundle)
        _installBundledSkills = State(initialValue: true)
        _isAIPrepExpanded = State(initialValue: initialAIPrepExpanded)
        _showFormatterPreview = State(initialValue: initialShowFormatterPreview)
        _editableCandidates = State(initialValue: initialCandidates)
        _selectedCandidateID = State(initialValue: initialSelectedID ?? initialCandidates.first?.id)
        _defaultFolder = State(initialValue: initialDefaultFolder)
    }

    private var hasStagedFileContent: Bool {
        !stagedFileCandidates.isEmpty || !stagedPackSkills.isEmpty
    }

    private var activeBundledSkills: [RunePackBundle.SkillEntry] {
        inputTab == .files ? stagedPackSkills : []
    }

    private var willInstallBundledSkills: Bool {
        installBundledSkills && !activeBundledSkills.isEmpty
    }

    private var liveInputParse: IngestParseResult {
        switch inputTab {
        case .paste:
            return BulkIngestParser.parse(rawInputText, mode: splitMode)
        case .files:
            return IngestParseResult(
                detectedFormat: stagedFileCandidates.isEmpty ? "No files" : "Files",
                candidates: stagedFileCandidates
            )
        }
    }

    private var currentInputFingerprint: String {
        switch inputTab {
        case .paste:
            return "paste|\(splitMode.rawValue)|\(rawInputText)"
        case .files:
            return "files|\(stagedFileCandidates.map(\.id).joined(separator: ","))"
        }
    }

    private var isReviewReachable: Bool {
        !liveInputParse.candidates.isEmpty || !editableCandidates.isEmpty
    }

    private var includedCount: Int {
        editableCandidates.filter(\.isIncluded).count
    }

    private var uniqueFolderCount: Int {
        Set(
            editableCandidates
                .filter(\.isIncluded)
                .map { effectiveFolder(for: $0) }
                .filter { !$0.isEmpty }
        ).count
    }

    private var parsedSharedTags: [String] {
        sharedTagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
            .filter { !$0.isEmpty }
    }

    private var defaultsPillLabel: String {
        let folder = defaultFolder.trimmingCharacters(in: .whitespacesAndNewlines)
        let folderLabel = folder.isEmpty ? "Vault root" : folder
        let tagCount = parsedSharedTags.count
        if tagCount > 0 {
            return "\(folderLabel) · +\(tagCount)"
        }
        return folderLabel
    }

    private var springAnimation: Animation {
        reduceMotion
            ? .easeOut(duration: 0.16)
            : .spring(response: 0.32, dampingFraction: 1.0)
    }

    private var stepTransition: AnyTransition {
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .modifier(
                active: SubtleSlideModifier(offsetX: navigatingForward ? 18 : -18, opacity: 0),
                identity: SubtleSlideModifier(offsetX: 0, opacity: 1)
            ),
            removal: .modifier(
                active: SubtleSlideModifier(offsetX: navigatingForward ? -18 : 18, opacity: 0),
                identity: SubtleSlideModifier(offsetX: 0, opacity: 1)
            )
        )
    }

    var body: some View {
        Group {
            if let setupBundle = stagedSetupBundle {
                SetupBundleImportView(
                    bundle: setupBundle,
                    installMCPHandler: { selection in
                        let cleanEnv = selection.envValues.filter {
                            !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        }
                        let definition = MCPServerDefinition(
                            name: selection.entry.name,
                            transport: selection.entry.transport,
                            command: selection.entry.command,
                            args: selection.entry.args,
                            url: selection.entry.url,
                            env: cleanEnv
                        )
                        let targets: Set<MCPHarness> = selection.targetHarnesses.isEmpty
                            ? Set(model.detectedMCPHarnesses.isEmpty ? [.claudeCode] : model.detectedMCPHarnesses)
                            : Set(selection.targetHarnesses)
                        try model.mcpStore.saveServerDefinition(definition, into: targets)
                        model.mcpServers = (try? model.mcpStore.loadServers()) ?? model.mcpServers
                    },
                    onCancel: {
                        model.showBulkIngestSheet = false
                        dismiss()
                    },
                    onComplete: {
                        model.reloadMCPServers()
                        model.refreshSkillAudit()
                        model.showBulkIngestSheet = false
                        dismiss()
                    }
                )
                .frame(width: 720, height: 640)
            } else {
                VStack(spacing: 0) {
                    wizardHeader

                    if let error = model.errorBannerMessage {
                        InlineErrorBanner(message: error) { model.errorBannerMessage = nil }
                            .padding(.horizontal, 22)
                            .padding(.vertical, 8)
                            .background(RuneColors.canvas)
                    }

                    ZStack {
                        if step == .add {
                            addStepView
                                .id("step-add")
                                .transition(stepTransition)
                        } else {
                            reviewStepView
                                .id("step-review")
                                .transition(stepTransition)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .background(RuneColors.canvas)

                    wizardFooter
                }
                .frame(width: 780, height: 560)
                .background(RuneColors.canvas)
            }
        }
        .onAppear {
            DispatchQueue.main.async {
                if stagedSetupBundle == nil && step == .add && inputTab == .paste {
                    isPasteEditorFocused = true
                }
            }
        }
        .onChange(of: model.pendingIngestURLs) { _, updatedURLs in
            guard !updatedURLs.isEmpty, stagedSetupBundle == nil else { return }
            if let detected = Self.extractFirstSetupBundle(from: updatedURLs) {
                stagedSetupBundle = detected
            }
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
        }
    }

    // MARK: - Quiet Symmetrical Header

    private var wizardHeader: some View {
        ZStack {
            // Left: Quiet title
            HStack {
                Text("Import Prompts")
                    .font(.system(size: 13, weight: .semibold))
                    .tracking(-0.15)
                    .foregroundStyle(RuneColors.inkPrimary)
                Spacer()
            }

            // Center: Minimal 2-step indicator
            HStack(spacing: 10) {
                stepIndicatorItem(.add)

                Rectangle()
                    .fill(step == .review ? RuneColors.inkPrimary.opacity(0.28) : RuneColors.hairline)
                    .frame(width: 24, height: 1)

                stepIndicatorItem(.review)
            }

            // Right: Contextual destination (Step 1) or Defaults popover (Step 2)
            HStack {
                Spacer()

                if step == .add {
                    HStack(spacing: 5) {
                        Image(systemName: "folder")
                            .font(.system(size: 10, weight: .medium))
                            .foregroundStyle(RuneColors.inkTertiary)
                        Text(model.vaultDisplayName)
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.inkTertiary)
                            .lineLimit(1)
                    }
                    .help("Prompts will be saved as Markdown files in \(model.vaultDisplayName)")
                } else {
                    Button {
                        showDefaultsPopover.toggle()
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(RuneColors.inkSecondary)
                            Text(defaultsPillLabel)
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.inkPrimary)
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 8.5, weight: .semibold))
                                .foregroundStyle(RuneColors.inkTertiary)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                    }
                    .buttonStyle(WizardTonalPillStyle())
                    .help("Configure fallback folder and shared tags")
                    .popover(isPresented: $showDefaultsPopover, arrowEdge: .bottom) {
                        batchDefaultsPopover
                    }
                }
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 52)
        .background(RuneColors.canvas)
    }

    private func stepIndicatorItem(_ item: WizardStep) -> some View {
        let isCurrent = step == item
        let isCompleted = item == .add && step == .review
        let isEnabled = item == .add || isReviewReachable

        return Button {
            guard item != step else { return }
            if item == .review {
                proceedToReview()
            } else {
                navigate(to: .add)
            }
        } label: {
            HStack(spacing: 6) {
                ZStack {
                    if isCurrent {
                        Circle()
                            .fill(RuneColors.inkPrimary)
                        Text("\(item.rawValue)")
                            .font(.system(size: 10, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.primaryActionFg)
                    } else if isCompleted {
                        Circle()
                            .fill(RuneColors.selectionFill)
                        Image(systemName: "checkmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(RuneColors.inkPrimary)
                    } else {
                        Circle()
                            .strokeBorder(RuneColors.subtleBorder, lineWidth: 1)
                        Text("\(item.rawValue)")
                            .font(.system(size: 10, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.inkTertiary)
                    }
                }
                .frame(width: 18, height: 18)

                Text(item.title)
                    .font(.system(size: 12, weight: isCurrent ? .semibold : .medium))
                    .foregroundStyle(
                        isCurrent
                            ? RuneColors.inkPrimary
                            : (isEnabled ? RuneColors.inkSecondary : RuneColors.inkTertiary.opacity(0.6))
                    )
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!isEnabled)
    }

    // MARK: - Step 1: Add Prompts (Focused Measure + Progressive Disclosure)

    private var addStepView: some View {
        let live = liveInputParse
        let trimmedHasText = !rawInputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let inputWellHeight: CGFloat = {
            if isAIPrepExpanded { return 128 }
            if !activeBundledSkills.isEmpty {
                return bundledSkillScriptPaths.isEmpty ? 184 : 148
            }
            return 224
        }()

        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // Editorial heading — tight tracking, plain language
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Add Prompts")
                            .font(.system(size: 22, weight: .semibold))
                            .tracking(-0.45)
                            .foregroundStyle(RuneColors.inkPrimary)

                        Text("Paste text or drop files. Rune splits and formats them into Markdown.")
                            .font(.system(size: 13))
                            .lineSpacing(3)
                            .foregroundStyle(RuneColors.inkSecondary)
                    }

                    // Source switcher & contextual actions
                    HStack(spacing: 4) {
                        sourceSegmentedControl

                        Spacer()

                        if inputTab == .paste {
                            if trimmedHasText {
                                Button("Clear") {
                                    rawInputText = ""
                                    isPasteEditorFocused = true
                                }
                                .buttonStyle(WizardQuietButtonStyle())

                                Button {
                                    pasteFromClipboard()
                                } label: {
                                    Image(systemName: "doc.on.clipboard")
                                        .font(.system(size: 11.5, weight: .medium))
                                }
                                .buttonStyle(WizardQuietButtonStyle(horizontalPadding: 8))
                                .padding(.trailing, -8)
                                .help("Replace with clipboard contents")
                            } else {
                                Button {
                                    pasteFromClipboard()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "doc.on.clipboard")
                                            .font(.system(size: 10.5, weight: .medium))
                                        Text("Paste from Clipboard")
                                    }
                                }
                                .buttonStyle(WizardQuietButtonStyle())
                                .padding(.trailing, -11)
                            }
                        } else if hasStagedFileContent {
                            Button("Clear") {
                                withAnimation(springAnimation) {
                                    stagedFileCandidates = []
                                    stagedPackSkills = []
                                }
                            }
                            .buttonStyle(WizardQuietButtonStyle())

                            Button("Add More…") {
                                pickFilesOrFolders()
                            }
                            .buttonStyle(WizardQuietButtonStyle())
                            .padding(.trailing, -11)
                        }
                    }
                    .padding(.top, 18)

                    // Primary Input Well (Paste or Files; supports drag-and-drop in either tab)
                    Group {
                        if inputTab == .paste {
                            pasteInputWell(live: live, hasText: trimmedHasText, height: inputWellHeight)
                        } else {
                            filesInputWell(height: inputWellHeight)
                        }
                    }
                    .padding(.top, 10)
                    .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
                        handleDroppedProviders(providers)
                        return true
                    }

                    if !activeBundledSkills.isEmpty {
                        bundledSkillsBanner(skillsOnly: stagedFileCandidates.isEmpty)
                            .padding(.top, 10)
                    }

                    // Progressive Disclosure: AI Formatter Assistant
                    aiPrepareDisclosureCard(scrollProxy: proxy)
                        .padding(.top, 12)
                }
                .frame(maxWidth: 568, alignment: .leading)
                .padding(.horizontal, 36)
                .padding(.top, 24)
                .padding(.bottom, 20)
                .frame(maxWidth: .infinity)
            }
            .verticalEdgeFadeMask()
        }
    }

    private var sourceSegmentedControl: some View {
        HStack(spacing: 2) {
            ForEach(InputSourceTab.allCases) { tab in
                let isSelected = inputTab == tab
                Button {
                    withAnimation(reduceMotion ? .easeOut(duration: 0.14) : .spring(response: 0.26, dampingFraction: 1.0)) {
                        inputTab = tab
                    }
                    if tab == .paste {
                        DispatchQueue.main.async {
                            isPasteEditorFocused = true
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(tab.rawValue)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isSelected ? RuneColors.inkPrimary : RuneColors.inkSecondary)

                        if tab == .files && hasStagedFileContent {
                            Text("\(stagedFileCandidates.count + stagedPackSkills.count)")
                                .font(.system(size: 10, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(isSelected ? RuneColors.inkSecondary : RuneColors.inkTertiary)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 5)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(RuneColors.segmentedThumb)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .strokeBorder(RuneColors.hairline, lineWidth: 0.5)
                                )
                                .shadow(color: .black.opacity(0.06), radius: 1.5, x: 0, y: 1)
                                .matchedGeometryEffect(id: "source-thumb", in: sourceTabNamespace)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .background(
            RoundedRectangle(cornerRadius: 8.5, style: .continuous)
                .fill(RuneColors.segmentedTrack)
        )
    }

    private func pasteInputWell(live: IngestParseResult, hasText: Bool, height: CGFloat) -> some View {
        let activeCount = live.candidates.filter(\.isIncluded).count
        let skippedCount = max(0, live.candidates.count - activeCount)

        return VStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                if rawInputText.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Paste prompts or an AI-cleaned block…")
                            .font(.system(size: 13))
                            .foregroundStyle(RuneColors.inkTertiary)
                        Text("Auto-detects Markdown headings, JSON, CSV, and divided notes.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.inkTertiary.opacity(0.72))
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 14)
                    .allowsHitTesting(false)
                }

                TextEditor(text: $rawInputText)
                    .font(.system(size: 12.5, design: .monospaced))
                    .lineSpacing(4.5)
                    .foregroundStyle(RuneColors.inkPrimary)
                    .scrollContentBackground(.hidden)
                    .focused($isPasteEditorFocused)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 10)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            // Integrated detection bar — disclosed only once text is present
            if hasText {
                Rectangle().fill(RuneColors.hairline).frame(height: 1)

                HStack(spacing: 7) {
                    Circle()
                        .fill(activeCount > 0 ? RuneColors.statusOn : RuneColors.statusLimited)
                        .frame(width: 6, height: 6)

                    if activeCount > 0 {
                        Text("\(activeCount) prompt\(activeCount == 1 ? "" : "s") detected")
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.inkPrimary)

                        if skippedCount > 0 {
                            Text("(\(skippedCount) skipped)")
                                .font(.system(size: 11))
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.inkTertiary)
                        }
                    } else {
                        Text("No prompts detected")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(RuneColors.inkSecondary)
                    }

                    Spacer()

                    Menu {
                        ForEach(IngestSplitMode.allCases) { mode in
                            Button {
                                splitMode = mode
                            } label: {
                                if splitMode == mode {
                                    Label(mode.label, systemImage: "checkmark")
                                } else {
                                    Text(mode.label)
                                }
                            }
                        }
                    } label: {
                        Text(splitMode == .auto ? live.detectedFormat : splitMode.label)
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.inkSecondary)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.visible)
                    .fixedSize()
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .fill(RuneColors.hoverFill)
                    )
                    .help("Change format parser")
                }
                .padding(.horizontal, 14)
                .frame(height: 34)
                .background(RuneColors.canvas.opacity(0.45))
                .transition(.opacity)
            }
        }
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(RuneColors.whisperSurface)
        )
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    isDropTargeted
                        ? RuneColors.inkPrimary
                        : (isPasteEditorFocused ? RuneColors.inkPrimary.opacity(0.26) : RuneColors.hairline),
                    lineWidth: isDropTargeted ? 1.5 : 1
                )
        )
        .animation(.easeOut(duration: 0.14), value: isPasteEditorFocused)
        .animation(.easeOut(duration: 0.14), value: isDropTargeted)
        .animation(.easeOut(duration: 0.16), value: hasText)
    }

    private func filesInputWell(height: CGFloat) -> some View {
        let stagedFolders = Set(stagedFileCandidates.map(\.folder).filter { !$0.isEmpty }).count

        return Group {
            if !hasStagedFileContent {
                VStack(spacing: isAIPrepExpanded ? 6 : 10) {
                    Spacer(minLength: 0)

                    if !isAIPrepExpanded {
                        Image(systemName: isDropTargeted ? "arrow.down.doc" : "doc.on.doc")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(isDropTargeted ? RuneColors.inkPrimary : RuneColors.inkSecondary)
                            .scaleEffect(isDropTargeted && !reduceMotion ? 1.08 : 1.0)
                            .animation(springAnimation, value: isDropTargeted)
                    }

                    VStack(spacing: 3) {
                        Text("Drop files or a folder")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(RuneColors.inkPrimary)

                        Text(".md, .txt, .json, .csv, or .runepack — folders and frontmatter are preserved.")
                            .font(.system(size: 12))
                            .foregroundStyle(RuneColors.inkTertiary)
                    }

                    Button("Choose Files…") {
                        pickFilesOrFolders()
                    }
                    .buttonStyle(WizardElevatedButtonStyle())
                    .padding(.top, isAIPrepExpanded ? 2 : 4)

                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(RuneColors.whisperSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isDropTargeted ? RuneColors.inkPrimary : RuneColors.subtleBorder,
                            style: StrokeStyle(lineWidth: isDropTargeted ? 1.5 : 1, dash: [5, 4])
                        )
                )
            } else {
                VStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(stagedFileCandidates.enumerated()), id: \.element.id) { index, item in
                                HStack(spacing: 8) {
                                    Image(systemName: "doc.text")
                                        .font(.system(size: 11))
                                        .foregroundStyle(RuneColors.inkTertiary)

                                    Text(item.title)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(RuneColors.inkPrimary)
                                        .lineLimit(1)

                                    Spacer(minLength: 8)

                                    if !item.folder.isEmpty {
                                        Text(item.folder)
                                            .font(.system(size: 11))
                                            .foregroundStyle(RuneColors.inkTertiary)
                                            .lineLimit(1)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 32)

                                if index < stagedFileCandidates.count - 1 || !stagedPackSkills.isEmpty {
                                    Rectangle()
                                        .fill(RuneColors.hairline)
                                        .frame(height: 0.75)
                                        .padding(.leading, 33)
                                }
                            }

                            ForEach(Array(stagedPackSkills.enumerated()), id: \.offset) { index, skill in
                                let scriptFiles = scriptFilesForPackSkill(skill)
                                HStack(spacing: 8) {
                                    Image(systemName: scriptFiles.isEmpty ? "bolt" : "exclamationmark.triangle.fill")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(scriptFiles.isEmpty ? RuneColors.statusOn : RuneColors.statusLimited)

                                    Text(skill.name)
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundStyle(RuneColors.inkPrimary)
                                        .lineLimit(1)

                                    Spacer(minLength: 8)

                                    if scriptFiles.isEmpty {
                                        Text("Bundled skill")
                                            .font(.system(size: 11))
                                            .foregroundStyle(RuneColors.inkTertiary)
                                    } else {
                                        Text("Includes \(scriptFiles.count) \(scriptFiles.count == 1 ? "script" : "scripts")")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(RuneColors.statusLimited)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .frame(height: 32)

                                if index < stagedPackSkills.count - 1 {
                                    Rectangle()
                                        .fill(RuneColors.hairline)
                                        .frame(height: 0.75)
                                        .padding(.leading, 33)
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                    Rectangle().fill(RuneColors.hairline).frame(height: 1)

                    HStack(spacing: 7) {
                        Circle()
                            .fill(RuneColors.statusOn)
                            .frame(width: 6, height: 6)

                        Text(stagedFilesSummaryLabel(stagedFolders: stagedFolders))
                            .font(.system(size: 11.5, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.inkPrimary)

                        Spacer()

                        Text("Drop more to add")
                            .font(.system(size: 11))
                            .foregroundStyle(RuneColors.inkTertiary)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 34)
                    .background(RuneColors.canvas.opacity(0.45))
                }
                .frame(height: height)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(RuneColors.whisperSurface)
                )
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(
                            isDropTargeted ? RuneColors.inkPrimary : RuneColors.hairline,
                            lineWidth: isDropTargeted ? 1.5 : 1
                        )
                )
            }
        }
        .animation(.easeOut(duration: 0.14), value: isDropTargeted)
    }

    private func stagedFilesSummaryLabel(stagedFolders: Int) -> String {
        var parts: [String] = []
        if !stagedFileCandidates.isEmpty {
            parts.append("\(stagedFileCandidates.count) prompt\(stagedFileCandidates.count == 1 ? "" : "s")")
            if stagedFolders > 0 {
                parts.append("\(stagedFolders) folder\(stagedFolders == 1 ? "" : "s")")
            }
        }
        if !stagedPackSkills.isEmpty {
            parts.append("\(stagedPackSkills.count) skill\(stagedPackSkills.count == 1 ? "" : "s")")
        }
        return parts.joined(separator: " · ") + " staged"
    }

    private func scriptFilesForPackSkill(_ entry: RunePackBundle.SkillEntry) -> [String] {
        guard let decoded = try? PromptPackCodec.decodeSkillFiles(from: entry) else {
            return []
        }
        return SkillSafetyReport.analyze(files: decoded).scriptFiles
    }

    private var bundledSkillScriptPaths: [String] {
        activeBundledSkills.flatMap { entry in
            let slug = entry.slug.isEmpty ? entry.name : entry.slug
            return scriptFilesForPackSkill(entry).map { "\(slug)/\($0)" }
        }
    }

    private func bundledSkillsBanner(skillsOnly: Bool) -> some View {
        let count = activeBundledSkills.count
        let namesPreview = activeBundledSkills.prefix(3).map(\.name).joined(separator: ", ")
        let overflowSuffix = count > 3 ? " +\(count - 3) more" : ""
        let title = skillsOnly
            ? "Install \(count) bundled \(count == 1 ? "skill" : "skills") from pack"
            : "Also install \(count) bundled \(count == 1 ? "skill" : "skills") on import"
        let runtimes = model.detectedRuntimes
        let targetNote = runtimes.isEmpty
            ? "saved to ~/.agents/skills"
            : "saved to ~/.agents/skills and linked to \(runtimes.map(\.displayName).formatted(.list(type: .and)))"
        let scriptPaths = bundledSkillScriptPaths

        return VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    installBundledSkills.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: installBundledSkills ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(installBundledSkills ? RuneColors.inkPrimary : RuneColors.inkTertiary)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Image(systemName: scriptPaths.isEmpty ? "bolt" : "exclamationmark.triangle.fill")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(scriptPaths.isEmpty ? RuneColors.statusOn : RuneColors.statusLimited)
                            Text(title)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(RuneColors.inkPrimary)
                        }

                        Text("\(namesPreview)\(overflowSuffix) · \(targetNote)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.inkTertiary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(.isToggle)

            if !scriptPaths.isEmpty {
                let preview = scriptPaths.prefix(3).joined(separator: ", ")
                let more = scriptPaths.count > 3 ? " +\(scriptPaths.count - 3) more" : ""
                HStack(alignment: .top, spacing: 7) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(RuneColors.statusLimited)
                        .padding(.top, 1.5)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Includes \(scriptPaths.count) executable \(scriptPaths.count == 1 ? "script" : "scripts") — inspect before enabling in AI apps")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(RuneColors.inkPrimary)
                        Text("\(preview)\(more)")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(RuneColors.inkSecondary)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 4)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(RuneColors.statusLimited.opacity(0.11))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(RuneColors.statusLimited.opacity(0.28), lineWidth: 0.75)
                        )
                )
            }
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(RuneColors.whisperSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(scriptPaths.isEmpty ? RuneColors.hairline : RuneColors.statusLimited.opacity(0.35), lineWidth: 0.75)
        )
    }

    // MARK: - Progressive Disclosure: AI Formatter Helper

    private func aiPrepareDisclosureCard(scrollProxy: ScrollViewProxy) -> some View {
        let promptText = BulkIngestParser.formatterPrompt(
            convertPlaceholdersToVariables: convertPlaceholders,
            extractSources: extractSources
        )

        return VStack(alignment: .leading, spacing: 0) {
            // Level 0: Always calm, single-row entry with instant 1-click Copy
            HStack(spacing: 11) {
                Button {
                    withAnimation(springAnimation) {
                        isAIPrepExpanded.toggle()
                        if !isAIPrepExpanded {
                            showFormatterPreview = false
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        chatAssistantLogoStack

                        VStack(alignment: .leading, spacing: 1.5) {
                            Text("Messy notes or bookmarks?")
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(RuneColors.inkPrimary)
                            Text("Copy a formatter prompt")
                                .font(.system(size: 11.5))
                                .foregroundStyle(RuneColors.inkTertiary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 6)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                // Direct 1-click Copy (secondary tonal pill — never competes with footer CTA)
                Button {
                    copyFormatterPrompt(promptText)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: copiedFormatterPrompt ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10.5, weight: .medium))
                        Text(copiedFormatterPrompt ? "Copied" : "Copy Prompt")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(copiedFormatterPrompt ? RuneColors.statusOn : RuneColors.inkPrimary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5.5)
                    .background(
                        RoundedRectangle(cornerRadius: 15, style: .circular)
                            .fill(copiedFormatterPrompt ? RuneColors.statusOn.opacity(0.12) : RuneColors.whisperSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 15, style: .circular)
                            .strokeBorder(
                                copiedFormatterPrompt ? RuneColors.statusOn.opacity(0.32) : RuneColors.subtleBorder,
                                lineWidth: 0.75
                            )
                    )
                }
                .buttonStyle(WizardPressOnlyStyle())
                .animation(.easeOut(duration: 0.16), value: copiedFormatterPrompt)

                Button {
                    withAnimation(springAnimation) {
                        isAIPrepExpanded.toggle()
                        if !isAIPrepExpanded {
                            showFormatterPreview = false
                        }
                    }
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(RuneColors.inkTertiary)
                        .rotationEffect(.degrees(isAIPrepExpanded ? 180 : 0))
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(WizardQuietButtonStyle(horizontalPadding: 0, verticalPadding: 0))
                .accessibilityLabel(isAIPrepExpanded ? "Hide formatter options" : "Show formatter options")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)

            // Level 1 Disclosure: Compact sequence + monochrome options + Level 2 preview toggle.
            // The options stay put and the clipped container grows over them, so nothing is drawn
            // over the header row or outside the card while it opens.
            VStack(alignment: .leading, spacing: 0) {
                if isAIPrepExpanded {
                    VStack(alignment: .leading, spacing: 0) {
                        VStack(alignment: .leading, spacing: 11) {
                            // Quiet 3-beat inline whisper guide
                            HStack(spacing: 8) {
                                inlineStepNote(number: "1", text: "Copy prompt")
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(RuneColors.inkTertiary.opacity(0.55))
                                inlineStepNote(number: "2", text: "Paste with raw notes in AI")
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 8.5, weight: .semibold))
                                    .foregroundStyle(RuneColors.inkTertiary.opacity(0.55))
                                inlineStepNote(number: "3", text: "Paste reply above")
                            }

                            // Monochrome toggle options
                            VStack(spacing: 7) {
                                formatterOptionRow(
                                    title: "Convert placeholders to variables",
                                    detail: "[topic] → {{topic}}",
                                    isMonospacedDetail: true,
                                    isOn: $convertPlaceholders
                                )

                                formatterOptionRow(
                                    title: "Extract Source: links to frontmatter",
                                    detail: "Keeps copied body clean",
                                    isMonospacedDetail: false,
                                    isOn: $extractSources
                                )
                            }

                            // Level 2 Disclosure: Inspect template text
                            VStack(alignment: .leading, spacing: 0) {
                                Button {
                                    let willShow = !showFormatterPreview
                                    withAnimation(springAnimation) {
                                        showFormatterPreview = willShow
                                    }
                                    if willShow {
                                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                                            withAnimation(springAnimation) {
                                                scrollProxy.scrollTo("formatter-preview", anchor: .bottom)
                                            }
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "chevron.right")
                                            .font(.system(size: 9, weight: .semibold))
                                            .foregroundStyle(RuneColors.inkTertiary)
                                            .rotationEffect(.degrees(showFormatterPreview ? 90 : 0))
                                        Text(showFormatterPreview ? "Hide prompt template" : "Inspect prompt template")
                                            .font(.system(size: 11.5, weight: .medium))
                                            .foregroundStyle(RuneColors.inkSecondary)
                                    }
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                VStack(spacing: 0) {
                                    if showFormatterPreview {
                                        ScrollView {
                                            Text(promptText)
                                                .font(.system(size: 11, design: .monospaced))
                                                .lineSpacing(4)
                                                .foregroundStyle(RuneColors.inkSecondary)
                                                .textSelection(.enabled)
                                                .frame(maxWidth: .infinity, alignment: .leading)
                                                .padding(12)
                                        }
                                        .frame(height: 152)
                                        .background(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .fill(RuneColors.codeBlockSurface)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(RuneColors.hairline, lineWidth: 0.75)
                                        )
                                        .padding(.top, 8)
                                        .id("formatter-preview")
                                        .transition(.opacity)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .top)
                                .clipped()
                            }
                            .padding(.top, 2)
                        }
                        .padding(.horizontal, 14)
                        .padding(.top, 3)
                        .padding(.bottom, 13)
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .clipped()
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(RuneColors.canvas)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(isAIPrepExpanded ? RuneColors.subtleBorder : RuneColors.hairline, lineWidth: 0.75)
        )
        // The input well above resizes in the same animation. Grouping makes rows inserted mid-move
        // travel with the card instead of appearing at their final position ahead of it.
        .geometryGroup()
    }

    /// The chat assistants the formatter prompt is written for, as an overlapping stack of their marks.
    private var chatAssistantLogoStack: some View {
        // Codex carries the OpenAI mark, which is also ChatGPT's
        let runtimes: [AgentRuntime] = [.claude, .codex, .gemini]

        return HStack(spacing: -7) {
            ForEach(Array(runtimes.enumerated()), id: \.offset) { index, runtime in
                RuntimeIconView(runtime: runtime, size: 12)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(RuneColors.raised))
                    .overlay(Circle().strokeBorder(RuneColors.subtleBorder, lineWidth: 0.75))
                    // A ring in the card's own colour separates each mark from the one beneath it
                    .padding(1.5)
                    .background(Circle().fill(RuneColors.canvas))
                    .zIndex(Double(runtimes.count - index))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Works with Claude, ChatGPT and Gemini")
        .help("Works with Claude, ChatGPT and Gemini")
    }

    private func inlineStepNote(number: String, text: String) -> some View {
        HStack(spacing: 4) {
            Text(number)
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(RuneColors.inkTertiary)
            Text(text)
                .font(.system(size: 11.5))
                .foregroundStyle(RuneColors.inkSecondary)
                .lineLimit(1)
        }
    }

    private func formatterOptionRow(
        title: String,
        detail: String,
        isMonospacedDetail: Bool,
        isOn: Binding<Bool>
    ) -> some View {
        Button {
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.24, dampingFraction: 1.0)) {
                isOn.wrappedValue.toggle()
            }
        } label: {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 12))
                    .foregroundStyle(RuneColors.inkPrimary)

                Text(detail)
                    .font(isMonospacedDetail ? .system(size: 11, design: .monospaced) : .system(size: 11))
                    .foregroundStyle(RuneColors.inkTertiary)

                Spacer(minLength: 8)

                RuneMiniSwitch(isOn: isOn.wrappedValue)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isToggle)
    }

    // MARK: - Step 2: Review & Inline Edit (Serene Apple Inspector)

    private var reviewStepView: some View {
        VStack(spacing: 0) {
            if !activeBundledSkills.isEmpty {
                bundledSkillsBanner(skillsOnly: false)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RuneColors.canvas)

                Rectangle().fill(RuneColors.hairline).frame(height: 1)
            }

            HStack(spacing: 0) {
                // Left: Crisp Index Rail
                VStack(spacing: 0) {
                    HStack(spacing: 6) {
                        Text("\(includedCount) of \(editableCandidates.count)")
                            .font(.system(size: 11.5, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.inkPrimary)

                        Text("selected")
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.inkTertiary)

                        Spacer(minLength: 6)

                        let allIncluded = includedCount == editableCandidates.count && !editableCandidates.isEmpty
                        Button(allIncluded ? "Deselect All" : "Select All") {
                            setAllIncluded(!allIncluded)
                        }
                        .buttonStyle(WizardQuietButtonStyle(horizontalPadding: 7, verticalPadding: 3, fontSize: 11))
                        .padding(.trailing, -7)
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 38)

                    Rectangle().fill(RuneColors.hairline).frame(height: 1)

                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach($editableCandidates) { $item in
                                ReviewCandidateRow(
                                    item: $item,
                                    effectiveFolder: effectiveFolder(for: item),
                                    isSelected: selectedCandidateID == item.id,
                                    onSelect: {
                                        selectedCandidateID = item.id
                                    }
                                )
                            }
                        }
                        .padding(8)
                    }
                }
                .frame(width: 260)
                .background(RuneColors.listColumn)

                Rectangle().fill(RuneColors.hairline).frame(width: 1)

                // Right: Paper-Clean Document Inspector
                if let idx = editableCandidates.firstIndex(where: { $0.id == selectedCandidateID }) {
                    candidateInspector(binding: $editableCandidates[idx])
                } else {
                    VStack(spacing: 6) {
                        Text("Select a prompt to inspect or edit")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RuneColors.inkSecondary)
                        Text("Changes apply before saving to \(model.vaultDisplayName).")
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.inkTertiary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RuneColors.canvas)
                }
            }
        }
    }

    private func candidateInspector(binding: Binding<IngestCandidate>) -> some View {
        let item = binding.wrappedValue
        let showsSourceRow = !item.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || disclosedSourceIDs.contains(item.id)

        let tagsBinding = Binding<String>(
            get: { tagsDraftByID[item.id] ?? item.tags.joined(separator: ", ") },
            set: { newVal in
                tagsDraftByID[item.id] = newVal
                binding.tags.wrappedValue = newVal
                    .split(separator: ",")
                    .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
                    .filter { !$0.isEmpty }
            }
        )

        return VStack(alignment: .leading, spacing: 0) {
            // Document Title + Quiet Inline Metadata
            VStack(alignment: .leading, spacing: 11) {
                TextField("Untitled Prompt", text: binding.title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 19, weight: .semibold))
                    .tracking(-0.35)
                    .foregroundStyle(RuneColors.inkPrimary)

                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        // Folder token
                        HStack(spacing: 5) {
                            Image(systemName: "folder")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(RuneColors.inkTertiary)
                            TextField(
                                defaultFolder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Vault root" : defaultFolder,
                                text: binding.folder
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12))
                            .foregroundStyle(RuneColors.inkPrimary)
                            .frame(minWidth: 56, idealWidth: 96, maxWidth: 136)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(RuneColors.whisperSurface)
                        )

                        // Tags token
                        HStack(spacing: 5) {
                            Image(systemName: "number")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(RuneColors.inkTertiary)
                            TextField("Add tags…", text: tagsBinding)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12))
                                .foregroundStyle(RuneColors.inkPrimary)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(RuneColors.whisperSurface)
                        )

                        if !showsSourceRow {
                            Button {
                                withAnimation(springAnimation) {
                                    _ = disclosedSourceIDs.insert(item.id)
                                }
                            } label: {
                                HStack(spacing: 3.5) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 9.5, weight: .semibold))
                                    Text("Source")
                                }
                            }
                            .buttonStyle(WizardQuietButtonStyle(horizontalPadding: 8, verticalPadding: 5, fontSize: 11.5))
                            .help("Add author or reference URL to frontmatter")
                        }
                    }

                    // Disclosed Source / Attribution row
                    if showsSourceRow {
                        HStack(spacing: 6) {
                            Image(systemName: "link")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(RuneColors.inkTertiary)

                            TextField("Author or reference URL", text: binding.source)
                                .textFieldStyle(.plain)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(RuneColors.inkSecondary)

                            if item.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Button {
                                    withAnimation(springAnimation) {
                                        _ = disclosedSourceIDs.remove(item.id)
                                    }
                                } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 9, weight: .semibold))
                                        .foregroundStyle(RuneColors.inkTertiary)
                                }
                                .buttonStyle(.plain)
                                .help("Hide source field")
                            }
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(RuneColors.whisperSurface)
                        )
                        .help("Stored in YAML frontmatter and excluded when copying the prompt.")
                        .transition(.opacity)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)

            Rectangle()
                .fill(RuneColors.hairline)
                .frame(height: 1)
                .padding(.horizontal, 24)

            // Full-height, borderless paper writing surface
            ZStack(alignment: .bottomTrailing) {
                TextEditor(text: binding.body)
                    .font(.system(size: 13))
                    .lineSpacing(5)
                    .foregroundStyle(RuneColors.inkPrimary)
                    .scrollContentBackground(.hidden)
                    .padding(.horizontal, 19)
                    .padding(.top, 14)
                    .padding(.bottom, item.variableCount > 0 ? 38 : 16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if item.variableCount > 0 {
                    HStack(spacing: 4.5) {
                        Text("{{}}")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(RuneColors.inkTertiary)
                        Text("\(item.variableCount) variable\(item.variableCount == 1 ? "" : "s")")
                            .font(.system(size: 11, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.inkSecondary)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .circular)
                            .fill(RuneColors.whisperSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .circular)
                            .strokeBorder(RuneColors.hairline, lineWidth: 0.75)
                    )
                    .padding(.trailing, 20)
                    .padding(.bottom, 12)
                    .allowsHitTesting(false)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RuneColors.canvas)
    }

    // MARK: - Batch Defaults Popover (Progressive Disclosure)

    private var batchDefaultsPopover: some View {
        let suggestedFolders: [String] = {
            var list = model.allFolderPaths
            if !list.contains(where: { $0.caseInsensitiveCompare("Inbox") == .orderedSame }) {
                list.insert("Inbox", at: 0)
            }
            return list
        }()

        return VStack(alignment: .leading, spacing: 14) {
            Text("Import Defaults")
                .font(.system(size: 13, weight: .semibold))
                .tracking(-0.15)
                .foregroundStyle(RuneColors.inkPrimary)

            VStack(alignment: .leading, spacing: 6) {
                Text("Fallback folder")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(RuneColors.inkSecondary)

                TextField("Vault root", text: $defaultFolder)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(RuneColors.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .fill(RuneColors.whisperSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .strokeBorder(RuneColors.hairline, lineWidth: 0.75)
                    )

                if !suggestedFolders.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            ForEach(suggestedFolders.prefix(6), id: \.self) { folder in
                                let isActive = defaultFolder.trimmingCharacters(in: .whitespacesAndNewlines)
                                    .caseInsensitiveCompare(folder) == .orderedSame
                                Button(folder) {
                                    defaultFolder = folder
                                }
                                .buttonStyle(.plain)
                                .font(.system(size: 11, weight: isActive ? .semibold : .regular))
                                .foregroundStyle(isActive ? RuneColors.inkPrimary : RuneColors.inkSecondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3.5)
                                .background(
                                    Capsule()
                                        .fill(isActive ? RuneColors.selectionFill : RuneColors.whisperSurface)
                                )
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Shared tags")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(RuneColors.inkSecondary)

                TextField("Optional, comma-separated", text: $sharedTagsText)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .foregroundStyle(RuneColors.inkPrimary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6.5)
                    .background(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .fill(RuneColors.whisperSurface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7.5, style: .continuous)
                            .strokeBorder(RuneColors.hairline, lineWidth: 0.75)
                    )
            }

            Text("Fallback folder applies only to prompts without a folder. Shared tags merge into every selected prompt.")
                .font(.system(size: 11))
                .lineSpacing(2.5)
                .foregroundStyle(RuneColors.inkTertiary)
        }
        .padding(16)
        .frame(width: 276)
        .background(RuneColors.canvas)
    }

    // MARK: - Unified Footer Chrome

    private var wizardFooter: some View {
        HStack(spacing: 10) {
            if step == .add {
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(WizardQuietButtonStyle())
                .padding(.leading, -11)
                .keyboardShortcut(.cancelAction)

                Spacer()

                let live = liveInputParse
                let readyCount = live.candidates.filter(\.isIncluded).count
                let hasAnyPrompts = !live.candidates.isEmpty
                let isSkillsOnlyPack = !hasAnyPrompts && !activeBundledSkills.isEmpty

                if isSkillsOnlyPack {
                    Button {
                        commitSkillsOnlyImport()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "bolt")
                                .font(.system(size: 10.5, weight: .semibold))
                            Text("Install \(activeBundledSkills.count) Skill\(activeBundledSkills.count == 1 ? "" : "s")")
                                .monospacedDigit()
                        }
                    }
                    .buttonStyle(WizardPrimaryPillStyle())
                    .disabled(!willInstallBundledSkills)
                    .keyboardShortcut(.return, modifiers: .command)
                } else {
                    Button {
                        proceedToReview()
                    } label: {
                        HStack(spacing: 6) {
                            Text(hasAnyPrompts ? "Review \(readyCount) Prompt\(readyCount == 1 ? "" : "s")" : "Continue")
                                .monospacedDigit()
                            Image(systemName: "arrow.right")
                                .font(.system(size: 10.5, weight: .semibold))
                        }
                    }
                    .buttonStyle(WizardPrimaryPillStyle())
                    .disabled(!hasAnyPrompts)
                    .keyboardShortcut(.return, modifiers: .command)
                }
            } else {
                Button {
                    navigate(to: .add)
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 10, weight: .semibold))
                        Text("Back")
                    }
                }
                .buttonStyle(WizardQuietButtonStyle())
                .padding(.leading, -11)

                if let summary = reviewFooterSummaryLabel {
                    Text(summary)
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.inkTertiary)
                        .padding(.leading, 4)
                }

                Spacer()

                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(WizardQuietButtonStyle())
                .keyboardShortcut(.cancelAction)

                Button {
                    commitReviewImport()
                } label: {
                    Text(reviewImportButtonTitle)
                        .monospacedDigit()
                }
                .buttonStyle(WizardPrimaryPillStyle())
                .disabled(includedCount == 0 && !willInstallBundledSkills)
                .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .padding(.horizontal, 22)
        .frame(height: 54)
        .background(RuneColors.canvas)
    }

    // MARK: - Navigation & Helpers

    private func navigate(to target: WizardStep) {
        navigatingForward = target.rawValue >= step.rawValue
        withAnimation(springAnimation) {
            step = target
        }
    }

    private func proceedToReview() {
        let fingerprint = currentInputFingerprint
        if fingerprint == lastParsedFingerprint && !editableCandidates.isEmpty {
            navigate(to: .review)
            return
        }

        let result = liveInputParse
        guard !result.candidates.isEmpty else { return }

        editableCandidates = result.candidates
        tagsDraftByID = [:]
        selectedCandidateID = result.candidates.first(where: \.isIncluded)?.id ?? result.candidates.first?.id
        disclosedSourceIDs = []
        lastParsedFingerprint = fingerprint
        navigate(to: .review)
    }

    private func effectiveFolder(for item: IngestCandidate) -> String {
        let trimmed = item.folder.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        return defaultFolder.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func setAllIncluded(_ included: Bool) {
        for idx in editableCandidates.indices {
            editableCandidates[idx].isIncluded = included
        }
    }

    private func pasteFromClipboard() {
        if let clip = NSPasteboard.general.string(forType: .string) {
            rawInputText = clip
        }
    }

    private func copyFormatterPrompt(_ promptText: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(promptText, forType: .string)

        copyFeedbackTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) {
            copiedFormatterPrompt = true
        }
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                copiedFormatterPrompt = false
            }
        }
    }

    private func pickFilesOrFolders() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Add to Import"
        if panel.runModal() == .OK {
            mergeStagedFiles(from: panel.urls)
        }
    }

    private func handleDroppedProviders(_ providers: [NSItemProvider]) {
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await loadFileURL(from: provider) {
                    urls.append(url)
                }
            }
            guard !urls.isEmpty else { return }
            await MainActor.run {
                withAnimation(springAnimation) {
                    inputTab = .files
                    mergeStagedFiles(from: urls)
                }
            }
        }
    }

    private var reviewFooterSummaryLabel: String? {
        var parts: [String] = []
        if includedCount > 0 {
            parts.append("\(includedCount) prompt\(includedCount == 1 ? "" : "s")")
            if uniqueFolderCount > 0 {
                parts.append("\(uniqueFolderCount) folder\(uniqueFolderCount == 1 ? "" : "s")")
            }
        }
        if willInstallBundledSkills {
            let count = activeBundledSkills.count
            parts.append("\(count) skill\(count == 1 ? "" : "s")")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var reviewImportButtonTitle: String {
        let skillCount = activeBundledSkills.count
        if includedCount > 0 && willInstallBundledSkills {
            return "Import \(includedCount) Prompt\(includedCount == 1 ? "" : "s") & \(skillCount) Skill\(skillCount == 1 ? "" : "s")"
        } else if willInstallBundledSkills {
            return "Install \(skillCount) Skill\(skillCount == 1 ? "" : "s")"
        }
        return "Import \(includedCount) Prompt\(includedCount == 1 ? "" : "s")"
    }

    private func commitSkillsOnlyImport() {
        guard willInstallBundledSkills else { return }
        if model.installSkillEntriesFromPack(activeBundledSkills) {
            model.showBulkIngestSheet = false
        }
    }

    private func commitReviewImport() {
        let shouldInstallSkills = willInstallBundledSkills
        let skillCount = activeBundledSkills.count
        let promptCount = includedCount

        var promptsOK = true
        if promptCount > 0 {
            promptsOK = model.ingestPrompts(
                editableCandidates,
                defaultFolder: defaultFolder.trimmingCharacters(in: .whitespacesAndNewlines),
                sharedTags: parsedSharedTags
            )
        }
        var skillsOK = true
        if shouldInstallSkills {
            skillsOK = model.installSkillEntriesFromPack(activeBundledSkills)
        }
        guard promptsOK && skillsOK else { return }
        if promptCount > 0 && shouldInstallSkills {
            model.showToast(
                "Imported \(promptCount) \(promptCount == 1 ? "prompt" : "prompts") & \(skillCount) \(skillCount == 1 ? "skill" : "skills")"
            )
        }
        model.showBulkIngestSheet = false
    }

    private func mergeStagedFiles(from urls: [URL]) {
        if stagedSetupBundle == nil, let setupBundle = Self.extractFirstSetupBundle(from: urls) {
            stagedSetupBundle = setupBundle
            return
        }

        let parsed = BulkIngestParser.parseFiles(at: urls)
        if !parsed.isEmpty {
            let existingIDs = Set(stagedFileCandidates.map(\.id))
            let fresh = parsed.filter { !existingIDs.contains($0.id) }
            stagedFileCandidates.append(contentsOf: fresh)
        }

        let extractedSkills = Self.extractSkills(from: urls)
        if !extractedSkills.isEmpty {
            let existingKeys = Set(stagedPackSkills.map { ($0.slug.isEmpty ? $0.name : $0.slug).lowercased() })
            let freshSkills = extractedSkills.filter { entry in
                let key = (entry.slug.isEmpty ? entry.name : entry.slug).lowercased()
                return !existingKeys.contains(key)
            }
            stagedPackSkills.append(contentsOf: freshSkills)
        }
    }

    private static func extractSkills(from urls: [URL]) -> [RunePackBundle.SkillEntry] {
        let fm = FileManager.default
        var entries: [RunePackBundle.SkillEntry] = []
        var seenKeys = Set<String>()

        func collect(from fileURL: URL) {
            for entry in BulkIngestParser.extractSkillsFromRunePack(at: fileURL) {
                let key = (entry.slug.isEmpty ? entry.name : entry.slug).lowercased()
                if seenKeys.insert(key).inserted {
                    entries.append(entry)
                }
            }
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for case let child as URL in enumerator {
                        var childIsDir: ObjCBool = false
                        if fm.fileExists(atPath: child.path, isDirectory: &childIsDir), !childIsDir.boolValue {
                            collect(from: child)
                        }
                    }
                }
            } else {
                collect(from: url)
            }
        }
        return entries
    }

    private static func extractFirstSetupBundle(from urls: [URL]) -> RunePackBundle? {
        let fm = FileManager.default
        func inspect(_ fileURL: URL) -> RunePackBundle? {
            let ext = fileURL.pathExtension.lowercased()
            guard ext == RunePackBundle.fileExtension || ext == "json",
                  let data = try? Data(contentsOf: fileURL),
                  let bundle = try? PromptPackCodec.decode(data),
                  SetupBundleBuilder.isSetupBundle(bundle) else {
                return nil
            }
            return bundle
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for case let child as URL in enumerator {
                        var childIsDir: ObjCBool = false
                        if fm.fileExists(atPath: child.path, isDirectory: &childIsDir),
                           !childIsDir.boolValue,
                           let found = inspect(child) {
                            return found
                        }
                    }
                }
            } else if let found = inspect(url) {
                return found
            }
        }
        return nil
    }

    private func loadFileURL(from provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    continuation.resume(returning: url)
                } else if let url = item as? URL {
                    continuation.resume(returning: url)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - Review Candidate Row

private struct ReviewCandidateRow: View {
    @Binding var item: IngestCandidate
    let effectiveFolder: String
    let isSelected: Bool
    let onSelect: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Button {
                item.isIncluded.toggle()
            } label: {
                Image(systemName: item.isIncluded ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 13.5))
                    .foregroundStyle(item.isIncluded ? RuneColors.inkPrimary : RuneColors.inkTertiary.opacity(0.55))
                    .padding(.top, 1.5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isIncluded ? "Exclude \(item.title)" : "Include \(item.title)")

            Button(action: onSelect) {
                VStack(alignment: .leading, spacing: 2.5) {
                    Text(item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Untitled Prompt" : item.title)
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(RuneColors.inkPrimary)
                        .lineLimit(1)

                    HStack(spacing: 4.5) {
                        Text(effectiveFolder.isEmpty ? "Vault" : effectiveFolder)
                            .font(.system(size: 11))
                            .foregroundStyle(RuneColors.inkSecondary)
                            .lineLimit(1)

                        if item.variableCount > 0 {
                            Text("·")
                                .font(.system(size: 11))
                                .foregroundStyle(RuneColors.inkTertiary.opacity(0.6))
                            Text("\(item.variableCount)v")
                                .font(.system(size: 10.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.inkTertiary)
                        }

                        if !item.source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Image(systemName: "link")
                                .font(.system(size: 9, weight: .medium))
                                .foregroundStyle(RuneColors.inkTertiary)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(isSelected ? RuneColors.selectionFill : (isHovered ? RuneColors.hoverFill : .clear))
        )
        .opacity(item.isIncluded ? 1.0 : 0.45)
        .onHover { hovering in
            isHovered = hovering
        }
    }
}

// MARK: - Unified Wizard Button Styles

private struct SubtleSlideModifier: ViewModifier {
    let offsetX: CGFloat
    let opacity: Double

    func body(content: Content) -> some View {
        content
            .offset(x: offsetX)
            .opacity(opacity)
    }
}

private struct WizardPrimaryPillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shouldScale = isEnabled && configuration.isPressed && !reduceMotion

        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isEnabled ? RuneColors.primaryActionFg : RuneColors.inkTertiary.opacity(0.62))
            .padding(.horizontal, 16)
            .padding(.vertical, 7.5)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .circular)
                    .fill(
                        isEnabled
                            ? RuneColors.primaryActionBg.opacity(isHovered ? 0.86 : 1.0)
                            : RuneColors.whisperSurface
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .circular)
                    .strokeBorder(isEnabled ? .clear : RuneColors.hairline, lineWidth: 0.75)
            )
            .scaleEffect(shouldScale ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.1), value: shouldScale)
            .onHover { isHovered = $0 }
    }
}

private struct WizardQuietButtonStyle: ButtonStyle {
    var horizontalPadding: CGFloat = 11
    var verticalPadding: CGFloat = 6
    var fontSize: CGFloat = 12

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shouldScale = isEnabled && configuration.isPressed && !reduceMotion

        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(isHovered && isEnabled ? RuneColors.inkPrimary : RuneColors.inkSecondary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                Capsule()
                    .fill(
                        configuration.isPressed && isEnabled
                            ? RuneColors.selectionFill
                            : (isHovered && isEnabled ? RuneColors.hoverFill : .clear)
                    )
            )
            .opacity(isEnabled ? 1.0 : 0.4)
            .scaleEffect(shouldScale ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.1), value: shouldScale)
            .onHover { isHovered = $0 }
    }
}

private struct WizardTonalPillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shouldScale = isEnabled && configuration.isPressed && !reduceMotion

        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 15, style: .circular)
                    .fill(
                        configuration.isPressed && isEnabled
                            ? RuneColors.selectionFill
                            : (isHovered && isEnabled ? RuneColors.selectionFill.opacity(0.75) : RuneColors.whisperSurface)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 15, style: .circular)
                    .strokeBorder(isHovered ? RuneColors.subtleBorder : RuneColors.hairline, lineWidth: 0.75)
            )
            .scaleEffect(shouldScale ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.1), value: shouldScale)
            .onHover { isHovered = $0 }
    }
}

private struct WizardElevatedButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shouldScale = isEnabled && configuration.isPressed && !reduceMotion

        configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(RuneColors.inkPrimary)
            .padding(.horizontal, 15)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .circular)
                    .fill(RuneColors.cardSurface)
                    .shadow(color: .black.opacity(isHovered ? 0.08 : 0.05), radius: isHovered ? 5 : 2.5, x: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .circular)
                    .strokeBorder(isHovered ? RuneColors.subtleBorder : RuneColors.hairline, lineWidth: 0.75)
            )
            .scaleEffect(shouldScale ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.1), value: shouldScale)
            .onHover { isHovered = $0 }
    }
}

private struct WizardPressOnlyStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let shouldScale = isEnabled && configuration.isPressed && !reduceMotion

        configuration.label
            .scaleEffect(shouldScale ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.1), value: shouldScale)
    }
}
