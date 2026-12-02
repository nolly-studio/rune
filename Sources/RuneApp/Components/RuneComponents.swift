import SwiftUI
import AppKit
import RuneCore

struct RuneMarkIcon: View {
    var size: CGFloat = 14

    var body: some View {
        Canvas { ctx, sz in
            let w = sz.width
            let h = sz.height
            var path = Path()
            // Minimal geometric ᚱ Rune glyph
            path.move(to: CGPoint(x: w * 0.30, y: h * 0.14))
            path.addLine(to: CGPoint(x: w * 0.30, y: h * 0.86))
            path.move(to: CGPoint(x: w * 0.30, y: h * 0.20))
            path.addLine(to: CGPoint(x: w * 0.72, y: h * 0.44))
            path.addLine(to: CGPoint(x: w * 0.30, y: h * 0.64))
            path.move(to: CGPoint(x: w * 0.50, y: h * 0.54))
            path.addLine(to: CGPoint(x: w * 0.74, y: h * 0.86))
            ctx.stroke(
                path,
                with: .foreground,
                style: StrokeStyle(lineWidth: max(1.4, w * 0.115), lineCap: .round, lineJoin: .round)
            )
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct SkillStatusDot: View {
    let mode: SkillMode
    let isInstalledInClaude: Bool
    var size: CGFloat = 5.5

    var body: some View {
        Group {
            if !isInstalledInClaude || mode == .off {
                Circle()
                    .strokeBorder(RuneColors.inkTertiary.opacity(0.55), lineWidth: 1)
            } else if mode == .on {
                Circle()
                    .fill(RuneColors.statusOn)
            } else {
                Circle()
                    .fill(RuneColors.statusLimited)
            }
        }
        .frame(width: size, height: size)
    }
}

/// How far a bottom-pinned bar reaches up from the window's bottom edge, so toasts can sit above it.
struct BottomBarClearanceKey: PreferenceKey {
    static let defaultValue: CGFloat = 0

    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

struct ToastHUD: View {
    let message: String
    var action: ToastAction?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.system(size: 11.5, weight: .semibold))
                .accessibilityHidden(true)
            Text(message)
                .font(RuneType.control)
                .lineLimit(1)
            if let action {
                Button(action: action.perform) {
                    Text(action.title)
                        .font(.system(size: 13.5, weight: .semibold))
                        .underline()
                        .frame(height: 40)
                        .padding(.leading, 6)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .foregroundStyle(RuneColors.ctaInk)
        .padding(.horizontal, 16)
        .frame(height: 40)
        .background(
            Capsule(style: .continuous)
                .fill(RuneColors.cta)
                .shadow(color: .black.opacity(0.18), radius: 14, x: 0, y: 6)
        )
        .accessibilityElement(children: action == nil ? .combine : .contain)
        .onAppear {
            if let window = NSApp.keyWindow ?? NSApp.mainWindow {
                NSAccessibility.post(
                    element: window,
                    notification: .announcementRequested,
                    userInfo: [.announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue]
                )
            }
        }
    }
}

/// Compact inline alert banner for modal sheets and floating panels so errors are never hidden behind dialogs.
struct InlineErrorBanner: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12))
                .foregroundStyle(RuneColors.statusLimited)
                .accessibilityHidden(true)
            Text(message)
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button("Dismiss", action: onDismiss)
                .buttonStyle(.plain)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(RuneColors.ink2)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(RuneColors.statusLimited.opacity(0.12))
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(RuneColors.statusLimited.opacity(0.28), lineWidth: 1)
                )
        )
        .accessibilityElement(children: .contain)
    }
}

// MARK: - Sheet & Composer Controls (onboarding, import, Quick Picker, skill properties)

/// Pure monochrome Apple-style mini switch (avoids garish system-blue controls in Pure Neutral UI).
struct RuneMiniSwitch: View {
    let isOn: Bool

    private static let offKnobColor = RuneColors.adaptive(light: .white, dark: NSColor(white: 0.78, alpha: 1))

    var body: some View {
        ZStack(alignment: isOn ? .trailing : .leading) {
            RoundedRectangle(cornerRadius: 9, style: .circular)
                .fill(isOn ? RuneColors.inkPrimary : RuneColors.subtleBorder)
                .frame(width: 30, height: 17)

            Circle()
                .fill(isOn ? RuneColors.primaryActionFg : Self.offKnobColor)
                .shadow(color: .black.opacity(0.14), radius: 1, x: 0, y: 0.5)
                .frame(width: 13, height: 13)
                .padding(2)
        }
    }
}

