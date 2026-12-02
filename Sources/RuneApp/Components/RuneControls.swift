import SwiftUI
import AppKit
import RuneCore

// MARK: - Button Styles

/// Quiet white pill. The only button chrome in the window besides the ink call to action.
struct RunePillButtonStyle: ButtonStyle {
    var height: CGFloat = 32
    var horizontalPadding: CGFloat = 12
    var foreground: Color = RuneColors.ink

    func makeBody(configuration: Configuration) -> some View {
        PillBody(configuration: configuration, style: self)
    }

    private struct PillBody: View {
        let configuration: ButtonStyleConfiguration
        let style: RunePillButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(RuneType.control)
                .foregroundStyle(style.foreground)
                .lineLimit(1)
                .padding(.horizontal, style.horizontalPadding)
                .frame(height: style.height)
                .runeRaised(Capsule(style: .continuous), hovered: isHovered && isEnabled)
                .contentShape(Capsule(style: .continuous))
                .opacity(isEnabled ? 1 : 0.45)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

/// A pill with two targets: the label runs the everyday action, the chevron opens the related ones.
/// Hover washes only the half under the pointer, so the two read as separate targets.
struct RuneSplitPillButton<Label: View, MenuContent: View>: View {
    var height: CGFloat = 32
    let help: String
    let menuHelp: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @ViewBuilder let menu: () -> MenuContent

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hoveredHalf: Half?
    @State private var isPressed = false

    private enum Half { case action, menu }
    private let menuWidth: CGFloat = 27

    var body: some View {
        let shape = Capsule(style: .continuous)

        HStack(spacing: 0) {
            Button(action: action) {
                label()
                    .padding(.leading, 11)
                    .padding(.trailing, 9)
                    .frame(height: height)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressReportingButtonStyle(isPressed: $isPressed))
            .onHover { setHover($0, on: .action) }
            .help(help)

            Rectangle()
                .fill(RuneColors.line)
                .frame(width: 1, height: height - 16)

            Menu {
                menu()
            } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(RuneColors.ink3)
                    // Nudged off centre so it sits optically centred inside the rounded end
                    .padding(.trailing, 2)
                    .frame(width: menuWidth, height: height)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { setHover($0, on: .menu) }
            .help(menuHelp)
            .accessibilityLabel(menuHelp)
        }
        .font(RuneType.control)
        .foregroundStyle(RuneColors.ink)
        .lineLimit(1)
        // A toolbar would otherwise squeeze the label to make room for the menu half
        .fixedSize()
        .runeRaised(
            shape,
            wash: HStack(spacing: 0) {
                wash(for: .action)
                Color.clear.frame(width: 1)
                wash(for: .menu).frame(width: menuWidth)
            }
            .clipShape(shape)
        )
        .contentShape(shape)
        .opacity(isEnabled ? 1 : 0.45)
        .scaleEffect(isPressed && !reduceMotion ? 0.98 : 1)
        .animation(.easeOut(duration: 0.1), value: isPressed)
    }

    private func wash(for half: Half) -> Color {
        hoveredHalf == half && isEnabled ? RuneColors.wash : .clear
    }

    private func setHover(_ inside: Bool, on half: Half) {
        if inside {
            hoveredHalf = half
        } else if hoveredHalf == half {
            hoveredHalf = nil
        }
    }
}

/// Draws nothing of its own; it only tells the enclosing control when the press starts and ends.
private struct PressReportingButtonStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, pressed in
                isPressed = pressed
            }
    }
}

/// Ink call to action. `tint` swaps the fill for a state such as "Copied".
struct RuneCTAButtonStyle: ButtonStyle {
    var height: CGFloat = 32
    var horizontalPadding: CGFloat = 14
    var cornerRadius: CGFloat? = nil
    var fontSize: CGFloat = 13.5
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        CTABody(configuration: configuration, style: self)
    }

    private struct CTABody: View {
        let configuration: ButtonStyleConfiguration
        let style: RuneCTAButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: style.cornerRadius ?? style.height / 2, style: .continuous)
            configuration.label
                .font(.system(size: style.fontSize, weight: .medium))
                .foregroundStyle(isEnabled ? RuneColors.ctaInk : RuneColors.ink3)
                .lineLimit(1)
                .padding(.horizontal, style.horizontalPadding)
                .frame(height: style.height)
                .background(
                    shape.fill(
                        isEnabled
                            ? (style.tint ?? RuneColors.cta).opacity(isHovered && style.tint == nil ? 0.86 : 1)
                            : RuneColors.washStrong
                    )
                )
                .contentShape(shape)
                .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? 0.97 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

