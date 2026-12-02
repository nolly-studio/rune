import SwiftUI
import AppKit
import RuneCore

@MainActor
final class RuneAppCoordinator {
    static let shared = RuneAppCoordinator()

    let model = AppModel()
    let quickPicker = QuickPickerController()
    let quickCapture = QuickCaptureController()
    let directoryWatcher = DirectoryWatcher()
    var servicesProvider: RuneServicesProvider?
    var openMainWindowAction: (() -> Void)?

    private var hasBootstrapped = false
    private var recentURLTimestamps: [String: Date] = [:]

    private init() {}

    func bootstrap() {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true

        NSApp.setActivationPolicy(.regular)
        model.applyAppearance()
        quickPicker.configure(model: model, onOpenMainWindow: { [weak self] in
            self?.activateMainWindow()
        })
        quickCapture.configure(model: model)

        let provider = RuneServicesProvider(controller: quickCapture, model: model)
        servicesProvider = provider
        NSApp.servicesProvider = provider
        NSUpdateDynamicServices()

        model.onGlobalHotkeyChanged = { [weak self] newHotkey in
            self?.quickPicker.updateHotKey(newHotkey)
        }
        model.onCaptureHotkeyChanged = { [weak self] newHotkey in
            self?.quickCapture.updateHotKey(newHotkey)
        }
        model.onWatcherInputsChanged = { [weak self] in
            self?.startDirectoryWatcher()
        }

        model.refreshCompanionSkillIfOutdated()
        startDirectoryWatcher()
    }

    func startDirectoryWatcher() {
        let mountedURLs = model.mountedVaults
            .filter(\.isEnabled)
            .map { $0.resolvedURL() }
        directoryWatcher.start(
            vaultURL: model.vaultStore.vaultURL,
            skillStore: model.skillStore,
            mcpStore: model.mcpStore,
            mountedVaultURLs: mountedURLs,
            shouldSuppress: { [weak self] in self?.model.shouldSuppressDiskWatcher ?? false },
            onChange: { [weak self] scope in
                self?.model.handleExternalDiskChange(scope)
            }
        )
        model.isDirectoryWatcherActive = directoryWatcher.isRunning
    }

    func activateMainWindow() {
        NSApp.activate()
        if let window = NSApp.runeMainWindow {
            if window.isMiniaturized {
                window.deminiaturize(nil)
            }
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindowAction?()
        }
    }

    func handleOpenURLs(_ urls: [URL]) {
        let now = Date()
        recentURLTimestamps = recentURLTimestamps.filter { now.timeIntervalSince($0.value) < 0.3 }

        var stagedFiles: [URL] = []
        for url in urls {
            let key = url.absoluteString
            if let last = recentURLTimestamps[key], now.timeIntervalSince(last) < 0.3 {
                continue
            }
            recentURLTimestamps[key] = now

            if let request = VaultAccessRequest(url: url) {
                activateMainWindow()
                model.showVaultAccessHelp(for: request)
                continue
            }
            guard url.isFileURL else { continue }
            let ext = url.pathExtension.lowercased()
            if ext == RunePackBundle.fileExtension || ext == "md" || ext == "markdown" {
                stagedFiles.append(url)
            }
        }

        if !stagedFiles.isEmpty {
            activateMainWindow()
            model.openBulkIngest(staging: stagedFiles)
        }
    }
}

@MainActor
final class RuneAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        RuneAppCoordinator.shared.bootstrap()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            RuneAppCoordinator.shared.activateMainWindow()
        } else if let window = sender.runeMainWindow, window.isMiniaturized {
            window.deminiaturize(nil)
            window.makeKeyAndOrderFront(nil)
        }
        return true
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        RuneAppCoordinator.shared.handleOpenURLs(urls)
    }
}

@main
struct RuneApp: App {
    @NSApplicationDelegateAdaptor(RuneAppDelegate.self) private var appDelegate
    @Environment(\.openWindow) private var openWindow
    private let coordinator = RuneAppCoordinator.shared

    private var model: AppModel { coordinator.model }

