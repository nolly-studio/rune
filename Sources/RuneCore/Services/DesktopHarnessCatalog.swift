import Foundation

// MARK: - Built-In Desktop Harnesses Catalog

public enum DesktopHarnessCatalog {
    public static let allHarnesses: [DesktopHarnessDescriptor] = [
        // Desktop AI Chat Apps
        DesktopHarnessDescriptor(
            id: "desktop:claude",
            displayName: "Claude (Desktop)",
            shortName: "Claude",
            providerID: SmartAIProvider.claude.rawValue,
            candidateBundleIDs: ["com.anthropic.claudefordesktop"],
            deepLinkSpec: DesktopDeepLinkSpec(
                scheme: "claude",
                baseURLString: "claude://claude.ai/new",
                queryParamName: "q",
                maxPromptLength: AITargetApp.maxQueryPromptLength,
                onlyForNewChat: true
            ),
            defaultBehavior: .newChatThenPaste(shortcut: .cmdN),
            defaultNewChatShortcut: .cmdN,
            webFallbackID: "web:claude",
            runtimeIconAsset: "claude",
            systemImage: "sparkles",
            category: .chatApp
        ),
        DesktopHarnessDescriptor(
            id: "desktop:chatgpt",
            displayName: "ChatGPT (Desktop)",
            shortName: "ChatGPT",
            providerID: SmartAIProvider.chatgpt.rawValue,
            candidateBundleIDs: ["com.openai.chat"],
            deepLinkSpec: nil,
            defaultBehavior: .newChatThenPaste(shortcut: .cmdN),
            defaultNewChatShortcut: .cmdN,
            webFallbackID: "web:chatgpt",
            runtimeIconAsset: "codex",
            systemImage: "bubble.left.and.bubble.right",
            category: .chatApp
        ),
        DesktopHarnessDescriptor(
            id: "desktop:codex",
            displayName: "Codex",
            shortName: "Codex",
            providerID: nil,
            candidateBundleIDs: ["com.openai.codex"],
            deepLinkSpec: DesktopDeepLinkSpec(
                scheme: "codex",
                baseURLString: "codex://new",
                queryParamName: "prompt",
                maxPromptLength: AITargetApp.maxQueryPromptLength,
                onlyForNewChat: true
            ),
            defaultBehavior: .newChatThenPaste(shortcut: .cmdN),
            defaultNewChatShortcut: .cmdN,
            webFallbackID: nil,
            runtimeIconAsset: "codex",
            systemImage: "terminal",
            category: .codingIDE
        ),
        DesktopHarnessDescriptor(
            id: "desktop:perplexity",
            displayName: "Perplexity (Desktop)",
            shortName: "Perplexity",
            providerID: SmartAIProvider.perplexity.rawValue,
            candidateBundleIDs: ["ai.perplexity.mac", "ai.perplexity.Perplexity"],
            deepLinkSpec: nil,
            defaultBehavior: .newChatThenPaste(shortcut: .cmdN),
            defaultNewChatShortcut: .cmdN,
            webFallbackID: "web:perplexity",
            runtimeIconAsset: nil,
            systemImage: "magnifyingglass.circle",
            category: .chatApp
        ),

        // Coding & Agent Workspaces
        DesktopHarnessDescriptor(
            id: "desktop:cursor",
            displayName: "Cursor",
            shortName: "Cursor",
            providerID: nil,
            candidateBundleIDs: ["com.todesktop.230313mzl4w4u92"],
            deepLinkSpec: nil,
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdL,
            webFallbackID: nil,
            runtimeIconAsset: "cursor",
            systemImage: "chevron.left.forwardslash.chevron.right",
            category: .codingIDE
        ),
        DesktopHarnessDescriptor(
            id: "desktop:antigravity",
            displayName: "Antigravity",
            shortName: "Antigravity",
            providerID: nil,
            candidateBundleIDs: ["com.google.antigravity"],
            deepLinkSpec: nil,
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdN,
            webFallbackID: nil,
            runtimeIconAsset: nil,
            systemImage: "sparkles",
            category: .codingIDE
        ),
        DesktopHarnessDescriptor(
            id: "desktop:antigravity-ide",
            displayName: "Antigravity IDE",
            shortName: "Antigravity IDE",
            providerID: nil,
            candidateBundleIDs: ["com.google.antigravity-ide"],
            deepLinkSpec: nil,
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdL,
            webFallbackID: nil,
            runtimeIconAsset: nil,
            systemImage: "hammer",
            category: .codingIDE
        ),
        DesktopHarnessDescriptor(
            id: "desktop:windsurf",
            displayName: "Windsurf",
            shortName: "Windsurf",
            providerID: nil,
            candidateBundleIDs: ["com.exafunction.windsurf"],
            deepLinkSpec: nil,
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdL,
            webFallbackID: nil,
            runtimeIconAsset: nil,
            systemImage: "wind",
            category: .codingIDE
        ),
        DesktopHarnessDescriptor(
            id: "desktop:vscode",
            displayName: "VS Code",
            shortName: "VS Code",
            providerID: nil,
            candidateBundleIDs: ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"],
            deepLinkSpec: nil,
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdI,
            webFallbackID: nil,
            runtimeIconAsset: nil,
            systemImage: "chevron.left.forwardslash.chevron.right",
            category: .codingIDE
        ),
        DesktopHarnessDescriptor(
            id: "desktop:zed",
            displayName: "Zed",
            shortName: "Zed",
            providerID: nil,
            candidateBundleIDs: ["dev.zed.Zed", "dev.zed.Zed-Preview"],
            deepLinkSpec: nil,
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdK,
            webFallbackID: nil,
            runtimeIconAsset: nil,
            systemImage: "bolt.horizontal",
            category: .codingIDE
        ),

        // Launchers & Local LLM Harnesses
        DesktopHarnessDescriptor(
            id: "desktop:raycast",
            displayName: "Raycast AI",
            shortName: "Raycast",
            providerID: nil,
            candidateBundleIDs: ["com.raycast.macos"],
            deepLinkSpec: DesktopDeepLinkSpec(
                scheme: "raycast",
                baseURLString: "raycast://ai-chat",
                queryParamName: nil,
                maxPromptLength: AITargetApp.maxQueryPromptLength,
                onlyForNewChat: false
            ),
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdN,
            webFallbackID: nil,
            runtimeIconAsset: nil,
            systemImage: "command",
            category: .launcher
        ),
        DesktopHarnessDescriptor(
            id: "desktop:lmstudio",
            displayName: "LM Studio",
            shortName: "LM Studio",
            providerID: nil,
            candidateBundleIDs: ["ai.elementlabs.lmstudio"],
            deepLinkSpec: nil,
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdN,
            webFallbackID: nil,
            runtimeIconAsset: nil,
            systemImage: "cpu",
            category: .localLLM
        ),
        DesktopHarnessDescriptor(
            id: "desktop:ollama",
            displayName: "Ollama",
            shortName: "Ollama",
            providerID: nil,
            candidateBundleIDs: ["com.electron.ollama"],
            deepLinkSpec: nil,
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdN,
            webFallbackID: nil,
            runtimeIconAsset: nil,
            systemImage: "terminal",
            category: .localLLM
        ),
        DesktopHarnessDescriptor(
            id: "desktop:jan",
            displayName: "Jan",
            shortName: "Jan",
            providerID: nil,
            candidateBundleIDs: ["jan.ai.app"],
            deepLinkSpec: nil,
            defaultBehavior: .pasteIntoActive,
            defaultNewChatShortcut: .cmdN,
            webFallbackID: nil,
            runtimeIconAsset: nil,
            systemImage: "desktopcomputer",
            category: .localLLM
        )
    ]

