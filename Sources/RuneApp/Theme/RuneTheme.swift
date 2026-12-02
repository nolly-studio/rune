import SwiftUI
import AppKit

/// Snow: the white, near-neutral reading of the Paper system.
/// Light: #FFFFFF page on a #F7F7F4 rail, #1A1A18 ink with the brown taken out.
/// Dark:  #1F1F1E page on a #171717 rail, #F4F4F1 ink.
/// Color is reserved for meaning: green is "on" and "copied", amber is "limited" and "needs a value".
enum RuneColors {
    static func adaptive(
        light: NSColor,
        dark: NSColor,
        highContrastLight: NSColor? = nil,
        highContrastDark: NSColor? = nil
    ) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [
                .accessibilityHighContrastDarkAqua,
                .accessibilityHighContrastAqua,
                .darkAqua,
                .aqua
            ]) {
            case .accessibilityHighContrastDarkAqua:
                return highContrastDark ?? dark
            case .accessibilityHighContrastAqua:
                return highContrastLight ?? light
            case .darkAqua:
                return dark
            default:
                return light
            }
        })
    }

    private static func hex(_ value: UInt32, alpha: CGFloat = 1) -> NSColor {
        NSColor(
            srgbRed: CGFloat((value >> 16) & 0xFF) / 255,
            green: CGFloat((value >> 8) & 0xFF) / 255,
            blue: CGFloat(value & 0xFF) / 255,
            alpha: alpha
        )
    }

    /// Ink laid over a surface at low alpha: the only way hover, selection and hairlines are drawn.
    private static func inkWash(_ light: CGFloat, dark: CGFloat) -> Color {
        adaptive(
            light: hex(0x1A1A18, alpha: light),
            dark: NSColor(white: 1, alpha: dark),
            highContrastLight: hex(0x1A1A18, alpha: min(1, light * 2.2)),
            highContrastDark: NSColor(white: 1, alpha: min(1, dark * 2.2))
        )
    }

    // MARK: - Surfaces

    /// The page: everything you read sits on this.
    static let paper = adaptive(light: hex(0xFFFFFF), dark: hex(0x1F1F1E))
    /// The navigation rail and any recessed chrome.
    static let rail = adaptive(light: hex(0xF7F7F4), dark: hex(0x171717))
    /// Pills, fields and floating bars lifted off the page.
    static let raised = adaptive(light: hex(0xFFFFFF), dark: hex(0x2B2B2A))

    // MARK: - Ink

    static let ink = adaptive(light: hex(0x1A1A18), dark: hex(0xF4F4F1))
    static let ink2 = adaptive(light: hex(0x52524E), dark: hex(0xC6C6C1))
    /// Secondary labels and metadata. >= 5.5:1 on paper, >= 4.9:1 on control tracks.
    static let ink3 = adaptive(
        light: hex(0x666661),
        dark: hex(0x9E9E99),
        highContrastLight: hex(0x454541),
        highContrastDark: hex(0xC2C2BC)
    )
    /// Quiet glyphs, placeholders, and counts. >= 4.5:1 on paper.
    static let ink4 = adaptive(
        light: hex(0x767671),
        dark: hex(0x8D8D87),
        highContrastLight: hex(0x52524E),
        highContrastDark: hex(0xB4B4AE)
    )

    // MARK: - Washes & lines

    static let wash = inkWash(0.045, dark: 0.06)
    static let washStrong = inkWash(0.065, dark: 0.085)
    static let active = inkWash(0.075, dark: 0.10)
    static let line = inkWash(0.09, dark: 0.09)
    static let lineStrong = inkWash(0.15, dark: 0.16)

    // MARK: - Meaning

    static let statusOn = adaptive(light: hex(0x286D42), dark: hex(0x74C690))
    static let statusLimited = adaptive(light: hex(0x8A5508), dark: hex(0xE0B85A))
    static let cta = ink
    static let ctaInk = paper

    // MARK: - Legacy names (sheets, Quick Picker and the composer still read these)

    static let canvas = paper
    static let cardSurface = raised
    static let listColumn = adaptive(light: hex(0xFBFBF9), dark: hex(0x1B1B1A))
    static let whisperSurface = adaptive(light: hex(0xF4F4F2), dark: hex(0x292928))
    static let codeBlockSurface = adaptive(light: hex(0xF6F6F4), dark: hex(0x262625))
    static let frostedTint = adaptive(light: hex(0xFFFFFF, alpha: 0.72), dark: hex(0x1F1F1E, alpha: 0.74))
    static let segmentedTrack = washStrong
    /// Recessed track for a control that sits on a raised card, where a wash would read as lifted in dark.
    static let controlTrack = adaptive(light: hex(0xEFEFED), dark: hex(0x191918))
    static let segmentedThumb = adaptive(light: hex(0xFFFFFF), dark: hex(0x3A3A38))
    static let selectionFill = adaptive(light: hex(0xEEEEEC), dark: hex(0x30302F))
    static let hoverFill = wash
    static let hairline = line
    static let subtleBorder = lineStrong
    static let inkPrimary = ink
    static let inkSecondary = ink2
    static let inkTertiary = ink3
    static let primaryActionBg = cta
    static let primaryActionFg = ctaInk
    static let pinActive = ink
}

