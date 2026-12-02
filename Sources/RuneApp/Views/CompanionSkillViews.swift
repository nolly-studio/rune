import SwiftUI
import RuneCore

// MARK: - Onboarding card

/// Invites the user to install the skill that lets their AI apps write to Rune, then confirms it.
struct CompanionSkillCard: View {
    /// Which page it sits on, so it talks about what that page holds.
    var library: WorkspaceLibrary = .prompts

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isCardHovered = false
    @State private var isDismissHovered = false

    private var isInstalled: Bool { model.isCompanionInstalled }

    private var title: String {
        isInstalled ? "Your AI apps can save to Rune" : "Create \(library.rawValue.lowercased()) from your AI apps"
    }

    private var subtitle: String {
        if isInstalled {
            return "Start a new chat and try: “\(AppModel.companionExample(for: library))”."
        }
        let names = model.detectedRuntimes.map(\.displayName).formatted(.list(type: .or))
        let who = names.isEmpty ? "Claude, Codex, Cursor or Gemini" : names
        switch library {
        case .prompts:
            return "Install the skill, then ask \(who) to save a prompt. It appears here right away."
        case .skills:
            return "Install Save to Rune, then ask \(who) to turn your work into a skill. It appears here right away."
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)

        HStack(spacing: 18) {
            CompanionArtwork()
                .frame(width: 160, height: 116)
                .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 5) {
                Text(title)
                    .font(RuneType.display(20))
                    .tracking(-0.3)
                    .foregroundStyle(RuneColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                Text(subtitle)
                    .font(.system(size: 13.5))
                    .lineSpacing(2.5)
                    .foregroundStyle(RuneColors.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(spacing: 6) {
                if isInstalled {
                    Button {
                        model.copyCompanionExample(for: library)
                    } label: {
                        Text("Copy example").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 0))

                    Button {
                        model.showCompanionSheet = true
                    } label: {
                        Text("Manage apps").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RuneCardSecondaryButtonStyle())
                } else {
                    Button {
                        let detected = model.detectedRuntimes
                        if detected.isEmpty {
                            model.showCompanionSheet = true
                        } else {
                            model.installCompanionSkill(runtimes: detected)
                        }
                    } label: {
                        Text("Install skill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 0))

                    Button {
                        model.showCompanionSheet = true
                    } label: {
                        Text("How it works").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(RuneCardSecondaryButtonStyle())
                }
            }
            .frame(width: 124)
        }
        .padding(.leading, 10)
        .padding(.trailing, 18)
        .padding(.vertical, 10)
        .runeRaised(shape)
        .contentShape(shape)
        .onHover { isCardHovered = $0 }
        .overlay(alignment: .topTrailing) {
            Button {
                if reduceMotion {
                    model.dismissCompanionCard()
                } else {
                    withAnimation(.easeOut(duration: 0.16)) {
                        model.dismissCompanionCard()
                    }
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(RuneColors.ink)
                    .frame(width: 26, height: 26)
                    .background(
                        Circle()
                            .fill(RuneColors.raised)
                            .overlay(Circle().strokeBorder(RuneColors.line, lineWidth: 1))
                            .shadow(color: .black.opacity(0.10), radius: 4, x: 0, y: 2)
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(TactilePressStyle(scale: 0.94))
            // Half of it hangs outside the card, so it keeps itself visible while pointed at
            .onHover { isDismissHovered = $0 }
            .opacity(isCardHovered || isDismissHovered ? 1 : 0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isCardHovered || isDismissHovered)
            .offset(x: 9, y: -9)
            .help("Dismiss. You can install it later in Settings")
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Dismiss") { model.dismissCompanionCard() }
    }
}

private struct RuneCardSecondaryButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(RuneType.control)
            .foregroundStyle(RuneColors.ink)
            .frame(height: 36)
            .background(Capsule(style: .continuous).fill(isHovered ? RuneColors.active : RuneColors.wash))
            .contentShape(Capsule(style: .continuous))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .onHover { isHovered = $0 }
    }
}

// MARK: - Runtime rows (sheet and settings)

/// One row per AI app. A switch links or unlinks the installed skill; turning the first one on installs it.
struct CompanionRuntimeRows: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        ForEach(Array(AgentRuntime.allCases.enumerated()), id: \.element) { index, runtime in
            if index > 0 { SettingsDivider() }
            row(runtime)
        }

        // The window's error banner sits behind the sheet and the settings dialog
        if let error = model.errorBannerMessage {
            SettingsDivider()
            Text(error)
                .font(RuneType.caption)
                .foregroundStyle(RuneColors.statusLimited)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
    }

    private func row(_ runtime: AgentRuntime) -> some View {
        let isLinked = model.companionSkill?.agentStates[runtime]?.isInstalled ?? false
        let isDetected = runtime.isSetUp(in: model.skillStore.homeDirectory)

        return HStack(spacing: 12) {
            RuntimeIconView(runtime: runtime, size: 20, isActive: isDetected || isLinked)

            VStack(alignment: .leading, spacing: 2) {
                Text(runtime.displayName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                Text(isLinked ? "Can save prompts and skills to Rune" : (isDetected ? "Found on this Mac" : "Not found on this Mac"))
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
            }

            Spacer(minLength: 12)

            Toggle("Save to Rune from \(runtime.displayName)", isOn: Binding(
                get: { isLinked },
                set: { enabled in
                    if enabled {
                        model.installCompanionSkill(runtimes: [runtime])
                    } else if let skill = model.companionSkill {
                        model.toggleAgent(runtime, for: skill)
                    }
                }
            ))
            .labelsHidden()
            .toggleStyle(RuneSwitchToggleStyle())
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }
}

// MARK: - How it works

struct CompanionSkillSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private let examples = [
        AppModel.companionExample,
        "Tag and organize my Rune prompts by topic",
        "Use my Rune prompt for architecture review",
        AppModel.companionSkillExample
    ]

    var body: some View {
        VStack(spacing: 0) {
            CompanionArtwork()
                .frame(height: 132)
                .overlay(alignment: .topTrailing) {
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

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text("Save & organize from your AI apps")
                        .font(RuneType.display(26))
                        .tracking(-0.4)
                        .foregroundStyle(RuneColors.ink)

                    Text("Rune adds a small skill (and bundled CLI) to the apps you choose so they can save, search, tag, and organize prompts in your vault right away. Nothing leaves your Mac through Rune.")
                        .font(RuneType.label)
                        .lineSpacing(3)
                        .foregroundStyle(RuneColors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 8)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Things to ask")
                            .font(RuneType.rowMeta)
                            .foregroundStyle(RuneColors.ink3)
                        ForEach(examples, id: \.self) { example in
                            Text("“\(example)”")
                                .font(RuneType.label)
                                .foregroundStyle(RuneColors.ink)
                                .textSelection(.enabled)
                        }
                    }
                    .padding(.top, 18)

                    SettingsGroup(title: "Apps") {
                        CompanionRuntimeRows()
                    }
                    .padding(.top, 18)
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
            }

            Rectangle()
                .fill(RuneColors.line)
                .frame(height: 1)

            HStack(spacing: 8) {
                if let skill = model.companionSkill {
                    Button("View skill") {
                        dismiss()
                        model.section = .skills
                        model.openSkill(skill.id)
                    }
                    .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 14))
                }
                Button("Copy MCP config") {
                    model.copyMCPServerConfig()
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 14))
                .help("Copy stdio MCP config for Claude Desktop, Cursor, or any MCP client")
                Spacer()
                if model.isCompanionInstalled || model.detectedRuntimes.isEmpty {
                    Button("Done") { dismiss() }
                        .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 18))
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Install for \(model.detectedRuntimes.count == 1 ? model.detectedRuntimes[0].displayName : "all \(model.detectedRuntimes.count) apps")") {
                        if model.installCompanionSkill(runtimes: model.detectedRuntimes) {
                            dismiss()
                        }
                    }
                    .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 18))
                    .keyboardShortcut(.defaultAction)
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
        }
        .frame(width: 520)
        .frame(maxHeight: 680)
        .background(RuneColors.paper)
    }
}