    public static func harness(id: String) -> DesktopHarnessDescriptor? {
        allHarnesses.first { $0.id == id }
    }

    public static func harness(forProvider provider: SmartAIProvider) -> DesktopHarnessDescriptor? {
        harness(id: provider.desktopHarnessID)
    }

    public static func matchedBundleID(
        for descriptor: DesktopHarnessDescriptor,
        installedBundleIDs: Set<String>
    ) -> String? {
        descriptor.candidateBundleIDs.first { installedBundleIDs.contains($0) }
    }
}

// MARK: - Built-In Web AI Catalog

public enum WebDestinationCatalog {
    public static let allWebTargets: [WebDestinationDescriptor] = [
        WebDestinationDescriptor(
            id: "web:claude",
            displayName: "Claude (Web)",
            shortName: "Claude",
            providerID: SmartAIProvider.claude.rawValue,
            urlString: "https://claude.ai/new",
            prefillMode: .queryParam(name: "q", maxLength: WebPrefillMode.defaultMaxQueryLength),
            runtimeIconAsset: "claude",
            systemImage: "sparkles"
        ),
        WebDestinationDescriptor(
            id: "web:chatgpt",
            displayName: "ChatGPT (Web)",
            shortName: "ChatGPT",
            providerID: SmartAIProvider.chatgpt.rawValue,
            urlString: "https://chatgpt.com/",
            prefillMode: .queryParam(name: "q", maxLength: WebPrefillMode.defaultMaxQueryLength),
            runtimeIconAsset: "codex",
            systemImage: "bubble.left.and.bubble.right"
        ),
        WebDestinationDescriptor(
            id: "web:perplexity",
            displayName: "Perplexity (Web)",
            shortName: "Perplexity",
            providerID: SmartAIProvider.perplexity.rawValue,
            urlString: "https://www.perplexity.ai/",
            prefillMode: .queryParam(name: "q", maxLength: WebPrefillMode.defaultMaxQueryLength),
            runtimeIconAsset: nil,
            systemImage: "magnifyingglass.circle"
        ),
        WebDestinationDescriptor(
            id: "web:gemini",
            displayName: "Gemini",
            shortName: "Gemini",
            providerID: nil,
            urlString: "https://gemini.google.com/app",
            prefillMode: .clipboardOnly,
            runtimeIconAsset: "gemini",
            systemImage: "wand.and.stars"
        ),
        WebDestinationDescriptor(
            id: "web:copilot",
            displayName: "Microsoft Copilot",
            shortName: "Copilot",
            providerID: nil,
            urlString: "https://copilot.microsoft.com/",
            prefillMode: .queryParam(name: "q", maxLength: WebPrefillMode.defaultMaxQueryLength),
            runtimeIconAsset: nil,
            systemImage: "bubble.left.and.text.bubble.right"
        ),
        WebDestinationDescriptor(
            id: "web:notebooklm",
            displayName: "NotebookLM",
            shortName: "NotebookLM",
            providerID: nil,
            urlString: "https://notebooklm.google.com/",
            prefillMode: .clipboardOnly,
            runtimeIconAsset: nil,
            systemImage: "book.pages"
        ),
        WebDestinationDescriptor(
            id: "web:grok",
            displayName: "Grok",
            shortName: "Grok",
            providerID: nil,
            urlString: "https://grok.com/",
            // Grok auto-submits ?q= immediately on load, so clipboardOnly prevents unintended sends.
            prefillMode: .clipboardOnly,
            autoSubmitWarning: true,
            runtimeIconAsset: nil,
            systemImage: "bolt.circle"
        ),
        WebDestinationDescriptor(
            id: "web:deepseek",
            displayName: "DeepSeek",
            shortName: "DeepSeek",
            providerID: nil,
            urlString: "https://chat.deepseek.com/",
            prefillMode: .clipboardOnly,
            runtimeIconAsset: nil,
            systemImage: "sparkle.magnifyingglass"
        ),
        WebDestinationDescriptor(
            id: "web:mistral",
            displayName: "Mistral Le Chat",
            shortName: "Le Chat",
            providerID: nil,
            urlString: "https://chat.mistral.ai/chat",
            prefillMode: .clipboardOnly,
            runtimeIconAsset: nil,
            systemImage: "wind"
        )
    ]

