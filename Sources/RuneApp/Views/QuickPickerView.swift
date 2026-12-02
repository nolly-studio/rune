import SwiftUI
import AppKit
import Carbon
import RuneCore

@MainActor
@Observable
final class QuickPickerSession {
    var openTick: Int = 0
    var initialFillPrompt: PromptItem?
    var previousFrontmostApp: NSRunningApplication?
    var isAccessibilityTrusted: Bool = false
    var capturedSelection: String = ""
}

struct QuickPickerView: View {
    @Environment(AppModel.self) private var model
    let session: QuickPickerSession
    var onDismiss: @MainActor () -> Void
    var onOpenMainWindow: @MainActor () -> Void

    @State private var query = ""
    @State private var selectedIndex = 0
    @State private var fillingPrompt: PromptItem?
    @State private var pendingLaunchDestinationID: String? = nil
    @State private var varValues: [String: String] = [:]
    @State private var renderContext = PromptRenderContext()
    @State private var matchingPrompts: [PromptItem] = []
    @State private var matchingSkills: [Skill] = []
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedVariableName: String?

    private struct SearchInputKey: Equatable {
        let query: String
        let promptsRev: Int
        let mountedVaultsRev: Int
        let mountedPromptsRev: Int
        let usageRev: Int
        let skillsRev: Int
    }

    private var searchInputKey: SearchInputKey {
        SearchInputKey(
            query: query,
            promptsRev: model.promptsRevision,
            mountedVaultsRev: model.mountedVaultsRevision,
            mountedPromptsRev: model.mountedPromptsRevision,
            usageRev: model.usageRevision,
            skillsRev: model.skillsRevision
        )
    }

    private func refreshSearchResults() {
        matchingPrompts = SearchEngine.topPrompts(
            model.allPrompts,
            query: query,
            sort: .recentlyUsed,
            usage: model.usageRecords,
            limit: 5
        )
        matchingSkills = Array(
            SearchEngine.filterSkills(model.skills, query: query, filter: .all).prefix(5)
        )
    }

    private var totalResultCount: Int {
        matchingPrompts.count + matchingSkills.count
    }

    /// True only when Direct Paste is selected AND macOS Accessibility permission is granted.
    private var willPastePrimary: Bool {
        model.defaultDeliveryMode == .pasteIntoActiveApp && session.isAccessibilityTrusted
    }

    /// Quiet, dismissible hint shown only when Direct Paste is desired but not yet authorized.
    private var shouldShowDirectPasteHint: Bool {
        !session.isAccessibilityTrusted &&
        !model.dismissedDirectPasteHint &&
        model.defaultDeliveryMode == .pasteIntoActiveApp
    }

    private var clampedSelectedIndex: Int {
        totalResultCount > 0 ? min(max(0, selectedIndex), totalResultCount - 1) : 0
    }

    private var selectedPrompt: PromptItem? {
        guard fillingPrompt == nil, clampedSelectedIndex < matchingPrompts.count else { return nil }
        return matchingPrompts[clampedSelectedIndex]
    }

