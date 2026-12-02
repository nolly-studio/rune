import SwiftUI
import RuneCore

/// The one question Rune needs answered before it opens: where prompts are kept.
/// Starter packs are offered by the empty library instead of standing in the way here.
struct VaultOnboardingSheet: View {
    @Environment(AppModel.self) private var model

    private var iCloudURL: URL? {
        PromptVaultStore.iCloudRuneVaultURL()
    }

    private var localDocsURL: URL {
        PromptVaultStore.documentsRuneVaultURL()
    }

    var body: some View {
        VStack(spacing: 0) {
            RuneArtwork()
                .frame(height: 168)
                .overlay {
                    // The paper is always light, like the slip on the Save to Rune card
                    EmptyArtwork(subject: .prompts)
                        .environment(\.colorScheme, .light)
                }
                .clipped()

            VStack(alignment: .leading, spacing: 0) {
                Text("Welcome to Rune")
                    .font(RuneType.display(30))
                    .tracking(-0.5)
                    .foregroundStyle(RuneColors.ink)

                Text("Prompts are plain Markdown files. Where should yours live?")
                    .font(RuneType.label)
                    .lineSpacing(3)
                    .foregroundStyle(RuneColors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 8)

                vaultChoices
                    .padding(.top, 22)

                Text("You can change this anytime. Skills already on this Mac appear by themselves.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 14)
                    .padding(.horizontal, 2)
            }
            .padding(.horizontal, 32)
            .padding(.top, 26)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(width: 580)
        .background(RuneColors.paper)
        .interactiveDismissDisabled(true)
    }

    private var vaultChoices: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(spacing: 0) {
            if let iCloudURL {
                VaultChoiceRow(
                    icon: "icloud",
                    title: "iCloud Drive",
                    subtitle: "Follows you to your other Macs.",
                    note: "Recommended"
                ) {
                    model.selectVault(url: iCloudURL)
                }
                SettingsDivider()
            }

            VaultChoiceRow(
                icon: "laptopcomputer",
                title: "This Mac",
                subtitle: "Stays in your Documents folder."
            ) {
                model.selectVault(url: localDocsURL)
            }
            SettingsDivider()

            VaultChoiceRow(
                icon: "folder",
                title: "A folder I already have…",
                subtitle: "Obsidian vaults work too. Your files stay as they are."
            ) {
                model.chooseVaultFolderWithPanel()
            }
        }
        .clipShape(shape)
        .runeRaised(shape)
    }
}

// MARK: - Pieces

private struct VaultChoiceRow: View {
    let icon: String
    let title: String
    let subtitle: String
    var note: String?
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundStyle(RuneColors.ink2)
                    .frame(width: 24)

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(RuneType.rowTitle)
                        .foregroundStyle(RuneColors.ink)
                    Text(subtitle)
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                }

                Spacer(minLength: 12)

                if let note {
                    Text(note)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }

                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isHovered ? RuneColors.ink : RuneColors.ink4)
            }
            .padding(.horizontal, 16)
            .frame(height: 62)
            .background(isHovered ? RuneColors.wash : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
    }
}
