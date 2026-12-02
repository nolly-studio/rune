import SwiftUI
import AppKit
import RuneCore

/// Renders the sharpest available icon for any AI destination:
/// 1. Real macOS app icon (`NSImage`) for installed desktop harnesses & custom `.app`s
/// 2. Brand logo from `Assets/RuntimeIcons` (Claude, ChatGPT/Codex, Cursor, Gemini)
/// 3. Clean SF Symbol fallback for other web apps and custom links
struct DestinationIconView: View {
    @Environment(\.colorScheme) private var colorScheme

    let appIcon: NSImage?
    let runtimeAsset: String?
    let systemImage: String
    var size: CGFloat = 14
    var tint: Color = RuneColors.ink2

    init(
        resolved: ResolvedDestination,
        installedInfo: InstalledAppInfo?,
        size: CGFloat = 14,
        tint: Color = RuneColors.ink2
    ) {
        self.appIcon = installedInfo?.icon
        self.runtimeAsset = resolved.runtimeIconAsset
        self.systemImage = resolved.systemImage
        self.size = size
        self.tint = tint
    }

    init(
        appIcon: NSImage? = nil,
        runtimeAsset: String? = nil,
        systemImage: String = "globe",
        size: CGFloat = 14,
        tint: Color = RuneColors.ink2
    ) {
        self.appIcon = appIcon
        self.runtimeAsset = runtimeAsset
        self.systemImage = systemImage
        self.size = size
        self.tint = tint
    }

    var body: some View {
        Group {
            if let appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else if let asset = runtimeAsset, let runtime = mappedRuntime(for: asset) {
                RuntimeIconView(runtime: runtime, size: size, isActive: true)
            } else {
                Image(systemName: systemImage)
                    .font(.system(size: max(10, size * 0.82), weight: .medium))
                    .foregroundStyle(tint)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func mappedRuntime(for asset: String) -> AgentRuntime? {
        switch asset.lowercased() {
        case "claude": return .claude
        case "codex": return .codex
        case "cursor": return .cursor
        case "gemini": return .gemini
        default: return nil
        }
    }
}
