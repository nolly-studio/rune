import SwiftUI
import AppKit
import RuneCore

struct ExportShareSheet: View {
    let target: ExportTarget

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    @State private var copiedChatSnippet = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var shareRequest: SharePickerRequest?

    private var exportItemCount: Int {
        model.exportableItemCount(for: target)
    }

    private var hasExportableContent: Bool {
        exportItemCount > 0
    }

    private var isMultiFileMarkdownExport: Bool {
        switch target {
        case .prompt, .skill:
            return false
        case .prompts, .folder, .setupBundle:
            return true
        }
    }

    private var targetIcon: String {
        switch target {
        case .prompt: return "doc.text"
        case .prompts: return "square.stack"
        case .folder: return "folder"
        case .skill: return "bolt"
        case .setupBundle: return "shippingbox"
        }
    }

    private var targetSubtitle: String {
        switch target {
        case .prompt(let prompt):
            let folderLabel = prompt.folder.isEmpty ? "Vault root" : prompt.folder
            let varCount = prompt.variables.count
            if varCount > 0 {
                return "\(folderLabel) · \(varCount) \(varCount == 1 ? "variable" : "variables")"
            }
            return folderLabel

        case .prompts(let items, _):
            return "\(items.count) \(items.count == 1 ? "prompt" : "prompts") selected"

        case .folder:
            return "Folder · \(exportItemCount) \(exportItemCount == 1 ? "prompt" : "prompts")"

        case .skill(let skill):
            if skill.supportingFiles.isEmpty {
                return "Agent skill · SKILL.md"
            }
            return "Agent skill · SKILL.md + \(skill.supportingFiles.count) \(skill.supportingFiles.count == 1 ? "file" : "files")"

        case .setupBundle(_, let skills, let prompts, let mcpServers):
            var parts: [String] = ["Setup bundle"]
            if !skills.isEmpty {
                parts.append("\(skills.count) \(skills.count == 1 ? "skill" : "skills")")
            }
            if !prompts.isEmpty {
                parts.append("\(prompts.count) \(prompts.count == 1 ? "prompt" : "prompts")")
            }
            if !mcpServers.isEmpty {
                parts.append("\(mcpServers.count) \(mcpServers.count == 1 ? "MCP" : "MCPs")")
            }
            return parts.joined(separator: " · ")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    Text("Share & Export")
                        .font(RuneType.display(25))
                        .tracking(-0.35)
                        .foregroundStyle(RuneColors.ink)

                    Spacer()

                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(RuneGhostIconButtonStyle(size: 30))
                    .help("Close")
                    .accessibilityLabel("Close Share & Export")
                }

                if let error = model.errorBannerMessage {
                    InlineErrorBanner(message: error) { model.errorBannerMessage = nil }
                }

                // Target summary well
                HStack(spacing: 12) {
                    Image(systemName: targetIcon)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                        .frame(width: 34, height: 34)
                        .background(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(RuneColors.washStrong)
                        )

                    VStack(alignment: .leading, spacing: 2) {
                        Text(target.displayTitle)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(RuneColors.ink)
                            .lineLimit(1)

                        Text(targetSubtitle)
                            .font(.system(size: 12))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)
                }
                .padding(12)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(RuneColors.whisperSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(RuneColors.hairline, lineWidth: 1)
                )

                if !hasExportableContent {
                    Text("There are no prompts in this selection to share or export yet.")
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                }

                // 4 calm share / export action rows
                VStack(spacing: 8) {
                    ExportActionRow(
                        icon: copiedChatSnippet ? "checkmark" : "doc.on.clipboard",
                        iconTint: copiedChatSnippet ? RuneColors.statusOn : RuneColors.ink,
                        title: copiedChatSnippet ? "Copied for Slack / Notion" : "Copy for Slack / Notion",
                        subtitle: "Clean Markdown without frontmatter, ready to paste in chat or docs.",
                        trailingSymbol: copiedChatSnippet ? "checkmark" : "doc.on.doc",
                        trailingTint: copiedChatSnippet ? RuneColors.statusOn : RuneColors.ink3
                    ) {
                        triggerCopyChatShare()
                    }
                    .disabled(!hasExportableContent)

                    ExportActionRow(
                        icon: "shippingbox",
                        iconTint: RuneColors.ink,
                        title: "Save as .runepack Bundle",
                        subtitle: "Single drag-and-drop file teammates can open straight in Rune.",
                        trailingSymbol: "chevron.right",
                        trailingTint: RuneColors.ink3
                    ) {
                        model.saveRunePack(for: target)
                    }
                    .disabled(!hasExportableContent)

                    ExportActionRow(
                        icon: isMultiFileMarkdownExport ? "folder.badge.plus" : "doc.plaintext",
                        iconTint: RuneColors.ink,
                        title: "Export Markdown",
                        subtitle: isMultiFileMarkdownExport
                            ? "Save plain .md files preserving folders."
                            : "Save as a portable .md file.",
                        trailingSymbol: "chevron.right",
                        trailingTint: RuneColors.ink3
                    ) {
                        model.exportMarkdown(for: target)
                    }
                    .disabled(!hasExportableContent)

                    ExportActionRow(
                        icon: "square.and.arrow.up",
                        iconTint: RuneColors.ink,
                        title: "Share…",
                        subtitle: "Send via AirDrop, Messages, Mail, or other macOS apps.",
                        trailingSymbol: "chevron.right",
                        trailingTint: RuneColors.ink3
                    ) {
                        triggerSystemSharePicker()
                    }
                    .background(SharingServicePickerAnchor(request: shareRequest))
                    .disabled(!hasExportableContent)
                }
            }
            .padding(26)