    var body: some Scene {
        Window("Rune", id: "main") {
            MainWorkspaceView(onOpenQuickPicker: {
                coordinator.quickPicker.toggle()
            })
            .environment(model)
            .frame(minWidth: 880, minHeight: 600)
            .onAppear {
                coordinator.openMainWindowAction = { openWindow(id: "main") }
                coordinator.bootstrap()
            }
            .onChange(of: model.isCompanionInstalled) { _, _ in
                coordinator.startDirectoryWatcher()
            }
            .onOpenURL { url in
                coordinator.handleOpenURLs([url])
            }
        }
        .windowToolbarStyle(.unified(showsTitle: false))
        .defaultSize(width: 1200, height: 780)
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    AppUpdaterService.shared.checkForUpdates()
                }
                .disabled(!AppUpdaterService.shared.canCheckForUpdates)
            }

            CommandGroup(replacing: .appSettings) {
                Button("Settings…") {
                    model.openSettings()
                }
                .keyboardShortcut(",", modifiers: .command)
            }

            CommandGroup(replacing: .newItem) {
                Button("New Prompt") {
                    coordinator.activateMainWindow()
                    model.createNewPrompt()
                }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(model.showOnboardingSheet)

                Button("New Skill…") {
                    coordinator.activateMainWindow()
                    model.openSkillBuilder()
                }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(model.showOnboardingSheet)

                Button("Browse skills.sh…") {
                    coordinator.activateMainWindow()
                    model.openSkillDirectory()
                }
                .disabled(model.showOnboardingSheet)

                Divider()

                Button("Starter Packs…") {
                    coordinator.activateMainWindow()
                    model.showStarterPacksSheet = true
                }
                .disabled(model.showOnboardingSheet)

                Button("Import Prompts…") {
                    coordinator.activateMainWindow()
                    model.openBulkIngest()
                }
                .keyboardShortcut("i", modifiers: .command)
                .disabled(model.showOnboardingSheet)

                Divider()

                Button("Open Command Bar") {
                    coordinator.quickPicker.toggle()
                }

                Button("Quick Capture Clipboard") {
                    coordinator.quickCapture.showFromClipboard()
                }
            }

            CommandMenu("Navigate") {
                Button("Focus Search Bar") {
                    coordinator.activateMainWindow()
                    model.triggerOmnibarFocus()
                }
                .keyboardShortcut("k", modifiers: .command)

                Divider()

                Button("Prompts") {
                    coordinator.activateMainWindow()
                    model.go(to: .prompts)
                }
                .keyboardShortcut("1", modifiers: .command)

                Button("Skills") {
                    coordinator.activateMainWindow()
                    model.go(to: .skills)
                }
                .keyboardShortcut("2", modifiers: .command)

                Button("Pinned Prompts") {
                    coordinator.activateMainWindow()
                    model.go(to: .pinned)
                }
                .keyboardShortcut("3", modifiers: .command)

                Button("MCP Servers") {
                    coordinator.activateMainWindow()
                    model.go(to: .mcps)
                }
                .keyboardShortcut("4", modifiers: .command)

                Divider()

                Button(model.isRailVisible ? "Hide Sidebar" : "Show Sidebar") {
                    coordinator.activateMainWindow()
                    model.isRailVisible.toggle()
                }
                .keyboardShortcut("s", modifiers: [.command, .control])

                Divider()

                Button("Reload Skills & Vault") {
                    model.reloadAll()
                    model.showToast("Reloaded from disk")
                }
                .keyboardShortcut("r", modifiers: .command)
            }
        }

        MenuBarExtra {
            MenuBarPopoverView(
                onOpenMainWindow: {
                    coordinator.openMainWindowAction = { openWindow(id: "main") }
                    coordinator.activateMainWindow()
                },
                onOpenQuickPicker: { coordinator.quickPicker.toggle() },
                onFillPrompt: { prompt in
                    coordinator.quickPicker.show(fillingPrompt: prompt)
                },
                onImportPrompts: {
                    coordinator.openMainWindowAction = { openWindow(id: "main") }
                    coordinator.activateMainWindow()
                    model.openBulkIngest()
                },
                onQuickCapture: {
                    coordinator.quickCapture.showFromClipboard()
                }
            )
            .environment(model)
        } label: {
            RuneMarkIcon(size: 14)
        }
        .menuBarExtraStyle(.window)
    }
}