/// Round ghost icon button: quiet glyph, wash on hover.
struct RuneGhostIconButtonStyle: ButtonStyle {
    var size: CGFloat = 32
    var isActive: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        GhostBody(configuration: configuration, style: self)
    }

    private struct GhostBody: View {
        let configuration: ButtonStyleConfiguration
        let style: RuneGhostIconButtonStyle
        @Environment(\.isEnabled) private var isEnabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .foregroundStyle(style.isActive || (isHovered && isEnabled) ? RuneColors.ink : RuneColors.ink3)
                .frame(width: style.size, height: style.size)
                .background(Circle().fill(isHovered && isEnabled ? RuneColors.washStrong : .clear))
                .contentShape(Circle())
                .opacity(isEnabled ? 1 : 0.4)
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

/// Text chip for filters and quick actions. Selected chips carry the selection wash.
struct RuneChipButtonStyle: ButtonStyle {
    var isSelected: Bool = false
    var height: CGFloat = 32
    var horizontalPadding: CGFloat = 12

    func makeBody(configuration: Configuration) -> some View {
        ChipBody(configuration: configuration, style: self)
    }

    private struct ChipBody: View {
        let configuration: ButtonStyleConfiguration
        let style: RuneChipButtonStyle
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .font(.system(size: 13.5, weight: style.isSelected ? .medium : .regular))
                .foregroundStyle(style.isSelected || isHovered ? RuneColors.ink : RuneColors.ink2)
                .lineLimit(1)
                .padding(.horizontal, style.horizontalPadding)
                .frame(height: style.height)
                .background(
                    Capsule(style: .continuous)
                        .fill(style.isSelected ? RuneColors.active : (isHovered ? RuneColors.wash : .clear))
                )
                .contentShape(Capsule(style: .continuous))
                .scaleEffect(configuration.isPressed && !reduceMotion ? 0.98 : 1)
                .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
                .onHover { isHovered = $0 }
        }
    }
}

// MARK: - Search

/// The page's one large field. Searches whatever library is showing.
struct RuneSearchField: View {
    @Binding var text: String
    let placeholder: String
    var isFocused: FocusState<Bool>.Binding

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

        HStack(spacing: 12) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15.5, weight: .medium))
                .foregroundStyle(RuneColors.ink3)

            TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(RuneColors.ink4))
                .textFieldStyle(.plain)
                .font(.system(size: 15.5))
                .foregroundStyle(RuneColors.ink)
                .focused(isFocused)
                .onExitCommand {
                    if text.isEmpty {
                        isFocused.wrappedValue = false
                    } else {
                        text = ""
                    }
                }

            if text.isEmpty {
                RuneKbd("⌘K")
            } else {
                Button {
                    text = ""
                    isFocused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10.5, weight: .semibold))
                }
                .buttonStyle(RuneGhostIconButtonStyle(size: 24))
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 54)
        .runeRaised(shape)
        .overlay {
            if isFocused.wrappedValue {
                shape.strokeBorder(RuneColors.ink.opacity(0.34), lineWidth: 1)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .inset(by: -2)
                    .stroke(RuneColors.ink.opacity(0.08), lineWidth: 4)
            }
        }
        .contentShape(shape)
        .onTapGesture { isFocused.wrappedValue = true }
        .animation(.easeOut(duration: 0.12), value: isFocused.wrappedValue)
    }
}

struct RuneKbd: View {
    let text: String

    init(_ text: String) {
        self.text = text
    }

