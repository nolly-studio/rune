import SwiftUI
import AppKit
import Carbon
import RuneCore

@MainActor
@Observable
final class QuickCaptureSession {
    var openTick: Int = 0
    var draft: CaptureDraft = CaptureDraft()
}

struct QuickCaptureView: View {
    @Environment(AppModel.self) private var model
    let session: QuickCaptureSession
    var onDismiss: @MainActor () -> Void

    @State private var title: String = ""
    @State private var folder: String = "Inbox"
    @State private var tagsText: String = ""
    @State private var source: String = ""
    @State private var bodyText: String = ""
    @FocusState private var focusedField: Field?

    private enum Field: Hashable {
        case title
        case folder
        case tags
        case body
    }

    private var parsedTags: [String] {
        let trimmed = tagsText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let pieces: [String]
        if trimmed.contains(",") {
            pieces = trimmed.split(separator: ",").map(String.init)
        } else {
            let spaceTokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
            if spaceTokens.count > 1 && spaceTokens.allSatisfy({ $0.hasPrefix("#") }) {
                pieces = spaceTokens
            } else {
                pieces = [trimmed]
            }
        }
        return pieces
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
            .filter { !$0.isEmpty }
    }

    private var canSave: Bool {
        !bodyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var destinationLabel: String {
        let trimmed = folder.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Vault" : trimmed
    }

    private var suggestedFolders: [String] {
        var result: [String] = ["Inbox"]
        for existing in model.allFolderPaths where !result.contains(where: { $0.caseInsensitiveCompare(existing) == .orderedSame }) {
            result.append(existing)
        }
        return result
    }

    var body: some View {
        let variableCount = PromptTemplateEngine.extractVariables(from: bodyText).count

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 10) {
                RuneMarkIcon(size: 15)
                    .foregroundStyle(RuneColors.inkPrimary)

                Text("Quick Capture")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RuneColors.inkPrimary)

                if !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("from \(source)")
                        .font(.system(size: 11))
                        .foregroundStyle(RuneColors.inkTertiary)
                        .lineLimit(1)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(RuneColors.whisperSurface)
                        )
                }

                Spacer()

                if model.captureHotkey.isEnabled {
                    Text(model.captureHotkey.displayLabel)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(RuneColors.inkTertiary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(RuneColors.whisperSurface)
                        )
                }

                Button {
                    onDismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(RuneGhostIconButtonStyle(size: 24))
                .help("Close (esc)")
                .accessibilityLabel("Close Quick Capture")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)

            Rectangle().fill(RuneColors.hairline).frame(height: 1)

            if let error = model.errorBannerMessage {
                InlineErrorBanner(message: error) { model.errorBannerMessage = nil }
                    .padding(.horizontal, 16)
                    .padding(.top, 10)
            }

            // Form content
            VStack(alignment: .leading, spacing: 11) {
                // Title
                TextField("Prompt title…", text: $title)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(RuneColors.inkPrimary)
                    .focused($focusedField, equals: .title)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(RuneColors.cardSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(
                                        focusedField == .title ? RuneColors.inkPrimary.opacity(0.28) : RuneColors.hairline,
                                        lineWidth: 0.75
                                    )
                            )
                    )

                // Folder & Tags strip
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "folder")
                            .font(.system(size: 11))
                            .foregroundStyle(RuneColors.inkTertiary)

                        TextField("Inbox", text: $folder)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(RuneColors.inkPrimary)
                            .focused($focusedField, equals: .folder)

                        Menu {
                            ForEach(suggestedFolders, id: \.self) { option in
                                Button {
                                    folder = option
                                } label: {
                                    if folder.caseInsensitiveCompare(option) == .orderedSame {
                                        Label(option, systemImage: "checkmark")
                                    } else {
                                        Text(option)
                                    }
                                }
                            }
                            Divider()
                            Button("Vault Root") {
                                folder = ""
                            }
                        } label: {
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(RuneColors.inkTertiary)
                                .frame(width: 18, height: 18)
                                .contentShape(Rectangle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .help("Choose folder")
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: 210)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(RuneColors.cardSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(
                                        focusedField == .folder ? RuneColors.inkPrimary.opacity(0.28) : RuneColors.hairline,
                                        lineWidth: 0.75
                                    )
                            )
                    )

                    HStack(spacing: 6) {
                        Image(systemName: "number")
                            .font(.system(size: 11))
                            .foregroundStyle(RuneColors.inkTertiary)

                        TextField("tags, comma-separated", text: $tagsText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5))
                            .foregroundStyle(RuneColors.inkPrimary)
                            .focused($focusedField, equals: .tags)
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(RuneColors.cardSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(
                                        focusedField == .tags ? RuneColors.inkPrimary.opacity(0.28) : RuneColors.hairline,
                                        lineWidth: 0.75
                                    )
                            )
                    )
                }

                // Body editor
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Prompt body")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(RuneColors.inkTertiary)

                        Spacer()

                        if bodyText.isEmpty {
                            Button("Use clipboard") {
                                loadFromClipboard()
                            }
                            .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 8, verticalPadding: 3, fontSize: 11))
                        } else {
                            let varSuffix = variableCount > 0 ? " · \(variableCount) \(variableCount == 1 ? "var" : "vars")" : ""
                            Text("\(bodyText.count) chars\(varSuffix)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(RuneColors.inkTertiary)
                        }
                    }

                    ZStack(alignment: .topLeading) {
                        if bodyText.isEmpty {
                            Text("Paste or type prompt instructions… Use {{name}} for reusable blanks.")
                                .font(.system(size: 13))
                                .foregroundStyle(RuneColors.ink4)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 10)
                                .allowsHitTesting(false)
                        }

                        TextEditor(text: $bodyText)
                            .font(.system(size: 13))
                            .foregroundStyle(RuneColors.inkPrimary)
                            .scrollContentBackground(.hidden)
                            .focused($focusedField, equals: .body)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 6)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(RuneColors.cardSurface)
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(
                                        focusedField == .body ? RuneColors.inkPrimary.opacity(0.28) : RuneColors.hairline,
                                        lineWidth: 0.75
                                    )
                            )
                    )
                }
            }
            .padding(16)

            Rectangle().fill(RuneColors.hairline).frame(height: 1)

            // Footer
            HStack(spacing: 10) {
                Text("esc cancel · ⌘↵ save")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(RuneColors.inkTertiary)

                Spacer()

                Button("Cancel") {
                    onDismiss()
                }
                .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 11, verticalPadding: 6, fontSize: 12))

                Button {
                    saveDraft()
                } label: {
                    HStack(spacing: 5.5) {
                        Image(systemName: "tray.and.arrow.down")
                            .font(.system(size: 11, weight: .medium))
                        Text("Save to \(destinationLabel) ⌘↵")
                    }
                }
                .keyboardShortcut(.return, modifiers: .command)
                .buttonStyle(RunePrimaryButtonStyle(horizontalPadding: 14, verticalPadding: 7, fontSize: 12.5))
                .disabled(!canSave)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(RuneColors.hoverFill.opacity(0.7))
        }
        .frame(width: QuickCaptureController.contentSize.width, height: QuickCaptureController.contentSize.height)
        .background(
            ZStack {
                VisualEffectBackground(material: .hudWindow, blendingMode: .behindWindow)
                RuneColors.frostedTint
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(RuneColors.subtleBorder, lineWidth: 1)
        )
        .onAppear {
            syncFromSession()
        }
        .onChange(of: session.openTick) { _, _ in
            syncFromSession()
        }
        .onExitCommand {
            onDismiss()
        }
    }

    private func syncFromSession() {
        let draft = session.draft
        title = draft.title
        folder = draft.folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Inbox" : draft.folder
        tagsText = draft.tags.joined(separator: ", ")
        source = draft.source
        bodyText = draft.body

        DispatchQueue.main.async {
            if bodyText.isEmpty && !title.isEmpty {
                focusedField = .body
            } else {
                focusedField = .title
            }
        }
    }

    private func loadFromClipboard() {
        let clipboard = DirectPasteService.shared.readPasteboardString()
        guard !clipboard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let draft = CaptureDraft.from(text: clipboard, source: "Clipboard")
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            title = draft.title
        }
        bodyText = draft.body
        if source.isEmpty {
            source = draft.source
        }
    }

    private func saveDraft() {
        guard canSave else { return }
        let draft = CaptureDraft(
            title: title,
            folder: folder,
            tags: parsedTags,
            source: source,
            body: bodyText
        )
        if model.commitCaptureDraft(draft) != nil {
            onDismiss()
        }
    }
}

