import AppKit
import SwiftUI

/// A chromeless dialog: no traffic lights, one close button inside the content.
final class SettingsPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class SettingsPanelController {
    static let shared = SettingsPanelController()
    static let contentSize = NSSize(width: 780, height: 580)

    private var panel: SettingsPanel?

    func show(model: AppModel) {
        let panel = self.panel ?? makePanel(model: model)
        self.panel = panel

        NSApp.activate(ignoringOtherApps: true)
        if !panel.isVisible {
            PanelPlacement.center(panel, contentSize: Self.contentSize, overMainWindow: true)
            // Stays above the workspace and moves with it, the way a dialog should
            PanelPlacement.visibleMainWindow?.addChildWindow(panel, ordered: .above)
        }
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        guard let panel else { return }
        panel.parent?.removeChildWindow(panel)
        panel.orderOut(nil)
        NSApp.runeMainWindow?.makeKey()
    }

    private func makePanel(model: AppModel) -> SettingsPanel {
        let panel = SettingsPanel(
            contentRect: NSRect(origin: .zero, size: Self.contentSize),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        panel.title = "Settings"
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isMovableByWindowBackground = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.isFloatingPanel = false
        panel.animationBehavior = .alertPanel
        PanelPlacement.install(
            SettingsView(onClose: { [weak self] in self?.close() })
                .environment(model),
            in: panel
        )
        return panel
    }
}