    var body: some View {
        Text(text)
            .font(.system(size: 12.5))
            .tracking(0.5)
            .foregroundStyle(RuneColors.ink4)
            .fixedSize()
    }
}

/// A shortcut drawn as separate keys, so every modifier in the combination is unmistakable.
struct RuneKeycaps: View {
    enum Size {
        case small
        case regular

        var height: CGFloat { self == .small ? 18 : 22 }
        var fontSize: CGFloat { self == .small ? 11 : 12 }
        var spacing: CGFloat { self == .small ? 2 : 3 }
    }

    let keys: [String]
    var size: Size = .regular

    init(_ keys: [String], size: Size = .regular) {
        self.keys = keys
        self.size = size
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size == .small ? 5 : 6, style: .continuous)

        HStack(spacing: size.spacing) {
            ForEach(Array(keys.enumerated()), id: \.offset) { _, key in
                Text(key)
                    .font(.system(size: size.fontSize, weight: .medium))
                    .foregroundStyle(RuneColors.ink2)
                    .padding(.horizontal, key.count > 1 ? 6 : 0)
                    .frame(minWidth: size.height, minHeight: size.height, maxHeight: size.height)
                    .background(
                        shape
                            .fill(RuneColors.raised)
                            .overlay(shape.strokeBorder(RuneColors.lineStrong, lineWidth: 0.75))
                            .shadow(color: .black.opacity(0.07), radius: 0, x: 0, y: 1)
                    )
            }
        }
        .fixedSize()
        .accessibilityElement()
        .accessibilityLabel(Self.spoken(keys))
    }

    static func spoken(_ keys: [String]) -> String {
        let names = ["⌘": "Command", "⇧": "Shift", "⌥": "Option", "⌃": "Control", "↵": "Return", "↑": "Up", "↓": "Down", "esc": "Escape"]
        return keys.map { names[$0] ?? $0 }.joined(separator: "-")
    }
}

/// Keys followed by what they do, for footers and tips.
struct RuneKeyHint: View {
    let keys: [String]
    let label: String

