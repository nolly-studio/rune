import Foundation

// MARK: - Keyboard Shortcut Specification

/// Codable representation of a macOS keyboard shortcut used to trigger a new chat or composer
/// inside a desktop AI harness (e.g. ⌘N, ⌘K, ⌘L, ⌘I).
public struct KeyShortcutSpec: Codable, Equatable, Hashable, Sendable {
    public var key: String      // Single lowercase ASCII character, e.g. "n", "k", "l", "i"
    public var command: Bool
    public var shift: Bool
    public var option: Bool
    public var control: Bool

    public init(
        key: String,
        command: Bool = true,
        shift: Bool = false,
        option: Bool = false,
        control: Bool = false
    ) {
        self.key = key.lowercased()
        self.command = command
        self.shift = shift
        self.option = option
        self.control = control
    }

    public static let cmdN = KeyShortcutSpec(key: "n", command: true)
    public static let cmdK = KeyShortcutSpec(key: "k", command: true)
    public static let cmdL = KeyShortcutSpec(key: "l", command: true)
    public static let cmdI = KeyShortcutSpec(key: "i", command: true)
    public static let cmdShiftL = KeyShortcutSpec(key: "l", command: true, shift: true)

    public static let commonPresets: [KeyShortcutSpec] = [
        .cmdN, .cmdK, .cmdL, .cmdI, .cmdShiftL
    ]

    public var displayLabel: String {
        var prefix = ""
        if control { prefix += "⌃" }
        if option { prefix += "⌥" }
        if shift { prefix += "⇧" }
        if command { prefix += "⌘" }
        return prefix + key.uppercased()
    }
}

// MARK: - Desktop Delivery Behavior

public enum DesktopDeliveryBehavior: Codable, Equatable, Hashable, Sendable {
    /// Start a new chat (using `shortcut` when already running) and paste the rendered prompt.
    case newChatThenPaste(shortcut: KeyShortcutSpec?)
    /// Focus the app and paste directly into the active composer or editor.
    case pasteIntoActive
    /// Focus/open the app with the prompt copied to the clipboard, never posting synthetic ⌘V.
    case activateAndCopyOnly

    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case newChat = "newChat"
        case pasteActive = "pasteActive"
        case copyOnly = "copyOnly"

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .newChat: return "Start new chat & paste"
            case .pasteActive: return "Paste into current chat"
            case .copyOnly: return "Open app & copy only"
            }
        }

        public var shortLabel: String {
            switch self {
            case .newChat: return "New chat"
            case .pasteActive: return "Current chat"
            case .copyOnly: return "Copy only"
            }
        }
    }

    public var kind: Kind {
        switch self {
        case .newChatThenPaste: return .newChat
        case .pasteIntoActive: return .pasteActive
        case .activateAndCopyOnly: return .copyOnly
        }
    }

    public var newChatShortcut: KeyShortcutSpec? {
        if case .newChatThenPaste(let shortcut) = self {
            return shortcut
        }
        return nil
    }

    public var displayLabel: String {
        switch self {
        case .newChatThenPaste(let shortcut):
            if let shortcut {
                return "Start new chat (\(shortcut.displayLabel)) & paste"
            }
            return "Start new chat & paste"
        case .pasteIntoActive:
            return "Paste into current chat"
        case .activateAndCopyOnly:
            return "Open app & copy only"
        }
    }

    public var shortLabel: String {
        kind.shortLabel
    }

    public static func from(kind: Kind, defaultShortcut: KeyShortcutSpec? = .cmdN) -> DesktopDeliveryBehavior {
        switch kind {
        case .newChat:
            return .newChatThenPaste(shortcut: defaultShortcut ?? .cmdN)
        case .pasteActive:
            return .pasteIntoActive
        case .copyOnly:
            return .activateAndCopyOnly
        }
    }
}

// MARK: - Deep Link & Web Prefill Specifications

public struct DesktopDeepLinkSpec: Codable, Equatable, Hashable, Sendable {
    public var scheme: String
    public var baseURLString: String
    public var queryParamName: String?
    public var maxPromptLength: Int
    public var onlyForNewChat: Bool

