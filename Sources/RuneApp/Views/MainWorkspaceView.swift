import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RuneCore

/// The window: a quiet rail plus one page. Opening a prompt or skill replaces the page with a
/// full-focus view and the rail steps away until you come back.
struct MainWorkspaceView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onOpenQuickPicker: () -> Void

    @FocusState private var isProfileNameFocused: Bool
    @State private var newProfileName = ""
    @State private var includeMCPInNewProfile = true
    @State private var isPromptDropTargeted = false

    private var showsRail: Bool {
        model.isRailVisible && model.focus == nil
    }

    var body: some View {
        @Bindable var model = model

        HStack(spacing: 0) {
            if showsRail {
                RailView(onOpenQuickPicker: onOpenQuickPicker)
                    .transition(.move(edge: .leading))
            }

            page
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RuneColors.paper)
        }
        .background(RuneColors.paper)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: showsRail)
        .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        .navigationTitle("")
        .overlay(alignment: .top) {
            if let error = model.errorBannerMessage {
                errorBanner(error)
                    .padding(.top, 4)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .overlay {
            if isPromptDropTargeted {
                dropTargetOverlay
            }
        }
        .overlayPreferenceValue(BottomBarClearanceKey.self, alignment: .bottom) { barClearance in
            if let toast = model.toastMessage {
                ToastHUD(message: toast, action: model.toastAction)
                    // Sits above a prompt's floating copy bar instead of covering it
                    .padding(.bottom, barClearance > 0 ? barClearance + 12 : 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isPromptDropTargeted) { providers in
            handleDroppedPromptFiles(providers)
            return true
        }
        .sheet(isPresented: $model.showBulkIngestSheet, onDismiss: {
            model.pendingIngestURLs = []
        }) {
            BulkIngestSheet(initialStagedURLs: model.pendingIngestURLs)
                .environment(model)
        }
        .sheet(isPresented: $model.showOnboardingSheet) {
            VaultOnboardingSheet()
                .environment(model)
        }
        .sheet(isPresented: $model.showNewProfileSheet) {
            newProfileSheet
        }
        .sheet(isPresented: $model.showSkillBuilderSheet, onDismiss: {
            model.pendingPromotePrompt = nil
        }) {
            SkillBuilderSheet()
                .environment(model)
        }
        .sheet(isPresented: $model.showSkillDirectorySheet) {
            SkillDirectorySheet()
                .environment(model)
        }
        .sheet(isPresented: $model.showCompanionSheet) {
            CompanionSkillSheet()
                .environment(model)
        }
        .sheet(item: $model.vaultAccessRequest) { request in
            VaultAccessSheet(request: request)
                .environment(model)
        }
        .sheet(isPresented: $model.showStarterPacksSheet) {
            StarterPacksSheet()
                .environment(model)
        }
        .sheet(item: $model.exportTarget) { target in
            ExportShareSheet(target: target)
                .environment(model)
        }
        .sheet(isPresented: $model.showSkillAuditSheet) {
            SkillAuditSheet()
                .environment(model)
        }
        .sheet(isPresented: $model.showMountedVaultSheet, onDismiss: {
            model.editingMountedVault = nil
        }) {
            MountedVaultSheet(existingVault: model.editingMountedVault)
                .environment(model)
        }
        .sheet(item: $model.pendingSetupBundleProfile) { profile in
            SetupBundleExportSheet(profile: profile)
                .environment(model)
        }
        .sheet(isPresented: $model.showAddMCPSheet) {
            MCPServerEditorSheet()
                .environment(model)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.refreshInstalledHarnessesIfStale()
        }
    }

    // MARK: - Page

    @ViewBuilder
    private var page: some View {
        if let prompt = model.focusedPrompt {
            PromptFocusView(prompt: prompt)
        } else if let skill = model.focusedSkill {
            SkillFocusView(skill: skill)
        } else if let server = model.focusedMCPServer {
            MCPServerFocusView(server: server)
        } else {
            library
                .toolbar { libraryToolbar }
        }
    }

    @ViewBuilder
    private var library: some View {
        if model.section == .skills {
            SkillsLibraryView()
        } else if model.section == .mcps {
            MCPLibraryView()
        } else {
            PromptsLibraryView()
        }
    }

    @ToolbarContentBuilder
    private var libraryToolbar: some ToolbarContent {
        ToolbarItem(placement: .navigation) {
            Button {
                model.isRailVisible.toggle()
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 14, weight: .medium))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 30))
            .help(model.isRailVisible ? "Hide sidebar (⌃⌘S)" : "Show sidebar (⌃⌘S)")
            .accessibilityLabel(model.isRailVisible ? "Hide sidebar" : "Show sidebar")
        }
        .hideGlassBackgroundOnTahoe()

        RuneToolbarFlexibleSpace()

        ToolbarItem(placement: .primaryAction) {
            Group {
                if model.section == .skills {
                    RuneSplitPillButton(help: "Browse skills.sh", menuHelp: "More skill actions") {
                        model.openSkillDirectory()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("Add skill")
                        }
                    } menu: {
                        Button("Browse skills.sh…") {
                            model.openSkillDirectory()
                        }
                        Button("Create Skill Manually…") {
                            model.openSkillBuilder()
                        }
                        Divider()
                        Button("Run Health Audit…") {
                            model.openSkillAudit()
                        }
                        Button("Check for Updates") {
                            Task {
                                await model.checkSkillUpdates()
                            }
                        }
                        .disabled(model.isCheckingSkillUpdates)
                    }
                } else if model.section == .mcps {
                    RuneSplitPillButton(help: "Add an MCP server", menuHelp: "More MCP actions") {
                        model.openAddMCPSheet()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("Add MCP")
                        }
                    } menu: {
                        Button("Add MCP Server…") {
                            model.openAddMCPSheet()
                        }
                        Button("Add Rune MCP Server") {
                            model.installRuneMCPServerPreset()
                        }
                        Divider()
                        Button("Refresh") {
                            model.reloadMCPServers()
                            model.showToast("Refreshed MCP servers")
                        }
                    }
                } else if case .mountedVault(let vaultID) = model.section,
                          let vault = model.mountedVault(forID: vaultID) {
                    let isSyncing = model.syncState(forMountedVaultID: vault.id) == .syncing
                    if vault.isGitBacked {
                        RuneSplitPillButton(help: "Sync mounted Git vault", menuHelp: "Mounted vault actions") {
                            Task { await model.syncMountedVault(id: vault.id) }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "arrow.triangle.2.circlepath")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text(isSyncing ? "Syncing…" : "Sync")
                            }
                        } menu: {
                            Button("Sync Now") {
                                Task { await model.syncMountedVault(id: vault.id) }
                            }
                            .disabled(isSyncing)
                            Button("Reveal in Finder") {
                                model.revealInFinder(vault.resolvedURL())
                            }
                            Button("Vault Settings…") {
                                model.editingMountedVault = vault
                                model.showMountedVaultSheet = true
                            }
                        }
                        .disabled(isSyncing)
                    } else {
                        RuneSplitPillButton(help: "Reveal mounted vault in Finder", menuHelp: "Mounted vault actions") {
                            model.revealInFinder(vault.resolvedURL())
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "folder")
                                    .font(.system(size: 11.5, weight: .semibold))
                                Text("Reveal")
                            }
                        } menu: {
                            Button("Reveal in Finder") {
                                model.revealInFinder(vault.resolvedURL())
                            }
                            Button("Vault Settings…") {
                                model.editingMountedVault = vault
                                model.showMountedVaultSheet = true
                            }
                            Button("Reload Prompts") {
                                model.loadMountedVaults()
                                model.showToast("Reloaded “\(vault.name)”")
                            }
                        }
                    }
                } else {
                    RuneSplitPillButton(help: "New prompt (⌘N)", menuHelp: "More ways to add prompts") {
                        model.createNewPrompt()
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "plus")
                                .font(.system(size: 11.5, weight: .semibold))
                            Text("New prompt")
                        }
                    } menu: {
                        Button("New Prompt") {
                            model.createNewPrompt()
                        }
                        Button("Starter Packs…") {
                            model.showStarterPacksSheet = true
                        }
                        Button("Import Prompts…") {
                            model.openBulkIngest()
                        }
                        Divider()
                        Button("Quick Capture Clipboard") {
                            model.openQuickCapture(prefilledText: nil, source: "Clipboard")
                        }
                    }
                }
            }
            .padding(.trailing, 6)
        }
        .hideGlassBackgroundOnTahoe()
    }

    // MARK: - Overlays

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12.5))
                .foregroundStyle(RuneColors.statusLimited)
            Text(message)
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink)
                .lineLimit(2)
            Spacer(minLength: 12)
            Button("Dismiss") {
                model.errorBannerMessage = nil
            }
            .buttonStyle(RuneChipButtonStyle(height: 28, horizontalPadding: 10))
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 6)
        .frame(maxWidth: 620)
        .runeFloating(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .padding(.horizontal, 24)
    }

    private var dropTargetOverlay: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(RuneColors.ink, style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(RuneColors.paper.opacity(0.9))
            )
            .overlay {
                VStack(spacing: 8) {
                    Text("Drop to import prompts or packs")
                        .font(RuneType.display(26))
                        .tracking(-0.4)
                        .foregroundStyle(RuneColors.ink)
                    Text("The import sheet opens with your files staged.")
                        .font(RuneType.label)
                        .foregroundStyle(RuneColors.ink3)
                }
            }
            .padding(12)
            .allowsHitTesting(false)
    }

    // MARK: - New Profile Sheet

    private var newProfileSheet: some View {
        let canSave = !newProfileName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let stats = model.skillStats

        return VStack(alignment: .leading, spacing: 0) {
            Text("Save skill profile")
                .font(RuneType.display(26))
                .tracking(-0.4)
                .foregroundStyle(RuneColors.ink)

            let onLabel = "\(stats.onCount) \(stats.onCount == 1 ? "skill" : "skills")"
            let limitedLabel = stats.limitedCount == 1 ? "1 limited skill" : "\(stats.limitedCount) limited skills"
            Text("Remembers the \(onLabel) you have on and \(limitedLabel), so you can switch back in one click.")
                .font(RuneType.label)
                .lineSpacing(3)
                .foregroundStyle(RuneColors.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)

            TextField(
                "",
                text: $newProfileName,
                prompt: Text("Profile name, for example macOS & SwiftUI").foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 14.5))
            .foregroundStyle(RuneColors.ink)
            .focused($isProfileNameFocused)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RuneColors.wash))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isProfileNameFocused ? RuneColors.ink.opacity(0.34) : .clear, lineWidth: 1)
            )
            .onSubmit {
                if canSave { commitProfile() }
            }
            .padding(.top, 20)

            if !model.mcpServers.isEmpty {
                Toggle(isOn: $includeMCPInNewProfile) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Include current MCP server toggles")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RuneColors.ink)
                        Text("Captures \(model.enabledMCPServerCount) active of \(model.mcpServers.count) configured MCP \(model.mcpServers.count == 1 ? "server" : "servers").")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                    }
                }
                .toggleStyle(.checkbox)
                .padding(.top, 14)
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    model.showNewProfileSheet = false
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
                .keyboardShortcut(.cancelAction)

                Button("Save profile") {
                    commitProfile()
                }
                .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 16))
                .keyboardShortcut(.defaultAction)
                .disabled(!canSave)
            }
            .padding(.top, 24)
        }
        .padding(28)
        .frame(width: 440)
        .background(RuneColors.paper)
        .onAppear {
            newProfileName = ""
            includeMCPInNewProfile = !model.mcpServers.isEmpty
            DispatchQueue.main.async {
                isProfileNameFocused = true
            }
        }
    }

    private func commitProfile() {
        model.saveCurrentAsProfile(name: newProfileName, includeMCP: includeMCPInNewProfile)
        model.showNewProfileSheet = false
    }

    // MARK: - Drop to Import

    private func handleDroppedPromptFiles(_ providers: [NSItemProvider]) {
        Task {
            var urls: [URL] = []
            for provider in providers {
                if let url = await loadDroppedFileURL(from: provider) {
                    urls.append(url)
                }
            }
            guard !urls.isEmpty else { return }
            await MainActor.run {
                model.openBulkIngest(staging: urls)
            }
        }
    }

    private func loadDroppedFileURL(from provider: NSItemProvider) async -> URL? {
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
