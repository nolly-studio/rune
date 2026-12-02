import AppKit
import SwiftUI

extension NSApplication {
    /// The workspace window, never one of Rune's floating panels.
    @MainActor
    var runeMainWindow: NSWindow? {
        windows.first { $0.identifier?.rawValue == "main" }
            ?? windows.first { !($0 is NSPanel) && $0.canBecomeMain }
    }
}

@MainActor
enum PanelPlacement {
    /// Fills a panel with SwiftUI content drawn edge to edge, under the hidden title bar.
    static func install<Content: View>(_ content: Content, in panel: NSPanel) {
        let hosting = NSHostingView(rootView: content)
        hosting.safeAreaRegions = []
        hosting.sizingOptions = []
        panel.contentView = hosting
    }

    /// Sizes the panel, then centers it: over Rune's window when Rune is what the user is looking at,
    /// otherwise on the screen they are working on. Sizing first matters, because a panel that has not
    /// been laid out yet reports a zero width and lands right of center.
    static func center(_ panel: NSPanel, contentSize: NSSize, overMainWindow: Bool) {
        panel.setContentSize(contentSize)

        let anchorWindow = overMainWindow ? visibleMainWindow : nil
        let mouse = NSEvent.mouseLocation
        guard let screen = anchorWindow?.screen
            ?? NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) })
            ?? NSScreen.main
            ?? NSScreen.screens.first else {
            panel.center()
            return
        }

        let bounds = screen.visibleFrame
        let anchor = anchorWindow?.frame ?? bounds
        let size = panel.frame.size
        let maxX = max(bounds.minX, bounds.maxX - size.width)
        let maxY = max(bounds.minY, bounds.maxY - size.height)
        let x = max(bounds.minX, min(anchor.midX - size.width / 2, maxX))
        let y = max(bounds.minY, min(anchor.midY - size.height / 2, maxY))
        panel.setFrameOrigin(NSPoint(x: x.rounded(), y: y.rounded()))
    }

    static var visibleMainWindow: NSWindow? {
        guard let window = NSApp.runeMainWindow, window.isVisible, !window.isMiniaturized else { return nil }
        return window
    }
}
