import SwiftUI
import AppKit
import RuneCore

struct MenuBarPopoverView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var onOpenMainWindow: () -> Void
    var onOpenQuickPicker: () -> Void
    var onFillPrompt: (PromptItem) -> Void
    var onImportPrompts: () -> Void
    var onQuickCapture: (() -> Void)? = nil

    var body: some View {
        let stats = model.skillStats
        let pinned = model.prompts.filter(\.isFavorite)
        let willPaste = model.effectiveQuickPickerWillPaste

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                HStack(spacing: 6) {
                    RuneMarkIcon(size: 13.5)
                    Text("Rune")
                        .font(.system(size: 13.5, weight: .semibold))
                        .tracking(-0.15)
                }
                Spacer()
                let mcp = model.mcpStats
                let headerReadout: String = {
                    if mcp.enabledInClaudeCount > 0 {
                        let skillPart = "\(stats.onCount) \(stats.onCount == 1 ? "skill" : "skills")"
                        let mcpPart = "\(mcp.enabledInClaudeCount) \(mcp.enabledInClaudeCount == 1 ? "MCP" : "MCPs")"
                        return "\(skillPart) + \(mcpPart) · ~\(model.combinedStartupTokens.formatted()) tok"
                    }
                    return "\(stats.onCount) \(stats.onCount == 1 ? "skill" : "skills") · ~\(stats.estimatedTokens.formatted()) tok"
                }()
                Text(headerReadout)
                    .font(.system(size: 11, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 2)

            Divider()

            VStack(spacing: 2) {
                MenuBarRowButton {
                    dismiss()
                    onOpenQuickPicker()
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .frame(width: 16)
                    Text("Command Bar")
                        .font(.system(size: 12.5, weight: .medium))
                    Spacer()
                    RuneKeycaps(model.globalHotkey.keys, size: .small)
                }

                MenuBarRowButton {
                    dismiss()
                    if let onQuickCapture {
                        onQuickCapture()
                    } else {
                        model.openQuickCapture(prefilledText: nil, source: "Clipboard")
                    }
                } label: {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 12))
                        .frame(width: 16)
                    Text("Quick Capture Clipboard")
                        .font(.system(size: 12.5))
                    Spacer()
                    if model.captureHotkey.isEnabled {
                        RuneKeycaps(model.captureHotkey.keys, size: .small)
                    }
                }

                MenuBarRowButton {
                    dismiss()
                    onOpenMainWindow()
                } label: {
                    Image(systemName: "macwindow")
                        .font(.system(size: 12))
                        .frame(width: 16)
                    Text("Open Rune Workspace")
                        .font(.system(size: 12.5))
                    Spacer()
                }

                MenuBarRowButton {
                    dismiss()
                    onImportPrompts()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 12))
                        .frame(width: 16)
                    Text("Import Prompts…")
                        .font(.system(size: 12.5))
                    Spacer()
                }

                MenuBarRowButton {
                    dismiss()
                    model.openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 12))
                        .frame(width: 16)
                    Text("Settings…")
                        .font(.system(size: 12.5))
                    Spacer()
                }
            }

            if !pinned.isEmpty {
                Divider()
                Text("Pinned prompts")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)

                VStack(spacing: 2) {
                    ForEach(pinned.prefix(5)) { prompt in
                        let resolved = model.resolvedDestination(for: prompt)
                        HStack(spacing: 4) {
                            MenuBarRowButton {
                                if prompt.hasVariables {
                                    dismiss()
                                    onFillPrompt(prompt)
                                } else {
                                    let frontmost = NSWorkspace.shared.frontmostApplication
                                    model.deliverPrompt(
                                        prompt,
                                        targetApp: frontmost,
                                        onDismiss: { dismiss() }
                                    )
                                }
                            } label: {
                                Text(prompt.title)
                                    .font(.system(size: 12.5))
                                    .lineLimit(1)
                                Spacer()
                                if prompt.hasVariables {
                                    Text("\(prompt.variables.count)v")
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(.secondary)
                                } else {
                                    Image(systemName: willPaste ? "arrow.turn.down.left" : "doc.on.doc")
                                        .font(.system(size: 11))
                                        .foregroundStyle(.secondary)
                                        .help(willPaste ? "Paste into active app" : "Copy to clipboard")
                                }
                            }

                            Button {
                                if prompt.hasVariables {
                                    dismiss()
                                    onFillPrompt(prompt)
                                } else {
                                    model.launchPrompt(prompt, onDismiss: { dismiss() })
                                }
                            } label: {
                                DestinationIconView(
                                    resolved: resolved,
                                    installedInfo: model.installedInfo(for: resolved.target),
                                    size: 13,
                                    tint: RuneColors.ink3
                                )
                                .frame(width: 24, height: 24)
                                .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                            }
                            .buttonStyle(RuneGhostIconButtonStyle(size: 24))
                            .help("Open in \(resolved.displayName)")
                            .accessibilityLabel("Open \(prompt.title) in \(resolved.displayName)")
                        }
                    }
                }
            }

            if !model.profiles.isEmpty {
                Divider()
                Text("Skill profiles")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)

                VStack(spacing: 2) {
                    ForEach(model.profiles.prefix(4)) { profile in
                        MenuBarRowButton {
                            model.applyProfile(profile)
                        } label: {
                            Text(profile.name)
                                .font(.system(size: 12.5))
                                .lineLimit(1)
                            Spacer()
                            if model.activeProfileID == profile.id {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                        }
                    }
                }
            }

            Divider()

            HStack {
                Button("Reload") {
                    model.reloadAll()
                }
                .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 8, verticalPadding: 4, fontSize: 11.5))

                Spacer()

                Button("Quit Rune") {
                    NSApp.terminate(nil)
                }
                .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 8, verticalPadding: 4, fontSize: 11.5))
            }
        }
        .padding(12)
        .frame(width: 280)
    }
}

private struct MenuBarRowButton<Label: View>: View {
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                label()
            }
            .padding(.horizontal, 8)
            .frame(height: 29)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isHovered ? RuneColors.hoverFill : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
