import SwiftUI
import RuneCore

/// Who a prompt came from, as a picture. Falls back to an initial on a tint from Rune's own palette:
/// the author's when there is a credit, the prompt's when it is your own.
struct PromptAvatar: View {
    @Environment(AppModel.self) private var model
    let sources: [PromptSource]
    let title: String
    var size: CGFloat = RuneMetrics.tile

    private var urls: [URL] {
        model.showsSourceAvatars ? PromptAttribution.avatarURLs(for: sources) : []
    }

    var body: some View {
        let urls = urls
        let shape = RoundedRectangle(cornerRadius: size * 0.265, style: .continuous)

        Group {
            if let image = SourceAvatarStore.shared.image(for: urls) {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    // Icons with a transparent ground stay legible in dark mode
                    .background(Color.white)
            } else {
                MonogramTile(name: PromptAttribution.byline(for: sources) ?? title, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 0.75))
        .task(id: urls) {
            await SourceAvatarStore.shared.load(urls)
        }
        .accessibilityHidden(true)
    }
}

/// A serif initial on one of five quiet mineral tints. The same name always gets the same tint.
private struct MonogramTile: View {
    let name: String
    let size: CGFloat

    private static let tints: [(light: UInt32, dark: UInt32, ink: UInt32, darkInk: UInt32)] = [
        (0xE9EDE2, 0x2C332A, 0x4C5F45, 0xB9C9B0), // sage
        (0xEFEAE0, 0x35302A, 0x6B5B43, 0xD3C3A8), // sand
        (0xE5EAEC, 0x293134, 0x465C66, 0xAFC3CC), // slate
        (0xEFE6E2, 0x362C2A, 0x75534A, 0xD6B5AA), // clay
        (0xEBEBE7, 0x30302E, 0x5A5A54, 0xC2C2BB)  // stone
    ]

    private var initial: String {
        name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "•"
    }

    var body: some View {
        // Not hashValue: that changes every launch
        let seed = name.lowercased().unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) ^ $1.value }
        let tint = Self.tints[Int(seed % UInt32(Self.tints.count))]

        Text(initial)
            .font(RuneType.display(size * 0.5))
            .foregroundStyle(Self.color(tint.ink, tint.darkInk))
            .frame(width: size, height: size)
            .background(Self.color(tint.light, tint.dark))
    }

    private static func color(_ light: UInt32, _ dark: UInt32) -> Color {
        RuneColors.adaptive(light: nsColor(light), dark: nsColor(dark))
    }

    private static func nsColor(_ hex: UInt32) -> NSColor {
        NSColor(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }
}
