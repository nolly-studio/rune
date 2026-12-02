import Foundation
import AppKit
import RuneCore

@MainActor
extension AppModel {
    private var destinationStore: DestinationStore {
        DestinationStore(vaultStore: vaultStore)
    }

    // MARK: - Installed Harness Helpers

    var installedBundleIDs: Set<String> {
        let rev = harnessesRevision
        if let cached = derivedCache.installedBundleIDs, cached.rev == rev {
            return cached.value
        }
        let ids = Set(installedHarnessesByBundleID.keys)
        derivedCache.installedBundleIDs = (rev, ids)
        return ids
    }

    /// Only built-in desktop harnesses actually installed on this Mac (keeps menus zero-noise for non-devs).
    var installedBuiltInHarnesses: [DesktopHarnessDescriptor] {
        let rev = harnessesRevision
        if let cached = derivedCache.installedBuiltInHarnesses, cached.rev == rev {
            return cached.value
        }
        let ids = installedBundleIDs
        let list = DesktopHarnessCatalog.allHarnesses.filter { harness in
            DesktopHarnessCatalog.matchedBundleID(for: harness, installedBundleIDs: ids) != nil
        }
        derivedCache.installedBuiltInHarnesses = (rev, list)
        return list
    }

    func installedInfo(for harness: DesktopHarnessDescriptor) -> InstalledAppInfo? {
        for bundleID in harness.candidateBundleIDs {
            if let info = installedHarnessesByBundleID[bundleID] {
                return info
            }
        }
        return nil
    }

    func installedInfo(for custom: CustomDesktopDestination) -> InstalledAppInfo? {
        for bundleID in custom.bundleIdentifiers {
            if let info = installedHarnessesByBundleID[bundleID] {
                return info
            }
        }
        return nil
    }

    func installedInfo(for target: ResolvedDestinationTarget) -> InstalledAppInfo? {
        guard let bundleID = target.matchedBundleID else { return nil }
        return installedHarnessesByBundleID[bundleID]
            ?? InstalledHarnessDetector.shared.installedInfo(for: bundleID)
    }

    func effectiveBehavior(for harness: DesktopHarnessDescriptor) -> DesktopDeliveryBehavior {
        destinationPayload.desktopBehaviorOverrides[harness.id] ?? harness.defaultBehavior
    }

    // MARK: - Loading & Persistence

    func loadDestinationsAndRefreshHarnesses() {
        destinationPayload = destinationStore.load()
        refreshInstalledHarnesses()
    }

    func refreshInstalledHarnesses() {
        lastHarnessRefreshAt = Date()
        installedHarnessesByBundleID = InstalledHarnessDetector.shared.refresh(
            customDesktopDestinations: destinationPayload.customDesktopDestinations
        )
    }

    /// Refreshes LaunchServices harness detection asynchronously only when the cache is older than `maxAge`.
    func refreshInstalledHarnessesIfStale(maxAge: TimeInterval = 30) {
        guard Date().timeIntervalSince(lastHarnessRefreshAt) >= maxAge else { return }
        lastHarnessRefreshAt = Date()
        let customs = destinationPayload.customDesktopDestinations
        Task { @MainActor [weak self] in
            // Yield a frame so window activation / Command Bar presentation stays instant
            await Task.yield()
            guard let self else { return }
            self.installedHarnessesByBundleID = InstalledHarnessDetector.shared.refresh(
                customDesktopDestinations: customs
            )
        }
    }

