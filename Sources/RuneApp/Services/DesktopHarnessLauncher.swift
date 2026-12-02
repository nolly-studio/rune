import Foundation
import AppKit
import RuneCore

/// Unified, readiness-aware delivery engine for both native macOS desktop AI harnesses
/// and web destinations (Claude Projects, Custom GPTs, enterprise portals, built-in web apps).
///
/// Tiered Desktop Delivery:
/// 1. Verified Deep Link Prefill (zero Accessibility permission needed, works warm & cold)
/// 2. Activate / Open App + AX Readiness Poll + Optional New-Chat Shortcut + Direct Paste
/// 3. Guaranteed Clipboard Backup (never loses prompt text, always displays honest feedback)
@MainActor
final class DesktopHarnessLauncher {
    static let shared = DesktopHarnessLauncher()

    enum DeliveryKind: Equatable, Sendable {
        case openedViaDeepLink
        case pastedIntoDesktop
        case openedDesktopCopied
        case openedWebPrefilled
        case openedWebLongPromptCopied
        case openedWebCopied
        case openedWebFallback
        case unavailableDesktopCopied
        case failedCopied
    }

    struct LaunchOutcome: Equatable, Sendable {
        let displayName: String
        let kind: DeliveryKind
        let customNote: String?

        var didOpen: Bool {
            switch kind {
            case .unavailableDesktopCopied, .failedCopied:
                return false
            default:
                return true
            }
        }

        var toastMessage: String {
            if let customNote, !customNote.isEmpty {
                return customNote
            }
            switch kind {
            case .openedViaDeepLink:
                return "Opened in \(displayName)"
            case .pastedIntoDesktop:
                return "Pasted into \(displayName)"
            case .openedDesktopCopied:
                return "Opened \(displayName) — prompt copied, press ⌘V"
            case .openedWebPrefilled:
                return "Opened in \(displayName)"
            case .openedWebLongPromptCopied:
                return "Opened \(displayName) — long prompt copied, press ⌘V"
            case .openedWebCopied:
                return "Opened \(displayName) — prompt copied, press ⌘V"
            case .openedWebFallback:
                return "Opened \(displayName)"
            case .unavailableDesktopCopied:
                return "\(displayName) isn’t installed — prompt copied"
            case .failedCopied:
                return "Couldn’t open \(displayName) — prompt copied"
            }
        }
    }

    private var activeLaunchTask: Task<LaunchOutcome, Never>?

    private init() {}

    /// Launches `destination` with `promptText`, always keeping a clipboard backup and dismissing
    /// any floating panel before activating the target app.
    @discardableResult
    func launch(
        promptText: String,
        destination: ResolvedDestination,
        installedBundleIDs: Set<String>,
        onDismiss: @escaping @MainActor () -> Void = {}
    ) async -> LaunchOutcome {
        activeLaunchTask?.cancel()

        // Always place the rendered prompt on the clipboard immediately as a zero-loss safety net.
        DirectPasteService.shared.writeToPasteboard(promptText)
        onDismiss()

        let task = Task<LaunchOutcome, Never> { @MainActor [weak self] in
            guard let self else {
                return LaunchOutcome(displayName: destination.displayName, kind: .failedCopied, customNote: nil)
            }
            switch destination.target {
            case .desktopApp(
                _,
                let displayName,
                _,
                _,
                let matchedBundleID,
                let behavior,
                let deepLinkSpec,
                let webFallbackURL,
                _,
                _
            ):
                return await self.launchDesktopHarness(
                    promptText: promptText,
                    displayName: displayName,
                    matchedBundleID: matchedBundleID,
                    behavior: behavior,
                    deepLinkSpec: deepLinkSpec,
                    webFallbackURL: webFallbackURL,
                    fallbackNote: destination.fallbackNote
                )

            case .web(
                _,
                let displayName,
                _,
                let urlString,
                let prefillMode,
                let preferDesktopRouting,
                _,
                _
            ):
                return await self.launchWebDestination(
                    promptText: promptText,
                    displayName: displayName,
                    urlString: urlString,
                    prefillMode: prefillMode,
                    preferDesktopRouting: preferDesktopRouting,
                    installedBundleIDs: installedBundleIDs,
                    fallbackNote: destination.fallbackNote
                )
            }
        }

        activeLaunchTask = task
        return await task.value
    }

