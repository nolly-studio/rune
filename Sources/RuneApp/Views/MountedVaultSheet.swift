import SwiftUI
import AppKit
import RuneCore

/// Add or edit a secondary / team prompt vault from either an existing local folder/Git checkout
/// or a freshly cloned HTTPS/SSH Git repository.
struct MountedVaultSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let existingVault: MountedVault?
    var onSaved: ((MountedVault) -> Void)? = nil

    private enum Mode: String, CaseIterable, Identifiable {
        case existingFolder = "Existing Folder / Repo"
        case cloneRepo = "Clone Git Repo"

        var id: String { rawValue }
    }

    @State private var mode: Mode = .existingFolder

    // Shared vault settings
    @State private var displayName: String = ""
    @State private var nameEditedManually: Bool = false
    @State private var isAutoFillingName: Bool = false
    @State private var accessMode: VaultAccessMode = .readOnly
    @State private var includeTeamSkills: Bool = true
    @State private var autoSyncOnLaunch: Bool = false
    @State private var isEnabled: Bool = true

    // Existing folder mode
    @State private var selectedFolderPath: String = ""
    @State private var detectedRepoInfo: GitRepoInfo? = nil
    @State private var isInspectingRepo: Bool = false
    @State private var inspectTask: Task<Void, Never>? = nil

    // Clone repo mode
    @State private var remoteURLString: String = ""
    @State private var cloneBranch: String = ""
    @State private var customCloneDestinationPath: String? = nil
    @State private var isCloning: Bool = false

    // Inline error & unmount confirmation
    @State private var localErrorMessage: String? = nil
    @State private var showUnmountConfirmation: Bool = false

    init(
        existingVault: MountedVault? = nil,
        onSaved: ((MountedVault) -> Void)? = nil
    ) {
        self.existingVault = existingVault
        self.onSaved = onSaved
    }

    private var isEditing: Bool {
        existingVault != nil
    }

    private var sheetTitle: String {
        isEditing ? "Edit Mounted Vault" : "Mount Team or Secondary Vault"
    }

    private var sheetSubtitle: String {
        if isEditing {
            return "Update sync preferences, team skills discovery, or access permissions for this vault."
        }
        switch mode {
        case .existingFolder:
            return "Mount any local folder, shared drive, Obsidian vault, or existing Git clone alongside your primary vault."
        case .cloneRepo:
            return "Clone a team Git repository directly into Rune using your existing SSH keys or macOS Keychain credentials."
        }
    }

    private var inferredCloneSlug: String {
        let nameTrimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !nameTrimmed.isEmpty {
            return MountedVault.slugifyName(nameTrimmed)
        }
        if let repoName = MountedVault.suggestedRepoName(from: remoteURLString) {
            return MountedVault.slugifyName(repoName)
        }
        return "team-vault"
    }

    private var effectiveCloneDestinationURL: URL {
        if let customCloneDestinationPath,
           !customCloneDestinationPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return URL(fileURLWithPath: customCloneDestinationPath, isDirectory: true).standardizedFileURL
        }
        return MountedVault.defaultCloneDirectory(forSlug: inferredCloneSlug)
    }

    private var effectiveCloneDestinationDisplayPath: String {
        MountedVault.abbreviatePath(effectiveCloneDestinationURL)
    }

    private var remoteURLValidationError: String? {
        let trimmed = remoteURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            _ = try GitVaultSyncService.validateRemoteURL(trimmed)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var branchValidationError: String? {
        let trimmed = cloneBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        do {
            _ = try GitVaultSyncService.validateBranchName(trimmed)
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    private var isGitBackedContext: Bool {
        if mode == .cloneRepo && !isEditing {
            return true
        }
        if let detectedRepoInfo {
            return detectedRepoInfo.isGitRepository && detectedRepoInfo.remoteURL != nil
        }
        return existingVault?.isGitBacked ?? false
    }

    private var canSubmit: Bool {
        guard !isCloning else { return false }
        let hasName = !displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        guard hasName else { return false }

        if isEditing || mode == .existingFolder {
            return !selectedFolderPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        } else {
            let trimmedURL = remoteURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedURL.isEmpty else { return false }
            return remoteURLValidationError == nil && branchValidationError == nil
        }
    }

    private var primaryButtonTitle: String {
        if isCloning {
            return "Cloning…"
        }
        if isEditing {
            return "Save Changes"
        }
        return mode == .cloneRepo ? "Clone & Mount" : "Mount Vault"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(RuneColors.line).frame(height: 1)

            if let error = localErrorMessage ?? model.errorBannerMessage {
                InlineErrorBanner(message: error) {
                    localErrorMessage = nil
                    model.errorBannerMessage = nil
                }
                .padding(.horizontal, 24)
                .padding(.top, 12)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !isEditing {
                        modePicker
                    }

                    if isEditing || mode == .existingFolder {
                        existingFolderSection
                    } else {
                        cloneRepoSection
                    }

                    displayNameSection
                    optionsCard
                }
                .padding(24)
            }
            .hideScrollEdgeEffectOnTahoe()

            Rectangle().fill(RuneColors.line).frame(height: 1)
            footer
        }
        .frame(width: 540, height: isEditing ? 530 : 570)
        .background(RuneColors.paper)
        .onAppear {
            loadInitialState()
        }
        .onDisappear {
            inspectTask?.cancel()
        }
        .confirmationDialog(
            "Unmount “\(existingVault?.name ?? "Vault")”?",
            isPresented: $showUnmountConfirmation,
            titleVisibility: .visible
        ) {
            Button("Unmount Vault", role: .destructive) {
                if let existingVault {
                    model.removeMountedVault(id: existingVault.id)
                    dismiss()
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes the vault from Rune’s sidebar. Your folder and Markdown files on disk are not modified or deleted.")
        }
    }

    // MARK: - Header & Footer

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(sheetTitle)
                    .font(RuneType.display(24))
                    .tracking(-0.35)
                    .foregroundStyle(RuneColors.ink)

                Text(sheetSubtitle)
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 28))
            .disabled(isCloning)
            .help("Close")
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if isEditing {
                Button("Unmount Vault") {
                    showUnmountConfirmation = true
                }
                .buttonStyle(
                    RunePillButtonStyle(
                        height: 34,
                        horizontalPadding: 14,
                        foreground: RuneColors.adaptive(
                            light: NSColor(srgbRed: 0.72, green: 0.22, blue: 0.20, alpha: 1),
                            dark: NSColor(srgbRed: 0.91, green: 0.46, blue: 0.43, alpha: 1)
                        )
                    )
                )
            }

            Spacer()

            if isCloning {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Cloning repository…")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }
                .padding(.trailing, 4)
            }

            Button("Cancel") {
                dismiss()
            }
            .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 15))
            .keyboardShortcut(.cancelAction)
            .disabled(isCloning)

            Button(primaryButtonTitle) {
                commit()
            }
            .buttonStyle(RuneCTAButtonStyle(height: 34, horizontalPadding: 16))
            .keyboardShortcut(.defaultAction)
            .disabled(!canSubmit)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(RuneColors.rail.opacity(0.6))
    }

    // MARK: - Segmented Mode Picker

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(Mode.allCases) { item in
                let isSelected = mode == item
                Button {
                    let apply = {
                        mode = item
                        localErrorMessage = nil
                        if item == .cloneRepo {
                            autoSyncOnLaunch = true
                        }
                    }
                    if reduceMotion {
                        apply()
                    } else {
                        withAnimation(.easeOut(duration: 0.14), apply)
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: item == .existingFolder ? "folder" : "arrow.down.to.line.compact")
                            .font(.system(size: 11.5, weight: .medium))
                        Text(item.rawValue)
                            .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                    }
                    .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(RuneColors.segmentedThumb)
                                .overlay(
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(RuneColors.line, lineWidth: 0.75)
                                )
                                .shadow(color: .black.opacity(0.05), radius: 1.5, x: 0, y: 0.5)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isCloning)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .fill(RuneColors.segmentedTrack)
        )
    }

    // MARK: - Existing Folder Section

    private var existingFolderSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Folder Location")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(RuneColors.ink)

            HStack(spacing: 12) {
                Image(systemName: detectedRepoInfo?.isGitRepository == true ? "arrow.triangle.branch" : "folder")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(RuneColors.ink2)
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(RuneColors.wash)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    if selectedFolderPath.isEmpty {
                        Text("No folder chosen yet")
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(RuneColors.ink2)
                        Text("Pick any local folder or Git clone containing Markdown prompts.")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                    } else {
                        Text(URL(fileURLWithPath: selectedFolderPath).lastPathComponent)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(RuneColors.ink)
                            .lineLimit(1)
                        Text(MountedVault.abbreviatePath(selectedFolderPath))
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(selectedFolderPath)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Button(selectedFolderPath.isEmpty ? "Choose Folder…" : "Change…") {
                    chooseExistingFolder()
                }
                .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 12))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(RuneColors.whisperSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(RuneColors.line, lineWidth: 1)
                    )
            )

            // Auto-detected Git status readout
            if !selectedFolderPath.isEmpty {
                gitDetectionBanner
            }
        }
    }

    @ViewBuilder
    private var gitDetectionBanner: some View {
        if isInspectingRepo {
            HStack(spacing: 8) {
                ProgressView()
                    .controlSize(.small)
                Text("Checking folder for Git metadata…")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        } else if let info = detectedRepoInfo, info.isGitRepository {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    VaultSyncDotView(state: info.isDirty ? .dirtyLocal : .upToDate, size: 7)
                    Text("Git repository detected")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink)

                    if let branch = info.branch {
                        Text(branch)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(RuneColors.ink2)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Capsule(style: .continuous).fill(RuneColors.washStrong))
                    }

                    if let sha = info.headShortSHA {
                        Text(sha)
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(RuneColors.ink4)
                    }

                    if info.isDirty {
                        Text("Local changes")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(RuneColors.statusLimited)
                    }
                }

                if let remote = info.remoteURL {
                    Text(remote)
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(RuneColors.ink3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                } else {
                    Text("No Git remote configured — Rune will treat this as a local-only repository.")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(RuneColors.statusOn.opacity(0.07))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(RuneColors.statusOn.opacity(0.2), lineWidth: 1)
                    )
            )
        } else if detectedRepoInfo != nil {
            HStack(spacing: 7) {
                Image(systemName: "folder")
                    .font(.system(size: 11.5))
                    .foregroundStyle(RuneColors.ink3)
                Text("Local folder — no Git repository detected. Prompts will stay synced via filesystem watching.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(RuneColors.wash)
            )
        }
    }

    // MARK: - Clone Repo Section

    private var cloneRepoSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Git Repository URL")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                TextField(
                    "",
                    text: $remoteURLString,
                    prompt: Text("https://github.com/acme/team-prompts.git or git@github.com:acme/team-prompts.git")
                        .foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(RuneType.mono)
                .foregroundStyle(RuneColors.ink)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(fieldWell)
                .disabled(isCloning)
                .onChange(of: remoteURLString) { _, newValue in
                    localErrorMessage = nil
                    autoFillDisplayNameFromRemote(newValue)
                }

                if let urlError = remoteURLValidationError {
                    Text(urlError)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.statusLimited)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("Uses non-interactive Git with your existing SSH agent or macOS Keychain credentials.")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }
            }

            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Branch (Optional)")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RuneColors.ink)

                    TextField(
                        "",
                        text: $cloneBranch,
                        prompt: Text("Default branch").foregroundStyle(RuneColors.ink4)
                    )
                    .textFieldStyle(.plain)
                    .font(RuneType.mono)
                    .foregroundStyle(RuneColors.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(fieldWell)
                    .disabled(isCloning)

                    if let branchError = branchValidationError {
                        Text(branchError)
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.statusLimited)
                    }
                }
                .frame(width: 170)

                VStack(alignment: .leading, spacing: 5) {
                    Text("Clone Destination")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RuneColors.ink)

                    HStack(spacing: 8) {
                        Text(effectiveCloneDestinationDisplayPath)
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(effectiveCloneDestinationURL.path)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        Button("Change…") {
                            chooseCloneDestination()
                        }
                        .buttonStyle(RunePillButtonStyle(height: 26, horizontalPadding: 10))
                        .disabled(isCloning)
                    }
                    .padding(.leading, 10)
                    .padding(.trailing, 5)
                    .frame(height: 36)
                    .background(fieldWell)
                }
            }
        }
    }

    // MARK: - Display Name & Options

    private var displayNameSection: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Display Name")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(RuneColors.ink)

            TextField(
                "",
                text: $displayName,
                prompt: Text("e.g. Engineering Playbooks or Design Team").foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .foregroundStyle(RuneColors.ink)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(fieldWell)
            .disabled(isCloning)
            .onChange(of: displayName) { _, newValue in
                guard !isAutoFillingName else { return }
                if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    nameEditedManually = true
                }
            }
        }
    }

    private var optionsCard: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(spacing: 0) {
            SettingsRow(
                title: "Access Mode",
                subtitle: accessMode.summary
            ) {
                RuneSegmentedPicker(
                    options: VaultAccessMode.allCases,
                    selection: $accessMode,
                    title: \.shortLabel,
                    systemImage: \.systemImage
                )
                .disabled(isCloning)
            }

            SettingsDivider()

            SettingsRow(
                title: "Include team skills/",
                subtitle: "Discover SKILL.md folders inside skills/ for one-click install without importing them as prompts."
            ) {
                Toggle("", isOn: $includeTeamSkills)
                    .labelsHidden()
                    .toggleStyle(RuneSwitchToggleStyle())
                    .disabled(isCloning)
            }

            if isGitBackedContext {
                SettingsDivider()

                SettingsRow(
                    title: "Auto-sync on launch",
                    subtitle: "Run safe fast-forward git pull when Rune opens. Skips automatically if local edits exist."
                ) {
                    Toggle("", isOn: $autoSyncOnLaunch)
                        .labelsHidden()
                        .toggleStyle(RuneSwitchToggleStyle())
                        .disabled(isCloning)
                }
            }

            if isEditing {
                SettingsDivider()

                SettingsRow(
                    title: "Enabled",
                    subtitle: "Hide this vault’s prompts and skills without removing its configuration."
                ) {
                    Toggle("", isOn: $isEnabled)
                        .labelsHidden()
                        .toggleStyle(RuneSwitchToggleStyle())
                }
            }
        }
        .background(shape.fill(RuneColors.raised))
        .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1))
    }

    private var fieldWell: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(RuneColors.whisperSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(RuneColors.line, lineWidth: 1)
            )
    }

    // MARK: - Actions & Initialization

    private func loadInitialState() {
        guard let existingVault else {
            mode = .existingFolder
            accessMode = .readOnly
            includeTeamSkills = true
            autoSyncOnLaunch = false
            isEnabled = true
            return
        }

        mode = .existingFolder
        displayName = existingVault.name
        nameEditedManually = true
        accessMode = existingVault.accessMode
        includeTeamSkills = existingVault.includeTeamSkills
        autoSyncOnLaunch = existingVault.autoSyncOnLaunch
        isEnabled = existingVault.isEnabled
        selectedFolderPath = existingVault.resolvedURL().path
        inspectFolderAsync(existingVault.resolvedURL())
    }

    private func chooseExistingFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Vault Folder"
        panel.message = "Choose an existing folder or Git repository to mount in Rune."

        if !selectedFolderPath.isEmpty {
            panel.directoryURL = URL(fileURLWithPath: selectedFolderPath, isDirectory: true)
        }

        guard panel.runModal() == .OK, let url = panel.url else { return }
        localErrorMessage = nil
        selectedFolderPath = url.standardizedFileURL.path

        if !nameEditedManually || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            setAutoFilledName(humanizeFolderName(url.lastPathComponent))
        }

        inspectFolderAsync(url)
    }

    private func chooseCloneDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Clone Into Folder"
        panel.message = "Choose a parent folder where Rune should clone this repository."
        panel.directoryURL = effectiveCloneDestinationURL.deletingLastPathComponent()

        guard panel.runModal() == .OK, let parentURL = panel.url else { return }
        customCloneDestinationPath = parentURL
            .appendingPathComponent(inferredCloneSlug, isDirectory: true)
            .standardizedFileURL
            .path
    }

    private func inspectFolderAsync(_ url: URL) {
        inspectTask?.cancel()
        isInspectingRepo = true
        inspectTask = Task {
            let info = await Task.detached(priority: .userInitiated) {
                GitVaultSyncService().inspectRepository(at: url)
            }.value
            guard !Task.isCancelled else { return }
            detectedRepoInfo = info
            isInspectingRepo = false
            if !isEditing && info.isGitRepository && info.remoteURL != nil {
                autoSyncOnLaunch = true
            }
        }
    }

    private func autoFillDisplayNameFromRemote(_ rawURL: String) {
        guard !nameEditedManually || displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return
        }
        guard let repoName = MountedVault.suggestedRepoName(from: rawURL) else { return }
        setAutoFilledName(humanizeFolderName(repoName))
    }

    private func setAutoFilledName(_ value: String) {
        isAutoFillingName = true
        displayName = value
        DispatchQueue.main.async {
            isAutoFillingName = false
        }
    }

    private func humanizeFolderName(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: "_", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return raw }
        return cleaned
            .split(separator: " ")
            .map { word in
                guard let first = word.first else { return String(word) }
                return first.uppercased() + word.dropFirst()
            }
            .joined(separator: " ")
    }

    private func commit() {
        guard canSubmit else { return }
        localErrorMessage = nil

        let trimmedName = displayName.trimmingCharacters(in: .whitespacesAndNewlines)

        if let existingVault {
            let updated = MountedVault(
                id: existingVault.id,
                name: trimmedName,
                path: MountedVault.abbreviatePath(selectedFolderPath),
                accessMode: accessMode,
                isEnabled: isEnabled,
                includeTeamSkills: includeTeamSkills,
                gitRemoteURL: detectedRepoInfo?.remoteURL ?? existingVault.gitRemoteURL,
                gitBranch: detectedRepoInfo?.branch ?? existingVault.gitBranch,
                autoSyncOnLaunch: isGitBackedContext ? autoSyncOnLaunch : false,
                lastSyncedAt: existingVault.lastSyncedAt,
                lastSyncError: existingVault.lastSyncError
            )
            do {
                _ = try model.mountedVaultStore.validate(
                    updated,
                    against: model.mountedVaults,
                    excludingID: existingVault.id
                )
            } catch {
                localErrorMessage = error.localizedDescription
                return
            }
            if let saved = model.updateMountedVault(updated) {
                onSaved?(saved)
                dismiss()
            }
            return
        }

        switch mode {
        case .existingFolder:
            let candidate = MountedVault(
                id: "",
                name: trimmedName,
                path: MountedVault.abbreviatePath(selectedFolderPath),
                accessMode: accessMode,
                isEnabled: true,
                includeTeamSkills: includeTeamSkills,
                gitRemoteURL: detectedRepoInfo?.remoteURL,
                gitBranch: detectedRepoInfo?.branch,
                autoSyncOnLaunch: isGitBackedContext ? autoSyncOnLaunch : false,
                lastSyncedAt: nil,
                lastSyncError: nil
            )
            do {
                _ = try model.mountedVaultStore.validate(candidate, against: model.mountedVaults)
            } catch {
                localErrorMessage = error.localizedDescription
                return
            }
            if let saved = model.addMountedVault(candidate) {
                onSaved?(saved)
                dismiss()
            }

        case .cloneRepo:
            let destinationURL = effectiveCloneDestinationURL
            let trimmedRemote = remoteURLString.trimmingCharacters(in: .whitespacesAndNewlines)
            let trimmedBranch = cloneBranch.trimmingCharacters(in: .whitespacesAndNewlines)
            let optionalBranch = trimmedBranch.isEmpty ? nil : trimmedBranch

            let preflightCandidate = MountedVault(
                id: "",
                name: trimmedName,
                path: MountedVault.abbreviatePath(destinationURL),
                accessMode: accessMode,
                isEnabled: true,
                includeTeamSkills: includeTeamSkills,
                gitRemoteURL: trimmedRemote,
                gitBranch: optionalBranch,
                autoSyncOnLaunch: autoSyncOnLaunch,
                lastSyncedAt: nil,
                lastSyncError: nil
            )
            do {
                _ = try GitVaultSyncService.validateRemoteURL(trimmedRemote)
                if let optionalBranch {
                    _ = try GitVaultSyncService.validateBranchName(optionalBranch)
                }
                _ = try model.mountedVaultStore.validate(preflightCandidate, against: model.mountedVaults)
            } catch {
                localErrorMessage = error.localizedDescription
                return
            }

            isCloning = true
            Task {
                do {
                    let info = try await GitVaultSyncService().cloneRepository(
                        remoteURL: trimmedRemote,
                        to: destinationURL,
                        branch: optionalBranch
                    )
                    let finalVault = MountedVault(
                        id: "",
                        name: trimmedName,
                        path: MountedVault.abbreviatePath(destinationURL),
                        accessMode: accessMode,
                        isEnabled: true,
                        includeTeamSkills: includeTeamSkills,
                        gitRemoteURL: info.remoteURL ?? trimmedRemote,
                        gitBranch: info.branch ?? optionalBranch,
                        autoSyncOnLaunch: autoSyncOnLaunch,
                        lastSyncedAt: Date(),
                        lastSyncError: nil
                    )
                    isCloning = false
                    if let saved = model.addMountedVault(finalVault) {
                        onSaved?(saved)
                        dismiss()
                    }
                } catch {
                    isCloning = false
                    localErrorMessage = error.localizedDescription
                }
            }
        }
    }
}