    func persistDestinations() {
        markInternalWrite()
        do {
            try destinationStore.save(destinationPayload)
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Resolution

    func resolvedDestination(
        for prompt: PromptItem? = nil,
        folderOverride: String? = nil,
        explicitID: String? = nil
    ) -> ResolvedDestination {
        DestinationResolver.resolve(
            prompt: prompt,
            folderOverride: folderOverride,
            explicitOverrideID: explicitID,
            globalDefaultID: preferredDestinationID,
            preferDesktopWhenInstalled: preferDesktopWhenInstalled,
            installedBundleIDs: installedBundleIDs,
            payload: destinationPayload
        )
    }

    /// Resolves a human-readable display name for any stored destination ID (built-in, custom, or raw URL).
    func destinationDisplayName(for destinationID: String) -> String {
        let resolved = DestinationResolver.resolveConcreteTarget(
            for: destinationID,
            source: .explicitOverride,
            preferDesktopWhenInstalled: preferDesktopWhenInstalled,
            installedBundleIDs: installedBundleIDs,
            payload: destinationPayload
        )
        return resolved?.displayName ?? destinationID
    }

    /// Returns the inherited destination for a folder (direct or nearest ancestor) if configured.
    func folderDefaultDestination(for folderPath: String) -> ResolvedDestination? {
        guard let match = DestinationResolver.nearestFolderDefault(
            for: folderPath,
            in: destinationPayload.folderDefaults
        ) else {
            return nil
        }
        return DestinationResolver.resolveConcreteTarget(
            for: match.destinationID,
            source: .folderDefault(match.folder),
            preferDesktopWhenInstalled: preferDesktopWhenInstalled,
            installedBundleIDs: installedBundleIDs,
            payload: destinationPayload
        )
    }

    /// Direct folder default (exact folder match only, not inherited) for checkmarks in menus.
    func exactFolderDefaultID(for folderPath: String) -> String? {
        let normalized = folderPath
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }
            .joined(separator: "/")
        return destinationPayload.folderDefaults[normalized]
    }

    // MARK: - Launching

    func launchPrompt(
        _ prompt: PromptItem,
        destinationID: String? = nil,
        values: [String: String]? = nil,
        selection: String = "",
        onDismiss: @escaping @MainActor () -> Void = {}
    ) {
        let resolvedValues = values ?? variableInputs[prompt.id] ?? [:]
        let renderedText = renderPrompt(prompt, values: resolvedValues, selection: selection)
        let destination = resolvedDestination(for: prompt, explicitID: destinationID)

        recordUsedVariableValues(for: prompt.id, values: resolvedValues)
        recordPromptUsage(prompt.id)

        let bundleSnapshot = installedBundleIDs
        Task { @MainActor [weak self] in
            let outcome = await DesktopHarnessLauncher.shared.launch(
                promptText: renderedText,
                destination: destination,
                installedBundleIDs: bundleSnapshot,
                onDismiss: onDismiss
            )
            self?.showToast(outcome.toastMessage)
        }
    }

    /// Sends a harmless sample prompt to a destination from Settings so users can verify setup in 1 click.
    func testLaunchDestination(id: String) {
        let destination = resolvedDestination(for: nil, explicitID: id)
        let sample = "Hello from Rune — testing connection to \(destination.displayName)."
        let bundleSnapshot = installedBundleIDs
        Task { @MainActor [weak self] in
            let outcome = await DesktopHarnessLauncher.shared.launch(
                promptText: sample,
                destination: destination,
                installedBundleIDs: bundleSnapshot,
                onDismiss: {}
            )
            self?.showToast(outcome.toastMessage)
        }
    }

    // MARK: - Per-Prompt & Per-Folder Default Mutations

    func setPromptDefaultDestination(_ destinationID: String?, for prompt: PromptItem) {
        guard !prompt.isReadOnly else { return }
        var updated = prompt
        updated.defaultDestinationID = destinationID
        savePrompt(updated, silent: true)

        if let destinationID, !destinationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let label = destinationDisplayName(for: destinationID)
            showToast("Default for “\(prompt.title)” → \(label)")
        } else {
            showToast("Cleared prompt default for “\(prompt.title)”")
        }
    }

    func setFolderDefaultDestination(_ destinationID: String?, for folderPath: String) {
        DestinationStore.setFolderDefault(destinationID, for: folderPath, in: &destinationPayload)
        persistDestinations()

        let folderName = (folderPath as NSString).lastPathComponent
        if let destinationID, !destinationID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let label = destinationDisplayName(for: destinationID)
            showToast("Default for “\(folderName)” → \(label)")
        } else {
            showToast("Cleared default destination for “\(folderName)”")
        }
    }

    // MARK: - Custom Destination CRUD & Behavior Overrides

    func upsertCustomWebDestination(_ destination: CustomWebDestination) {
        let isEdit = destinationPayload.customWebDestinations.contains { $0.id == destination.id }
        DestinationStore.upsertCustomWeb(destination, in: &destinationPayload)
        persistDestinations()
        showToast(isEdit ? "Updated “\(destination.name)”" : "Added “\(destination.name)”")
    }

    func upsertCustomDesktopDestination(_ destination: CustomDesktopDestination) {
        let isEdit = destinationPayload.customDesktopDestinations.contains { $0.id == destination.id }
        DestinationStore.upsertCustomDesktop(destination, in: &destinationPayload)
        persistDestinations()
        refreshInstalledHarnesses()
        showToast(isEdit ? "Updated “\(destination.name)”" : "Added “\(destination.name)”")
    }

    func deleteCustomDestination(id: String) {
        let removedName = destinationPayload.customWebDestinations.first(where: { $0.id == id })?.name
            ?? destinationPayload.customDesktopDestinations.first(where: { $0.id == id })?.name
            ?? "Destination"

        DestinationStore.deleteCustomDestination(id: id, in: &destinationPayload)
        if preferredDestinationID == id {
            preferredDestinationID = AIDestinationIDHelpers.defaultDestinationID
        }
        persistDestinations()
        refreshInstalledHarnesses()
        showToast("Removed “\(removedName)”")
    }

    func setDesktopBehaviorOverride(_ behavior: DesktopDeliveryBehavior?, for harnessID: String) {
        DestinationStore.setDesktopBehaviorOverride(behavior, for: harnessID, in: &destinationPayload)
        persistDestinations()
    }

    // MARK: - Folder Lifecycle Sync

    func migrateDestinationsForFolderRename(from oldFolder: String, to newFolder: String) {
        if DestinationStore.migrateFolderPrefix(from: oldFolder, to: newFolder, in: &destinationPayload) {
            persistDestinations()
        }
    }

    func removeDestinationsForDeletedFolder(_ folderPath: String) {
        if DestinationStore.removeFolderPrefix(folderPath, in: &destinationPayload) {
            persistDestinations()
        }
    }

    // MARK: - Open Settings

    /// Opens the settings dialog, on a given page or wherever it was left.
    func openSettings(tab: SettingsTab? = nil) {
        if let tab {
            selectedSettingsTab = tab
        }
        SettingsPanelController.shared.show(model: self)
    }
}