    // MARK: - Desktop Harness Execution

    private func launchDesktopHarness(
        promptText: String,
        displayName: String,
        matchedBundleID: String?,
        behavior: DesktopDeliveryBehavior,
        deepLinkSpec: DesktopDeepLinkSpec?,
        webFallbackURL: URL?,
        fallbackNote: String?
    ) async -> LaunchOutcome {
        guard let matchedBundleID,
              let appInfo = InstalledHarnessDetector.shared.installedInfo(for: matchedBundleID) else {
            if let webFallbackURL, NSWorkspace.shared.open(webFallbackURL) {
                return LaunchOutcome(
                    displayName: displayName,
                    kind: .openedWebFallback,
                    customNote: fallbackNote ?? "\(displayName) isn’t installed — opened web version, press ⌘V"
                )
            }
            return LaunchOutcome(
                displayName: displayName,
                kind: .unavailableDesktopCopied,
                customNote: fallbackNote
            )
        }

        // Tier 1: Verified Deep Link Prefill (e.g., claude://claude.ai/new?q=... or codex://new?prompt=...)
        if let deepLinkSpec,
           deepLinkSpec.supportsQueryPrefill,
           (!deepLinkSpec.onlyForNewChat || behavior.kind == .newChat),
           InstalledHarnessDetector.shared.supportsScheme(deepLinkSpec.scheme, appInfo: appInfo),
           let resolvedLink = deepLinkSpec.resolve(for: promptText),
           resolvedLink.usedQueryPrefill {
            let opened = await openURL(resolvedLink.url, explicitlyWith: appInfo.appURL)
            if opened {
                return LaunchOutcome(
                    displayName: displayName,
                    kind: .openedViaDeepLink,
                    customNote: nil
                )
            }
        }

        // Tier 2: Launch / Activate + Readiness-Polled Direct Paste
        let runningBefore = NSRunningApplication.runningApplications(withBundleIdentifier: appInfo.bundleID)
            .first(where: { !$0.isTerminated })
        let wasAlreadyRunning = (runningBefore != nil)

        // Special case: non-query deep link opener (e.g., raycast://ai-chat) to land directly in AI Chat pane
        var activatedApp: NSRunningApplication?
        if let deepLinkSpec,
           !deepLinkSpec.supportsQueryPrefill,
           InstalledHarnessDetector.shared.supportsScheme(deepLinkSpec.scheme, appInfo: appInfo),
           let openOnlyURL = URL(string: deepLinkSpec.baseURLString) {
            let opened = await openURL(openOnlyURL, explicitlyWith: appInfo.appURL)
            if opened {
                activatedApp = NSRunningApplication.runningApplications(withBundleIdentifier: appInfo.bundleID)
                    .first(where: { !$0.isTerminated })
            }
        }

        if activatedApp == nil {
            activatedApp = await openOrActivateApplication(at: appInfo.appURL, bundleID: appInfo.bundleID)
        }

        guard let targetApp = activatedApp else {
            return LaunchOutcome(displayName: displayName, kind: .failedCopied, customNote: nil)
        }

        // If user chose Copy Only or Accessibility isn't granted, stop cleanly with clipboard backup.
        guard behavior != .activateAndCopyOnly,
              DirectPasteService.shared.isAccessibilityTrusted else {
            return LaunchOutcome(
                displayName: displayName,
                kind: .openedDesktopCopied,
                customNote: nil
            )
        }

        let readiness = await DirectPasteService.shared.waitForAppReadiness(
            pid: targetApp.processIdentifier,
            wasAlreadyRunning: wasAlreadyRunning
        )

        guard readiness == .ready else {
            return LaunchOutcome(
                displayName: displayName,
                kind: .openedDesktopCopied,
                customNote: nil
            )
        }

        // If configured to start a fresh chat and the app was already open (cold launches normally open a fresh composer),
        // send the harness's new-chat shortcut before pasting.
        if case .newChatThenPaste(let shortcut) = behavior,
           wasAlreadyRunning,
           let shortcut {
            _ = DirectPasteService.shared.postKeyShortcut(shortcut)
            try? await Task.sleep(for: .milliseconds(210))

            guard !Task.isCancelled,
                  NSWorkspace.shared.frontmostApplication?.processIdentifier == targetApp.processIdentifier else {
                return LaunchOutcome(
                    displayName: displayName,
                    kind: .openedDesktopCopied,
                    customNote: nil
                )
            }
        }

        // Final frontmost guard right before posting ⌘V so we never paste into the wrong app.
        guard !Task.isCancelled,
              NSWorkspace.shared.frontmostApplication?.processIdentifier == targetApp.processIdentifier else {
            return LaunchOutcome(
                displayName: displayName,
                kind: .openedDesktopCopied,
                customNote: nil
            )
        }

        let pasted = DirectPasteService.shared.postPasteCommand()
        return LaunchOutcome(
            displayName: displayName,
            kind: pasted ? .pastedIntoDesktop : .openedDesktopCopied,
            customNote: nil
        )
    }