    public init(
        scheme: String,
        baseURLString: String,
        queryParamName: String? = "q",
        maxPromptLength: Int = AITargetApp.maxQueryPromptLength,
        onlyForNewChat: Bool = true
    ) {
        self.scheme = scheme
        self.baseURLString = baseURLString
        self.queryParamName = queryParamName
        self.maxPromptLength = maxPromptLength
        self.onlyForNewChat = onlyForNewChat
    }

    public var supportsQueryPrefill: Bool {
        guard let queryParamName else { return false }
        return !queryParamName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Builds a deep-link URL for the prompt, respecting `maxPromptLength` and strict query encoding.
    public func resolve(for promptText: String) -> (url: URL, usedQueryPrefill: Bool, exceededURLLimit: Bool)? {
        guard let baseURL = URL(string: baseURLString),
              let baseScheme = baseURL.scheme?.lowercased(),
              baseScheme == scheme.lowercased() else { return nil }

        guard let paramName = queryParamName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !paramName.isEmpty else {
            return (baseURL, false, false)
        }

        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return (baseURL, false, false)
        }

        if trimmed.count > maxPromptLength {
            return (baseURL, false, true)
        }

        guard let encodedName = AIDestinationURLBuilder.percentEncodeQueryValue(paramName),
              let encoded = AIDestinationURLBuilder.percentEncodeQueryValue(trimmed),
              var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return (baseURL, false, false)
        }

        let pair = "\(encodedName)=\(encoded)"
        if let existing = components.percentEncodedQuery, !existing.isEmpty {
            components.percentEncodedQuery = "\(existing)&\(pair)"
        } else {
            components.percentEncodedQuery = pair
        }

        guard let finalURL = components.url else {
            return (baseURL, false, false)
        }
        return (finalURL, true, false)
    }
}

public enum WebPrefillMode: Codable, Equatable, Hashable, Sendable {
    /// Opens the base URL cleanly and relies on Rune's clipboard backup.
    case clipboardOnly
    /// Appends `?<name>=<percent-encoded prompt>` up to `maxLength` characters.
    case queryParam(name: String, maxLength: Int)
    /// Substitutes `{{prompt}}` inside a custom HTTPS URL template up to `maxLength` characters.
    case urlTemplate(template: String, maxLength: Int)

    public static let defaultMaxQueryLength = AITargetApp.maxQueryPromptLength

    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case clipboardOnly = "clipboardOnly"
        case queryParam = "queryParam"
        case urlTemplate = "urlTemplate"

        public var id: String { rawValue }

        public var label: String {
            switch self {
            case .clipboardOnly: return "Open & copy to clipboard (safest)"
            case .queryParam: return "Prefill via URL query (?q=)"
            case .urlTemplate: return "Custom URL template ({{prompt}})"
            }
        }
    }

    public var kind: Kind {
        switch self {
        case .clipboardOnly: return .clipboardOnly
        case .queryParam: return .queryParam
        case .urlTemplate: return .urlTemplate
        }
    }

    public var supportsQueryPrefill: Bool {
        switch self {
        case .clipboardOnly: return false
        case .queryParam, .urlTemplate: return true
        }
    }
}

// MARK: - Built-In Harness & Web Descriptors

public enum HarnessCategory: String, CaseIterable, Codable, Equatable, Hashable, Sendable {
    case chatApp = "chatApp"
    case codingIDE = "codingIDE"
    case localLLM = "localLLM"
    case launcher = "launcher"
    case custom = "custom"

    public var displayName: String {
        switch self {
        case .chatApp: return "Desktop AI Chat"
        case .codingIDE: return "Coding & Agent Workspace"
        case .localLLM: return "Local Models"
        case .launcher: return "Launcher"
        case .custom: return "Mac App"
        }
    }
}

/// Built-in smart providers that automatically prefer the installed desktop app when enabled,
/// falling back cleanly to the web app on Macs without the desktop app.
public enum SmartAIProvider: String, CaseIterable, Codable, Equatable, Hashable, Identifiable, Sendable {
    case claude = "claude"
    case chatgpt = "chatgpt"
    case perplexity = "perplexity"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT"
        case .perplexity: return "Perplexity"
        }
    }

    public var desktopHarnessID: String {
        "desktop:\(rawValue)"
    }

    public var webDestinationID: String {
        "web:\(rawValue)"
    }

    public var systemImage: String {
        switch self {
        case .claude: return "sparkles"
        case .chatgpt: return "bubble.left.and.bubble.right"
        case .perplexity: return "magnifyingglass.circle"
        }
    }

    public var runtimeIconAsset: String? {
        switch self {
        case .claude: return "claude"
        case .chatgpt: return "codex"
        case .perplexity: return nil
        }
    }
}

