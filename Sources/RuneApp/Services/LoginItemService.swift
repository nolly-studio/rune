import Foundation
import ServiceManagement

@MainActor
final class LoginItemService {
    static let shared = LoginItemService()

    private init() {}

    var status: SMAppService.Status {
        SMAppService.mainApp.status
    }

    var isEnabled: Bool {
        status == .enabled || status == .requiresApproval
    }

    var requiresApproval: Bool {
        status == .requiresApproval
    }

    var statusDescription: String {
        switch status {
        case .enabled:
            return "Rune starts automatically when you sign in."
        case .requiresApproval:
            return "Requires approval in System Settings → General → Login Items."
        case .notRegistered, .notFound:
            // macOS also reports .notFound for an app that has simply never been registered
            return "Start Rune automatically when you log in to your Mac."
        @unknown default:
            return "Manage automatic startup in System Settings."
        }
    }

    func setEnabled(_ enabled: Bool) throws {
        if enabled {
            try SMAppService.mainApp.register()
        } else {
            try SMAppService.mainApp.unregister()
        }
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }
}
