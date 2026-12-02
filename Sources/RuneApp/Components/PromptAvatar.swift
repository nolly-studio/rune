import SwiftUI
import RuneCore

/// Precomputed monogram descriptor so row rendering allocates zero `NSColor`s or hashes during scroll.
struct PromptMonogram: Equatable, Sendable {
    let initial: String
    let tintIndex: Int

    static let tintCount = 5

    static func make(from name: String) -> PromptMonogram {
        let initial = name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "•"
        // Not hashValue: that changes every launch
        let seed = name.lowercased().unicodeScalars.reduce(UInt32(5381)) { ($0 &* 33) ^ $1.value }
        return PromptMonogram(initial: initial, tintIndex: Int(seed % UInt32(tintCount)))
    }
}

/// Who a prompt came from, as a picture. Falls back to an initial on a tint from Rune's own palette:
/// the author's when there is a credit, the prompt's when it is your own.
struct PromptAvatar: View, Equatable {
    let monogram: PromptMonogram
    let avatarURLs: [URL]
    let showsSourceAvatars: Bool
    var size: CGFloat = RuneMetrics.tile

    @State private var loaded: (urls: [URL], image: NSImage)?

    nonisolated static func == (lhs: PromptAvatar, rhs: PromptAvatar) -> Bool {
        lhs.monogram == rhs.monogram &&
        lhs.showsSourceAvatars == rhs.showsSourceAvatars &&
        lhs.size == rhs.size &&
        (!lhs.showsSourceAvatars || lhs.avatarURLs == rhs.avatarURLs)
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.265, style: .continuous)
        let matchingLoaded = (loaded?.urls == avatarURLs) ? loaded?.image : nil
        let resolvedImage: NSImage? = showsSourceAvatars && !avatarURLs.isEmpty
            ? (matchingLoaded ?? SourceAvatarStore.shared.image(for: avatarURLs))
            : nil

        Group {
            if let image = resolvedImage {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
                    .frame(width: size, height: size)
                    // Icons with a transparent ground stay legible in dark mode
                    .background(Color.white)
            } else {
                MonogramTile(monogram: monogram, size: size)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 0.75))
        .background {
            // Only schedule a background fetch task when source avatars are enabled AND not already in memory.
            if showsSourceAvatars, !avatarURLs.isEmpty, resolvedImage == nil {
                Color.clear.task(id: avatarURLs) {
                    let fetched = await SourceAvatarStore.shared.load(avatarURLs)
                    if !Task.isCancelled, let fetched {
                        loaded = (avatarURLs, fetched)
                    }
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// A serif initial on one of five quiet mineral tints. Precomputes adaptive colors once at startup.
private struct MonogramTile: View, Equatable {
    let monogram: PromptMonogram
    let size: CGFloat

    nonisolated static func == (lhs: MonogramTile, rhs: MonogramTile) -> Bool {
        lhs.monogram == rhs.monogram && lhs.size == rhs.size
    }

    private struct TintPair {
        let bg: Color
        let fg: Color
    }

    private static let palette: [TintPair] = [
        TintPair(bg: color(0xE9EDE2, 0x2C332A), fg: color(0x4C5F45, 0xB9C9B0)), // sage
        TintPair(bg: color(0xEFEAE0, 0x35302A), fg: color(0x6B5B43, 0xD3C3A8)), // sand
        TintPair(bg: color(0xE5EAEC, 0x293134), fg: color(0x465C66, 0xAFC3CC)), // slate
        TintPair(bg: color(0xEFE6E2, 0x362C2A), fg: color(0x75534A, 0xD6B5AA)), // clay
        TintPair(bg: color(0xEBEBE7, 0x30302E), fg: color(0x5A5A54, 0xC2C2BB))  // stone
    ]

    var body: some View {
        let tint = Self.palette[monogram.tintIndex % Self.palette.count]
        Text(monogram.initial)
            .font(RuneType.display(size * 0.5))
            .foregroundStyle(tint.fg)
            .frame(width: size, height: size)
            .background(tint.bg)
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