    var body: some View {
        HStack(spacing: 6) {
            RuneKeycaps(keys, size: .small)
            Text(label)
                .font(.system(size: 12))
                .foregroundStyle(RuneColors.ink3)
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Skill Status

enum SkillTone {
    case on
    case limited
    case off

    var label: String {
        switch self {
        case .on: return "On"
        case .limited: return "Limited"
        case .off: return "Off"
        }
    }
}

extension Skill {
    /// How the skill reads at a glance. A skill that is not linked to Claude Code is off.
    var tone: SkillTone {
        guard isInClaude else { return .off }
        switch mode {
        case .on: return .on
        case .nameOnly, .userInvocableOnly: return .limited
        case .off: return .off
        }
    }

    var sessionTokens: Int {
        sessionInjectedChars == 0 ? 0 : max(1, Int((Double(sessionInjectedChars) / 4.0).rounded()))
    }

    /// Right-edge status for a list row: plain-English load or restriction when active, nothing when off.
    var statusText: String {
        guard isInClaude else {
            let otherTools = AgentRuntime.allCases.filter {
                $0 != .claude && (agentStates[$0]?.isInstalled ?? false)
            }
            if otherTools.count == 1, let only = otherTools.first {
                return "\(only.displayName) only"
            } else if otherTools.count > 1 {
                return "\(otherTools.count) tools"
            }
            return "Not linked"
        }
        switch mode {
        case .on:
            return sessionTokens > 0 ? "~\(sessionTokens) tok" : "Zero overhead"
        case .nameOnly:
            return mode.friendlyTitle
        case .userInvocableOnly:
            return mode.friendlyTitle
        case .off:
            return ""
        }
    }
}

/// Quiet 3-bar visual indicator communicating startup context load at a glance.
struct ContextLoadMeter: View {
    let band: ContextLoadBand
    var compact: Bool = false

    private static let heavyTint = RuneColors.adaptive(
        light: NSColor(srgbRed: 0.76, green: 0.25, blue: 0.22, alpha: 1),
        dark: NSColor(srgbRed: 0.91, green: 0.46, blue: 0.43, alpha: 1)
    )

    private var activeTint: Color {
        switch band {
        case .zero:
            return RuneColors.ink4
        case .light:
            return RuneColors.statusOn
        case .moderate:
            return RuneColors.statusLimited
        case .heavy:
            return Self.heavyTint
        }
    }

    var body: some View {
        let barWidth: CGFloat = compact ? 2.5 : 3
        let heights: [CGFloat] = compact ? [5.5, 8.5, 11.5] : [6.5, 9.5, 13]

        HStack(alignment: .bottom, spacing: compact ? 1.5 : 2) {
            ForEach(0..<3, id: \.self) { idx in
                let isLit = idx < band.meterLevel
                RoundedRectangle(cornerRadius: barWidth / 2, style: .continuous)
                    .fill(isLit ? activeTint : RuneColors.ink4.opacity(0.28))
                    .frame(width: barWidth, height: heights[idx])
            }
        }
        .frame(height: heights[2], alignment: .bottom)
        .accessibilityElement()
        .accessibilityLabel("Context load: \(band.label)")
    }
}

struct SkillTile: View {
    let tone: SkillTone
    var size: CGFloat = RuneMetrics.tile

    var body: some View {
        let tint: Color = {
            switch tone {
            case .on: return RuneColors.statusOn
            case .limited: return RuneColors.statusLimited
            case .off: return RuneColors.ink4
            }
        }()

        Image(systemName: "bolt")
            .font(.system(size: size * 0.44, weight: .medium))
            .foregroundStyle(tint)
            .frame(width: size, height: size)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(tone == .off ? RuneColors.wash : tint.opacity(tone == .on ? 0.13 : 0.15))
            )
            .accessibilityHidden(true)
    }
}

struct RuneStatusDot: View {
    let tone: SkillTone
    var size: CGFloat = 8

    var body: some View {
        Group {
            switch tone {
            case .on: Circle().fill(RuneColors.statusOn)
            case .limited: Circle().fill(RuneColors.statusLimited)
            case .off: Circle().strokeBorder(RuneColors.ink4, lineWidth: 1.5)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// The four skill modes as one segmented control. Compact for list rows, large for the skill page.
struct SkillModeSegment: View {
    let selected: SkillMode
    var large: Bool = false
    let onSelect: (SkillMode) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(SkillMode.allCases) { mode in
                let isSelected = selected == mode
                Button {
                    onSelect(mode)
                } label: {
                    Text(large ? mode.label : mode.shortLabel)
                        .font(.system(size: large ? 13.5 : 12.5, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                        .fixedSize()
                        .padding(.horizontal, large ? 14 : 10)
                        .frame(height: large ? 30 : 26)
                        .background {
                            if isSelected {
                                Capsule(style: .continuous)
                                    .fill(RuneColors.segmentedThumb)
                                    .overlay(Capsule(style: .continuous).strokeBorder(RuneColors.line, lineWidth: 1))
                                    .shadow(color: .black.opacity(0.06), radius: 1, x: 0, y: 1)
                            }
                        }
                        .contentShape(Capsule(style: .continuous))
                }
                .buttonStyle(TactilePressStyle(scale: 0.97))
                .help("\(mode.friendlyTitle): \(mode.friendlySummary)")
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Capsule(style: .continuous).fill(RuneColors.washStrong))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Mode")
    }
}

// MARK: - Layout & Small Pieces

/// Wrapping row for chips.
struct RuneFlowLayout: Layout {
    var horizontalSpacing: CGFloat = 6
    var verticalSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0
        var y: CGFloat = 0
        var lineHeight: CGFloat = 0
        var widest: CGFloat = 0

        for subview in subviews {
            let size = fittedSize(of: subview, maxWidth: maxWidth)
            if x > 0 && x + size.width > maxWidth {
                x = 0
                y += lineHeight + verticalSpacing
                lineHeight = 0
            }
            x += size.width + horizontalSpacing
            widest = max(widest, x - horizontalSpacing)
            lineHeight = max(lineHeight, size.height)
        }
        return CGSize(width: maxWidth.isFinite ? maxWidth : widest, height: y + lineHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = fittedSize(of: subview, maxWidth: bounds.width)
            if x > bounds.minX && x + size.width > bounds.maxX {
                x = bounds.minX
                y += lineHeight + verticalSpacing
                lineHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + horizontalSpacing
            lineHeight = max(lineHeight, size.height)
        }
    }

    /// A chip wider than the row is offered the row's width, so it truncates instead of overflowing.
    private func fittedSize(of subview: LayoutSubview, maxWidth: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        guard ideal.width > maxWidth else { return ideal }
        return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: ideal.height))
    }
}

/// Quiet label above a group of rows ("Today", "On").
struct RuneGroupLabel: View {
    let text: String
    var count: Int? = nil

    var body: some View {
        HStack(spacing: 6) {
            Text(text)
            if let count {
                Text("\(count)")
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink4)
            }
        }
        .font(RuneType.rowMeta)
        .foregroundStyle(RuneColors.ink3)
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

/// Centered serif message for an empty list.
struct RuneEmptyState<Actions: View>: View {
    var artwork: EmptyArtwork.Subject?
    /// Height already spoken for on the page. Nil sits just under whatever is above, as search results do.
    var reservedHeight: CGFloat? = 160
    let title: String
    let message: String
    @ViewBuilder var actions: () -> Actions

    var body: some View {
        VStack(spacing: 0) {
            if let artwork {
                EmptyArtwork(subject: artwork)
                    .id(title)
                    .padding(.bottom, 30)
            }
            Text(title)
                .font(RuneType.display(22))
                .tracking(-0.2)
                .foregroundStyle(RuneColors.ink)
                .multilineTextAlignment(.center)
            Text(message)
                .font(RuneType.label)
                .foregroundStyle(RuneColors.ink3)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 340)
                .padding(.top, 8)
            actions()
                .padding(.top, 22)
        }
        .frame(maxWidth: .infinity)
        .modifier(FillRemainingHeight(reserved: reservedHeight))
    }
}

/// Centers an empty state in what the window leaves below the page title.
private struct FillRemainingHeight: ViewModifier {
    let reserved: CGFloat?

    func body(content: Content) -> some View {
        if let reserved {
            content.containerRelativeFrame(.vertical, alignment: .center) { height, _ in
                max(height - reserved, 360)
            }
        } else {
            content
                .padding(.top, 24)
                .padding(.bottom, 16)
        }
    }
}

/// Back pill shown on every focus page. Names where it returns to.
struct RuneBackButton: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .lineLimit(1)
            }
        }
        .buttonStyle(RunePillButtonStyle(horizontalPadding: 11, foreground: RuneColors.ink2))
        .keyboardShortcut("[", modifiers: .command)
        .help("Back to \(title) (esc)")
    }
}

// MARK: - Toolbar & Scroll Chrome

/// Pushes the items after it to the trailing edge. With no window title or principal item,
/// macOS otherwise packs every toolbar item against the traffic lights.
struct RuneToolbarFlexibleSpace: ToolbarContent {
    var body: some ToolbarContent {
        ToolbarItem(placement: .automatic) {
            Spacer()
        }
        .hideGlassBackgroundOnTahoe()
    }
}

extension ToolbarContent {
    /// Rune draws its own pills, so the system glass capsule behind toolbar items is turned off on macOS 26+.
    @ToolbarContentBuilder
    func hideGlassBackgroundOnTahoe() -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            self.sharedBackgroundVisibility(.hidden)
        } else {
            self
        }
    }
}