    public static func target(id: String) -> WebDestinationDescriptor? {
        allWebTargets.first { $0.id == id }
    }
}

// MARK: - Smart URL Inspector (Custom Destination Builder Helper)

public struct InferredWebDestinationHint: Equatable, Sendable {
    public let suggestedName: String
    public let suggestedIcon: String
    public let suggestedPrefillMode: WebPrefillMode
    public let supportsClaudeDesktopRouting: Bool
    public let guidanceNote: String?
    public let isKnownProvider: Bool

    public init(
        suggestedName: String,
        suggestedIcon: String,
        suggestedPrefillMode: WebPrefillMode,
        supportsClaudeDesktopRouting: Bool = false,
        guidanceNote: String? = nil,
        isKnownProvider: Bool = false
    ) {
        self.suggestedName = suggestedName
        self.suggestedIcon = suggestedIcon
        self.suggestedPrefillMode = suggestedPrefillMode
        self.supportsClaudeDesktopRouting = supportsClaudeDesktopRouting
        self.guidanceNote = guidanceNote
        self.isKnownProvider = isKnownProvider
    }
}

public enum DestinationURLInspector {
    /// Strict exact or subdomain match so lookalike hosts such as `perplexity.ai.attacker.com` never match.
    private static func hostMatches(_ host: String, domain: String) -> Bool {
        host == domain || host.hasSuffix("." + domain)
    }

