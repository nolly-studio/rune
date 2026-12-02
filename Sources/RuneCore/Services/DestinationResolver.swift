import Foundation

/// Pure, deterministic destination resolver.
///
/// Precedence:
/// 1. `explicitOverrideID` (one-off user pick at launch time)
/// 2. `prompt.defaultDestinationID` (from YAML frontmatter `target:`)
/// 3. Nearest ancestor folder match in `payload.folderDefaults`
/// 4. `globalDefaultID`
/// 5. Hard fallback (`web:claude`)
public enum DestinationResolver {
    public static func resolve(
        prompt: PromptItem? = nil,
        folderOverride: String? = nil,
        explicitOverrideID: String? = nil,
        globalDefaultID: String = AIDestinationIDHelpers.defaultDestinationID,
        preferDesktopWhenInstalled: Bool = true,
        installedBundleIDs: Set<String> = [],
        payload: DestinationStorePayload = DestinationStorePayload()
    ) -> ResolvedDestination {
        let (candidateID, source) = selectRequestedID(
            prompt: prompt,
            folderOverride: folderOverride,
            explicitOverrideID: explicitOverrideID,
            globalDefaultID: globalDefaultID,
            folderDefaults: payload.folderDefaults
        )

        if let resolved = resolveConcreteTarget(
            for: candidateID,
            source: source,
            preferDesktopWhenInstalled: preferDesktopWhenInstalled,
            installedBundleIDs: installedBundleIDs,
            payload: payload
        ) {
            return resolved
        }

        // If a prompt or folder referenced a deleted/unknown custom ID, fall back cleanly to global default.
        if source != .globalDefault,
           let globalResolved = resolveConcreteTarget(
               for: globalDefaultID,
               source: .fallback,
               preferDesktopWhenInstalled: preferDesktopWhenInstalled,
               installedBundleIDs: installedBundleIDs,
               payload: payload
           ) {
            return ResolvedDestination(
                requestedID: candidateID,
                target: globalResolved.target,
                source: .fallback,
                fallbackNote: "Saved destination wasn’t found — using \(globalResolved.displayName)"
            )
        }

        // Ultimate guaranteed fallback: Claude Web
        let claudeWeb = WebDestinationCatalog.target(id: "web:claude")!
        return ResolvedDestination(
            requestedID: candidateID,
            target: .web(
                id: claudeWeb.id,
                displayName: claudeWeb.displayName,
                shortName: claudeWeb.shortName,
                urlString: claudeWeb.urlString,
                prefillMode: claudeWeb.prefillMode,
                preferDesktopRouting: false,
                systemImage: claudeWeb.systemImage,
                runtimeIconAsset: claudeWeb.runtimeIconAsset
            ),
            source: .fallback,
            fallbackNote: nil
        )
    }

    /// Returns the inherited folder default (if any) for `folderPath`, walking up parent folders.
    public static func nearestFolderDefault(
        for folderPath: String,
        in folderDefaults: [String: String]
    ) -> (folder: String, destinationID: String)? {
        let normalized = normalizeFolderPath(folderPath)
        guard !normalized.isEmpty else { return nil }

        var parts = normalized.split(separator: "/").map(String.init)
        while !parts.isEmpty {
            let candidate = parts.joined(separator: "/")
            if let rawID = folderDefaults[candidate]?.trimmingCharacters(in: .whitespacesAndNewlines),
               !rawID.isEmpty {
                return (candidate, rawID)
            }
            parts.removeLast()
        }
        return nil
    }

