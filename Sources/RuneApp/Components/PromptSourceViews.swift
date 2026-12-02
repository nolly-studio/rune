import SwiftUI
import AppKit
import RuneCore

/// One credit as a pill: where it came from, who, and a quiet detail. Linked credits open in the browser.
struct PromptSourcePill: View {
    @Environment(AppModel.self) private var model
    let source: PromptSource
    @State private var isHovered = false

    private var avatarURLs: [URL] {
        model.showsSourceAvatars ? source.avatarURLs : []
    }

    var body: some View {
        if let url = source.url {
            Button {
                NSWorkspace.shared.open(url)
            } label: {
                content
            }
            .buttonStyle(TactilePressStyle(scale: 0.98))
            .onHover { isHovered = $0 }
            .help(url.absoluteString)
            .contextMenu {
                Button("Open Link") { NSWorkspace.shared.open(url) }
                Button("Copy Link") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(url.absoluteString, forType: .string)
                }
            }
            .accessibilityLabel([source.label, source.detail].filter { !$0.isEmpty }.joined(separator: ", "))
            .accessibilityAddTraits(.isLink)
        } else {
            content
                .help(source.label)
        }
    }

    private var content: some View {
        HStack(spacing: 6) {
            Group {
                if let avatar = SourceAvatarStore.shared.image(for: avatarURLs) {
                    Image(nsImage: avatar)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 18, height: 18)
                        .background(Color.white)
                        .clipShape(Circle())
                        .padding(.leading, -4)
                        .accessibilityHidden(true)
                } else {
                    icon
                        .frame(width: 13, height: 13)
                        .foregroundStyle(RuneColors.ink2)
                }
            }
            .task(id: avatarURLs) {
                await SourceAvatarStore.shared.load(avatarURLs)
            }

            Text(source.label)
                .foregroundStyle(RuneColors.ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(1)

            if !source.detail.isEmpty {
                Text(source.detail)
                    .foregroundStyle(RuneColors.ink3)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }

            if source.url != nil {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(isHovered ? RuneColors.ink : RuneColors.ink4)
            }
        }
        .font(RuneType.rowMeta)
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(Capsule(style: .continuous).fill(isHovered ? RuneColors.wash : .clear))
        .overlay(Capsule(style: .continuous).strokeBorder(RuneColors.line, lineWidth: 1))
        .contentShape(Capsule(style: .continuous))
    }

    @ViewBuilder
    private var icon: some View {
        switch source.kind {
        case .x:
            BrandGlyph(name: "source-x", fallback: "link")
                .padding(1)
        case .github:
            BrandGlyph(name: "source-github", fallback: "chevron.left.forwardslash.chevron.right")
        case .youtube:
            symbol("play.rectangle")
        case .web:
            symbol("globe")
        case .text:
            symbol("quote.opening")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(RuneColors.ink3)
    }
}

/// Single-color brand mark that takes the surrounding foreground style.
struct BrandGlyph: View {
    let name: String
    let fallback: String

    var body: some View {
        if let image = RuntimeIconLoader.image(named: name) {
            Image(nsImage: image)
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .accessibilityHidden(true)
        } else {
            Image(systemName: fallback)
                .font(.system(size: 11.5, weight: .medium))
                .accessibilityHidden(true)
        }
    }
}

/// A labelled line in a page's metadata block. Labels share one column so values line up.
struct MetadataRow<Content: View>: View {
    let label: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label)
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink3)
                .frame(width: 64, height: 28, alignment: .leading)
            content()
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
        }
    }
}