    /// Inspects a user-pasted URL to prefill sensible defaults for Claude Projects, Custom GPTs,
    /// NotebookLM notebooks, Copilot, Grok, and internal enterprise AI portals.
    public static func inspect(_ rawURL: String) -> InferredWebDestinationHint? {
        guard let url = AIDestinationURLBuilder.validatedWebURL(from: rawURL),
              let host = url.host?.lowercased() else {
            return nil
        }
        let path = url.path.lowercased()

        if host == "claude.ai" || host == "www.claude.ai" {
            if path.hasPrefix("/project/") {
                return InferredWebDestinationHint(
                    suggestedName: "Claude Project",
                    suggestedIcon: "sparkles",
                    suggestedPrefillMode: .clipboardOnly,
                    supportsClaudeDesktopRouting: true,
                    guidanceNote: "Opens in Claude Desktop automatically when installed, with your prompt copied and ready to paste.",
                    isKnownProvider: true
                )
            }
            return InferredWebDestinationHint(
                suggestedName: "Claude",
                suggestedIcon: "sparkles",
                suggestedPrefillMode: .queryParam(name: "q", maxLength: WebPrefillMode.defaultMaxQueryLength),
                isKnownProvider: true
            )
        }

        if host == "chatgpt.com" || host == "www.chatgpt.com" || host == "chat.openai.com" {
            if path.hasPrefix("/g/") {
                let slug = url.path
                    .split(separator: "/")
                    .last
                    .map(String.init)
                    .flatMap(cleanCustomGPTSlug) ?? "Custom GPT"
                return InferredWebDestinationHint(
                    suggestedName: slug,
                    suggestedIcon: "bubble.left.and.bubble.right",
                    suggestedPrefillMode: .queryParam(name: "q", maxLength: WebPrefillMode.defaultMaxQueryLength),
                    guidanceNote: "Opens your Custom GPT with the prompt prefilled (falls back to clipboard if over 6,000 chars).",
                    isKnownProvider: true
                )
            }
            return InferredWebDestinationHint(
                suggestedName: "ChatGPT",
                suggestedIcon: "bubble.left.and.bubble.right",
                suggestedPrefillMode: .queryParam(name: "q", maxLength: WebPrefillMode.defaultMaxQueryLength),
                isKnownProvider: true
            )
        }

        if hostMatches(host, domain: "notebooklm.google.com") {
            return InferredWebDestinationHint(
                suggestedName: path.hasPrefix("/notebook/") ? "NotebookLM Notebook" : "NotebookLM",
                suggestedIcon: "book.pages",
                suggestedPrefillMode: .clipboardOnly,
                guidanceNote: "Opens your notebook with the prompt copied to your clipboard so you can paste into the chat bar.",
                isKnownProvider: true
            )
        }

        if hostMatches(host, domain: "copilot.microsoft.com") || hostMatches(host, domain: "m365.cloud.microsoft") {
            return InferredWebDestinationHint(
                suggestedName: "Microsoft Copilot",
                suggestedIcon: "bubble.left.and.text.bubble.right",
                suggestedPrefillMode: .queryParam(name: "q", maxLength: WebPrefillMode.defaultMaxQueryLength),
                isKnownProvider: true
            )
        }

        if host == "grok.com" || host == "www.grok.com" {
            return InferredWebDestinationHint(
                suggestedName: "Grok",
                suggestedIcon: "bolt.circle",
                suggestedPrefillMode: .clipboardOnly,
                guidanceNote: "Clipboard mode is recommended for Grok because ?q= auto-submits immediately on page load.",
                isKnownProvider: true
            )
        }

        if hostMatches(host, domain: "perplexity.ai") {
            return InferredWebDestinationHint(
                suggestedName: "Perplexity",
                suggestedIcon: "magnifyingglass.circle",
                suggestedPrefillMode: .queryParam(name: "q", maxLength: WebPrefillMode.defaultMaxQueryLength),
                isKnownProvider: true
            )
        }

        if hostMatches(host, domain: "deepseek.com") {
            return InferredWebDestinationHint(
                suggestedName: "DeepSeek",
                suggestedIcon: "sparkle.magnifyingglass",
                suggestedPrefillMode: .clipboardOnly,
                isKnownProvider: true
            )
        }

        if hostMatches(host, domain: "mistral.ai") {
            return InferredWebDestinationHint(
                suggestedName: "Mistral Le Chat",
                suggestedIcon: "wind",
                suggestedPrefillMode: .clipboardOnly,
                isKnownProvider: true
            )
        }

        if hostMatches(host, domain: "poe.com") {
            return InferredWebDestinationHint(
                suggestedName: "Poe",
                suggestedIcon: "bubble.left.and.bubble.right",
                suggestedPrefillMode: .clipboardOnly,
                isKnownProvider: true
            )
        }

        // Generic web portal / enterprise AI tool — show full host so subdomains can never spoof known brands.
        let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return InferredWebDestinationHint(
            suggestedName: cleanHost,
            suggestedIcon: "globe",
            suggestedPrefillMode: .clipboardOnly,
            isKnownProvider: false
        )
    }