            Rectangle().fill(RuneColors.hairline).frame(height: 1)

            HStack {
                Spacer()
                Button("Done") {
                    dismiss()
                }
                .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 16))
                .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 26)
            .frame(height: 56)
        }
        .frame(width: 468)
        .background(RuneColors.paper)
        .onDisappear {
            copyFeedbackTask?.cancel()
        }
    }

    private func triggerCopyChatShare() {
        model.copyChatShareSnippet(for: target)
        copyFeedbackTask?.cancel()
        withAnimation(.easeOut(duration: 0.14)) {
            copiedChatSnippet = true
        }
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                copiedChatSnippet = false
            }
        }
    }

    private func triggerSystemSharePicker() {
        do {
            let fileURL = try model.makeTemporaryShareURL(for: target)
            shareRequest = SharePickerRequest(url: fileURL)
        } catch {
            model.errorBannerMessage = error.localizedDescription
        }
    }
}

private struct ExportActionRow: View {
    let icon: String
    let iconTint: Color
    let title: String
    let subtitle: String
    let trailingSymbol: String
    let trailingTint: Color
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(iconTint)
                    .frame(width: 30, height: 30)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(RuneColors.wash)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(RuneColors.ink)
                        .lineLimit(1)

                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(RuneColors.ink2)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 8)

                Image(systemName: trailingSymbol)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovered && isEnabled ? RuneColors.ink : trailingTint)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .runeRaised(
                RoundedRectangle(cornerRadius: 12, style: .continuous),
                hovered: isHovered && isEnabled
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .opacity(isEnabled ? 1 : 0.48)
        }
        .buttonStyle(TactilePressStyle(scale: 0.99))
        .onHover { isHovered = $0 }
    }
}

private struct SharePickerRequest: Equatable, Sendable {
    let id: UUID
    let url: URL

    init(id: UUID = UUID(), url: URL) {
        self.id = id
        self.url = url
    }
}

private struct SharingServicePickerAnchor: NSViewRepresentable {
    let request: SharePickerRequest?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let current = request, context.coordinator.lastHandledID != current.id else {
            return
        }
        context.coordinator.lastHandledID = current.id
        let shareURL = current.url

        Task { @MainActor in
            guard nsView.window != nil else { return }
            let picker = NSSharingServicePicker(items: [shareURL])
            picker.show(relativeTo: nsView.bounds, of: nsView, preferredEdge: .minY)
        }
    }

    @MainActor
    final class Coordinator {
        var lastHandledID: UUID?
    }
}