public struct DesktopHarnessDescriptor: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let shortName: String
    public let providerID: String?
    public let candidateBundleIDs: [String]
    public let deepLinkSpec: DesktopDeepLinkSpec?
    public let defaultBehavior: DesktopDeliveryBehavior
    public let defaultNewChatShortcut: KeyShortcutSpec?
    public let webFallbackID: String?
    public let runtimeIconAsset: String?
    public let systemImage: String
    public let category: HarnessCategory

    public init(
        id: String,
        displayName: String,
        shortName: String,
        providerID: String? = nil,
        candidateBundleIDs: [String],
        deepLinkSpec: DesktopDeepLinkSpec? = nil,
        defaultBehavior: DesktopDeliveryBehavior,
        defaultNewChatShortcut: KeyShortcutSpec? = .cmdN,
        webFallbackID: String? = nil,
        runtimeIconAsset: String? = nil,
        systemImage: String = "app",
        category: HarnessCategory = .chatApp
    ) {
        self.id = id
        self.displayName = displayName
        self.shortName = shortName
        self.providerID = providerID
        self.candidateBundleIDs = candidateBundleIDs
        self.deepLinkSpec = deepLinkSpec
        self.defaultBehavior = defaultBehavior
        self.defaultNewChatShortcut = defaultNewChatShortcut
        self.webFallbackID = webFallbackID
        self.runtimeIconAsset = runtimeIconAsset
        self.systemImage = systemImage
        self.category = category
    }
}

public struct WebDestinationDescriptor: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let displayName: String
    public let shortName: String
    public let providerID: String?
    public let urlString: String
    public let prefillMode: WebPrefillMode
    public let autoSubmitWarning: Bool
    public let runtimeIconAsset: String?
    public let systemImage: String

    public init(
        id: String,
        displayName: String,
        shortName: String,
        providerID: String? = nil,
        urlString: String,
        prefillMode: WebPrefillMode,
        autoSubmitWarning: Bool = false,
        runtimeIconAsset: String? = nil,
        systemImage: String = "globe"
    ) {
        self.id = id
        self.displayName = displayName
        self.shortName = shortName
        self.providerID = providerID
        self.urlString = urlString
        self.prefillMode = prefillMode
        self.autoSubmitWarning = autoSubmitWarning
        self.runtimeIconAsset = runtimeIconAsset
        self.systemImage = systemImage
    }
}

// MARK: - User-Defined Custom Destinations

public struct CustomWebDestination: Identifiable, Codable, Equatable, Hashable, Sendable {
    public static let idPrefix = "custom:web:"

    public let id: String
    public var name: String
    public var urlString: String
    public var prefillMode: WebPrefillMode
    /// When true and URL is a Claude Project link, Rune tries Claude Desktop (`claude://...`) first with browser fallback.
    public var preferDesktopRouting: Bool
    public var iconSymbol: String
    public var updatedAt: Date

    public init(
        id: String = CustomWebDestination.idPrefix + UUID().uuidString.lowercased(),
        name: String,
        urlString: String,
        prefillMode: WebPrefillMode = .clipboardOnly,
        preferDesktopRouting: Bool = false,
        iconSymbol: String = "globe",
        updatedAt: Date = Date()
    ) {
        self.id = id.hasPrefix("custom:") ? id : Self.idPrefix + id
        self.name = name
        self.urlString = urlString
        self.prefillMode = prefillMode
        self.preferDesktopRouting = preferDesktopRouting
        self.iconSymbol = iconSymbol
        self.updatedAt = updatedAt
    }
}

public struct CustomDesktopDestination: Identifiable, Codable, Equatable, Hashable, Sendable {
    public static let idPrefix = "custom:app:"

    public let id: String
    public var name: String
    public var bundleIdentifiers: [String]
    public var deliveryBehavior: DesktopDeliveryBehavior
    public var deepLinkSpec: DesktopDeepLinkSpec?
    public var updatedAt: Date

