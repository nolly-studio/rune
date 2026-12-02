import SwiftUI
import RuneCore

/// Shown when another AI app reports that macOS will not let it into the vault.
/// Rune cannot grant that permission for another app, so it takes the user to the switch
/// and offers the one fix it can carry out itself: moving the vault somewhere unprotected.
struct VaultAccessSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let request: VaultAccessRequest

    @State private var isMoving = false
    @State private var moveError: String?
    /// The new location, once the vault has been moved from this sheet.
    @State private var movedTo: String?

    private var app: String {
        request.appName ?? "your AI app"
    }

    private var vaultPath: String {
        Self.displayPath(model.vaultStore.vaultURL)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let movedTo {
                header(
                    title: "Vault moved",
                    lead: "It is now at \(movedTo), where no app needs permission. Go back to \(app) and ask it to try again. It finds the new place by itself."
                )
            } else if let location = model.protectedVaultLocation {
                header(
                    title: "Let \(app) open your vault",
                    lead: "Your vault is in \(location.displayName). macOS keeps that folder private from other apps until you allow each one, and Rune cannot do that for you."
                )

                SettingsGroup(title: "Allow it in System Settings") {
                    step(1, title: "Open Files & Folders", detail: "Under Privacy & Security.") {
                        Button("Open Settings") {
                            model.openFilesAndFoldersSettings()
                        }
                        .buttonStyle(RuneCTAButtonStyle())
                    }
                    SettingsDivider()
                    step(2, title: "Turn on \(location.settingsSwitchName) for \(app)", detail: listingHint)
                    SettingsDivider()
                    step(3, title: "Go back to \(app) and ask it to try again")
                }
                .padding(.top, 20)

                if let destination = model.unprotectedVaultDestination {
                    SettingsGroup(title: "Or skip the permission") {
                        SettingsRow(
                            title: "Move the vault to \(Self.displayPath(destination))",
                            subtitle: "Folders outside \(location.displayName) need no permission from any app. Everything in the vault moves with it."
                        ) {
                            Button(isMoving ? "Moving…" : "Move vault") {
                                moveVault()
                            }
                            .buttonStyle(RunePillButtonStyle())
                            .disabled(isMoving)
                        }

                        if let moveError {
                            SettingsDivider()
                            Text(moveError)
                                .font(RuneType.caption)
                                .foregroundStyle(RuneColors.statusLimited)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 16)
                                .padding(.vertical, 10)
                        }
                    }
                    .padding(.top, 20)
                }
            } else {
                header(
                    title: "macOS is not blocking this vault",
                    lead: "Your vault is at \(vaultPath), outside the folders macOS keeps private. If \(app) still cannot save there, check that it is allowed to write outside its project folder."
                )
            }

            HStack {
                Spacer()
                if movedTo != nil || model.protectedVaultLocation == nil {
                    Button("Done") { dismiss() }
                        .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 18))
                        .keyboardShortcut(.defaultAction)
                        .disabled(isMoving)
                } else {
                    // "Open Settings" is the one ink button while there is still something to do
                    Button("Done") { dismiss() }
                        .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 18))
                        .keyboardShortcut(.defaultAction)
                        .disabled(isMoving)
                }
            }
            .padding(.top, 24)
        }
        .padding(28)
        .frame(width: 520)
        .background(RuneColors.paper)
        .interactiveDismissDisabled(isMoving)
        .background {
            Button("", action: {
                guard !isMoving else { return }
                dismiss()
            })
                .keyboardShortcut(.cancelAction)
                .opacity(0)
                .accessibilityHidden(true)
        }
    }

    // MARK: - Pieces

    private func header(title: String, lead: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(RuneType.display(26))
                .tracking(-0.4)
                .foregroundStyle(RuneColors.ink)
                .fixedSize(horizontal: false, vertical: true)

            Text(lead)
                .font(RuneType.label)
                .lineSpacing(3)
                .foregroundStyle(RuneColors.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func step(_ number: Int, title: String, detail: String? = nil) -> some View {
        step(number, title: title, detail: detail) { EmptyView() }
    }

    private func step<Control: View>(
        _ number: Int,
        title: String,
        detail: String? = nil,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Text("\(number)")
                .font(.system(size: 12.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(RuneColors.ink2)
                .frame(width: 22, height: 22)
                .background(Circle().fill(RuneColors.washStrong))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                    .fixedSize(horizontal: false, vertical: true)
                if let detail {
                    Text(detail)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Step \(number). \(title). \(detail ?? "")")

            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
    }

    /// macOS lists the app that was refused, which is not always the name the user knows it by.
    private var listingHint: String {
        guard request.appName != nil else {
            return "It is listed under its own name, or as the terminal you run it in."
        }
        let others = request.alsoListedAs
        if others.isEmpty {
            return "It may be listed as the terminal you run it in."
        }
        return "It may be listed as \(others.formatted(.list(type: .or))), or as the terminal you run it in."
    }

    private func moveVault() {
        guard !isMoving, let destination = model.unprotectedVaultDestination else { return }
        let label = Self.displayPath(destination)
        isMoving = true
        moveError = nil
        Task {
            let failure = await model.moveVaultOutOfProtectedFolder()
            isMoving = false
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                if let failure {
                    moveError = failure
                } else {
                    movedTo = label
                }
            }
        }
    }

    private static func displayPath(_ url: URL) -> String {
        (url.path as NSString).abbreviatingWithTildeInPath
    }
}
