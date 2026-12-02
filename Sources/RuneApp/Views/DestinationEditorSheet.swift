import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RuneCore

enum DestinationEditorMode: Identifiable {
    case newWeb
    case newApp
    case editWeb(CustomWebDestination)
    case editApp(CustomDesktopDestination)

    var id: String {
        switch self {
        case .newWeb: return "new-web"
        case .newApp: return "new-app"
        case .editWeb(let item): return "edit-web:\(item.id)"
        case .editApp(let item): return "edit-app:\(item.id)"
        }
    }
}

struct DestinationEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    let mode: DestinationEditorMode

    private enum Tab: String, CaseIterable, Identifiable {
        case web = "Web / Project"
        case macApp = "Mac App"
        var id: String { rawValue }
    }

    @State private var activeTab: Tab = .web

    // Web destination fields
    @State private var webName: String = ""
    @State private var webNameEditedManually: Bool = false
    @State private var isAutoFillingWebName: Bool = false
    @State private var webURLString: String = ""
    @State private var webPrefillKind: WebPrefillMode.Kind = .clipboardOnly
    @State private var webQueryParamName: String = "q"
    @State private var webTemplateString: String = ""
    @State private var preferClaudeDesktopRouting: Bool = true
    @State private var webIconSymbol: String = "globe"
    @State private var detectedHint: InferredWebDestinationHint? = nil

    // Mac App destination fields
    @State private var appName: String = ""
    @State private var appBundleIDs: [String] = []
    @State private var pickedAppInfo: InstalledAppInfo? = nil
    @State private var appBehaviorKind: DesktopDeliveryBehavior.Kind = .pasteActive
    @State private var appNewChatShortcut: KeyShortcutSpec = .cmdN

    private var isEditing: Bool {
        switch mode {
        case .editWeb, .editApp: return true
        case .newWeb, .newApp: return false
        }
    }

    private var sheetTitle: String {
        switch mode {
        case .newWeb, .newApp: return "Add AI Destination"
        case .editWeb: return "Edit Web Destination"
        case .editApp: return "Edit Mac App Destination"
        }
    }

    private var isValidWebURL: Bool {
        AIDestinationURLBuilder.validatedWebURL(from: webURLString) != nil
    }

    private var isClaudeProjectURL: Bool {
        guard let url = AIDestinationURLBuilder.validatedWebURL(from: webURLString) else { return false }
        return AIDestinationURLBuilder.isClaudeProjectURL(url)
    }

    private var canSave: Bool {
        switch activeTab {
        case .web:
            let hasName = !webName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard hasName, isValidWebURL else { return false }
            if webPrefillKind == .urlTemplate {
                return webTemplateString.contains("{{prompt}}") &&
                    AIDestinationURLBuilder.validatedWebURL(
                        from: webTemplateString.replacingOccurrences(of: "{{prompt}}", with: "test")
                    ) != nil
            }
            return true

        case .macApp:
            return !appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !appBundleIDs.isEmpty
        }
    }

    private var builtWebPrefillMode: WebPrefillMode {
        switch webPrefillKind {
        case .clipboardOnly:
            return .clipboardOnly
        case .queryParam:
            let clean = webQueryParamName.trimmingCharacters(in: .whitespacesAndNewlines)
            return .queryParam(name: clean.isEmpty ? "q" : clean, maxLength: WebPrefillMode.defaultMaxQueryLength)
        case .urlTemplate:
            return .urlTemplate(
                template: webTemplateString.trimmingCharacters(in: .whitespacesAndNewlines),
                maxLength: WebPrefillMode.defaultMaxQueryLength
            )
        }
    }

    private var builtAppBehavior: DesktopDeliveryBehavior {
        switch appBehaviorKind {
        case .newChat:
            return .newChatThenPaste(shortcut: appNewChatShortcut)
        case .pasteActive:
            return .pasteIntoActive
        case .copyOnly:
            return .activateAndCopyOnly
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(RuneColors.line).frame(height: 1)

            if let error = model.errorBannerMessage {
                InlineErrorBanner(message: error) { model.errorBannerMessage = nil }
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !isEditing {
                        tabPicker
                    }

                    if activeTab == .web {
                        webForm
                    } else {
                        macAppForm
                    }
                }
                .padding(24)
            }
            .hideScrollEdgeEffectOnTahoe()

            Rectangle().fill(RuneColors.line).frame(height: 1)
            footer
        }
        .frame(width: 520, height: isEditing ? 440 : 480)
        .background(RuneColors.paper)
        .onAppear {
            loadInitialState()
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

                Text(
                    activeTab == .web
                        ? "Point prompts directly to a Claude Project, Custom GPT, NotebookLM notebook, or internal AI portal."
                        : "Pick any installed Mac app so ⌘↵ activates it and delivers your prompt seamlessly."
                )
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
            .help("Close")
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer()

            Button("Cancel") {
                dismiss()
            }
            .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 15))
            .keyboardShortcut(.cancelAction)

            Button(isEditing ? "Save Changes" : "Add Destination") {
                commit()
            }
            .buttonStyle(RuneCTAButtonStyle(height: 34, horizontalPadding: 16))
            .keyboardShortcut(.defaultAction)
            .disabled(!canSave)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(RuneColors.rail.opacity(0.6))
    }

    // MARK: - Tab Picker

    private var tabPicker: some View {
        HStack(spacing: 2) {
            ForEach(Tab.allCases) { tab in
                let isSelected = activeTab == tab
                Button {
                    withAnimation(.easeOut(duration: 0.14)) {
                        activeTab = tab
                    }
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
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
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .fill(RuneColors.segmentedTrack)
        )
    }

    // MARK: - Web / Project Form

    private var webForm: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Destination URL")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                TextField(
                    "",
                    text: $webURLString,
                    prompt: Text("https://claude.ai/project/… or https://chatgpt.com/g/…").foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(RuneColors.ink)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(fieldWell)
                .onChange(of: webURLString) { _, newValue in
                    inspectPastedURL(newValue)
                }

                if !webURLString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isValidWebURL {
                    Text("Enter a valid http:// or https:// address.")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.statusLimited)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Display Name")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                TextField(
                    "",
                    text: $webName,
                    prompt: Text("e.g. Marketing Claude Project or Work Copilot").foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(RuneColors.ink)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(fieldWell)
                .onChange(of: webName) { _, newValue in
                    guard !isAutoFillingWebName else { return }
                    if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        webNameEditedManually = true
                    }
                }
            }

            if isClaudeProjectURL {
                Toggle(isOn: $preferClaudeDesktopRouting) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open in Claude Desktop when installed")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RuneColors.ink)
                        Text("Routes directly into Claude.app first and falls back to your browser automatically.")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                    }
                }
                .toggleStyle(.switch)
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(RuneColors.wash)
                )
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("How Rune delivers your prompt")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                Picker("Delivery", selection: $webPrefillKind) {
                    ForEach(WebPrefillMode.Kind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                if webPrefillKind == .queryParam {
                    HStack(spacing: 8) {
                        Text("Query parameter:")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                        TextField("", text: $webQueryParamName, prompt: Text("q").foregroundStyle(RuneColors.ink4))
                            .textFieldStyle(.plain)
                            .font(RuneType.mono)
                            .foregroundStyle(RuneColors.ink)
                            .padding(.horizontal, 10)
                            .frame(width: 110, height: 30)
                            .background(fieldWell)
                        Text("Prompts over 6,000 chars copy safely.")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                    }
                    .padding(.top, 2)
                } else if webPrefillKind == .urlTemplate {
                    TextField(
                        "",
                        text: $webTemplateString,
                        prompt: Text("https://ai.example.com/chat?prompt={{prompt}}").foregroundStyle(RuneColors.ink4)
                    )
                    .textFieldStyle(.plain)
                    .font(RuneType.mono)
                    .foregroundStyle(RuneColors.ink)
                    .padding(.horizontal, 12)
                    .frame(height: 36)
                    .background(fieldWell)
                    .padding(.top, 2)

                    let trimmedTemplate = webTemplateString.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmedTemplate.isEmpty && !trimmedTemplate.contains("{{prompt}}") {
                        Text("Include {{prompt}} where Rune should insert your prompt text.")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.statusLimited)
                    }
                }

                if let note = detectedHint?.guidanceNote {
                    Text(note)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
            }
        }
    }

    // MARK: - Mac App Form

    private var macAppForm: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                DestinationIconView(
                    appIcon: pickedAppInfo?.icon,
                    systemImage: "app.dashed",
                    size: 32,
                    tint: RuneColors.ink3
                )
                .frame(width: 42, height: 42)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(RuneColors.wash)
                )

                VStack(alignment: .leading, spacing: 2) {
                    if let info = pickedAppInfo {
                        Text(info.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RuneColors.ink)
                        Text(info.bundleID)
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    } else if let firstID = appBundleIDs.first {
                        Text(appName.isEmpty ? "Selected App" : appName)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RuneColors.ink)
                        Text("\(firstID) · Not installed on this Mac")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                    } else {
                        Text("No Mac app chosen yet")
                            .font(.system(size: 14, weight: .medium))
                            .foregroundStyle(RuneColors.ink2)
                        Text("Pick any .app from Applications (Slack, Notion, Ghostty, etc.)")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                    }
                }

                Spacer(minLength: 8)

                Button(appBundleIDs.isEmpty ? "Choose App…" : "Change…") {
                    chooseMacApp()
                }
                .buttonStyle(RunePillButtonStyle(height: 32, horizontalPadding: 12))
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

            VStack(alignment: .leading, spacing: 5) {
                Text("Display Name")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                TextField(
                    "",
                    text: $appName,
                    prompt: Text("e.g. Ghostty, Notion, or Claude").foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(RuneColors.ink)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(fieldWell)
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("When ⌘↵ launches this app")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                Picker("Behavior", selection: $appBehaviorKind) {
                    ForEach(DesktopDeliveryBehavior.Kind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)

                if appBehaviorKind == .newChat {
                    HStack(spacing: 8) {
                        Text("New chat shortcut:")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)

                        Picker("Shortcut", selection: $appNewChatShortcut) {
                            ForEach(KeyShortcutSpec.commonPresets, id: \.self) { preset in
                                Text(preset.displayLabel).tag(preset)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 90)
                    }
                }

                Text("Rune waits for the app window to be ready before pasting, and never pastes if Accessibility is off or you switch away.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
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
        switch mode {
        case .newWeb:
            activeTab = .web
            preferClaudeDesktopRouting = true

        case .newApp:
            activeTab = .macApp

        case .editWeb(let existing):
            activeTab = .web
            webName = existing.name
            webNameEditedManually = true
            webURLString = existing.urlString
            webIconSymbol = existing.iconSymbol
            preferClaudeDesktopRouting = existing.preferDesktopRouting
            detectedHint = DestinationURLInspector.inspect(existing.urlString)
            switch existing.prefillMode {
            case .clipboardOnly:
                webPrefillKind = .clipboardOnly
            case .queryParam(let name, _):
                webPrefillKind = .queryParam
                webQueryParamName = name
            case .urlTemplate(let template, _):
                webPrefillKind = .urlTemplate
                webTemplateString = template
            }

        case .editApp(let existing):
            activeTab = .macApp
            appName = existing.name
            appBundleIDs = existing.bundleIdentifiers
            appBehaviorKind = existing.deliveryBehavior.kind
            if let shortcut = existing.deliveryBehavior.newChatShortcut {
                appNewChatShortcut = shortcut
            }
            pickedAppInfo = model.installedInfo(for: existing)
        }
    }

    private func inspectPastedURL(_ raw: String) {
        let hint = DestinationURLInspector.inspect(raw)
        detectedHint = hint
        guard let hint else { return }

        if !webNameEditedManually || webName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            isAutoFillingWebName = true
            webName = hint.suggestedName
            DispatchQueue.main.async {
                isAutoFillingWebName = false
            }
        }
        webIconSymbol = hint.suggestedIcon
        if !isEditing {
            webPrefillKind = hint.suggestedPrefillMode.kind
            if case .queryParam(let name, _) = hint.suggestedPrefillMode {
                webQueryParamName = name
            }
            if hint.supportsClaudeDesktopRouting {
                preferClaudeDesktopRouting = true
            }
        }
    }

    private func chooseMacApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.prompt = "Choose App"
        panel.message = "Select a Mac application to use as an AI destination."

        guard panel.runModal() == .OK, let appURL = panel.url else { return }
        guard let info = InstalledHarnessDetector.shared.inspectAppBundle(at: appURL) else {
            model.errorBannerMessage = "Couldn’t read a bundle identifier from \(appURL.lastPathComponent)."
            return
        }

        pickedAppInfo = info
        appBundleIDs = [info.bundleID]
        if appName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !isEditing {
            appName = info.displayName
        }
    }

    private func commit() {
        guard canSave else { return }

        switch activeTab {
        case .web:
            let existingID: String?
            if case .editWeb(let existing) = mode {
                existingID = existing.id
            } else {
                existingID = nil
            }
            let item = CustomWebDestination(
                id: existingID ?? (CustomWebDestination.idPrefix + UUID().uuidString.lowercased()),
                name: webName.trimmingCharacters(in: .whitespacesAndNewlines),
                urlString: webURLString.trimmingCharacters(in: .whitespacesAndNewlines),
                prefillMode: builtWebPrefillMode,
                preferDesktopRouting: isClaudeProjectURL && preferClaudeDesktopRouting,
                iconSymbol: webIconSymbol,
                updatedAt: Date()
            )
            model.upsertCustomWebDestination(item)
            dismiss()

        case .macApp:
            let existingID: String?
            if case .editApp(let existing) = mode {
                existingID = existing.id
            } else {
                existingID = nil
            }
            let item = CustomDesktopDestination(
                id: existingID ?? (CustomDesktopDestination.idPrefix + UUID().uuidString.lowercased()),
                name: appName.trimmingCharacters(in: .whitespacesAndNewlines),
                bundleIdentifiers: appBundleIDs,
                deliveryBehavior: builtAppBehavior,
                deepLinkSpec: nil,
                updatedAt: Date()
            )
            model.upsertCustomDesktopDestination(item)
            dismiss()
        }
    }
}
