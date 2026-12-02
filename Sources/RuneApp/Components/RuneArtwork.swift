import SwiftUI
import RuneCore

/// Grainy lichen gradient: the rail's warm white running through sage into pine, the same family as
/// Rune's one status green. The only decorative color in the app, kept to onboarding art.
struct RuneArtwork: View {
    private static let points: [SIMD2<Float>] = [
        [0, 0], [0.55, 0], [1, 0],
        [0, 0.45], [0.42, 0.58], [1, 0.4],
        [0, 1], [0.5, 1], [1, 1]
    ]

    private static let colors: [Color] = [
        rgb(0xE6E4D6), rgb(0xD3D6C0), rgb(0xA9B898),
        rgb(0xC9CFB4), rgb(0x9DB08C), rgb(0x5F7F63),
        rgb(0x8FA582), rgb(0x4F7257), rgb(0x26483A)
    ]

    var body: some View {
        MeshGradient(width: 3, height: 3, points: Self.points, colors: Self.colors)
            .overlay(Self.grain)
            .accessibilityHidden(true)
    }

    /// Cached 128×128 tileable grain texture generated once (avoids 10k+ per-redraw Canvas Path allocations).
    private static let cachedGrainImage: CGImage? = {
        let dim = 128
        let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        var pixels = [UInt8](repeating: 0, count: dim * dim * 4)
        var seed: UInt64 = 0x52554E45
        func next() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 40) / Double(1 << 24)
        }
        for i in 0..<(dim * dim) {
            // ~14% density matching original 1/7 pixel rate
            if next() < 0.145 {
                let shade: UInt8 = next() > 0.5 ? 255 : 0
                let alpha = UInt8(min(255, max(0, Int((next() * 0.16) * 255))))
                let base = i * 4
                pixels[base] = shade
                pixels[base + 1] = shade
                pixels[base + 2] = shade
                pixels[base + 3] = alpha
            }
        }
        return pixels.withUnsafeMutableBytes { raw -> CGImage? in
            guard let ptr = raw.baseAddress,
                  let ctx = CGContext(
                    data: ptr,
                    width: dim,
                    height: dim,
                    bitsPerComponent: 8,
                    bytesPerRow: dim * 4,
                    space: colorSpace,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return nil }
            return ctx.makeImage()
        }
    }()

    @ViewBuilder
    private static var grain: some View {
        if let cgImage = cachedGrainImage {
            Image(decorative: cgImage, scale: 2.0)
                .resizable(resizingMode: .tile)
                .allowsHitTesting(false)
        }
    }

    private static func rgb(_ hex: UInt32) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}

/// A slip of paper on the gradient, naming the AI apps that can write to Rune.
struct CompanionArtwork: View {
    var runtimes: [AgentRuntime] = AgentRuntime.allCases

    private let paper = Color(.sRGB, red: 0.985, green: 0.972, blue: 0.935)
    private let ink = Color(.sRGB, red: 0.13, green: 0.12, blue: 0.10)

    var body: some View {
        RuneArtwork()
            .overlay {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(alignment: .top) {
                        Text("Save to\nRune")
                            .font(RuneType.display(17))
                            .tracking(-0.25)
                            .lineSpacing(-1)
                            .foregroundStyle(ink)
                        Spacer(minLength: 0)
                        RuneMarkIcon(size: 14)
                            .foregroundStyle(ink)
                    }
                    Spacer(minLength: 0)
                    HStack(spacing: 7) {
                        ForEach(runtimes) { runtime in
                            RuntimeIconView(runtime: runtime, size: 14)
                        }
                    }
                }
                .padding(11)
                .frame(width: 124, height: 88, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(paper)
                        .shadow(color: .black.opacity(0.10), radius: 1, x: 0, y: 1)
                        .shadow(color: .black.opacity(0.22), radius: 9, x: 0, y: 5)
                )
                // The paper is always light, so the logos on it are too
                .environment(\.colorScheme, .light)
            }
            .clipped()
            .accessibilityHidden(true)
    }
}
