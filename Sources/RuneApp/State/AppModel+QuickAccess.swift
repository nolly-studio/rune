import Foundation
import AppKit
import RuneCore

extension AppModel {
    /// True only when Direct Paste is selected AND macOS Accessibility permission is granted.
    var effectiveQuickPickerWillPaste: Bool {
        defaultDeliveryMode == .pasteIntoActiveApp && DirectPasteService.shared.isAccessibilityTrusted
    }

    func deliverPrompt(
        _ prompt: PromptItem,
        values: [String: String]? = nil,
        targetApp: NSRunningApplication? = nil,
        overrideMode: PromptDeliveryMode? = nil,
        selection: String = "",
        onDismiss: @escaping @MainActor () -> Void = {}
    ) {
        let resolvedValues = values ?? variableInputs[prompt.id] ?? [:]
        let renderedText = renderPrompt(prompt, values: resolvedValues, selection: selection)
        let effectiveMode = overrideMode ?? defaultDeliveryMode

        recordUsedVariableValues(for: prompt.id, values: resolvedValues)
        recordPromptUsage(prompt.id)

        Task { @MainActor [weak self] in
            let outcome = await DirectPasteService.shared.deliver(
                text: renderedText,
                mode: effectiveMode,
                targetApp: targetApp,
                onDismiss: onDismiss
            )
            guard let self else { return }
            switch outcome {
            case .pasted:
                self.showToast("Pasted “\(prompt.title)”")
            case .copied, .copiedNeedsPermission:
                self.showToast("Copied “\(prompt.title)”")
            }
        }
    }

    func launchPromptInAI(
        _ prompt: PromptItem,
        target: AITargetApp? = nil,
        values: [String: String]? = nil,
        selection: String = "",
        onDismiss: @escaping @MainActor () -> Void = {}
    ) {
        let explicitID: String? = target.map { AIDestinationIDHelpers.migrateLegacyTargetID($0.rawValue) }
        launchPrompt(
            prompt,
            destinationID: explicitID,
            values: values,
            selection: selection,
            onDismiss: onDismiss
        )
    }

    func openQuickCapture(prefilledText: String? = nil, source: String = "") {
        let draft: CaptureDraft
        if let prefilledText {
            draft = CaptureDraft.from(text: prefilledText, source: source)
        } else {
            let clipboardText = DirectPasteService.shared.readPasteboardString()
            let fallbackSource = source.isEmpty ? "Clipboard" : source
            draft = CaptureDraft.from(text: clipboardText, source: fallbackSource)
        }
        pendingCaptureDraft = draft
        QuickCaptureController.presentDraft(draft, model: self)
    }

    @discardableResult
    func commitCaptureDraft(_ draft: CaptureDraft) -> PromptItem? {
        let cleanedBody = draft.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallbackTitle = CaptureDraft.from(text: cleanedBody, source: draft.source).title
        let finalTitle = !rawTitle.isEmpty ? rawTitle : (!fallbackTitle.isEmpty ? fallbackTitle : "Captured Prompt")
        let cleanedFolder = draft.folder.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanedSource = draft.source.trimmingCharacters(in: .whitespacesAndNewlines)

        var seenTags = Set<String>()
        var cleanedTags: [String] = []
        for rawTag in draft.tags {
            let trimmed = rawTag
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seenTags.insert(key).inserted {
                cleanedTags.append(trimmed)
            }
        }

        let extra: [String: String] = cleanedSource.isEmpty ? [:] : ["source": cleanedSource]

        markInternalWrite()
        do {
            let created = try vaultStore.createPrompt(
                title: finalTitle,
                folder: cleanedFolder,
                tags: cleanedTags,
                isFavorite: false,
                extraFrontmatter: extra,
                body: cleanedBody
            )
            prompts = try vaultStore.loadPrompts()
            refreshFolderTree()
            pendingCaptureDraft = nil
            let destination = created.folder.isEmpty ? "Vault" : created.folder
            showToast("Saved “\(created.title)” to \(destination)")
            return created
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    func refreshLoginItemStatus() {
        launchAtLoginEnabled = LoginItemService.shared.isEnabled
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        do {
            try LoginItemService.shared.setEnabled(enabled)
            launchAtLoginEnabled = LoginItemService.shared.isEnabled
            if LoginItemService.shared.requiresApproval {
                showToast("Approve Rune in System Settings → Login Items")
            } else if launchAtLoginEnabled {
                showToast("Launch at Login enabled")
            } else {
                showToast("Launch at Login disabled")
            }
        } catch {
            launchAtLoginEnabled = LoginItemService.shared.isEnabled
            errorBannerMessage = "Could not update Launch at Login: \(error.localizedDescription)"
        }
    }
}
