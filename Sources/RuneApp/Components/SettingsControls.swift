import SwiftUI

/// Titled card of settings rows.
struct SettingsGroup<Content: View>: View {
    let title: String
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink3)
                Spacer(minLength: 8)
                if let trailing { trailing }
            }
            .padding(.horizontal, 2)
            .frame(minHeight: 20)

            VStack(spacing: 0) {
                content()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(RuneColors.raised))
            .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1))
        }
    }
}

struct SettingsDivider: View {
    var body: some View {
        Rectangle()
            .fill(RuneColors.line)
            .frame(height: 1)
            .padding(.leading, 16)
    }
}

/// Name and explanation on the left, one control on the right.
struct SettingsRow<Control: View>: View {
    let title: String
    var subtitle: String? = nil
    /// Paths stay on one line and keep both ends readable.
    var subtitleIsPath: Bool = false
    @ViewBuilder let control: () -> Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                if let subtitle {
                    Text(subtitle)
                        .font(RuneType.caption)
                        .lineSpacing(2)
                        .foregroundStyle(RuneColors.ink3)
                        .lineLimit(subtitleIsPath ? 1 : nil)
                        .truncationMode(.middle)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(subtitleIsPath ? subtitle : "")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(minHeight: 56)
    }
}

/// Ink switch. Keeps the system toggle's keyboard and VoiceOver behavior.
struct RuneSwitchToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            RuneMiniSwitch(isOn: configuration.isOn)
                .animation(.easeOut(duration: 0.14), value: configuration.isOn)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// A raised pill that opens a checkmarked menu. The label can be any view, such as keycaps.
struct RuneMenuPicker<Option: Identifiable & Equatable, Label: View>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    @ViewBuilder let label: (Option) -> Label
    let accessibilityName: String

    var body: some View {
        Menu {
            ForEach(options) { option in
                Button {
                    selection = option
                } label: {
                    if option == selection {
                        SwiftUI.Label(title(option), systemImage: "checkmark")
                    } else {
                        Text(title(option))
                    }
                }
            }
        } label: {
            HStack(spacing: 8) {
                label(selection)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(RuneColors.ink3)
            }
            .padding(.horizontal, 10)
            .frame(height: 32)
            .runeRaised(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("\(accessibilityName): \(title(selection))")
    }
}

/// Two or three choices that deserve to be visible at once.
struct RuneSegmentedPicker<Option: Identifiable & Equatable>: View {
    let options: [Option]
    @Binding var selection: Option
    let title: (Option) -> String
    var systemImage: ((Option) -> String)? = nil

    var body: some View {
        HStack(spacing: 2) {
            ForEach(options) { option in
                let isSelected = option == selection
                Button {
                    selection = option
                } label: {
                    HStack(spacing: 5) {
                        if let systemImage {
                            Image(systemName: systemImage(option))
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        Text(title(option))
                            .font(.system(size: 13, weight: .medium))
                    }
                    .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                    .padding(.horizontal, 11)
                    .frame(height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(isSelected ? RuneColors.segmentedThumb : .clear)
                            .shadow(color: .black.opacity(isSelected ? 0.08 : 0), radius: 1.5, x: 0, y: 1)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(2)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(RuneColors.controlTrack))
        .fixedSize()
    }
}