// MARK: - Floating Capture Panel & Carbon Global Hotkey Controller

final class FloatingCapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickCaptureController: NSObject, NSWindowDelegate {
    static let contentSize = NSSize(width: 560, height: 424)

    private var panel: FloatingCapturePanel?
    private let session = QuickCaptureSession()
    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    private weak var model: AppModel?

    private static weak var sharedInstance: QuickCaptureController?
    private static var fallbackInstance: QuickCaptureController?

    static var shared: QuickCaptureController? {
        sharedInstance
    }

    func configure(model: AppModel) {
        self.model = model
        Self.sharedInstance = self
        Self.fallbackInstance = nil
        installHandlerIfNeeded()
        registerGlobalHotKey(for: model.captureHotkey)
    }

    func updateHotKey(_ option: CaptureHotkeyOption) {
        registerGlobalHotKey(for: option)
    }

    /// Captures highlighted text (when Accessibility is enabled) or clipboard fallback, then opens Quick Capture.
    func captureAndShow() {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let appName = frontmost?.localizedName ?? ""

        Task { @MainActor [weak self] in
            guard let self else { return }
            let result = await DirectPasteService.shared.captureSelectionResult(from: frontmost)
            let sourceName: String
            if result.fromSelection {
                sourceName = appName
            } else if !result.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                sourceName = "Clipboard"
            } else {
                sourceName = appName
            }
            let draft = CaptureDraft.from(text: result.text, source: sourceName)
            self.model?.pendingCaptureDraft = draft
            self.show(draft: draft)
        }
    }

    func showFromClipboard() {
        let clipboard = DirectPasteService.shared.readPasteboardString()
        let draft = CaptureDraft.from(text: clipboard, source: "Clipboard")
        model?.pendingCaptureDraft = draft
        show(draft: draft)
    }

    func show(draft: CaptureDraft) {
        guard let model else { return }

        session.draft = draft
        session.openTick += 1

        if panel == nil {
            let p = FloatingCapturePanel(
                contentRect: NSRect(origin: .zero, size: Self.contentSize),
                styleMask: [.nonactivatingPanel, .borderless],
                backing: .buffered,
                defer: false
            )
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .floating
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            p.isMovableByWindowBackground = true
            PanelPlacement.install(
                QuickCaptureView(
                    session: session,
                    onDismiss: { [weak self] in self?.hide() }
                )
                .environment(model),
                in: p
            )
            p.delegate = self
            self.panel = p
        }

        if let panel {
            PanelPlacement.center(panel, contentSize: Self.contentSize, overMainWindow: NSApp.isActive)
            if NSApp.isActive {
                NSApp.activate()
            }
            panel.makeKeyAndOrderFront(nil)
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    static func presentDraft(_ draft: CaptureDraft, model: AppModel) {
        if let active = sharedInstance {
            active.model = model
            active.show(draft: draft)
            return
        }
        let fallback = fallbackInstance ?? QuickCaptureController()
        fallback.model = model
        fallbackInstance = fallback
        fallback.show(draft: draft)
    }

    private func installHandlerIfNeeded() {
        guard eventHandlerRef == nil else { return }
        var eventSpec = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard),
            eventKind: UInt32(kEventHotKeyPressed)
        )

        let callback: EventHandlerUPP = { _, eventRef, _ in
            guard let eventRef else { return OSStatus(eventNotHandledErr) }
            var hotKeyID = EventHotKeyID()
            let status = GetEventParameter(
                eventRef,
                EventParamName(kEventParamDirectObject),
                EventParamType(typeEventHotKeyID),
                nil,
                MemoryLayout<EventHotKeyID>.size,
                nil,
                &hotKeyID
            )
            guard status == noErr,
                  hotKeyID.signature == OSType(0x52554E45),
                  hotKeyID.id == 2 else {
                return OSStatus(eventNotHandledErr)
            }
            Task { @MainActor in
                QuickCaptureController.sharedInstance?.captureAndShow()
            }
            return noErr
        }

        InstallEventHandler(
            GetApplicationEventTarget(),
            callback,
            1,
            &eventSpec,
            nil,
            &eventHandlerRef
        )
    }

    private func registerGlobalHotKey(for option: CaptureHotkeyOption) {
        if let existing = hotKeyRef {
            UnregisterEventHotKey(existing)
            hotKeyRef = nil
        }

        guard option.isEnabled else { return }

        let keyCode: UInt32
        let modifiers: UInt32
        switch option {
        case .off:
            return
        case .optionShiftSpace:
            keyCode = UInt32(kVK_Space)
            modifiers = UInt32(optionKey | shiftKey)
        case .cmdShiftJ:
            keyCode = UInt32(kVK_ANSI_J)
            modifiers = UInt32(cmdKey | shiftKey)
        case .controlOptionSpace:
            keyCode = UInt32(kVK_Space)
            modifiers = UInt32(controlKey | optionKey)
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x52554E45), id: 2) // 'RUNE' id 2
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status != noErr {
            model?.captureHotkeyWarning = "\(option.keys.joined(separator: " ")) is already used by macOS or another app. Choose a different shortcut."
        } else {
            model?.captureHotkeyWarning = nil
        }
    }

    deinit {
        if let hotKeyRef {
            UnregisterEventHotKey(hotKeyRef)
        }
        if let eventHandlerRef {
            RemoveEventHandler(eventHandlerRef)
        }
    }
}

// MARK: - macOS NSServices Provider ("Save Selection to Rune")

@MainActor
final class RuneServicesProvider: NSObject {
    private let onReceiveText: @MainActor (String) -> Void

    init(onReceiveText: @escaping @MainActor (String) -> Void) {
        self.onReceiveText = onReceiveText
        super.init()
    }

    convenience init(controller: QuickCaptureController, model: AppModel) {
        self.init { text in
            let draft = CaptureDraft.from(text: text, source: "Services")
            model.pendingCaptureDraft = draft
            controller.show(draft: draft)
        }
    }

    @objc func saveSelectionToRune(
        _ pasteboard: NSPasteboard,
        userData: String?,
        error: AutoreleasingUnsafeMutablePointer<NSString?>?
    ) {
        guard let text = pasteboard.string(forType: .string),
              !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            error?.pointee = "No text was provided to save into Rune." as NSString
            return
        }
        onReceiveText(text)
    }
}