    var body: some View {
        VStack(spacing: 0) {
            if let prompt = fillingPrompt {
                variableFillView(prompt: prompt)
            } else {
                searchListView
            }
        }
        .frame(width: QuickPickerController.contentSize.width, height: QuickPickerController.contentSize.height)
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
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            session.isAccessibilityTrusted = DirectPasteService.shared.isAccessibilityTrusted
        }
        .onChange(of: query) { _, _ in
            selectedIndex = 0
        }
        .onChange(of: searchInputKey) { _, _ in
            refreshSearchResults()
        }
        .onChange(of: fillingPrompt?.id) { _, _ in
            renderContext = model.currentRenderContext(selection: session.capturedSelection)
            if let firstVar = firstFocusableVariableName(in: fillingPrompt) {
                DispatchQueue.main.async {
                    focusedVariableName = firstVar
                }
            }
        }
        .onKeyPress(.downArrow) {
            guard fillingPrompt == nil, totalResultCount > 0 else { return .ignored }
            selectedIndex = (selectedIndex + 1) % totalResultCount
            return .handled
        }
        .onKeyPress(.upArrow) {
            guard fillingPrompt == nil, totalResultCount > 0 else { return .ignored }
            selectedIndex = (selectedIndex - 1 + totalResultCount) % totalResultCount
            return .handled
        }
        .onExitCommand {
            if fillingPrompt != nil {
                fillingPrompt = nil
                pendingLaunchDestinationID = nil
                searchFocused = true
            } else {
                onDismiss()
            }
        }
    }

    private var searchListView: some View {
        let clampedIndex = clampedSelectedIndex
        let stats = model.skillStats

        return VStack(spacing: 0) {
            // Frosted Top Command Bar
            HStack(spacing: 10) {
                RuneMarkIcon(size: 16)
                    .foregroundStyle(RuneColors.inkPrimary)

                TextField(willPastePrimary ? "Paste a prompt or toggle a skill…" : "Copy a prompt or toggle a skill…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .foregroundStyle(RuneColors.inkPrimary)
                    .focused($searchFocused)
                    .onSubmit {
                        activateSelected(at: clampedIndex)
                    }

                RuneKeycaps(model.globalHotkey.keys, size: .small)
                    .help("Opens the command bar from any app")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 14)

            Rectangle().fill(RuneColors.hairline).frame(height: 1)

            ScrollViewReader { scrollProxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        if !matchingPrompts.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                sectionHeader("Prompts")

                                ForEach(Array(matchingPrompts.enumerated()), id: \.element.id) { idx, prompt in
                                    let isActive = idx == clampedIndex
                                    Button {
                                        selectedIndex = idx
                                        activatePrompt(prompt)
                                    } label: {
                                        HStack(spacing: 10) {
                                            Image(systemName: "doc.text")
                                                .font(.system(size: 12))
                                                .foregroundStyle(isActive ? RuneColors.inkPrimary : RuneColors.inkTertiary)
                                                .frame(width: 16)

                                            VStack(alignment: .leading, spacing: 2) {
                                                HStack(spacing: 5) {
                                                    Text(prompt.title)
                                                        .font(.system(size: 12.5, weight: .medium))
                                                        .foregroundStyle(RuneColors.inkPrimary)
                                                        .lineLimit(1)
                                                    if let mountedVault = model.mountedVault(for: prompt) {
                                                        VaultBadgeView(
                                                            vault: mountedVault,
                                                            compact: true
                                                        )
                                                    }
                                                    if prompt.isFavorite {
                                                        Image(systemName: "star.fill")
                                                            .font(.system(size: 8.5))
                                                            .foregroundStyle(RuneColors.pinActive)
                                                    }
                                                }
                                                HStack(spacing: 5) {
                                                    Text(prompt.folder.isEmpty ? "Vault" : prompt.folder)
                                                        .font(.system(size: 11))
                                                    if !prompt.tags.isEmpty {
                                                        Text("·")
                                                        Text(prompt.tags.prefix(3).map { "#\($0)" }.joined(separator: " "))
                                                            .font(.system(size: 10.5, design: .monospaced))
                                                            .lineLimit(1)
                                                    }
                                                }
                                                .foregroundStyle(RuneColors.inkTertiary)
                                            }

                                            Spacer(minLength: 8)

                                            rowAction(for: prompt, isActive: isActive)
                                        }
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 8)
                                        .background(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(isActive ? RuneColors.cardSurface : .clear)
                                                .overlay(
                                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                        .strokeBorder(isActive ? RuneColors.hairline : .clear, lineWidth: 0.75)
                                                )
                                                .shadow(color: isActive ? .black.opacity(0.06) : .clear, radius: 4, x: 0, y: 1)
                                        )
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(TactilePressStyle(scale: 0.99))
                                    .id("qp-row-\(idx)")
                                    .onHover { hovering in
                                        if hovering { selectedIndex = idx }
                                    }
                                }
                            }
                        }

                    if !matchingSkills.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            sectionHeader(
                                "Skills",
                                detail: "\(stats.onCount) on · ~\(stats.estimatedTokens.formatted()) tok"
                            )

                            ForEach(Array(matchingSkills.enumerated()), id: \.element.id) { idx, skill in
                                let flatIdx = matchingPrompts.count + idx
                                let isActive = flatIdx == clampedIndex
                                Button {
                                    selectedIndex = flatIdx
                                    toggleSkillQuickly(skill)
                                } label: {
                                    HStack(spacing: 10) {
                                        SkillStatusDot(mode: skill.mode, isInstalledInClaude: skill.isInClaude)
                                            .padding(.leading, 4)

                                        Text(skill.name)
                                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                                            .foregroundStyle(RuneColors.inkPrimary)
                                            .lineLimit(1)

                                        Text("\(skill.descriptionCharCount)ch")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .monospacedDigit()
                                            .foregroundStyle(RuneColors.inkTertiary)

                                        Spacer(minLength: 8)

                                        if skill.isInClaude {
                                            Menu {
                                                ForEach(SkillMode.allCases) { mode in
                                                    Button {
                                                        model.setSkillMode(mode, for: skill)
                                                    } label: {
                                                        if skill.mode == mode {
                                                            Label(mode.label, systemImage: "checkmark")
                                                        } else {
                                                            Text(mode.label)
                                                        }
                                                    }
                                                }
                                            } label: {
                                                Text(skill.mode.label)
                                                    .font(.system(size: 11.5, weight: .medium))
                                                    .foregroundStyle(
                                                        skill.mode == .off
                                                            ? RuneColors.inkTertiary
                                                            : (skill.mode == .on ? RuneColors.statusOn : RuneColors.statusLimited)
                                                    )
                                            }
                                            .menuStyle(.borderlessButton)
                                            .menuIndicator(.visible)
                                            .fixedSize()
                                        } else {
                                            Text("Unlinked")
                                                .font(.system(size: 11.5, weight: .medium))
                                                .foregroundStyle(RuneColors.inkTertiary)
                                        }
                                    }
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 8.5)
                                    .background(
                                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                                            .fill(isActive ? RuneColors.cardSurface : .clear)
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                    .strokeBorder(isActive ? RuneColors.hairline : .clear, lineWidth: 0.75)
                                            )
                                            .shadow(color: isActive ? .black.opacity(0.06) : .clear, radius: 4, x: 0, y: 1)
                                    )
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(TactilePressStyle(scale: 0.99))
                                .id("qp-row-\(flatIdx)")
                                .onHover { hovering in
                                    if hovering { selectedIndex = flatIdx }
                                }
                            }
                        }
                    }

                    if matchingPrompts.isEmpty && matchingSkills.isEmpty {
                        VStack(spacing: 12) {
                            Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "No prompts or skills yet" : "No matching prompts or skills")
                                .font(.system(size: 12.5))
                                .foregroundStyle(RuneColors.inkTertiary)

                            Button {
                                openQuickCaptureFromPicker()
                            } label: {
                                HStack(spacing: 5.5) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10.5, weight: .semibold))
                                    Text("Quick capture prompt")
                                }
                            }
                            .buttonStyle(RuneTonalButtonStyle(horizontalPadding: 13, verticalPadding: 6, fontSize: 12))
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.top, 36)
                    }
                }
                .padding(10)
            }
            .onChange(of: selectedIndex) { _, nextIdx in
                scrollProxy.scrollTo("qp-row-\(nextIdx)", anchor: .center)
            }
            }

            if shouldShowDirectPasteHint {
                Rectangle().fill(RuneColors.hairline).frame(height: 1)

                HStack(spacing: 8) {
                    Image(systemName: "arrow.turn.down.left")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(RuneColors.inkTertiary)

                    Text("Paste directly into your active app instead of copying")
                        .font(.system(size: 11.5))
                        .foregroundStyle(RuneColors.inkSecondary)
                        .lineLimit(1)

                    Spacer()

                    Button("Enable Direct Paste") {
                        DirectPasteService.shared.requestAccessibilityPermission()
                        session.isAccessibilityTrusted = DirectPasteService.shared.isAccessibilityTrusted
                    }
                    .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 8, verticalPadding: 3, fontSize: 11))

                    Button {
                        model.dismissedDirectPasteHint = true
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 9.5, weight: .semibold))
                    }
                    .buttonStyle(RuneGhostIconButtonStyle(size: 20))
                    .help("Dismiss (re-enable anytime in Settings)")
                    .accessibilityLabel("Dismiss Direct Paste hint")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(RuneColors.whisperSurface.opacity(0.65))
            }

            Rectangle().fill(RuneColors.hairline).frame(height: 1)

            HStack(spacing: 10) {
                footerHints

                Spacer()

                if let prompt = selectedPrompt {
                    let resolved = model.resolvedDestination(for: prompt)
                    compactAITargetMenu(
                        resolved: resolved,
                        onLaunchDefault: {
                            launchPromptFromSearch(prompt, destinationID: nil)
                        },
                        onLaunchDestinationID: { destinationID in
                            launchPromptFromSearch(prompt, destinationID: destinationID)
                        }
                    )
                }

                Button("Open Rune") {
                    onDismiss()
                    onOpenMainWindow()
                }
                .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 10, verticalPadding: 4.5, fontSize: 11.5))
                .padding(.trailing, -8)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(RuneColors.hoverFill.opacity(0.7))
            .background {
                // Hidden keyboard shortcut bridges so ⌥↵ and ⌘↵ work even while the search TextField is focused
                ZStack {
                    Button("") {
                        activateAlternateSelected(at: clampedIndex)
                    }
                    .keyboardShortcut(.return, modifiers: .option)

                    Button("") {
                        if let prompt = selectedPrompt {
                            launchPromptFromSearch(prompt, destinationID: nil)
                        }
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                }
                .frame(width: 0, height: 0)
                .opacity(0.001)
                .accessibilityHidden(true)
            }
        }
    }

    private func sectionHeader(_ title: String, detail: String? = nil) -> some View {
        HStack {
            Text(title)
            Spacer()
            if let detail {
                Text(detail)
                    .monospacedDigit()
            }
        }
        .font(.system(size: 12, weight: .medium))
        .foregroundStyle(RuneColors.inkTertiary)
        .padding(.horizontal, 11)
        .padding(.bottom, 3)
    }

    /// Only the selected row states its action; the rest stay quiet unless they need input first.
    @ViewBuilder
    private func rowAction(for prompt: PromptItem, isActive: Bool) -> some View {
        let count = prompt.variables.count

        if isActive {
            HStack(spacing: 6) {
                Text(prompt.hasVariables ? "Fill in" : (willPastePrimary ? "Paste" : "Copy"))
                Text("↵").opacity(0.6)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(RuneColors.primaryActionFg)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Capsule(style: .continuous).fill(RuneColors.primaryActionBg))
        } else if prompt.hasVariables {
            Text("\(count) \(count == 1 ? "variable" : "variables")")
                .font(.system(size: 12))
                .foregroundStyle(RuneColors.inkTertiary)
        }
    }

    private var footerHints: some View {
        HStack(spacing: 14) {
            RuneKeyHint(keys: ["↑", "↓"], label: "Move")

            if let prompt = selectedPrompt {
                RuneKeyHint(keys: ["↵"], label: prompt.hasVariables ? "Fill in" : (willPastePrimary ? "Paste" : "Copy"))
                if session.isAccessibilityTrusted, !prompt.hasVariables {
                    RuneKeyHint(keys: ["⌥", "↵"], label: willPastePrimary ? "Copy" : "Paste")
                }
            } else if totalResultCount > 0 {
                RuneKeyHint(keys: ["↵"], label: "Toggle")
            }

            RuneKeyHint(keys: ["esc"], label: "Close")
        }
    }

    private func variableFillView(prompt: PromptItem) -> some View {
        let vars = prompt.variables
        let preview = prompt.rendered(with: varValues, context: renderContext)
        let alternateMode: PromptDeliveryMode = willPastePrimary ? .copyToClipboard : .pasteIntoActiveApp

        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    fillingPrompt = nil
                    pendingLaunchDestinationID = nil
                    searchFocused = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Back")
                    }
                }
                .buttonStyle(RuneTonalButtonStyle(horizontalPadding: 10, verticalPadding: 5, fontSize: 12))

                Text(prompt.title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RuneColors.inkPrimary)
                    .lineLimit(1)

                Spacer()

                VariablePresetPicker(
                    prompt: prompt,
                    style: .compact,
                    externalValues: $varValues
                )

                HStack(spacing: 5) {
                    Image(systemName: "folder")
                        .font(.system(size: 10.5))
                    Text(prompt.folder.isEmpty ? "Vault" : prompt.folder)
                        .font(.system(size: 11.5, weight: .medium))
                        .lineLimit(1)
                }
                .foregroundStyle(RuneColors.inkTertiary)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            Rectangle().fill(RuneColors.hairline).frame(height: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    VariableInputView(
                        variables: vars,
                        values: $varValues,
                        style: .compact,
                        renderContext: renderContext,
                        recentValuesByVarName: model.recentValuesByVarName,
                        focusedVariable: $focusedVariableName,
                        onSubmit: {
                            deliverPromptFromPicker(prompt, values: varValues)
                        },
                        onRefreshContext: {
                            renderContext = model.currentRenderContext(selection: session.capturedSelection)
                        }
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Live output preview")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(RuneColors.inkTertiary)

                        Text(preview)
                            .font(.system(size: 12))
                            .lineSpacing(4.5)
                            .foregroundStyle(RuneColors.inkSecondary)
                            .lineLimit(6)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .bottomFadeMask(fadeFraction: preview.count > 220 ? 0.34 : 0)
                            .padding(12)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(RuneColors.whisperSurface)
                            )
                    }
                }
                .padding(16)
            }

            Rectangle().fill(RuneColors.hairline).frame(height: 1)

            HStack(spacing: 8) {
                let resolved = model.resolvedDestination(for: prompt, explicitID: pendingLaunchDestinationID)
                compactAITargetMenu(
                    resolved: resolved,
                    onLaunchDefault: {
                        model.launchPrompt(
                            prompt,
                            destinationID: pendingLaunchDestinationID,
                            values: varValues,
                            selection: session.capturedSelection,
                            onDismiss: onDismiss
                        )
                    },
                    onLaunchDestinationID: { destinationID in
                        model.launchPrompt(
                            prompt,
                            destinationID: destinationID,
                            values: varValues,
                            selection: session.capturedSelection,
                            onDismiss: onDismiss
                        )
                    }
                )

                Spacer()

                if session.isAccessibilityTrusted {
                    Button {
                        deliverPromptFromPicker(prompt, values: varValues, overrideMode: alternateMode)
                    } label: {
                        Text(willPastePrimary ? "Copy ⌥↵" : "Paste ⌥↵")
                    }
                    .keyboardShortcut(.return, modifiers: .option)
                    .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 10, verticalPadding: 6, fontSize: 12))
                } else {
                    Button("") {
                        deliverPromptFromPicker(prompt, values: varValues, overrideMode: .copyToClipboard)
                    }
                    .keyboardShortcut(.return, modifiers: .option)
                    .frame(width: 0, height: 0)
                    .opacity(0.001)
                    .accessibilityHidden(true)
                }

                let hasMultilineVariable = prompt.variables.contains {
                    if case .multiline = $0.kind { return true }
                    return false
                }

                // Only bind bare Return when no multiline TextEditor needs Enter for newlines
                Button {
                    deliverPromptFromPicker(prompt, values: varValues)
                } label: {
                    HStack(spacing: 5.5) {
                        Image(systemName: willPastePrimary ? "arrow.turn.down.left" : "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                        Text(willPastePrimary
                             ? (hasMultilineVariable ? "Paste filled ⇧⌘↵" : "Paste filled ↵")
                             : (hasMultilineVariable ? "Copy filled ⇧⌘↵" : "Copy filled ↵"))
                    }
                }
                .keyboardShortcut(.return, modifiers: hasMultilineVariable ? [.command, .shift] : [])
                .buttonStyle(RunePrimaryButtonStyle(horizontalPadding: 15, verticalPadding: 7, fontSize: 12.5))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(RuneColors.hoverFill.opacity(0.7))
            .background {
                Button("") {
                    model.launchPrompt(
                        prompt,
                        destinationID: pendingLaunchDestinationID,
                        values: varValues,
                        selection: session.capturedSelection,
                        onDismiss: onDismiss
                    )
                }
                .keyboardShortcut(.return, modifiers: .command)
                .frame(width: 0, height: 0)
                .opacity(0.001)
                .accessibilityHidden(true)
            }
        }
    }

    private func compactAITargetMenu(
        resolved: ResolvedDestination,
        onLaunchDefault: @escaping () -> Void,
        onLaunchDestinationID: @escaping (String) -> Void
    ) -> some View {
        let installedInfo = model.installedInfo(for: resolved.target)

        return HStack(spacing: 0) {
            Button(action: onLaunchDefault) {
                HStack(spacing: 5) {
                    DestinationIconView(
                        resolved: resolved,
                        installedInfo: installedInfo,
                        size: 13,
                        tint: RuneColors.inkSecondary
                    )
                    Text(resolved.shortName)
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                    RuneKeycaps(["⌘", "↵"], size: .small)
                }
                .foregroundStyle(RuneColors.inkSecondary)
                .padding(.leading, 8)
                .padding(.trailing, 6)
                .frame(height: 28)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Open in \(resolved.displayName) (⌘↵) · \(resolved.source.displayDescription)")

            Rectangle()
                .fill(RuneColors.hairline)
                .frame(width: 1, height: 12)

            Menu {
                DestinationLaunchMenuItems(
                    activeDestinationID: resolved.id,
                    onLaunchID: onLaunchDestinationID,
                    onOpenSettings: {
                        onDismiss()
                        model.openSettings(tab: .destinations)
                    }
                )
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(RuneColors.inkTertiary)
                    .frame(width: 22, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Choose AI destination")
        }
        .background(
            Capsule(style: .continuous)
                .fill(RuneColors.whisperSurface)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(RuneColors.hairline, lineWidth: 0.75)
                )
        )
    }

    private func syncFromSession() {
        query = ""
        selectedIndex = 0
        pendingLaunchDestinationID = nil
        session.isAccessibilityTrusted = DirectPasteService.shared.isAccessibilityTrusted
        model.refreshInstalledHarnessesIfStale()
        renderContext = model.currentRenderContext(selection: session.capturedSelection)
        refreshSearchResults()
        if let prompt = session.initialFillPrompt {
            session.initialFillPrompt = nil
            varValues = model.variableInputs[prompt.id] ?? [:]
            fillingPrompt = prompt
            if let firstVar = firstFocusableVariableName(in: prompt) {
                DispatchQueue.main.async {
                    focusedVariableName = firstVar
                }
            }
        } else {
            fillingPrompt = nil
            DispatchQueue.main.async {
                searchFocused = true
            }
        }
    }

    private func firstFocusableVariableName(in prompt: PromptItem?) -> String? {
        guard let prompt else { return nil }
        if let textVar = prompt.variables.first(where: {
            if case .text = $0.kind { return true }
            return false
        }) {
            return textVar.name
        }
        return prompt.variables.first(where: { !$0.isDynamic })?.name
    }

    private func toggleSkillQuickly(_ skill: Skill) {
        guard skill.isInClaude else { return }
        let nextMode: SkillMode = (skill.mode == .off) ? .on : .off
        model.setSkillMode(nextMode, for: skill)
    }

    private func activateSelected(at index: Int) {
        if index < matchingPrompts.count {
            activatePrompt(matchingPrompts[index])
        } else {
            let skillIdx = index - matchingPrompts.count
            if skillIdx >= 0 && skillIdx < matchingSkills.count {
                toggleSkillQuickly(matchingSkills[skillIdx])
            }
        }
    }

    private func activateAlternateSelected(at index: Int) {
        guard index < matchingPrompts.count else { return }
        let altMode: PromptDeliveryMode = willPastePrimary ? .copyToClipboard : .pasteIntoActiveApp
        activatePrompt(matchingPrompts[index], overrideMode: altMode)
    }

    private func activatePrompt(_ prompt: PromptItem, overrideMode: PromptDeliveryMode? = nil) {
        if prompt.hasVariables {
            varValues = model.variableInputs[prompt.id] ?? [:]
            fillingPrompt = prompt
        } else {
            deliverPromptFromPicker(prompt, overrideMode: overrideMode)
        }
    }

    private func deliverPromptFromPicker(
        _ prompt: PromptItem,
        values: [String: String]? = nil,
        overrideMode: PromptDeliveryMode? = nil
    ) {
        model.deliverPrompt(
            prompt,
            values: values,
            targetApp: session.previousFrontmostApp,
            overrideMode: overrideMode,
            selection: session.capturedSelection,
            onDismiss: onDismiss
        )
    }

    private func launchPromptFromSearch(_ prompt: PromptItem, destinationID: String?) {
        if prompt.hasVariables {
            varValues = model.variableInputs[prompt.id] ?? [:]
            pendingLaunchDestinationID = destinationID
            fillingPrompt = prompt
        } else {
            model.launchPrompt(
                prompt,
                destinationID: destinationID,
                selection: session.capturedSelection,
                onDismiss: onDismiss
            )
        }
    }

    private func openQuickCaptureFromPicker() {
        let clipboard = DirectPasteService.shared.readPasteboardString()
        let hasClipboard = !clipboard.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let prefilled = hasClipboard ? nil : query
        let source = hasClipboard ? "Clipboard" : "Command Bar"
        onDismiss()
        model.openQuickCapture(prefilledText: prefilled, source: source)
    }
}

// MARK: - Floating NSPanel + Carbon Global Hotkey Controller

final class FloatingPickerPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class QuickPickerController: NSObject, NSWindowDelegate {
    static let contentSize = NSSize(width: 640, height: 480)

    private var panel: FloatingPickerPanel?
    private let session = QuickPickerSession()
    nonisolated(unsafe) private var hotKeyRef: EventHotKeyRef?
    nonisolated(unsafe) private var eventHandlerRef: EventHandlerRef?
    private var showTask: Task<Void, Never>?
    private weak var model: AppModel?
    private var onOpenMainWindow: (() -> Void)?

    private static weak var sharedInstance: QuickPickerController?

    func configure(model: AppModel, onOpenMainWindow: @escaping () -> Void) {
        self.model = model
        self.onOpenMainWindow = onOpenMainWindow
        Self.sharedInstance = self
        installHandlerIfNeeded()
        registerGlobalHotKey(for: model.globalHotkey)
    }

    func updateHotKey(_ option: GlobalHotkeyOption) {
        registerGlobalHotKey(for: option)
    }

    func toggle() {
        if let panel, panel.isVisible {
            hide()
        } else {
            show()
        }
    }

    func show(fillingPrompt: PromptItem? = nil) {
        guard let model else { return }

        showTask?.cancel()
        showTask = nil

        // Capture the frontmost app BEFORE activating Rune so Direct Paste and {{selection}} work cleanly.
        let frontmost = NSWorkspace.shared.frontmostApplication
        let targetApp: NSRunningApplication?
        if let frontmost, frontmost.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            targetApp = frontmost
        } else {
            targetApp = nil
        }

        let isTrusted = DirectPasteService.shared.isAccessibilityTrusted
        // Only capture active selection via synthetic Cmd+C when explicitly opening a prompt that uses {{selection}}
        // (avoids system error beeps, clipboard manager churn, and 80ms latency on every bare Command Bar open).
        let needsSelectionCapture = fillingPrompt.map(Self.usesSelectionVariable) ?? false

        if isTrusted, let targetApp, needsSelectionCapture {
            showTask = Task { @MainActor [weak self] in
                let result = await DirectPasteService.shared.captureSelectionResult(from: targetApp)
                guard !Task.isCancelled, let self, let currentModel = self.model else { return }
                self.showTask = nil
                self.presentPanel(
                    model: currentModel,
                    previousApp: targetApp,
                    isTrusted: DirectPasteService.shared.isAccessibilityTrusted,
                    capturedSelection: result.fromSelection ? result.text : "",
                    fillingPrompt: fillingPrompt
                )
            }
        } else {
            presentPanel(
                model: model,
                previousApp: targetApp,
                isTrusted: isTrusted,
                capturedSelection: "",
                fillingPrompt: fillingPrompt
            )
        }
    }

    private func presentPanel(
        model: AppModel,
        previousApp: NSRunningApplication?,
        isTrusted: Bool,
        capturedSelection: String,
        fillingPrompt: PromptItem?
    ) {
        session.previousFrontmostApp = previousApp
        session.isAccessibilityTrusted = isTrusted
        session.capturedSelection = capturedSelection
        session.initialFillPrompt = fillingPrompt
        session.openTick += 1

        if panel == nil {
            let p = FloatingPickerPanel(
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
                QuickPickerView(
                    session: session,
                    onDismiss: { [weak self] in self?.hide() },
                    onOpenMainWindow: { [weak self] in self?.onOpenMainWindow?() }
                )
                .environment(model),
                in: p
            )
            p.delegate = self
            self.panel = p
        }

        if let panel {
            PanelPlacement.center(panel, contentSize: Self.contentSize, overMainWindow: previousApp == nil)
            // Keep .nonactivatingPanel non-activating when invoked over another app so macOS fullscreen Spaces & Stage Manager stay put.
            if previousApp == nil {
                NSApp.activate()
            }
            panel.makeKeyAndOrderFront(nil)
        }
    }

    private static func usesSelectionVariable(_ prompt: PromptItem) -> Bool {
        prompt.variables.contains {
            if case .dynamic(.selection) = $0.kind { return true }
            return false
        }
    }

    func hide() {
        showTask?.cancel()
        showTask = nil
        panel?.orderOut(nil)
    }

    func windowDidResignKey(_ notification: Notification) {
        hide()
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
                  hotKeyID.id == 1 else {
                return OSStatus(eventNotHandledErr)
            }
            Task { @MainActor in
                QuickPickerController.sharedInstance?.toggle()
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

    private func registerGlobalHotKey(for option: GlobalHotkeyOption) {
        if let existing = hotKeyRef {
            UnregisterEventHotKey(existing)
            hotKeyRef = nil
        }

        let keyCode: UInt32
        let modifiers: UInt32
        switch option {
        case .cmdShiftSpace:
            keyCode = UInt32(kVK_Space)
            modifiers = UInt32(cmdKey | shiftKey)
        case .cmdOptionShiftSpace:
            keyCode = UInt32(kVK_Space)
            modifiers = UInt32(cmdKey | optionKey | shiftKey)
        case .cmdShiftR:
            keyCode = UInt32(kVK_ANSI_R)
            modifiers = UInt32(cmdKey | shiftKey)
        case .optionSpace:
            keyCode = UInt32(kVK_Space)
            modifiers = UInt32(optionKey)
        case .controlSpace:
            keyCode = UInt32(kVK_Space)
            modifiers = UInt32(controlKey)
        }

        let hotKeyID = EventHotKeyID(signature: OSType(0x52554E45), id: 1) // 'RUNE' id 1
        let status = RegisterEventHotKey(
            keyCode,
            modifiers,
            hotKeyID,
            GetApplicationEventTarget(),
            0,
            &hotKeyRef
        )
        if status != noErr {
            model?.globalHotkeyWarning = "\(option.keys.joined(separator: " ")) is already used by macOS or another app. Choose a different shortcut."
        } else {
            model?.globalHotkeyWarning = nil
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
