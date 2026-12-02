import SwiftUI
import AppKit
import RuneCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    var onClose: () -> Void

    @State private var isAccessibilityTrusted = DirectPasteService.shared.isAccessibilityTrusted
    @State private var loginItemRequiresApproval = LoginItemService.shared.requiresApproval
    @State private var loginItemDescription = LoginItemService.shared.statusDescription
    @State private var editorMode: DestinationEditorMode? = nil
    @State private var pendingDeleteCustomID: String? = nil
    @State private var pendingDeleteCustomName: String = ""
    @State private var showMountedVaultSheetInSettings = false
    @State private var editingMountedVaultInSettings: MountedVault? = nil

    var body: some View {
        HStack(spacing: 0) {
            navigation

            Rectangle()
                .fill(RuneColors.line)
                .frame(width: 1)

            page
        }
        .frame(width: SettingsPanelController.contentSize.width, height: SettingsPanelController.contentSize.height)
        .background(RuneColors.paper)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(RuneColors.lineStrong, lineWidth: 1)
        )
        .background {
            Group {
                Button("", action: {
                    guard editorMode == nil, !showMountedVaultSheetInSettings else { return }
                    onClose()
                }).keyboardShortcut(.cancelAction)
                Button("", action: {
                    guard editorMode == nil, !showMountedVaultSheetInSettings else { return }
                    onClose()
                }).keyboardShortcut("w", modifiers: .command)
            }
            .opacity(0)
            .accessibilityHidden(true)
        }
        .sheet(item: $editorMode) { mode in
            DestinationEditorSheet(mode: mode)
                .environment(model)
        }
        .sheet(isPresented: $showMountedVaultSheetInSettings, onDismiss: {
            editingMountedVaultInSettings = nil
        }) {
            MountedVaultSheet(existingVault: editingMountedVaultInSettings)
                .environment(model)
        }
        .alert("Remove “\(pendingDeleteCustomName)”?", isPresented: Binding(
            get: { pendingDeleteCustomID != nil },
            set: { if !$0 { pendingDeleteCustomID = nil } }
        )) {
            Button("Remove", role: .destructive) {
                if let id = pendingDeleteCustomID {
                    model.deleteCustomDestination(id: id)
                }
                pendingDeleteCustomID = nil
            }
            Button("Cancel", role: .cancel) {
                pendingDeleteCustomID = nil
            }
        } message: {
            Text("Prompts or folders pinned to this destination will fall back to your global default.")
        }
        .onAppear {
            refreshSystemStatus()
            model.refreshInstalledHarnesses()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refreshSystemStatus()
            model.refreshInstalledHarnesses()
        }
    }

    // MARK: - Frame

    private var navigation: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Settings")
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink3)
                .padding(.horizontal, 10)
                .padding(.bottom, 8)

            ForEach(SettingsTab.allCases) { tab in
                SettingsNavRow(tab: tab, isSelected: model.selectedSettingsTab == tab) {
                    model.selectedSettingsTab = tab
                }
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.top, 24)
        .padding(.bottom, 16)
        .frame(width: 196)
        .frame(maxHeight: .infinity)
        .background(RuneColors.rail)
    }

    private var page: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center) {
                Text(model.selectedSettingsTab.title)
                    .font(RuneType.display(24))
                    .tracking(-0.35)
                    .foregroundStyle(RuneColors.ink)
                Spacer()
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                }
                .buttonStyle(RuneGhostIconButtonStyle(size: 30))
                .help("Close (esc)")
                .accessibilityLabel("Close settings")
            }
            .padding(.leading, 28)
            .padding(.trailing, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            if let error = model.errorBannerMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(RuneColors.statusLimited)
                    Text(error)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.statusLimited)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    Button("Dismiss") { model.errorBannerMessage = nil }
                        .buttonStyle(.plain)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(RuneColors.statusLimited.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(RuneColors.statusLimited.opacity(0.24), lineWidth: 1)
                        )
                )
                .padding(.horizontal, 28)
                .padding(.bottom, 10)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    switch model.selectedSettingsTab {
                    case .general: generalTab
                    case .destinations: destinationsTab
                    case .vaultAndSkills: vaultAndSkillsTab
                    }
                }
                .padding(.horizontal, 28)
                .padding(.top, 4)
                .padding(.bottom, 28)
            }
            .id(model.selectedSettingsTab)
            .hideScrollEdgeEffectOnTahoe()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - General

    @ViewBuilder
    private var generalTab: some View {
        @Bindable var model = model

        SettingsGroup(title: "App") {
            SettingsRow(title: "Appearance") {
                RuneSegmentedPicker(
                    options: AppearanceOption.allCases,
                    selection: $model.appearance,
                    title: { $0 == .system ? "System" : $0.label },
                    systemImage: { option in
                        switch option {
                        case .system: return "circle.lefthalf.filled"
                        case .light: return "sun.max"
                        case .dark: return "moon"
                        }
                    }
                )
            }

            SettingsDivider()

            SettingsRow(
                title: "Author pictures",
                subtitle: "Loads pictures for a prompt's source from GitHub, X (through unavatar.io) and the site it came from."
            ) {
                Toggle("Author pictures", isOn: $model.showsSourceAvatars)
                    .labelsHidden()
                    .toggleStyle(RuneSwitchToggleStyle())
            }

            SettingsDivider()

            SettingsRow(title: "Launch at login", subtitle: loginItemDescription) {
                HStack(spacing: 12) {
                    if loginItemRequiresApproval {
                        Button("Approve…") {
                            LoginItemService.shared.openLoginItemsSettings()
                        }
                        .buttonStyle(RunePillButtonStyle())
                    }
                    Toggle("Launch at login", isOn: Binding(
                        get: { model.launchAtLoginEnabled },
                        set: { enabled in
                            model.setLaunchAtLogin(enabled)
                            refreshSystemStatus()
                        }
                    ))
                    .labelsHidden()
                    .toggleStyle(RuneSwitchToggleStyle())
                }
            }
        }

        SettingsGroup(title: "Shortcuts") {
            SettingsRow(title: "Command bar", subtitle: "Hold every key shown. Works from any app.") {
                RuneMenuPicker(
                    options: GlobalHotkeyOption.allCases,
                    selection: $model.globalHotkey,
                    title: \.description,
                    label: { RuneKeycaps($0.keys) },
                    accessibilityName: "Command bar shortcut"
                )
            }

            if let warning = model.globalHotkeyWarning {
                Text(warning)
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.statusLimited)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }

            SettingsDivider()

            SettingsRow(title: "Quick capture", subtitle: "Saves the clipboard as a new prompt.") {
                RuneMenuPicker(
                    options: CaptureHotkeyOption.allCases,
                    selection: $model.captureHotkey,
                    title: \.description,
                    label: { option in
                        if option.isEnabled {
                            RuneKeycaps(option.keys)
                        } else {
                            Text("Off")
                        }
                    },
                    accessibilityName: "Quick capture shortcut"
                )
            }

            if let warning = model.captureHotkeyWarning {
                Text(warning)
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.statusLimited)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
        }

        SettingsGroup(title: "When you press Return") {
            SettingsRow(
                title: "Default action",
                subtitle: model.defaultDeliveryMode == .pasteIntoActiveApp
                    ? "Pastes into the app you were using."
                    : "Copies to the clipboard."
            ) {
                RuneSegmentedPicker(
                    options: PromptDeliveryMode.allCases,
                    selection: $model.defaultDeliveryMode,
                    title: \.shortLabel
                )
            }

            SettingsDivider()

            SettingsRow(
                title: "Direct Paste",
                subtitle: isAccessibilityTrusted
                    ? "Rune can paste straight into other apps."
                    : "Needs Accessibility access. Until then, Rune copies instead."
            ) {
                if isAccessibilityTrusted {
                    HStack(spacing: 7) {
                        RuneStatusDot(tone: .on, size: 7)
                        Text("On")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RuneColors.ink2)
                    }
                    .accessibilityElement(children: .combine)
                } else {
                    HStack(spacing: 8) {
                        Button("System Settings") {
                            DirectPasteService.shared.openAccessibilitySettings()
                        }
                        .buttonStyle(RunePillButtonStyle())
                        Button("Enable") {
                            model.dismissedDirectPasteHint = false
                            DirectPasteService.shared.requestAccessibilityPermission()
                            refreshSystemStatus()
                        }
                        .buttonStyle(RuneCTAButtonStyle())
                    }
                }
            }
        }

        SettingsGroup(title: "Updates & Privacy") {
            SettingsRow(
                title: "Rune \(AppUpdaterService.shared.appVersionString)",
                subtitle: AppUpdaterService.shared.isConfigured
                    ? "Checks for signed updates automatically."
                    : "Automatic updates activate on signed release builds."
            ) {
                Button("Check for Updates") {
                    AppUpdaterService.shared.checkForUpdates()
                }
                .buttonStyle(RunePillButtonStyle())
                .disabled(!AppUpdaterService.shared.canCheckForUpdates)
            }

            SettingsDivider()

            SettingsRow(
                title: "Support & Feedback",
                subtitle: "Release notes, source code, and issue tracker on GitHub."
            ) {
                HStack(spacing: 8) {
                    Button("Website") {
                        if let url = URL(string: "https://rune-app.dev-744.workers.dev") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(RunePillButtonStyle())

                    Button("Report issue") {
                        if let url = URL(string: "https://github.com/nolly-studio/rune/issues") {
                            NSWorkspace.shared.open(url)
                        }
                    }
                    .buttonStyle(RunePillButtonStyle())
                }
            }

            SettingsDivider()

            SettingsRow(
                title: "Local-first privacy",
                subtitle: "Your prompts and skills stay on your Mac. Rune only uses the network when you browse skills.sh, check for updates, or turn on Author pictures."
            ) {
                EmptyView()
            }
        }
    }

    // MARK: - Destinations

    @ViewBuilder
    private var destinationsTab: some View {
        @Bindable var model = model
        let installedHarnesses = model.installedBuiltInHarnesses
        let customWeb = model.destinationPayload.customWebDestinations
        let customApps = model.destinationPayload.customDesktopDestinations
        let resolvedGlobal = model.resolvedDestination(for: nil)

        SettingsGroup(title: "Default") {
            SettingsRow(
                title: "Send prompts to",
                subtitle: "Prompts and folders can override this from their own menu."
            ) {
                Menu {
                    Section("Smart (Desktop if Installed)") {
                        ForEach(SmartAIProvider.allCases) { provider in
                            Button {
                                model.preferredDestinationID = provider.rawValue
                            } label: {
                                if model.preferredDestinationID == provider.rawValue {
                                    Label(provider.displayName, systemImage: "checkmark")
                                } else {
                                    Label(provider.displayName, systemImage: provider.systemImage)
                                }
                            }
                        }
                    }

                    if !installedHarnesses.isEmpty {
                        Section("Installed Desktop Apps") {
                            ForEach(installedHarnesses) { harness in
                                Button {
                                    model.preferredDestinationID = harness.id
                                } label: {
                                    if model.preferredDestinationID == harness.id {
                                        Label(harness.displayName, systemImage: "checkmark")
                                    } else {
                                        Label(harness.displayName, systemImage: harness.systemImage)
                                    }
                                }
                            }
                        }
                    }

                    if !customApps.isEmpty || !customWeb.isEmpty {
                        Section("Custom Destinations") {
                            ForEach(customApps) { app in
                                Button {
                                    model.preferredDestinationID = app.id
                                } label: {
                                    if model.preferredDestinationID == app.id {
                                        Label(app.name, systemImage: "checkmark")
                                    } else {
                                        Label(app.name, systemImage: "app")
                                    }
                                }
                            }
                            ForEach(customWeb) { web in
                                Button {
                                    model.preferredDestinationID = web.id
                                } label: {
                                    if model.preferredDestinationID == web.id {
                                        Label(web.name, systemImage: "checkmark")
                                    } else {
                                        Label(web.name, systemImage: web.iconSymbol)
                                    }
                                }
                            }
                        }
                    }

                    Section("Web AI") {
                        ForEach(WebDestinationCatalog.allWebTargets) { web in
                            Button {
                                model.preferredDestinationID = web.id
                            } label: {
                                if model.preferredDestinationID == web.id {
                                    Label(web.displayName, systemImage: "checkmark")
                                } else {
                                    Label(web.displayName, systemImage: web.systemImage)
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        DestinationIconView(
                            resolved: resolvedGlobal,
                            installedInfo: model.installedInfo(for: resolvedGlobal.target),
                            size: 14
                        )
                        Text(resolvedGlobal.displayName)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RuneColors.ink)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(RuneColors.ink3)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .runeRaised(RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            }

            SettingsDivider()

            SettingsRow(title: "Prefer the desktop app", subtitle: "Falls back to the website when it is not installed.") {
                Toggle("Prefer the desktop app", isOn: $model.preferDesktopWhenInstalled)
                    .labelsHidden()
                    .toggleStyle(RuneSwitchToggleStyle())
            }
        }

        SettingsGroup(
            title: "Apps on this Mac",
            trailing: AnyView(
                Button("Refresh") {
                    model.refreshInstalledHarnesses()
                }
                .buttonStyle(RuneChipButtonStyle(height: 24, horizontalPadding: 8))
            )
        ) {
            if installedHarnesses.isEmpty {
                emptyNote("No supported AI apps found. Install Claude, ChatGPT, Codex, Perplexity, Cursor, or VS Code, or add any Mac app below.")
            } else {
                ForEach(Array(installedHarnesses.enumerated()), id: \.element.id) { index, harness in
                    if index > 0 { SettingsDivider() }
                    detectedHarnessRow(harness)
                }
                if !isAccessibilityTrusted, installedHarnesses.contains(where: needsDirectPaste) {
                    SettingsDivider()
                    directPasteNotice
                }
            }
        }

        SettingsGroup(title: "Your destinations") {
            if customApps.isEmpty && customWeb.isEmpty {
                emptyNote("Add a Claude Project, Custom GPT, NotebookLM notebook, internal portal or any Mac app.")
            } else {
                ForEach(customApps) { app in
                    customAppRow(app)
                    SettingsDivider()
                }
                ForEach(customWeb) { web in
                    customWebRow(web)
                    SettingsDivider()
                }
            }

            HStack(spacing: 8) {
                Button {
                    editorMode = .newWeb
                } label: {
                    Label("Add link…", systemImage: "link")
                }
                .buttonStyle(RunePillButtonStyle())

                Button {
                    editorMode = .newApp
                } label: {
                    Label("Add Mac app…", systemImage: "plus")
                }
                .buttonStyle(RunePillButtonStyle())
            }
            .padding(.horizontal, 16)
            .padding(.top, customApps.isEmpty && customWeb.isEmpty ? 0 : 12)
            .padding(.bottom, 14)
        }
    }

    private func emptyNote(_ text: String) -> some View {
        Text(text)
            .font(RuneType.rowMeta)
            .lineSpacing(2)
            .foregroundStyle(RuneColors.ink3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
    }

    private func usesDeepLink(_ harness: DesktopHarnessDescriptor) -> Bool {
        guard let spec = harness.deepLinkSpec,
              spec.supportsQueryPrefill,
              !spec.onlyForNewChat || model.effectiveBehavior(for: harness).kind == .newChat,
              let info = model.installedInfo(for: harness) else {
            return false
        }
        return InstalledHarnessDetector.shared.supportsScheme(spec.scheme, appInfo: info)
    }

    private func needsDirectPaste(_ harness: DesktopHarnessDescriptor) -> Bool {
        !usesDeepLink(harness) && model.effectiveBehavior(for: harness) != .activateAndCopyOnly
    }

    private func detectedHarnessRow(_ harness: DesktopHarnessDescriptor) -> some View {
        let info = model.installedInfo(for: harness)
        let effectiveBehavior = model.effectiveBehavior(for: harness)
        let usesDeepLink = usesDeepLink(harness)
        let needsPaste = !usesDeepLink && effectiveBehavior != .activateAndCopyOnly
        let detail: String = {
            if usesDeepLink { return "Opens with your prompt already filled in." }
            if !needsPaste { return "Copies your prompt, then opens the app." }
            return isAccessibilityTrusted
                ? "Pastes your prompt straight in."
                : "Copies your prompt until Direct Paste is on."
        }()

        return DestinationRow(title: harness.shortName) {
            DestinationIconView(
                appIcon: info?.icon,
                runtimeAsset: harness.runtimeIconAsset,
                systemImage: harness.systemImage,
                size: 22
            )
        } trailing: { isHovered in
            Button("Test") {
                model.testLaunchDestination(id: harness.id)
            }
            .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 4, fontSize: 12.5))
            .opacity(isHovered ? 1 : 0)
            .help("Send a harmless test message to \(harness.displayName)")

            DestinationBehaviorMenu(
                selection: Binding(
                    get: { effectiveBehavior.kind },
                    set: { newKind in
                        let behavior = DesktopDeliveryBehavior.from(
                            kind: newKind,
                            defaultShortcut: harness.defaultNewChatShortcut
                        )
                        model.setDesktopBehaviorOverride(behavior, for: harness.id)
                    }
                ),
                accessibilityName: "\(harness.displayName) delivery"
            )
        }
        .help(detail)
        .contextMenu {
            Button("Send Test Message") { model.testLaunchDestination(id: harness.id) }
        }
    }

    /// Says once, for every app it affects, what used to be repeated on each row.
    private var directPasteNotice: some View {
        HStack(spacing: 10) {
            Text("Direct Paste is off, so apps without a link of their own get your prompt on the clipboard.")
                .font(RuneType.caption)
                .lineSpacing(2)
                .foregroundStyle(RuneColors.ink3)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("System Settings") {
                DirectPasteService.shared.openAccessibilitySettings()
            }
            .buttonStyle(RunePillButtonStyle(height: 28, horizontalPadding: 10))
            Button("Turn on") {
                model.dismissedDirectPasteHint = false
                DirectPasteService.shared.requestAccessibilityPermission()
                refreshSystemStatus()
            }
            .buttonStyle(RunePillButtonStyle(height: 28, horizontalPadding: 11))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func customWebRow(_ item: CustomWebDestination) -> some View {
        DestinationRow(title: item.name) {
            DestinationIconView(
                systemImage: item.iconSymbol.isEmpty ? "globe" : item.iconSymbol,
                size: 16,
                tint: RuneColors.ink2
            )
            .frame(width: 22, height: 22)
        } trailing: { _ in
            Text(item.preferDesktopRouting ? "Claude app" : (URL(string: item.urlString)?.host() ?? "Link"))
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink3)
                .lineLimit(1)
                .truncationMode(.middle)
            customDestinationMenu(name: item.name, id: item.id, canTest: true) {
                editorMode = .editWeb(item)
            }
        }
        .help(item.urlString)
    }

    private func customAppRow(_ item: CustomDesktopDestination) -> some View {
        let info = model.installedInfo(for: item)

        return DestinationRow(title: item.name) {
            DestinationIconView(
                appIcon: info?.icon,
                systemImage: "app",
                size: 22,
                tint: RuneColors.ink2
            )
        } trailing: { _ in
            Text(info != nil ? item.deliveryBehavior.shortLabel : "Not installed")
                .font(RuneType.rowMeta)
                .foregroundStyle(info != nil ? RuneColors.ink3 : RuneColors.statusLimited)
                .lineLimit(1)
            customDestinationMenu(name: item.name, id: item.id, canTest: info != nil) {
                editorMode = .editApp(item)
            }
        }
        .help(item.bundleIdentifiers.first ?? "")
    }

    private func customDestinationMenu(
        name: String,
        id: String,
        canTest: Bool,
        onEdit: @escaping () -> Void
    ) -> some View {
        Menu {
            Button("Send Test Message") { model.testLaunchDestination(id: id) }
                .disabled(!canTest)
            Button("Edit…", action: onEdit)
            Divider()
            Button("Remove…", role: .destructive) {
                pendingDeleteCustomName = name
                pendingDeleteCustomID = id
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(RuneColors.ink3)
                .frame(width: 28, height: 28)
                .contentShape(Circle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("More")
        .accessibilityLabel("More actions for \(name)")
    }

    // MARK: - Vault & Skills

    @ViewBuilder
    private var vaultAndSkillsTab: some View {
        SettingsGroup(title: "Prompt vault") {
            SettingsRow(title: model.vaultDisplayName, subtitle: (model.vaultStore.vaultURL.path as NSString).abbreviatingWithTildeInPath, subtitleIsPath: true) {
                HStack(spacing: 8) {
                    Button("Show in Finder") {
                        model.revealInFinder(model.vaultStore.vaultURL)
                    }
                    .buttonStyle(RunePillButtonStyle())
                    Button("Change…") {
                        model.chooseVaultFolderWithPanel()
                    }
                    .buttonStyle(RunePillButtonStyle())
                }
            }
        }

        SettingsGroup(title: "Mounted team vaults") {
            if model.mountedVaults.isEmpty {
                SettingsRow(
                    title: "No mounted vaults",
                    subtitle: "Mount a team Git repository or shared folder for read-only prompts and team skills."
                ) {
                    Button("Add Vault…") {
                        editingMountedVaultInSettings = nil
                        showMountedVaultSheetInSettings = true
                    }
                    .buttonStyle(RunePillButtonStyle())
                }
            } else {
                ForEach(Array(model.mountedVaults.enumerated()), id: \.element.id) { index, vault in
                    if index > 0 {
                        SettingsDivider()
                    }
                    let syncState = model.syncState(forMountedVaultID: vault.id)
                    let promptCount = model.prompts(forMountedVaultID: vault.id).count
                    let metaSubtitle = "\(vault.path) · \(vault.accessMode.displayLabel) · \(promptCount) \(promptCount == 1 ? "prompt" : "prompts")"
                    SettingsRow(title: vault.name, subtitle: metaSubtitle, subtitleIsPath: true) {
                        HStack(spacing: 8) {
                            VaultSyncDotView(state: syncState, size: 7)
                            if vault.isGitBacked {
                                Button(syncState == .syncing ? "Syncing…" : "Sync") {
                                    Task { await model.syncMountedVault(id: vault.id) }
                                }
                                .buttonStyle(RunePillButtonStyle())
                                .disabled(syncState == .syncing)
                            }
                            Button("Edit…") {
                                editingMountedVaultInSettings = vault
                                showMountedVaultSheetInSettings = true
                            }
                            .buttonStyle(RunePillButtonStyle())
                            Button("Remove") {
                                model.removeMountedVault(id: vault.id)
                            }
                            .buttonStyle(RunePillButtonStyle())
                        }
                    }
                }

                SettingsDivider()

                SettingsRow(
                    title: "Mount another folder or Git repo",
                    subtitle: "Stored as ~-relative paths in .rune/mounted-vaults.json."
                ) {
                    Button("Add Vault…") {
                        editingMountedVaultInSettings = nil
                        showMountedVaultSheetInSettings = true
                    }
                    .buttonStyle(RunePillButtonStyle())
                }
            }
        }

        SettingsGroup(title: "Save & organize from your AI apps") {
            CompanionRuntimeRows()

            SettingsDivider()

            SettingsRow(
                title: "MCP server for Claude Desktop & Cursor",
                subtitle: "Lets AI chat apps search, save, tag, and organize prompts via Rune’s bundled stdio MCP server."
            ) {
                Button("Copy MCP config") {
                    model.copyMCPServerConfig()
                }
                .buttonStyle(RunePillButtonStyle())
            }

            if let location = model.protectedVaultLocation {
                SettingsDivider()
                SettingsRow(
                    title: "An app cannot open the vault?",
                    subtitle: "macOS keeps \(location.displayName) private until you allow each app."
                ) {
                    Button("Fix access") {
                        model.showVaultAccessHelp()
                    }
                    .buttonStyle(RunePillButtonStyle())
                }
            }
        }

        SettingsGroup(title: "Skill files") {
            SettingsRow(title: "Skills folder", subtitle: "~/.agents/skills") {
                Button("Show in Finder") {
                    model.revealInFinder(model.skillStore.canonicalSkillsDirectory)
                }
                .buttonStyle(RunePillButtonStyle())
            }

            SettingsDivider()

            SettingsRow(
                title: "Claude settings backup",
                subtitle: model.skillStore.hasBackupFile
                    ? "Saved as settings.json.bak-rune"
                    : "Made automatically before Rune's first change."
            ) {
                if model.skillStore.hasBackupFile {
                    RuneStatusDot(tone: .on, size: 7)
                }
            }
        }

        SettingsGroup(title: "MCP config backups") {
            ForEach(Array(MCPHarness.allCases.enumerated()), id: \.element.id) { index, harness in
                if index > 0 {
                    SettingsDivider()
                }
                let hasBackup = model.mcpStore.hasBackupFile(for: harness)
                let backupURL = model.mcpStore.backupFileURL(for: harness)
                let configURL = model.mcpStore.configFileURL(for: harness)
                let configExists = FileManager.default.fileExists(atPath: configURL.path)
                SettingsRow(
                    title: harness.displayName,
                    subtitle: hasBackup
                        ? "Backup saved as \(backupURL.lastPathComponent)"
                        : (configExists
                            ? "Made automatically before Rune’s first edit."
                            : "No config file found yet.")
                ) {
                    HStack(spacing: 8) {
                        if hasBackup {
                            RuneStatusDot(tone: .on, size: 7)
                            Button("Reveal") {
                                model.revealInFinder(backupURL)
                            }
                            .buttonStyle(RunePillButtonStyle())
                        } else if configExists {
                            Button("Reveal") {
                                model.revealInFinder(configURL)
                            }
                            .buttonStyle(RunePillButtonStyle())
                        }
                    }
                }
            }

            SettingsDivider()

            let stashURL = model.mcpStore.stashFileURL
            let stashExists = FileManager.default.fileExists(atPath: stashURL.path)
            SettingsRow(
                title: "Paused MCP server stash",
                subtitle: stashExists
                    ? "~/.agents/mcp-stash.json (private mode 0600)"
                    : "Created locally with 0600 permissions when you pause an MCP server.",
                subtitleIsPath: stashExists
            ) {
                if stashExists {
                    Button("Reveal") {
                        model.revealInFinder(stashURL)
                    }
                    .buttonStyle(RunePillButtonStyle())
                }
            }
        }
    }

    // MARK: - Helpers

    private func refreshSystemStatus() {
        isAccessibilityTrusted = DirectPasteService.shared.isAccessibilityTrusted
        model.refreshLoginItemStatus()
        loginItemRequiresApproval = LoginItemService.shared.requiresApproval
        loginItemDescription = LoginItemService.shared.statusDescription
    }
}

/// One destination on one line: icon, name, and whatever it needs on the right.
private struct DestinationRow<Icon: View, Trailing: View>: View {
    let title: String
    @ViewBuilder let icon: () -> Icon
    @ViewBuilder let trailing: (_ isHovered: Bool) -> Trailing

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            icon()
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(RuneColors.ink)
                .lineLimit(1)
                .layoutPriority(1)
            Spacer(minLength: 16)
            HStack(spacing: 6) {
                trailing(isHovered)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(height: 48)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

/// How an app receives a prompt, as quiet text until it is pointed at.
private struct DestinationBehaviorMenu: View {
    @Binding var selection: DesktopDeliveryBehavior.Kind
    let accessibilityName: String

    @State private var isHovered = false

    var body: some View {
        Menu {
            ForEach(DesktopDeliveryBehavior.Kind.allCases) { kind in
                Button {
                    selection = kind
                } label: {
                    if kind == selection {
                        Label(kind.shortLabel, systemImage: "checkmark")
                    } else {
                        Text(kind.shortLabel)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selection.shortLabel)
                    .font(RuneType.rowMeta)
                    .foregroundStyle(isHovered ? RuneColors.ink : RuneColors.ink2)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(RuneColors.ink4)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isHovered ? RuneColors.wash : .clear)
            )
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { isHovered = $0 }
        .accessibilityLabel("\(accessibilityName): \(selection.shortLabel)")
    }
}

private struct SettingsNavRow: View {
    let tab: SettingsTab
    let isSelected: Bool
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: tab.systemImage)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                    .frame(width: 17)
                Text(tab.title)
                    .font(.system(size: 14, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink2)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(shape.fill(isSelected ? RuneColors.active : (isHovered ? RuneColors.wash : .clear)))
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