    public init(
        id: String = CustomDesktopDestination.idPrefix + UUID().uuidString.lowercased(),
        name: String,
        bundleIdentifiers: [String],
        deliveryBehavior: DesktopDeliveryBehavior = .pasteIntoActive,
        deepLinkSpec: DesktopDeepLinkSpec? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id.hasPrefix("custom:") ? id : Self.idPrefix + id
        self.name = name
        self.bundleIdentifiers = bundleIdentifiers
        self.deliveryBehavior = deliveryBehavior
        self.deepLinkSpec = deepLinkSpec
        self.updatedAt = updatedAt
    }
}

// MARK: - Vault Persistence Payload

public struct DestinationStorePayload: Codable, Equatable, Sendable {
    public static let currentVersion = 1

    public var version: Int
    public var customWebDestinations: [CustomWebDestination]
    public var customDesktopDestinations: [CustomDesktopDestination]
    /// Folder path (relative to vault root, e.g. "Work/Marketing") -> canonical destination ID.
    public var folderDefaults: [String: String]
    /// Built-in desktop harness ID (e.g. "desktop:claude") -> user-customized delivery behavior.
    public var desktopBehaviorOverrides: [String: DesktopDeliveryBehavior]

    public init(
        version: Int = DestinationStorePayload.currentVersion,
        customWebDestinations: [CustomWebDestination] = [],
        customDesktopDestinations: [CustomDesktopDestination] = [],
        folderDefaults: [String: String] = [:],
        desktopBehaviorOverrides: [String: DesktopDeliveryBehavior] = [:]
    ) {
        self.version = version
        self.customWebDestinations = customWebDestinations
        self.customDesktopDestinations = customDesktopDestinations
        self.folderDefaults = folderDefaults
        self.desktopBehaviorOverrides = desktopBehaviorOverrides
    }
}

// MARK: - Resolution Results

public enum DestinationResolutionSource: Equatable, Hashable, Sendable {
    case explicitOverride
    case promptDefault
    case folderDefault(String)
    case globalDefault
    case fallback

    public var displayDescription: String {
        switch self {
        case .explicitOverride:
            return "Selected for this launch"
        case .promptDefault:
            return "Default for this prompt"
        case .folderDefault(let folder):
            return "Default for folder “\(folder)”"
        case .globalDefault:
            return "Global default"
        case .fallback:
            return "Fallback destination"
        }
    }

    public var isPromptOrFolderScoped: Bool {
        switch self {
        case .promptDefault, .folderDefault:
            return true
        case .explicitOverride, .globalDefault, .fallback:
            return false
        }
    }
}

public enum ResolvedDestinationTarget: Equatable, Sendable {
    case desktopApp(
        id: String,
        displayName: String,
        shortName: String,
        candidateBundleIDs: [String],
        matchedBundleID: String?,
        behavior: DesktopDeliveryBehavior,
        deepLinkSpec: DesktopDeepLinkSpec?,
        webFallbackURL: URL?,
        systemImage: String,
        runtimeIconAsset: String?
    )
    case web(
        id: String,
        displayName: String,
        shortName: String,
        urlString: String,
        prefillMode: WebPrefillMode,
        preferDesktopRouting: Bool,
        systemImage: String,
        runtimeIconAsset: String?
    )

    public var id: String {
        switch self {
        case .desktopApp(let id, _, _, _, _, _, _, _, _, _): return id
        case .web(let id, _, _, _, _, _, _, _): return id
        }
    }

    public var displayName: String {
        switch self {
        case .desktopApp(_, let name, _, _, _, _, _, _, _, _): return name
        case .web(_, let name, _, _, _, _, _, _): return name
        }
    }

    public var shortName: String {
        switch self {
        case .desktopApp(_, _, let short, _, _, _, _, _, _, _): return short
        case .web(_, _, let short, _, _, _, _, _): return short
        }
    }

    public var systemImage: String {
        switch self {
        case .desktopApp(_, _, _, _, _, _, _, _, let icon, _): return icon
        case .web(_, _, _, _, _, _, let icon, _): return icon
        }
    }

    public var runtimeIconAsset: String? {
        switch self {
        case .desktopApp(_, _, _, _, _, _, _, _, _, let asset): return asset
        case .web(_, _, _, _, _, _, _, let asset): return asset
        }
    }