/// Primary solid monochrome capsule CTA (~31pt tall, crisp disabled state, zero macOS 26 Capsule stroke artifacts).
struct RunePrimaryButtonStyle: ButtonStyle {
    var horizontalPadding: CGFloat = 16
    var verticalPadding: CGFloat = 7.5
    var fontSize: CGFloat = 12.5
    var fillOverride: Color? = nil
    var foregroundOverride: Color? = nil

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shouldScale = isEnabled && configuration.isPressed && !reduceMotion
        let activeBg = fillOverride ?? RuneColors.primaryActionBg
        let activeFg = foregroundOverride ?? RuneColors.primaryActionFg

        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(isEnabled ? activeFg : RuneColors.inkTertiary.opacity(0.62))
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .circular)
                    .fill(isEnabled ? activeBg.opacity(isHovered ? 0.87 : 1.0) : RuneColors.whisperSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .circular)
                    .strokeBorder(isEnabled ? .clear : RuneColors.hairline, lineWidth: 0.75)
            )
            .scaleEffect(shouldScale ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.1), value: shouldScale)
            .onHover { isHovered = $0 }
    }
}

/// Secondary tonal pill button (~30pt tall, subtle surface + crisp border).
struct RuneTonalButtonStyle: ButtonStyle {
    var horizontalPadding: CGFloat = 13
    var verticalPadding: CGFloat = 6.5
    var fontSize: CGFloat = 12.5

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shouldScale = isEnabled && configuration.isPressed && !reduceMotion

        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(isEnabled ? RuneColors.inkPrimary : RuneColors.inkTertiary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .circular)
                    .fill(
                        configuration.isPressed && isEnabled
                            ? RuneColors.selectionFill
                            : (isHovered && isEnabled ? RuneColors.selectionFill.opacity(0.8) : RuneColors.whisperSurface)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .circular)
                    .strokeBorder(isHovered && isEnabled ? RuneColors.subtleBorder : RuneColors.hairline, lineWidth: 0.75)
            )
            .opacity(isEnabled ? 1.0 : 0.45)
            .scaleEffect(shouldScale ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.1), value: shouldScale)
            .onHover { isHovered = $0 }
    }
}

/// Quiet borderless pill button with hover tint (~29pt tall).
struct RuneQuietButtonStyle: ButtonStyle {
    var horizontalPadding: CGFloat = 12
    var verticalPadding: CGFloat = 6.5
    var fontSize: CGFloat = 12.5

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shouldScale = isEnabled && configuration.isPressed && !reduceMotion

        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(isHovered && isEnabled ? RuneColors.inkPrimary : RuneColors.inkSecondary)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .circular)
                    .fill(
                        configuration.isPressed && isEnabled
                            ? RuneColors.selectionFill
                            : (isHovered && isEnabled ? RuneColors.hoverFill : .clear)
                    )
            )
            .opacity(isEnabled ? 1.0 : 0.4)
            .scaleEffect(shouldScale ? 0.96 : 1.0)
            .animation(.easeOut(duration: 0.1), value: shouldScale)
            .onHover { isHovered = $0 }
    }
}

/// Elevated white/charcoal card-surface pill button for recessed wells.
struct RuneElevatedButtonStyle: ButtonStyle {
    var horizontalPadding: CGFloat = 15
    var verticalPadding: CGFloat = 7
    var fontSize: CGFloat = 12.5

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let shouldScale = isEnabled && configuration.isPressed && !reduceMotion

        configuration.label
            .font(.system(size: fontSize, weight: .medium))
            .foregroundStyle(isEnabled ? RuneColors.inkPrimary : RuneColors.ink4)
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .circular)
                    .fill(RuneColors.cardSurface)
                    .shadow(color: .black.opacity(isEnabled && isHovered ? 0.08 : 0.05), radius: isEnabled && isHovered ? 5 : 2.5, x: 0, y: 1)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .circular)
                    .strokeBorder(isEnabled && isHovered ? RuneColors.subtleBorder : RuneColors.hairline, lineWidth: 0.75)
            )
            .opacity(isEnabled ? 1.0 : 0.55)
            .scaleEffect(shouldScale ? 0.96 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: shouldScale)
            .onHover { isHovered = $0 }
    }
}
