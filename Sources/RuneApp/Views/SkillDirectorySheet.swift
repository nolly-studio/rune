import SwiftUI
import AppKit
import RuneCore

/// Pure-Swift `skills.sh` directory browser, direct repository fetcher, safety inspector, and installer.
struct SkillDirectorySheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum PreviewTab: String, CaseIterable, Identifiable {
        case instructions = "Instructions"
        case files = "Files"
        var id: String { rawValue }
    }

    @FocusState private var isSearchFocused: Bool

    @State private var query: String = ""
    @State private var results: [RegistrySkillSummary] = SkillsRegistryService.curatedFallbackSkills
    @State private var isSearching: Bool = false
    @State private var searchError: String? = nil

    @State private var selectedSummaryID: String? = nil
    @State private var stagedBatch: [StagedSkillInstall] = []
    @State private var selectedStagedSlug: String? = nil
    @State private var isStaging: Bool = false
    @State private var stagingError: SkillRegistryError? = nil
    @State private var lastAttemptedDirectInput: String? = nil

    @State private var selectedRuntimes: Set<AgentRuntime> = [.claude]
    @State private var previewTab: PreviewTab = .instructions
    @State private var expandedStagedFilePath: String? = nil
    @State private var justInstalledSlugs: Set<String> = []
    @State private var copiedCLI: Bool = false

    @State private var searchTask: Task<Void, Never>? = nil
    @State private var stageTask: Task<Void, Never>? = nil
    @State private var copyResetTask: Task<Void, Never>? = nil

    private var trimmedQuery: String {
        query.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var looksLikeDirectSource: Bool {
        let q = trimmedQuery
        guard !q.isEmpty else { return false }
        let lower = q.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") ||
            lower.hasPrefix("git@") || lower.hasPrefix("ssh://") ||
            lower.hasPrefix("git://") || lower.hasPrefix("npx skills ") ||
            lower.hasPrefix("skills.sh/") || lower.hasPrefix("github.com/") {
            return true
        }
        if !q.contains(" ") && (q.contains("/") || q.contains(":")) {
            return true
        }
        return false
    }

    private var activeStaged: StagedSkillInstall? {
        if let slug = selectedStagedSlug,
           let match = stagedBatch.first(where: { $0.slug == slug }) {
            return match
        }
        return stagedBatch.first
    }

    private var orderedSelectedRuntimes: [AgentRuntime] {
        AgentRuntime.allCases.filter { selectedRuntimes.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(RuneColors.line).frame(height: 1)

            HStack(spacing: 0) {
                browserColumn
                    .frame(width: 320)

                Rectangle().fill(RuneColors.line).frame(width: 1)

                previewColumn
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 860, height: 600)
        .background(RuneColors.paper)
        .onAppear {
            DispatchQueue.main.async {
                isSearchFocused = true
            }
            scheduleSearch(for: "")
        }
        .onChange(of: query) { _, newValue in
            let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
            if !looksLikeDirectSource {
                scheduleSearch(for: trimmed)
            }
        }
        .onDisappear {
            searchTask?.cancel()
            stageTask?.cancel()
            copyResetTask?.cancel()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Browse skills.sh")
                    .font(RuneType.display(24))
                    .tracking(-0.35)
                    .foregroundStyle(RuneColors.ink)
                Text("Search community skills or paste a GitHub repo or skills.sh link. Every file is inspected before install.")
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink3)
            }

            Spacer(minLength: 12)

            Button {
                dismiss()
                Task { @MainActor in
                    try? await Task.sleep(for: .milliseconds(150))
                    model.openSkillBuilder()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("Create manually")
                }
            }
            .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 11))

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 28))
            .keyboardShortcut(.cancelAction)
            .help("Close")
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    // MARK: - Left Column: Search & Directory List

    private var browserColumn: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Search / direct source input
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: looksLikeDirectSource ? "link" : "magnifyingglass")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink3)

                    TextField(
                        "",
                        text: $query,
                        prompt: Text("Search skills or paste owner/repo…").foregroundStyle(RuneColors.ink4)
                    )
                    .textFieldStyle(.plain)
                    .font(.system(size: 13.5))
                    .foregroundStyle(RuneColors.ink)
                    .focused($isSearchFocused)
                    .onSubmit {
                        if looksLikeDirectSource {
                            stageDirectInput(trimmedQuery)
                        } else {
                            scheduleSearch(for: trimmedQuery, immediate: true)
                        }
                    }

                    if !query.isEmpty {
                        Button {
                            query = ""
                            searchError = nil
                            scheduleSearch(for: "", immediate: true)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .buttonStyle(RuneGhostIconButtonStyle(size: 22))
                        .help("Clear")
                    }
                }
                .padding(.horizontal, 11)
                .frame(height: 36)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(RuneColors.raised)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isSearchFocused ? RuneColors.ink.opacity(0.32) : RuneColors.line, lineWidth: 1)
                        )
                )

                if looksLikeDirectSource {
                    Button {
                        stageDirectInput(trimmedQuery)
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "arrow.down.circle.fill")
                                .font(.system(size: 13))
                            Text("Preview “\(trimmedQuery)”")
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer(minLength: 0)
                            Text("↵")
                                .font(RuneType.caption)
                                .opacity(0.75)
                        }
                    }
                    .buttonStyle(RuneCTAButtonStyle(height: 32, horizontalPadding: 11, cornerRadius: 9, fontSize: 12.5))
                }
            }
            .padding(14)

            Rectangle().fill(RuneColors.line).frame(height: 1)

            // Section header
            HStack {
                Text(trimmedQuery.isEmpty ? "Popular skills" : "Directory results")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                Spacer()
                if isSearching {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)

            // Results list
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 4) {
                    if let searchError {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 6) {
                                Image(systemName: "wifi.exclamationmark")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(RuneColors.statusLimited)
                                Text("Search unavailable")
                                    .font(.system(size: 13, weight: .medium))
                                    .foregroundStyle(RuneColors.ink)
                                Spacer()
                                Button("Retry") {
                                    scheduleSearch(for: query, immediate: true)
                                }
                                .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 4, fontSize: 11.5))
                            }
                            Text(searchError)
                                .font(RuneType.caption)
                                .foregroundStyle(RuneColors.ink3)
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(RuneColors.statusLimited.opacity(0.08))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(RuneColors.statusLimited.opacity(0.24), lineWidth: 1)
                                )
                        )
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }

                    if results.isEmpty && !isSearching && searchError == nil {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("No matching skills")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(RuneColors.ink)
                            Text("Try another keyword or paste a GitHub repository like owner/repo.")
                                .font(RuneType.caption)
                                .foregroundStyle(RuneColors.ink3)
                        }
                        .padding(14)
                    } else if !results.isEmpty {
                        ForEach(results) { item in
                            let installed = isAlreadyInstalled(slug: item.skillId)
                            DirectorySkillRow(
                                summary: item,
                                isSelected: selectedSummaryID == item.id,
                                isInstalled: installed
                            ) {
                                stageSummary(item)
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 16)
            }
            .hideScrollEdgeEffectOnTahoe()
        }
        .background(RuneColors.rail.opacity(0.55))
    }

    // MARK: - Right Column: Preview & Safety Pane

    @ViewBuilder
    private var previewColumn: some View {
        if isStaging {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                Text("Fetching skill files and checking safety…")
                    .font(RuneType.label)
                    .foregroundStyle(RuneColors.ink2)
                Text("Nothing is written to your Mac until you click Install.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let error = stagingError {
            stagingErrorView(error)
        } else if let staged = activeStaged {
            stagedPreviewView(staged)
        } else {
            idlePreviewState
        }
    }

    private var idlePreviewState: some View {
        VStack(spacing: 12) {
            Image(systemName: "sparkles.rectangle.stack")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(RuneColors.ink4)

            Text("Select a skill to inspect")
                .font(RuneType.display(22))
                .tracking(-0.2)
                .foregroundStyle(RuneColors.ink)

            Text("Rune downloads a temporary preview first, checks whether any scripts are included, and lets you choose which AI tools get it.")
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)

            VStack(alignment: .leading, spacing: 4) {
                Text("Supported links you can paste:")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(RuneColors.ink2)
                Text("• owner/repo  or  owner/repo@skill")
                Text("• https://github.com/owner/repo")
                Text("• https://skills.sh/owner/repo/skill")
                Text("• https://skills.sh/p/<pack-id>")
            }
            .font(RuneType.caption)
            .foregroundStyle(RuneColors.ink3)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(RuneColors.wash)
            )
            .padding(.top, 8)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func stagingErrorView(_ error: SkillRegistryError) -> some View {
        switch error {
        case .unsupportedRemoteSource(let cliCommand):
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    Image(systemName: "terminal")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(RuneColors.statusLimited)
                        .frame(width: 34, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(RuneColors.statusLimited.opacity(0.14))
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text("Install via CLI for private or custom Git hosts")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(RuneColors.ink)
                        Text("Rune never runs shell commands on your behalf.")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                    }
                }

                Text("Copy this command and run it in Terminal. Once installed, Rune will automatically detect the skill in your library.")
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink2)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 10) {
                    Text(cliCommand)
                        .font(RuneType.mono)
                        .foregroundStyle(RuneColors.ink)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button {
                        copyCLICommand(cliCommand)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: copiedCLI ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 11, weight: .semibold))
                            Text(copiedCLI ? "Copied" : "Copy CLI command")
                        }
                    }
                    .buttonStyle(
                        RuneCTAButtonStyle(
                            height: 32,
                            horizontalPadding: 13,
                            tint: copiedCLI ? RuneColors.statusOn : nil
                        )
                    )
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(RuneColors.codeBlockSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(RuneColors.line, lineWidth: 1)
                        )
                )
            }
            .padding(24)
            .frame(maxWidth: 460)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(RuneColors.raised)
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(RuneColors.line, lineWidth: 1)
                    )
            )
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)

        default:
            VStack(spacing: 12) {
                Image(systemName: "exclamationmark.triangle")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(RuneColors.statusLimited)

                Text("Couldn’t load preview")
                    .font(RuneType.display(20))
                    .foregroundStyle(RuneColors.ink)

                Text(error.localizedDescription)
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink2)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 380)

                if let retryInput = lastAttemptedDirectInput {
                    Button("Try Again") {
                        stageDirectInput(retryInput)
                    }
                    .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 14))
                    .padding(.top, 4)
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func stagedPreviewView(_ staged: StagedSkillInstall) -> some View {
        let installedNow = justInstalledSlugs.contains(staged.slug)
        let isInstalledOnDisk = staged.alreadyInstalled || installedNow

        return VStack(spacing: 0) {
            if stagedBatch.count > 1 {
                multiSkillPickerStrip
                Rectangle().fill(RuneColors.line).frame(height: 1)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Title & source
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            Text(staged.source)
                                .font(RuneType.caption)
                                .foregroundStyle(RuneColors.ink3)

                            if isInstalledOnDisk {
                                Text(installedNow ? "Installed" : "Already installed")
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(RuneColors.statusOn)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(RuneColors.statusOn.opacity(0.13))
                                    )
                            }

                            Spacer()

                            HStack(spacing: 5) {
                                ContextLoadMeter(band: staged.loadBand, compact: true)
                                Text(
                                    staged.estimatedDescriptionTokens > 0
                                        ? "\(staged.loadBand.label) · ~\(staged.estimatedDescriptionTokens) tok"
                                        : "Zero overhead"
                                )
                                .font(RuneType.caption)
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.ink3)
                            }
                        }

                        Text(staged.name)
                            .font(RuneType.display(26))
                            .tracking(-0.4)
                            .foregroundStyle(RuneColors.ink)
                            .textSelection(.enabled)

                        if !staged.description.isEmpty {
                            Text(staged.description)
                                .font(.system(size: 14))
                                .lineSpacing(4)
                                .foregroundStyle(RuneColors.ink2)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    // Safety Report Card
                    safetyCard(staged.safety)

                    // Preview Tabs
                    HStack(spacing: 6) {
                        ForEach(PreviewTab.allCases) { tab in
                            let isSelected = previewTab == tab
                            let title = tab == .files ? "Files (\(staged.files.count))" : tab.rawValue
                            Button(title) {
                                previewTab = tab
                            }
                            .buttonStyle(RuneChipButtonStyle(isSelected: isSelected, height: 28, horizontalPadding: 11))
                        }
                        Spacer()
                    }

                    if previewTab == .instructions {
                        MarkdownReaderView(markdown: staged.rawSkillMarkdown, bodySize: 13.5, stripFrontmatter: true)
                            .padding(16)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(RuneColors.whisperSurface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .strokeBorder(RuneColors.line, lineWidth: 1)
                                    )
                            )
                    } else {
                        stagedFilesList(staged)
                    }
                }
                .padding(22)
            }
            .hideScrollEdgeEffectOnTahoe()

            Rectangle().fill(RuneColors.line).frame(height: 1)

            // Bottom Install Bar
            installBar(for: staged, installedNow: installedNow)
        }
    }

    private var multiSkillPickerStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Text("\(stagedBatch.count) skills:")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                    .padding(.trailing, 2)

                ForEach(stagedBatch) { item in
                    let isSelected = activeStaged?.slug == item.slug
                    Button(item.name) {
                        selectedStagedSlug = item.slug
                    }
                    .buttonStyle(RuneChipButtonStyle(isSelected: isSelected, height: 28, horizontalPadding: 10))
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        }
        .background(RuneColors.rail.opacity(0.4))
    }

    private func safetyCard(_ safety: SkillSafetyReport) -> some View {
        let isScript = safety.hasScripts
        let tint = isScript ? RuneColors.statusLimited : RuneColors.statusOn

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: isScript ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(tint)

                Text(safety.summaryBadgeTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)

                Spacer()

                Text("\(safety.fileCount) \(safety.fileCount == 1 ? "file" : "files") · \(safety.formattedTotalBytes)")
                    .font(RuneType.caption)
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)
            }

            if isScript {
                Text("This skill includes executable or script files. Review them before enabling in your AI tools:")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink2)

                VStack(alignment: .leading, spacing: 4) {
                    ForEach(safety.scriptFiles, id: \.self) { path in
                        HStack(spacing: 6) {
                            Image(systemName: "terminal")
                                .font(.system(size: 10))
                                .foregroundStyle(RuneColors.statusLimited)
                            Text(path)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(RuneColors.ink)
                        }
                    }
                }
                .padding(.top, 2)
            } else {
                Text("Contains Markdown instructions and reference docs only — no executable code.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(isScript ? 0.10 : 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(tint.opacity(0.28), lineWidth: 1)
                )
        )
    }

    private func stagedFilesList(_ staged: StagedSkillInstall) -> some View {
        let sortedPaths = staged.files.keys.sorted()
        let scriptSet = Set(staged.safety.scriptFiles)

        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(sortedPaths.enumerated()), id: \.element) { idx, path in
                let data = staged.files[path] ?? Data()
                let size = data.count
                let isScript = scriptSet.contains(path)
                let isExpanded = expandedStagedFilePath == path

                VStack(alignment: .leading, spacing: 0) {
                    Button {
                        expandedStagedFilePath = isExpanded ? nil : path
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(RuneColors.ink4)
                                .frame(width: 10)

                            Image(systemName: isScript ? "terminal" : "doc.text")
                                .font(.system(size: 11.5))
                                .foregroundStyle(isScript ? RuneColors.statusLimited : RuneColors.ink3)
                                .frame(width: 16)

                            Text(path)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(RuneColors.ink)
                                .lineLimit(1)
                                .truncationMode(.middle)

                            Spacer(minLength: 8)

                            if isScript {
                                Text("Script")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(RuneColors.statusLimited)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(RuneColors.statusLimited.opacity(0.14))
                                    )
                            }

                            Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                                .font(RuneType.caption)
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.ink3)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Inspect \(path)")

                    if isExpanded {
                        let previewText: String = {
                            if let utf8 = String(data: data, encoding: .utf8) {
                                return utf8.count > 16_000 ? String(utf8.prefix(16_000)) + "\n… (truncated)" : utf8
                            }
                            return "Binary file (\(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))) — inspect before enabling."
                        }()
                        ScrollView([.horizontal, .vertical]) {
                            Text(previewText)
                                .font(.system(size: 12, design: .monospaced))
                                .foregroundStyle(RuneColors.ink2)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10)
                        }
                        .frame(maxHeight: 220)
                        .background(RuneColors.codeBlockSurface)
                        .overlay(alignment: .top) {
                            Rectangle().fill(RuneColors.line).frame(height: 1)
                        }
                    }
                }

                if idx + 1 < sortedPaths.count {
                    Rectangle().fill(RuneColors.line).frame(height: 1)
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(RuneColors.whisperSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(RuneColors.line, lineWidth: 1)
                )
        )
    }

    private func installBar(for staged: StagedSkillInstall, installedNow: Bool) -> some View {
        VStack(spacing: 0) {
            if let error = model.errorBannerMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11.5))
                        .foregroundStyle(RuneColors.statusLimited)
                    Text(error)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.statusLimited)
                        .lineLimit(2)
                    Spacer()
                    Button("Dismiss") { model.errorBannerMessage = nil }
                        .buttonStyle(.plain)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 8)
                .background(RuneColors.statusLimited.opacity(0.08))
            }

            HStack(spacing: 10) {
            HStack(spacing: 5) {
                ForEach(AgentRuntime.allCases) { runtime in
                    let isSelected = selectedRuntimes.contains(runtime)
                    Button {
                        if isSelected {
                            selectedRuntimes.remove(runtime)
                        } else {
                            selectedRuntimes.insert(runtime)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            RuntimeIconView(runtime: runtime, size: 13, isActive: isSelected)
                            Text(runtime.displayName)
                                .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                                .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                        }
                        .padding(.horizontal, 8)
                        .frame(height: 28)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? RuneColors.raised : RuneColors.wash)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(isSelected ? RuneColors.lineStrong : RuneColors.line, lineWidth: 1)
                                )
                        )
                    }
                    .buttonStyle(TactilePressStyle(scale: 0.97))
                    .help(isSelected ? "Will link into \(runtime.displayName)" : "Click to link into \(runtime.displayName)")
                }
            }

            Spacer(minLength: 8)

            if installedNow {
                Button("Open Skill") {
                    dismiss()
                    model.section = .skills
                    model.openSkill(staged.slug)
                }
                .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 13))
            }

            Button {
                if let installed = model.installStagedSkill(staged, runtimes: orderedSelectedRuntimes) {
                    justInstalledSlugs.insert(installed.folderName)
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: installedNow ? "checkmark" : "arrow.down.to.line")
                        .font(.system(size: 11.5, weight: .semibold))
                    Text(installedNow ? "Installed" : (staged.alreadyInstalled ? "Update Skill" : "Install Skill"))
                }
            }
            .buttonStyle(
                RuneCTAButtonStyle(
                    height: 34,
                    horizontalPadding: 15,
                    tint: installedNow ? RuneColors.statusOn : nil
                )
            )
            .disabled(installedNow)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
        }
        .background(RuneColors.rail.opacity(0.6))
    }

    // MARK: - Actions & Async Coordination

    private func isAlreadyInstalled(slug: String) -> Bool {
        justInstalledSlugs.contains(slug) ||
        model.skills.contains(where: { $0.folderName.caseInsensitiveCompare(slug) == .orderedSame })
    }

    private func scheduleSearch(for text: String, immediate: Bool = false) {
        searchTask?.cancel()
        searchTask = Task {
            if !immediate && !text.isEmpty {
                try? await Task.sleep(for: .milliseconds(280))
            }
            guard !Task.isCancelled else { return }
            isSearching = true
            searchError = nil
            let service = SkillsRegistryService()
            do {
                let fetched = try await service.search(query: text)
                guard !Task.isCancelled else { return }
                results = fetched
                isSearching = false
            } catch {
                guard !Task.isCancelled else { return }
                isSearching = false
                if !text.isEmpty {
                    results = []
                }
                searchError = error.localizedDescription
            }
        }
    }

    private func stageSummary(_ summary: RegistrySkillSummary) {
        selectedSummaryID = summary.id
        previewTab = .instructions
        lastAttemptedDirectInput = "\(summary.source)@\(summary.skillId)"
        runStageTask(sourceInput: summary.source, skillId: summary.skillId)
    }

    private func stageDirectInput(_ input: String) {
        selectedSummaryID = nil
        previewTab = .instructions
        lastAttemptedDirectInput = input
        runStageTask(sourceInput: input, skillId: nil)
    }

    private func runStageTask(sourceInput: String, skillId: String?) {
        stageTask?.cancel()
        stagingError = nil
        stagedBatch = []
        selectedStagedSlug = nil
        isStaging = true

        let store = model.skillStore
        stageTask = Task {
            let service = SkillsRegistryService()
            do {
                let parsed = try SkillsRegistryService.parseSource(sourceInput)
                let staged = try await service.stageInstall(source: parsed, skillId: skillId, skillStore: store)
                guard !Task.isCancelled else { return }
                stagedBatch = staged
                selectedStagedSlug = staged.first?.slug
                isStaging = false
            } catch let registryError as SkillRegistryError {
                guard !Task.isCancelled else { return }
                stagingError = registryError
                isStaging = false
            } catch {
                guard !Task.isCancelled else { return }
                stagingError = .networkError(error.localizedDescription)
                isStaging = false
            }
        }
    }

    private func copyCLICommand(_ command: String) {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(command, forType: .string)
        copiedCLI = true
        model.showToast("Copied CLI command")

        copyResetTask?.cancel()
        copyResetTask = Task {
            try? await Task.sleep(for: .seconds(2.0))
            guard !Task.isCancelled else { return }
            copiedCLI = false
        }
    }
}

// MARK: - Directory List Row

private struct DirectorySkillRow: View {
    let summary: RegistrySkillSummary
    let isSelected: Bool
    let isInstalled: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(summary.name)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                        .lineLimit(1)

                    Spacer(minLength: 4)

                    if isInstalled {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(RuneColors.statusOn)
                            .help("Installed")
                    } else if let installs = summary.formattedInstalls {
                        Text(installs)
                            .font(.system(size: 11.5))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink4)
                    }
                }

                Text(summary.source)
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(RuneColors.ink3)
                    .lineLimit(1)

                if let desc = summary.description, !desc.isEmpty {
                    Text(desc)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                        .lineLimit(2)
                        .padding(.top, 1)
                }
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? RuneColors.active : (isHovered ? RuneColors.wash : .clear))
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
