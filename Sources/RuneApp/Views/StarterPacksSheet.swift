import SwiftUI
import RuneCore

/// Prompts to begin with, in the same voice as the welcome screen. Open a pack to see what is in it;
/// add the whole pack, or only the prompts you want.
struct StarterPacksSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var expandedPackID: String?

    private var remainingCount: Int {
        StarterPackCatalog.allPacks.reduce(0) { total, pack in
            total + pack.prompts.count - StarterPackCatalog.installedPromptCount(for: pack, in: model.prompts)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 0) {
                    RuneArtwork()
                        .frame(height: 148)
                        .overlay {
                            // The paper is always light, like the slip on the Save to Rune card
                            EmptyArtwork(subject: .prompts)
                                .environment(\.colorScheme, .light)
                        }
                        .clipped()

                    VStack(alignment: .leading, spacing: 0) {
                        Text("Starter packs")
                            .font(RuneType.display(30))
                            .tracking(-0.5)
                            .foregroundStyle(RuneColors.ink)

                        Text("Written for the way today's models work. Add what suits you and make it yours.")
                            .font(RuneType.label)
                            .lineSpacing(3)
                            .foregroundStyle(RuneColors.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 8)

                        if let error = model.errorBannerMessage {
                            InlineErrorBanner(message: error) { model.errorBannerMessage = nil }
                                .padding(.top, 14)
                        }

                        packs
                            .padding(.top, 22)
                    }
                    .padding(.horizontal, 32)
                    .padding(.top, 26)
                    .padding(.bottom, 28)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .hideScrollEdgeEffectOnTahoe()
            .overlay(alignment: .topTrailing) {
                closeButton
            }

            Rectangle().fill(RuneColors.line).frame(height: 1)

            footer
        }
        .frame(width: 580, height: 580)
        .background(RuneColors.paper)
    }

    private var closeButton: some View {
        Button {
            dismiss()
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(Circle().fill(.black.opacity(0.32)))
                .contentShape(Circle())
        }
        .buttonStyle(TactilePressStyle(scale: 0.94))
        .keyboardShortcut(.cancelAction)
        .padding(12)
        .help("Close (esc)")
        .accessibilityLabel("Close")
    }

    private var packs: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(spacing: 0) {
            ForEach(Array(StarterPackCatalog.allPacks.enumerated()), id: \.element.id) { index, pack in
                if index > 0 { SettingsDivider() }

                StarterPackRow(
                    pack: pack,
                    installedCount: StarterPackCatalog.installedPromptCount(for: pack, in: model.prompts),
                    isExpanded: expandedPackID == pack.id,
                    reduceMotion: reduceMotion,
                    onToggle: {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                            expandedPackID = expandedPackID == pack.id ? nil : pack.id
                        }
                    },
                    onAdd: { model.installStarterPacks([pack.id]) }
                )

                if expandedPackID == pack.id {
                    VStack(spacing: 0) {
                        ForEach(pack.prompts) { prompt in
                            StarterPromptRow(
                                prompt: prompt,
                                isAdded: StarterPackCatalog.isPromptInstalled(prompt, in: model.prompts)
                            ) {
                                model.installStarterPrompt(prompt)
                            }
                        }
                    }
                    .padding(.bottom, 10)
                    .transition(.opacity)
                }
            }
        }
        .clipShape(shape)
        .runeRaised(shape)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if remainingCount == 0 {
                Text("Every starter prompt is in your library.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
            }

            Spacer(minLength: 8)

            if remainingCount > 0 {
                Button("Add all \(remainingCount)") {
                    model.installStarterPacks(Set(StarterPackCatalog.allPacks.map(\.id)))
                }
                .buttonStyle(RuneChipButtonStyle(height: 36, horizontalPadding: 14))
            }

            Button("Done") {
                dismiss()
            }
            .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 18))
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 32)
        .frame(height: 68)
    }
}

// MARK: - Rows

private struct StarterPackRow: View {
    let pack: StarterPack
    let installedCount: Int
    let isExpanded: Bool
    let reduceMotion: Bool
    let onToggle: () -> Void
    let onAdd: () -> Void

    @State private var isHovered = false

    private var remaining: Int { pack.prompts.count - installedCount }

    private var addLabel: String {
        installedCount == 0 ? "Add" : "Add \(remaining) more"
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onToggle) {
                HStack(spacing: 14) {
                    Image(systemName: pack.systemImage)
                        .font(.system(size: 16))
                        .foregroundStyle(RuneColors.ink2)
                        .frame(width: 24)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(pack.title)
                                .font(RuneType.rowTitle)
                                .foregroundStyle(RuneColors.ink)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(isHovered || isExpanded ? RuneColors.ink3 : RuneColors.ink4)
                                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        }
                        Text(pack.subtitle)
                            .font(RuneType.rowMeta)
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 8)
                }
                .frame(height: 62)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(pack.title), \(pack.prompts.count) prompts")
            .accessibilityHint(isExpanded ? "Hides its prompts" : "Shows its prompts")

            if remaining == 0 {
                AddedLabel()
            } else {
                Button(addLabel, action: onAdd)
                    .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 13))
                    .accessibilityLabel("\(addLabel), \(pack.title)")
            }
        }
        .padding(.horizontal, 16)
        .background(isHovered && !isExpanded ? RuneColors.wash : .clear)
        .onHover { isHovered = $0 }
    }
}

private struct StarterPromptRow: View {
    let prompt: StarterPackPrompt
    let isAdded: Bool
    let onAdd: () -> Void

    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(prompt.title)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                    .lineLimit(1)
                Text(prompt.summary)
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .help(prompt.body)

            if isAdded {
                AddedLabel()
            } else {
                Button("Add", action: onAdd)
                    .buttonStyle(RuneChipButtonStyle(height: 28, horizontalPadding: 12))
                    .accessibilityLabel("Add \(prompt.title)")
            }
        }
        // Lines up with the pack's own title
        .padding(.leading, 54)
        .padding(.trailing, 16)
        .frame(height: 48)
        .background(isHovered ? RuneColors.wash : .clear)
        .contentShape(Rectangle())
        .onHover { isHovered = $0 }
    }
}

private struct AddedLabel: View {
    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "checkmark")
                .font(.system(size: 10, weight: .bold))
            Text("Added")
                .font(RuneType.caption)
        }
        .foregroundStyle(RuneColors.statusOn)
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
    }
}