// MARK: - Type & Metrics

/// One type scale for the whole window. Floor is 12.5pt; nothing in the main interface goes below it.
enum RuneType {
    /// Serif display (New York): page titles and the name of whatever is open.
    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .regular, design: .serif)
    }

    static let rowTitle = Font.system(size: 15, weight: .medium)
    static let rowMeta = Font.system(size: 13)
    static let label = Font.system(size: 14)
    static let control = Font.system(size: 13.5, weight: .medium)
    static let caption = Font.system(size: 12.5)
    static let mono = Font.system(size: 13, design: .monospaced)
}

enum RuneMetrics {
    static let railWidth: CGFloat = 244
    static let columnWidth: CGFloat = 720
    static let readingWidth: CGFloat = 680
    static let rowHeight: CGFloat = 58
    static let rowRadius: CGFloat = 12
    static let tile: CGFloat = 34
}

// MARK: - Tactile Interaction & Elevation Helpers

struct TactilePressStyle: ButtonStyle {
    var scale: CGFloat = 0.96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(!reduceMotion && configuration.isPressed ? scale : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct VisualEffectBackground: View {
    var material: NSVisualEffectView.Material = .hudWindow
    var blendingMode: NSVisualEffectView.BlendingMode = .behindWindow
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            RuneColors.paper
        } else {
            VisualEffectRepresentable(material: material, blendingMode: blendingMode)
        }
    }
}

private struct VisualEffectRepresentable: NSViewRepresentable {
    var material: NSVisualEffectView.Material
    var blendingMode: NSVisualEffectView.BlendingMode

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = blendingMode
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = material
        nsView.blendingMode = blendingMode
    }
}

extension View {
    /// Quiet lift: raised fill, one hairline ring, a whisper of shadow. Used by every pill and field.
    func runeRaised<S: InsettableShape>(_ shape: S, hovered: Bool = false) -> some View {
        runeRaised(shape, wash: shape.fill(hovered ? RuneColors.wash : .clear))
    }

    /// The same lift with a caller-drawn wash, for controls whose hover covers only part of the shape.
    func runeRaised<S: InsettableShape, Wash: View>(_ shape: S, wash: Wash) -> some View {
        self.background(
            shape
                .fill(RuneColors.raised)
                .overlay(wash)
                .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1))
                .shadow(color: .black.opacity(0.04), radius: 1, x: 0, y: 1)
        )
    }

    /// Floating bar lift: the same ring with real elevation underneath.
    func runeFloating<S: InsettableShape>(_ shape: S) -> some View {
        self.background(
            shape
                .fill(RuneColors.raised)
                .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1))
                .shadow(color: .black.opacity(0.05), radius: 3, x: 0, y: 2)
                .shadow(color: .black.opacity(0.13), radius: 18, x: 0, y: 12)
        )
    }

    /// Fades the top and bottom edges of a scrolling region, so content slides out of view softly
    /// where there is no divider line to cut against.
    func verticalEdgeFadeMask(_ length: CGFloat = 14) -> some View {
        self.mask(
            VStack(spacing: 0) {
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: length)
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: length)
            }
        )
    }

    /// Soft bottom-edge alpha fade mask for truncated text teasers (avoids opaque gradient overlays).
    func bottomFadeMask(fadeFraction: CGFloat = 0.34) -> some View {
        self.mask(
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: max(0, 1 - fadeFraction)),
                    .init(color: .clear, location: 1)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}
