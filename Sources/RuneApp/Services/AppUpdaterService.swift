import AppKit
import Foundation
import Observation
#if canImport(Sparkle)
import Sparkle
#endif

/// Manages automatic updates via Sparkle 2 when configured with `SUFeedURL` and `SUPublicEDKey` in `Info.plist`.
/// Stays completely silent on local/unsigned development builds where those keys are absent.
@MainActor
@Observable
final class AppUpdaterService {
    static let shared = AppUpdaterService()

    let isConfigured: Bool
    var canCheckForUpdates: Bool = false

    #if canImport(Sparkle)
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var canCheckObservation: NSKeyValueObservation?
    #endif

    var appVersionString: String {
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    var automaticallyChecksForUpdates: Bool {
        get {
            #if canImport(Sparkle)
            return controller?.updater.automaticallyChecksForUpdates ?? false
            #else
            return false
            #endif
        }
        set {
            #if canImport(Sparkle)
            controller?.updater.automaticallyChecksForUpdates = newValue
            #endif
        }
    }

    private init() {
        let feedURL = (Bundle.main.object(forInfoDictionaryKey: "SUFeedURL") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let publicKey = (Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        #if canImport(Sparkle)
        if !feedURL.isEmpty && !publicKey.isEmpty {
            self.isConfigured = true
            let controller = SPUStandardUpdaterController(
                startingUpdater: true,
                updaterDelegate: nil,
                userDriverDelegate: nil
            )
            self.controller = controller
            self.canCheckForUpdates = controller.updater.canCheckForUpdates
            self.canCheckObservation = controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] _, change in
                let value = change.newValue ?? false
                Task { @MainActor [weak self] in
                    self?.canCheckForUpdates = value
                }
            }
        } else {
            self.isConfigured = false
            self.canCheckForUpdates = false
        }
        #else
        _ = (feedURL, publicKey)
        self.isConfigured = false
        self.canCheckForUpdates = false
        #endif
    }

    func checkForUpdates() {
        #if canImport(Sparkle)
        guard isConfigured, let controller else { return }
        controller.checkForUpdates(nil)
        #endif
    }
}