    /// Resolves the concrete target for an arbitrary ID without prompt/folder precedence lookup.
    public static func resolveConcreteTarget(
        for rawID: String,
        source: DestinationResolutionSource = .explicitOverride,
        preferDesktopWhenInstalled: Bool = true,
        installedBundleIDs: Set<String> = [],
        payload: DestinationStorePayload = DestinationStorePayload()
    ) -> ResolvedDestination? {
        let id = AIDestinationIDHelpers.migrateLegacyTargetID(rawID)

        // 1. Smart provider ("claude", "chatgpt", "perplexity")
        if let smart = SmartAIProvider(rawValue: id) {
            if preferDesktopWhenInstalled,
               let harness = DesktopHarnessCatalog.harness(forProvider: smart),
               let matchedBundle = DesktopHarnessCatalog.matchedBundleID(for: harness, installedBundleIDs: installedBundleIDs) {
                let effectiveBehavior = payload.desktopBehaviorOverrides[harness.id] ?? harness.defaultBehavior
                let fallbackURL = harness.webFallbackID
                    .flatMap(WebDestinationCatalog.target(id:))
                    .flatMap { URL(string: $0.urlString) }
                return ResolvedDestination(
                    requestedID: id,
                    target: .desktopApp(
                        id: harness.id,
                        displayName: harness.displayName,
                        shortName: harness.shortName,
                        candidateBundleIDs: harness.candidateBundleIDs,
                        matchedBundleID: matchedBundle,
                        behavior: effectiveBehavior,
                        deepLinkSpec: harness.deepLinkSpec,
                        webFallbackURL: fallbackURL,
                        systemImage: harness.systemImage,
                        runtimeIconAsset: harness.runtimeIconAsset
                    ),
                    source: source
                )
            }

            if let web = WebDestinationCatalog.target(id: smart.webDestinationID) {
                return ResolvedDestination(
                    requestedID: id,
                    target: .web(
                        id: web.id,
                        displayName: web.displayName,
                        shortName: web.shortName,
                        urlString: web.urlString,
                        prefillMode: web.prefillMode,
                        preferDesktopRouting: false,
                        systemImage: web.systemImage,
                        runtimeIconAsset: web.runtimeIconAsset
                    ),
                    source: source
                )
            }
        }

        // 2. Explicit built-in desktop harness ("desktop:*")
        if let harness = DesktopHarnessCatalog.harness(id: id) {
            let matchedBundle = DesktopHarnessCatalog.matchedBundleID(for: harness, installedBundleIDs: installedBundleIDs)
            if let matchedBundle {
                let effectiveBehavior = payload.desktopBehaviorOverrides[harness.id] ?? harness.defaultBehavior
                let fallbackURL = harness.webFallbackID
                    .flatMap(WebDestinationCatalog.target(id:))
                    .flatMap { URL(string: $0.urlString) }
                return ResolvedDestination(
                    requestedID: id,
                    target: .desktopApp(
                        id: harness.id,
                        displayName: harness.displayName,
                        shortName: harness.shortName,
                        candidateBundleIDs: harness.candidateBundleIDs,
                        matchedBundleID: matchedBundle,
                        behavior: effectiveBehavior,
                        deepLinkSpec: harness.deepLinkSpec,
                        webFallbackURL: fallbackURL,
                        systemImage: harness.systemImage,
                        runtimeIconAsset: harness.runtimeIconAsset
                    ),
                    source: source
                )
            }

            // Uninstalled explicit desktop harness: fall back to matching web app if available
            if let fallbackID = harness.webFallbackID,
               let web = WebDestinationCatalog.target(id: fallbackID) {
                return ResolvedDestination(
                    requestedID: id,
                    target: .web(
                        id: web.id,
                        displayName: web.displayName,
                        shortName: web.shortName,
                        urlString: web.urlString,
                        prefillMode: web.prefillMode,
                        preferDesktopRouting: false,
                        systemImage: web.systemImage,
                        runtimeIconAsset: web.runtimeIconAsset
                    ),
                    source: source,
                    fallbackNote: "\(harness.displayName) isn’t installed — opened \(web.displayName)"
                )
            }

            // No web fallback (e.g. Cursor / Antigravity): return unresolved desktop target so launcher can toast clearly
            let effectiveBehavior = payload.desktopBehaviorOverrides[harness.id] ?? harness.defaultBehavior
            return ResolvedDestination(
                requestedID: id,
                target: .desktopApp(
                    id: harness.id,
                    displayName: harness.displayName,
                    shortName: harness.shortName,
                    candidateBundleIDs: harness.candidateBundleIDs,
                    matchedBundleID: nil,
                    behavior: effectiveBehavior,
                    deepLinkSpec: harness.deepLinkSpec,
                    webFallbackURL: nil,
                    systemImage: harness.systemImage,
                    runtimeIconAsset: harness.runtimeIconAsset
                ),
                source: source,
                fallbackNote: "\(harness.displayName) isn’t installed on this Mac"
            )
        }

        // 3. Explicit built-in web target ("web:*")
        if let web = WebDestinationCatalog.target(id: id) {
            return ResolvedDestination(
                requestedID: id,
                target: .web(
                    id: web.id,
                    displayName: web.displayName,
                    shortName: web.shortName,
                    urlString: web.urlString,
                    prefillMode: web.prefillMode,
                    preferDesktopRouting: false,
                    systemImage: web.systemImage,
                    runtimeIconAsset: web.runtimeIconAsset
                ),
                source: source
            )
        }

        // 4. Custom Web Destination
        if let customWeb = payload.customWebDestinations.first(where: { $0.id == id }) {
            let cleanName = customWeb.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = cleanName.isEmpty ? "Custom Web" : cleanName
            return ResolvedDestination(
                requestedID: id,
                target: .web(
                    id: customWeb.id,
                    displayName: label,
                    shortName: label,
                    urlString: customWeb.urlString,
                    prefillMode: customWeb.prefillMode,
                    preferDesktopRouting: customWeb.preferDesktopRouting,
                    systemImage: customWeb.iconSymbol.isEmpty ? "globe" : customWeb.iconSymbol,
                    runtimeIconAsset: nil
                ),
                source: source
            )
        }

        // 5. Custom Desktop App Destination
        if let customApp = payload.customDesktopDestinations.first(where: { $0.id == id }) {
            let cleanName = customApp.name.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = cleanName.isEmpty ? "Mac App" : cleanName
            let matched = customApp.bundleIdentifiers.first { installedBundleIDs.contains($0) }
            return ResolvedDestination(
                requestedID: id,
                target: .desktopApp(
                    id: customApp.id,
                    displayName: label,
                    shortName: label,
                    candidateBundleIDs: customApp.bundleIdentifiers,
                    matchedBundleID: matched,
                    behavior: customApp.deliveryBehavior,
                    deepLinkSpec: customApp.deepLinkSpec,
                    webFallbackURL: nil,
                    systemImage: "app",
                    runtimeIconAsset: nil
                ),
                source: source,
                fallbackNote: matched == nil ? "\(label) isn’t installed on this Mac" : nil
            )
        }

        // 6. Raw ad-hoc http/https URL written directly in prompt YAML frontmatter
        if AIDestinationURLBuilder.isRawWebURL(rawID),
           let validatedURL = AIDestinationURLBuilder.validatedWebURL(from: rawID) {
            let hint = DestinationURLInspector.inspect(validatedURL.absoluteString)
            let isKnown = hint?.isKnownProvider == true
            let rawHost = validatedURL.host ?? "Web Link"
            let cleanHost = rawHost.lowercased().hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
            let label = isKnown ? (hint?.suggestedName ?? cleanHost) : cleanHost
            let prefillMode: WebPrefillMode = isKnown ? (hint?.suggestedPrefillMode ?? .clipboardOnly) : .clipboardOnly
            let isClaudeProject = AIDestinationURLBuilder.isClaudeProjectURL(validatedURL)
            return ResolvedDestination(
                requestedID: validatedURL.absoluteString,
                target: .web(
                    id: validatedURL.absoluteString,
                    displayName: label,
                    shortName: label,
                    urlString: validatedURL.absoluteString,
                    prefillMode: prefillMode,
                    preferDesktopRouting: isClaudeProject && preferDesktopWhenInstalled,
                    systemImage: hint?.suggestedIcon ?? "globe",
                    runtimeIconAsset: nil
                ),
                source: source
            )
        }

        return nil
    }

    // MARK: - Helpers

    private static func selectRequestedID(
        prompt: PromptItem?,
        folderOverride: String?,
        explicitOverrideID: String?,
        globalDefaultID: String,
        folderDefaults: [String: String]
    ) -> (id: String, source: DestinationResolutionSource) {
        if let explicit = explicitOverrideID?.trimmingCharacters(in: .whitespacesAndNewlines),
           !explicit.isEmpty {
            return (explicit, .explicitOverride)
        }

        if let promptTarget = prompt?.defaultDestinationID {
            return (promptTarget, .promptDefault)
        }

        let effectiveFolder = folderOverride ?? prompt?.folder ?? ""
        if let folderMatch = nearestFolderDefault(for: effectiveFolder, in: folderDefaults) {
            return (folderMatch.destinationID, .folderDefault(folderMatch.folder))
        }

        let cleanGlobal = globalDefaultID.trimmingCharacters(in: .whitespacesAndNewlines)
        return (cleanGlobal.isEmpty ? AIDestinationIDHelpers.defaultDestinationID : cleanGlobal, .globalDefault)
    }

    private static func normalizeFolderPath(_ path: String) -> String {
        path
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }
            .joined(separator: "/")
    }
}