    // MARK: - Web Destination Execution

    private func launchWebDestination(
        promptText: String,
        displayName: String,
        urlString: String,
        prefillMode: WebPrefillMode,
        preferDesktopRouting: Bool,
        installedBundleIDs: Set<String>,
        fallbackNote: String?
    ) async -> LaunchOutcome {
        guard let resolution = AIDestinationURLBuilder.resolveWebLaunch(
            urlString: urlString,
            prefillMode: prefillMode,
            promptText: promptText,
            preferDesktopRouting: preferDesktopRouting,
            installedBundleIDs: installedBundleIDs
        ) else {
            return LaunchOutcome(displayName: displayName, kind: .failedCopied, customNote: nil)
        }

        // Smart Desktop Routing for Claude Project URLs when Claude.app is installed
        if let projectDeepLink = resolution.desktopProjectDeepLinkURL,
           let bundleID = resolution.desktopProjectBundleID,
           let appInfo = InstalledHarnessDetector.shared.installedInfo(for: bundleID),
           InstalledHarnessDetector.shared.supportsScheme("claude", appInfo: appInfo) {
            let openedDesktop = await openURL(projectDeepLink, explicitlyWith: appInfo.appURL)
            if openedDesktop {
                return LaunchOutcome(
                    displayName: displayName,
                    kind: .openedDesktopCopied,
                    customNote: "Opened \(displayName) in Claude Desktop — prompt copied, press ⌘V"
                )
            }
        }

        let opened = NSWorkspace.shared.open(resolution.url)
        guard opened else {
            return LaunchOutcome(displayName: displayName, kind: .failedCopied, customNote: nil)
        }

        if let fallbackNote, !fallbackNote.isEmpty {
            return LaunchOutcome(
                displayName: displayName,
                kind: .openedWebFallback,
                customNote: resolution.usedQueryPrefill
                    ? fallbackNote
                    : "\(fallbackNote) — press ⌘V"
            )
        }

        if resolution.exceededURLLimit {
            return LaunchOutcome(displayName: displayName, kind: .openedWebLongPromptCopied, customNote: nil)
        }
        if resolution.usedQueryPrefill {
            return LaunchOutcome(displayName: displayName, kind: .openedWebPrefilled, customNote: nil)
        }
        return LaunchOutcome(displayName: displayName, kind: .openedWebCopied, customNote: nil)
    }

    // MARK: - NSWorkspace Async Helpers

    private func openURL(_ url: URL, explicitlyWith appURL: URL) async -> Bool {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        return await withCheckedContinuation { continuation in
            NSWorkspace.shared.open([url], withApplicationAt: appURL, configuration: config) { app, error in
                continuation.resume(returning: app != nil && error == nil)
            }
        }
    }

    private func openOrActivateApplication(at appURL: URL, bundleID: String) async -> NSRunningApplication? {
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        let launched: NSRunningApplication? = await withCheckedContinuation { continuation in
            NSWorkspace.shared.openApplication(at: appURL, configuration: config) { app, _ in
                continuation.resume(returning: app)
            }
        }
        if let launched {
            return launched
        }
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: { !$0.isTerminated }) {
            running.activate()
            return running
        }
        return nil
    }
}