    private static func cleanCustomGPTSlug(_ raw: String) -> String? {
        // ChatGPT custom GPT URLs look like /g/g-abc123def-brand-copywriter or /g/g-p-xxxx-name
        let pieces = raw.split(separator: "-").map(String.init)
        guard pieces.count >= 3 else { return nil }
        // Drop leading "g" and opaque short hash token
        let words = pieces.dropFirst(2).filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        let formatted = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
        return formatted.count >= 3 ? formatted : nil
    }
}

// MARK: - Canonical ID Migration & Portability Helpers

public enum AIDestinationIDHelpers {
    public static let defaultDestinationID = SmartAIProvider.claude.rawValue

    /// Migrates v0.2 `AITargetApp.rawValue` values (`claude`, `chatgpt`, `perplexity`, `gemini`)
    /// into canonical v0.3 destination IDs.
    public static func migrateLegacyTargetID(_ legacyRaw: String?) -> String {
        guard let trimmed = legacyRaw?.trimmingCharacters(in: .whitespacesAndNewlines),
              !trimmed.isEmpty else {
            return defaultDestinationID
        }
        switch trimmed.lowercased() {
        case "claude":
            return SmartAIProvider.claude.rawValue
        case "chatgpt":
            return SmartAIProvider.chatgpt.rawValue
        case "perplexity":
            return SmartAIProvider.perplexity.rawValue
        case "gemini":
            return "web:gemini"
        default:
            return trimmed
        }
    }

    /// Returns true only for portable built-in IDs safe to include in shared `.runepack` exports.
    /// Private `custom:` IDs and raw URLs are excluded so internal links never leak accidentally.
    public static func isPortableBuiltInID(_ rawID: String) -> Bool {
        let trimmed = rawID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        if SmartAIProvider(rawValue: trimmed) != nil { return true }
        if DesktopHarnessCatalog.harness(id: trimmed) != nil { return true }
        if WebDestinationCatalog.target(id: trimmed) != nil { return true }
        return false
    }
}