    public var isDesktop: Bool {
        if case .desktopApp = self { return true }
        return false
    }

    public var matchedBundleID: String? {
        if case .desktopApp(_, _, _, _, let bundleID, _, _, _, _, _) = self {
            return bundleID
        }
        return nil
    }
}

public struct ResolvedDestination: Equatable, Sendable {
    public let requestedID: String
    public let target: ResolvedDestinationTarget
    public let source: DestinationResolutionSource
    public let fallbackNote: String?

    public init(
        requestedID: String,
        target: ResolvedDestinationTarget,
        source: DestinationResolutionSource,
        fallbackNote: String? = nil
    ) {
        self.requestedID = requestedID
        self.target = target
        self.source = source
        self.fallbackNote = fallbackNote
    }

    public var id: String { target.id }
    public var displayName: String { target.displayName }
    public var shortName: String { target.shortName }
    public var systemImage: String { target.systemImage }
    public var runtimeIconAsset: String? { target.runtimeIconAsset }
    public var isDesktop: Bool { target.isDesktop }
    public var matchedBundleID: String? { target.matchedBundleID }
}

public struct WebLaunchResolution: Equatable, Sendable {
    public let url: URL
    public let usedQueryPrefill: Bool
    public let exceededURLLimit: Bool
    /// Optional native desktop deep-link URL (e.g. `claude://claude.ai/project/<id>`) when desktop routing applies.
    public let desktopProjectDeepLinkURL: URL?
    public let desktopProjectBundleID: String?

    public init(
        url: URL,
        usedQueryPrefill: Bool,
        exceededURLLimit: Bool,
        desktopProjectDeepLinkURL: URL? = nil,
        desktopProjectBundleID: String? = nil
    ) {
        self.url = url
        self.usedQueryPrefill = usedQueryPrefill
        self.exceededURLLimit = exceededURLLimit
        self.desktopProjectDeepLinkURL = desktopProjectDeepLinkURL
        self.desktopProjectBundleID = desktopProjectBundleID
    }
}

// MARK: - URL Safety & Encoding Helpers

