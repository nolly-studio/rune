import SwiftUI
import AppKit
import RuneCore

struct RuntimeIconView: View {
    @Environment(\.colorScheme) private var colorScheme
    let runtime: AgentRuntime
    var size: CGFloat = 15
    var isActive: Bool = true

    private var iconBaseName: String {
        switch runtime {
        case .claude:
            return "claude"
        case .codex:
            return colorScheme == .dark ? "codex-dark" : "codex-light"
        case .cursor:
            return colorScheme == .dark ? "cursor-dark" : "cursor-light"
        case .gemini:
            return "gemini"
        }
    }

    private var opticalScale: CGFloat {
        // The knot fills only two thirds of its official SVG viewBox; this matches the other marks
        runtime == .codex ? 1.4 : 1.0
    }

    var body: some View {
        Group {
            if let nsImage = RuntimeIconLoader.image(named: iconBaseName) {
                Image(nsImage: nsImage)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(opticalScale)
                    .opacity(isActive ? 1.0 : 0.42)
            } else {
                Circle()
                    .fill(isActive ? RuneColors.statusOn : RuneColors.inkTertiary.opacity(0.35))
                    .frame(width: 7, height: 7)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Brand marks from `RuntimeIcons`. Prefers the SVG so marks stay sharp at any size.
@MainActor
enum RuntimeIconLoader {
    private static var cache: [String: NSImage] = [:]

    static func image(named name: String) -> NSImage? {
        if let cached = cache[name] {
            return cached
        }

        for ext in ["svg", "png"] {
            // 1. Inside bundled Rune.app/Contents/Resources/RuntimeIcons
            // 2. Fallback for `swift run` from repository root
            let candidates = [
                Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "RuntimeIcons"),
                URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
                    .appendingPathComponent("Assets/RuntimeIcons/\(name).\(ext)")
            ]
            for url in candidates.compactMap({ $0 }) {
                if let image = NSImage(contentsOf: url), image.isValid {
                    cache[name] = image
                    return image
                }
            }
        }
        return nil
    }
}