extension View {
    @ViewBuilder
    func hideScrollEdgeEffectOnTahoe() -> some View {
        if #available(macOS 26.0, *) {
            self.scrollEdgeEffectHidden(true, for: .all)
        } else {
            self
        }
    }
}

// MARK: - Dates

@MainActor
enum RuneDates {
    private static var initializedObservers = false
    private static var todayStart: TimeInterval = 0
    private static var tomorrowStart: TimeInterval = 0
    private static var yesterdayStart: TimeInterval = 0
    private static var currentYear: Int = 0
    private static var dayLabelCache: [Int: String] = [:]
    private static var timeLabelCache: [Int: String] = [:]

    private static let sameYearDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return f
    }()

    private static let otherYearDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.setLocalizedDateFormatFromTemplate("MMMdyyyy")
        return f
    }()

    private static let shortTimeFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private static func ensureFreshReference(now: Date = Date()) {
        if !initializedObservers {
            initializedObservers = true
            let center = NotificationCenter.default
            let invalidate: @Sendable (Notification) -> Void = { _ in
                Task { @MainActor in
                    RuneDates.resetCaches()
                }
            }
            center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: nil, using: invalidate)
            center.addObserver(forName: NSLocale.currentLocaleDidChangeNotification, object: nil, queue: nil, using: invalidate)
            center.addObserver(forName: .NSSystemTimeZoneDidChange, object: nil, queue: nil, using: invalidate)
        }
        let nowSec = now.timeIntervalSinceReferenceDate
        if tomorrowStart == 0 || nowSec >= tomorrowStart || nowSec < todayStart {
            let cal = Calendar.autoupdatingCurrent
            let start = cal.startOfDay(for: now)
            todayStart = start.timeIntervalSinceReferenceDate
            tomorrowStart = cal.date(byAdding: .day, value: 1, to: start)?.timeIntervalSinceReferenceDate ?? (todayStart + 86_400)
            yesterdayStart = cal.date(byAdding: .day, value: -1, to: start)?.timeIntervalSinceReferenceDate ?? (todayStart - 86_400)
            currentYear = cal.component(.year, from: now)
            dayLabelCache.removeAll(keepingCapacity: true)
        }
    }

    private static func resetCaches() {
        todayStart = 0
        tomorrowStart = 0
        yesterdayStart = 0
        dayLabelCache.removeAll(keepingCapacity: true)
        timeLabelCache.removeAll(keepingCapacity: true)
        sameYearDayFormatter.locale = Locale.autoupdatingCurrent
        sameYearDayFormatter.timeZone = TimeZone.autoupdatingCurrent
        otherYearDayFormatter.locale = Locale.autoupdatingCurrent
        otherYearDayFormatter.timeZone = TimeZone.autoupdatingCurrent
        shortTimeFormatter.locale = Locale.autoupdatingCurrent
        shortTimeFormatter.timeZone = TimeZone.autoupdatingCurrent
    }

    /// Group heading for a prompt's last edit: Today, Yesterday, then "Wed, Nov 25".
    static func dayLabel(for date: Date) -> String {
        ensureFreshReference()
        let sec = date.timeIntervalSinceReferenceDate
        if sec >= todayStart && sec < tomorrowStart { return "Today" }
        if sec >= yesterdayStart && sec < todayStart { return "Yesterday" }

        let cal = Calendar.autoupdatingCurrent
        let dayKey = Int(cal.startOfDay(for: date).timeIntervalSinceReferenceDate)
        if let cached = dayLabelCache[dayKey] {
            return cached
        }
        let label: String
        if cal.component(.year, from: date) == currentYear {
            label = sameYearDayFormatter.string(from: date)
        } else {
            label = otherYearDayFormatter.string(from: date)
        }
        if dayLabelCache.count > 1_024 {
            dayLabelCache.removeAll(keepingCapacity: true)
        }
        dayLabelCache[dayKey] = label
        return label
    }

    static func dayLabel(for date: Date, calendar: Calendar, now: Date) -> String {
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        if calendar.component(.year, from: date) == calendar.component(.year, from: now) {
            return date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    static func timeLabel(for date: Date) -> String {
        ensureFreshReference()
        let minuteKey = Int(floor(date.timeIntervalSinceReferenceDate / 60.0))
        if let cached = timeLabelCache[minuteKey] {
            return cached
        }
        let label = shortTimeFormatter.string(from: date)
        if timeLabelCache.count > 4_096 {
            timeLabelCache.removeAll(keepingCapacity: true)
        }
        timeLabelCache[minuteKey] = label
        return label
    }
}