public enum AIDestinationURLBuilder {
    private static let strictQueryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=?#")
        return allowed
    }()

    public static func percentEncodeQueryValue(_ value: String) -> String? {
        value.addingPercentEncoding(withAllowedCharacters: strictQueryValueAllowed)
    }

    /// Validates and parses an external web URL, allowing only `http` and `https` with a non-empty host.
    public static func validatedWebURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              let host = components.host,
              !host.isEmpty,
              let url = components.url else {
            return nil
        }
        return url
    }

    /// Returns true if `raw` looks like a raw `http://` or `https://` URL string.
    public static func isRawWebURL(_ raw: String) -> Bool {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return lower.hasPrefix("https://") || lower.hasPrefix("http://")
    }

    /// Returns true when `url` points to a Claude Project page (`https://claude.ai/project/...`).
    public static func isClaudeProjectURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(),
              host == "claude.ai" || host == "www.claude.ai" else {
            return false
        }
        return url.path.lowercased().hasPrefix("/project/")
    }

    /// Converts a `https://claude.ai/project/...` URL to `claude://claude.ai/project/...` for Claude Desktop.
    public static func claudeDesktopDeepLink(from webURL: URL) -> URL? {
        guard isClaudeProjectURL(webURL),
              var components = URLComponents(url: webURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.scheme = "claude"
        return components.url
    }

    /// Resolves a web destination URL for `promptText` according to `prefillMode`, plus optional desktop project routing.
    public static func resolveWebLaunch(
        urlString: String,
        prefillMode: WebPrefillMode,
        promptText: String,
        preferDesktopRouting: Bool = false,
        installedBundleIDs: Set<String> = []
    ) -> WebLaunchResolution? {
        guard let baseURL = validatedWebURL(from: urlString) else { return nil }

        let claudeBundle = "com.anthropic.claudefordesktop"
        let desktopDeepLink: URL?
        let desktopBundle: String?
        if preferDesktopRouting,
           installedBundleIDs.contains(claudeBundle),
           let projectDeepLink = claudeDesktopDeepLink(from: baseURL) {
            desktopDeepLink = projectDeepLink
            desktopBundle = claudeBundle
        } else {
            desktopDeepLink = nil
            desktopBundle = nil
        }

        let trimmedPrompt = promptText.trimmingCharacters(in: .whitespacesAndNewlines)

        switch prefillMode {
        case .clipboardOnly:
            return WebLaunchResolution(
                url: baseURL,
                usedQueryPrefill: false,
                exceededURLLimit: false,
                desktopProjectDeepLinkURL: desktopDeepLink,
                desktopProjectBundleID: desktopBundle
            )

        case .queryParam(let name, let maxLength):
            let cleanParam = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanParam.isEmpty, !trimmedPrompt.isEmpty else {
                return WebLaunchResolution(
                    url: baseURL,
                    usedQueryPrefill: false,
                    exceededURLLimit: false,
                    desktopProjectDeepLinkURL: desktopDeepLink,
                    desktopProjectBundleID: desktopBundle
                )
            }
            if trimmedPrompt.count > maxLength {
                return WebLaunchResolution(
                    url: baseURL,
                    usedQueryPrefill: false,
                    exceededURLLimit: true,
                    desktopProjectDeepLinkURL: desktopDeepLink,
                    desktopProjectBundleID: desktopBundle
                )
            }
            guard let encodedParam = percentEncodeQueryValue(cleanParam),
                  let encoded = percentEncodeQueryValue(trimmedPrompt),
                  var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
                return WebLaunchResolution(
                    url: baseURL,
                    usedQueryPrefill: false,
                    exceededURLLimit: false,
                    desktopProjectDeepLinkURL: desktopDeepLink,
                    desktopProjectBundleID: desktopBundle
                )
            }
            let pair = "\(encodedParam)=\(encoded)"
            if let existing = components.percentEncodedQuery, !existing.isEmpty {
                components.percentEncodedQuery = "\(existing)&\(pair)"
            } else {
                components.percentEncodedQuery = pair
            }
            guard let finalURL = components.url else {
                return WebLaunchResolution(
                    url: baseURL,
                    usedQueryPrefill: false,
                    exceededURLLimit: false,
                    desktopProjectDeepLinkURL: desktopDeepLink,
                    desktopProjectBundleID: desktopBundle
                )
            }
            return WebLaunchResolution(
                url: finalURL,
                usedQueryPrefill: true,
                exceededURLLimit: false,
                desktopProjectDeepLinkURL: desktopDeepLink,
                desktopProjectBundleID: desktopBundle
            )

        case .urlTemplate(let template, let maxLength):
            guard template.contains("{{prompt}}"), !trimmedPrompt.isEmpty else {
                return WebLaunchResolution(
                    url: baseURL,
                    usedQueryPrefill: false,
                    exceededURLLimit: false,
                    desktopProjectDeepLinkURL: desktopDeepLink,
                    desktopProjectBundleID: desktopBundle
                )
            }
            if trimmedPrompt.count > maxLength {
                return WebLaunchResolution(
                    url: baseURL,
                    usedQueryPrefill: false,
                    exceededURLLimit: true,
                    desktopProjectDeepLinkURL: desktopDeepLink,
                    desktopProjectBundleID: desktopBundle
                )
            }
            guard let encoded = percentEncodeQueryValue(trimmedPrompt) else {
                return WebLaunchResolution(
                    url: baseURL,
                    usedQueryPrefill: false,
                    exceededURLLimit: false,
                    desktopProjectDeepLinkURL: desktopDeepLink,
                    desktopProjectBundleID: desktopBundle
                )
            }
            let filled = template.replacingOccurrences(of: "{{prompt}}", with: encoded)
            guard let finalURL = validatedWebURL(from: filled) else {
                return WebLaunchResolution(
                    url: baseURL,
                    usedQueryPrefill: false,
                    exceededURLLimit: false,
                    desktopProjectDeepLinkURL: desktopDeepLink,
                    desktopProjectBundleID: desktopBundle
                )
            }
            return WebLaunchResolution(
                url: finalURL,
                usedQueryPrefill: true,
                exceededURLLimit: false,
                desktopProjectDeepLinkURL: desktopDeepLink,
                desktopProjectBundleID: desktopBundle
            )
        }
    }
}
