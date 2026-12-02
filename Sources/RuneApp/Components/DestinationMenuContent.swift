import SwiftUI
import RuneCore

/// Grouped menu items for launching a prompt into any installed desktop harness,
/// custom destination (Project / Custom GPT / Mac app), or web AI app.
struct DestinationLaunchMenuItems: View {
    @Environment(AppModel.self) private var model

    let activeDestinationID: String
    let onLaunchID: (String) -> Void
    var onOpenSettings: (() -> Void)? = nil

    var body: some View {
        let installedHarnesses = model.installedBuiltInHarnesses
        let customWeb = model.destinationPayload.customWebDestinations
        let customApps = model.destinationPayload.customDesktopDestinations

        if !installedHarnesses.isEmpty {
            Section("Desktop Apps") {
                ForEach(installedHarnesses) { harness in
                    Button {
                        onLaunchID(harness.id)
                    } label: {
                        menuLabel(
                            title: harness.displayName,
                            systemImage: harness.systemImage,
                            isActive: activeDestinationID == harness.id
                        )
                    }
                }
            }
        }

        if !customWeb.isEmpty || !customApps.isEmpty {
            Section("Custom Destinations") {
                ForEach(customApps) { app in
                    Button {
                        onLaunchID(app.id)
                    } label: {
                        menuLabel(
                            title: app.name,
                            systemImage: "app",
                            isActive: activeDestinationID == app.id
                        )
                    }
                }
                ForEach(customWeb) { web in
                    Button {
                        onLaunchID(web.id)
                    } label: {
                        menuLabel(
                            title: web.name,
                            systemImage: web.iconSymbol.isEmpty ? "globe" : web.iconSymbol,
                            isActive: activeDestinationID == web.id
                        )
                    }
                }
            }
        }

        Section("Web AI") {
            ForEach(WebDestinationCatalog.allWebTargets) { web in
                Button {
                    onLaunchID(web.id)
                } label: {
                    menuLabel(
                        title: web.displayName,
                        systemImage: web.systemImage,
                        isActive: activeDestinationID == web.id
                    )
                }
            }
        }

        Divider()

        Button("Manage Destinations…") {
            if let onOpenSettings {
                onOpenSettings()
            } else {
                model.openSettings(tab: .destinations)
            }
        }
    }

    @ViewBuilder
    private func menuLabel(title: String, systemImage: String, isActive: Bool) -> some View {
        if isActive {
            Label(title, systemImage: "checkmark")
        } else {
            Label(title, systemImage: systemImage)
        }
    }
}

/// Grouped menu items for assigning a default AI destination to a prompt or folder.
struct DestinationDefaultPickerMenuItems: View {
    @Environment(AppModel.self) private var model

    let currentSelectionID: String?
    let inheritTitle: String
    let onSelect: (String?) -> Void
    var onOpenSettings: (() -> Void)? = nil

    var body: some View {
        let installedHarnesses = model.installedBuiltInHarnesses
        let customWeb = model.destinationPayload.customWebDestinations
        let customApps = model.destinationPayload.customDesktopDestinations

        Button {
            onSelect(nil)
        } label: {
            if currentSelectionID == nil {
                Label(inheritTitle, systemImage: "checkmark")
            } else {
                Text(inheritTitle)
            }
        }

        Divider()

        Section("Smart (Desktop if Installed)") {
            ForEach(SmartAIProvider.allCases) { provider in
                Button {
                    onSelect(provider.rawValue)
                } label: {
                    selectionLabel(
                        title: provider.displayName,
                        systemImage: provider.systemImage,
                        isSelected: currentSelectionID == provider.rawValue
                    )
                }
            }
        }

        if !installedHarnesses.isEmpty {
            Section("Installed Desktop Apps") {
                ForEach(installedHarnesses) { harness in
                    Button {
                        onSelect(harness.id)
                    } label: {
                        selectionLabel(
                            title: harness.displayName,
                            systemImage: harness.systemImage,
                            isSelected: currentSelectionID == harness.id
                        )
                    }
                }
            }
        }

        if !customWeb.isEmpty || !customApps.isEmpty {
            Section("Custom Destinations") {
                ForEach(customApps) { app in
                    Button {
                        onSelect(app.id)
                    } label: {
                        selectionLabel(
                            title: app.name,
                            systemImage: "app",
                            isSelected: currentSelectionID == app.id
                        )
                    }
                }
                ForEach(customWeb) { web in
                    Button {
                        onSelect(web.id)
                    } label: {
                        selectionLabel(
                            title: web.name,
                            systemImage: web.iconSymbol.isEmpty ? "globe" : web.iconSymbol,
                            isSelected: currentSelectionID == web.id
                        )
                    }
                }
            }
        }

        Section("Web AI") {
            ForEach(WebDestinationCatalog.allWebTargets) { web in
                Button {
                    onSelect(web.id)
                } label: {
                    selectionLabel(
                        title: web.displayName,
                        systemImage: web.systemImage,
                        isSelected: currentSelectionID == web.id
                    )
                }
            }
        }

        Divider()

        Button("Manage Destinations…") {
            if let onOpenSettings {
                onOpenSettings()
            } else {
                model.openSettings(tab: .destinations)
            }
        }
    }

    @ViewBuilder
    private func selectionLabel(title: String, systemImage: String, isSelected: Bool) -> some View {
        if isSelected {
            Label(title, systemImage: "checkmark")
        } else {
            Label(title, systemImage: systemImage)
        }
    }
}
