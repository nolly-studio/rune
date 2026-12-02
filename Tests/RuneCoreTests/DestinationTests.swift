import Foundation
import Testing
@testable import RuneCore

@Suite("AI Destinations & Desktop Harness Tests")
struct DestinationTests {
    private func makePrompt(
        id: String = "Work/Marketing/launch.md",
        title: String = "Launch Email",
        folder: String = "Work/Marketing",
        target: String? = nil
    ) -> PromptItem {
        var extra: [String: String] = [:]
        if let target {
            extra["target"] = target
        }
        return PromptItem(
            id: id,
            title: title,
            folder: folder,
            tags: ["marketing"],
            isFavorite: false,
            body: "Write launch email for {{product}}.",
            fileURL: URL(fileURLWithPath: "/tmp/\(id)"),
            extraFrontmatter: extra
        )
    }

    @Test("Precedence resolves explicit > prompt > exact folder > ancestor folder > global")
    func resolutionPrecedenceOrder() {
        let installed: Set<String> = [
            "com.anthropic.claudefordesktop",
            "com.todesktop.230313mzl4w4u92"
        ]
        var payload = DestinationStorePayload()
        DestinationStore.setFolderDefault("web:copilot", for: "Work", in: &payload)
        DestinationStore.setFolderDefault("desktop:cursor", for: "Work/Marketing", in: &payload)

        let promptWithTarget = makePrompt(folder: "Work/Marketing", target: "web:perplexity")

        // 1. Explicit override wins over everything
        let explicit = DestinationResolver.resolve(
            prompt: promptWithTarget,
            explicitOverrideID: "web:gemini",
            globalDefaultID: "claude",
            preferDesktopWhenInstalled: true,
            installedBundleIDs: installed,
            payload: payload
        )
        #expect(explicit.id == "web:gemini")
        #expect(explicit.source == .explicitOverride)

        // 2. Prompt frontmatter target wins over folder & global
        let promptScoped = DestinationResolver.resolve(
            prompt: promptWithTarget,
            globalDefaultID: "claude",
            preferDesktopWhenInstalled: true,
            installedBundleIDs: installed,
            payload: payload
        )
        #expect(promptScoped.id == "web:perplexity")
        #expect(promptScoped.source == .promptDefault)

        // 3. Exact folder match wins over ancestor folder & global
        let exactFolderPrompt = makePrompt(folder: "Work/Marketing", target: nil)
        let exactFolder = DestinationResolver.resolve(
            prompt: exactFolderPrompt,
            globalDefaultID: "claude",
            preferDesktopWhenInstalled: true,
            installedBundleIDs: installed,
            payload: payload
        )
        #expect(exactFolder.id == "desktop:cursor")
        #expect(exactFolder.source == .folderDefault("Work/Marketing"))

        // 4. Nearest ancestor folder match works for deeply nested subfolder
        let nestedPrompt = makePrompt(folder: "Work/Sales/Enterprise", target: nil)
        let ancestorFolder = DestinationResolver.resolve(
            prompt: nestedPrompt,
            globalDefaultID: "claude",
            preferDesktopWhenInstalled: true,
            installedBundleIDs: installed,
            payload: payload
        )
        #expect(ancestorFolder.id == "web:copilot")
        #expect(ancestorFolder.source == .folderDefault("Work"))

        // 5. Global default when neither prompt nor any ancestor folder has an override
        let uncategorized = makePrompt(folder: "Personal", target: nil)
        let global = DestinationResolver.resolve(
            prompt: uncategorized,
            globalDefaultID: "claude",
            preferDesktopWhenInstalled: true,
            installedBundleIDs: installed,
            payload: payload
        )
        #expect(global.id == "desktop:claude")
        #expect(global.source == .globalDefault)
    }

    @Test("Smart provider prefers Desktop when installed and falls back cleanly to Web")
    func smartDesktopAndWebResolution() {
        // Installed + preferDesktop = true -> Claude Desktop
        let desktop = DestinationResolver.resolve(
            globalDefaultID: "claude",
            preferDesktopWhenInstalled: true,
            installedBundleIDs: ["com.anthropic.claudefordesktop"]
        )
        #expect(desktop.id == "desktop:claude")
        #expect(desktop.isDesktop == true)
        #expect(desktop.matchedBundleID == "com.anthropic.claudefordesktop")

        // Installed + preferDesktop = false -> Claude Web
        let webPreferred = DestinationResolver.resolve(
            globalDefaultID: "claude",
            preferDesktopWhenInstalled: false,
            installedBundleIDs: ["com.anthropic.claudefordesktop"]
        )
        #expect(webPreferred.id == "web:claude")
        #expect(webPreferred.isDesktop == false)

        // Not installed -> Claude Web seamlessly without error
        let notInstalled = DestinationResolver.resolve(
            globalDefaultID: "claude",
            preferDesktopWhenInstalled: true,
            installedBundleIDs: []
        )
        #expect(notInstalled.id == "web:claude")
        #expect(notInstalled.isDesktop == false)
        #expect(notInstalled.fallbackNote == nil)

        // Explicit desktop:claude when uninstalled -> falls back to web:claude with clear fallback note
        let explicitUninstalled = DestinationResolver.resolve(
            explicitOverrideID: "desktop:claude",
            installedBundleIDs: []
        )
        #expect(explicitUninstalled.id == "web:claude")
        #expect(explicitUninstalled.fallbackNote != nil)
    }

    @Test("ChatGPT Desktop and Codex Desktop resolve as separate harnesses")
    func chatGPTAndCodexSeparateDetection() {
        let withChatBundle = DestinationResolver.resolve(
            globalDefaultID: "chatgpt",
            preferDesktopWhenInstalled: true,
            installedBundleIDs: ["com.openai.chat"]
        )
        #expect(withChatBundle.id == "desktop:chatgpt")
        #expect(withChatBundle.matchedBundleID == "com.openai.chat")

        let withCodexOnly = DestinationResolver.resolve(
            globalDefaultID: "chatgpt",
            preferDesktopWhenInstalled: true,
            installedBundleIDs: ["com.openai.codex"]
        )
        #expect(withCodexOnly.id == "web:chatgpt")

        let codexExplicit = DestinationResolver.resolve(
            explicitOverrideID: "desktop:codex",
            installedBundleIDs: ["com.openai.codex"]
        )
        #expect(codexExplicit.id == "desktop:codex")
        #expect(codexExplicit.matchedBundleID == "com.openai.codex")
    }

    @Test("DesktopDeepLinkSpec encodes queries strictly and honors max length")
    func deepLinkEncodingAndLimits() throws {
        let claude = try #require(DesktopHarnessCatalog.harness(id: "desktop:claude"))
        let spec = try #require(claude.deepLinkSpec)

        let prompt = "Check a+b & c=d #craft"
        let resolved = try #require(spec.resolve(for: prompt))
        #expect(resolved.usedQueryPrefill == true)
        #expect(resolved.exceededURLLimit == false)
        #expect(resolved.url.absoluteString.hasPrefix("claude://claude.ai/new?q="))
        #expect(resolved.url.absoluteString.contains("%2B"))
        #expect(!resolved.url.absoluteString.contains("+"))

        let tooLong = String(repeating: "x", count: AITargetApp.maxQueryPromptLength + 5)
        let overLimit = try #require(spec.resolve(for: tooLong))
        #expect(overLimit.usedQueryPrefill == false)
        #expect(overLimit.exceededURLLimit == true)
        #expect(overLimit.url.absoluteString == "claude://claude.ai/new")
    }

    @Test("Web URL builder validates schemes, routes Claude Projects to Claude Desktop, and protects Grok from auto-submit")
    func webURLSafetyAndClaudeProjectRouting() throws {
        // Reject unsafe schemes
        #expect(AIDestinationURLBuilder.validatedWebURL(from: "javascript:alert(1)") == nil)
        #expect(AIDestinationURLBuilder.validatedWebURL(from: "file:///etc/passwd") == nil)
        #expect(AIDestinationURLBuilder.validatedWebURL(from: "not a url") == nil)
        #expect(AIDestinationURLBuilder.validatedWebURL(from: "https://ai.acme.internal/chat") != nil)

        // Grok built-in target defaults to clipboardOnly so it never auto-submits
        let grok = try #require(WebDestinationCatalog.target(id: "web:grok"))
        #expect(grok.prefillMode == .clipboardOnly)
        #expect(grok.autoSubmitWarning == true)

        // Claude Project URL converts to claude://claude.ai/project/... when Claude.app is installed
        let projectURL = "https://claude.ai/project/01955555-aaaa-bbbb-cccc-1234567890ab"
        let routed = try #require(AIDestinationURLBuilder.resolveWebLaunch(
            urlString: projectURL,
            prefillMode: .clipboardOnly,
            promptText: "Draft Q4 summary",
            preferDesktopRouting: true,
            installedBundleIDs: ["com.anthropic.claudefordesktop"]
        ))
        #expect(routed.desktopProjectDeepLinkURL?.absoluteString == "claude://claude.ai/project/01955555-aaaa-bbbb-cccc-1234567890ab")
        #expect(routed.desktopProjectBundleID == "com.anthropic.claudefordesktop")

        // Custom URL template encodes prompt strictly
        let customTemplate = try #require(AIDestinationURLBuilder.resolveWebLaunch(
            urlString: "https://ai.acme.com/chat",
            prefillMode: .urlTemplate(template: "https://ai.acme.com/chat?input={{prompt}}", maxLength: 500),
            promptText: "Hello + World?",
            preferDesktopRouting: false
        ))
        #expect(customTemplate.usedQueryPrefill == true)
        #expect(customTemplate.url.absoluteString.contains("input=Hello%20%2B%20World%3F"))
    }

    @Test("DestinationURLInspector detects Claude Projects, Custom GPTs, NotebookLM, and Grok")
    func urlInspectorHints() throws {
        let projectHint = try #require(DestinationURLInspector.inspect("https://claude.ai/project/abc-123"))
        #expect(projectHint.suggestedName == "Claude Project")
        #expect(projectHint.supportsClaudeDesktopRouting == true)
        #expect(projectHint.suggestedPrefillMode == .clipboardOnly)

        let gptHint = try #require(DestinationURLInspector.inspect("https://chatgpt.com/g/g-9f2a1b-brand-copywriter"))
        #expect(gptHint.suggestedName == "Brand Copywriter")
        #expect(gptHint.suggestedPrefillMode.supportsQueryPrefill == true)

        let notebookHint = try #require(DestinationURLInspector.inspect("https://notebooklm.google.com/notebook/xyz"))
        #expect(notebookHint.suggestedName == "NotebookLM Notebook")
        #expect(notebookHint.suggestedPrefillMode == .clipboardOnly)

        let grokHint = try #require(DestinationURLInspector.inspect("https://grok.com/"))
        #expect(grokHint.suggestedPrefillMode == .clipboardOnly)
    }

    @Test("Raw HTTPS URL in prompt frontmatter resolves directly without custom entry")
    func rawURLFrontmatterTarget() {
        let prompt = makePrompt(target: "https://claude.ai/project/019abc-def")
        let resolved = DestinationResolver.resolve(
            prompt: prompt,
            preferDesktopWhenInstalled: true,
            installedBundleIDs: ["com.anthropic.claudefordesktop"]
        )
        #expect(resolved.source == .promptDefault)
        if case .web(_, let name, _, let urlString, _, let preferDesktop, _, _) = resolved.target {
            #expect(name == "Claude Project")
            #expect(urlString == "https://claude.ai/project/019abc-def")
            #expect(preferDesktop == true)
        } else {
            Issue.record("Expected web target for raw Claude Project frontmatter URL")
        }
    }

    @Test("DestinationStore persists atomically, migrates renamed folders, and cleans deleted customs")
    func destinationStorePersistenceAndMigrations() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-dest-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let vaultStore = PromptVaultStore(vaultURL: tempDir)
        let store = DestinationStore(vaultStore: vaultStore)

        var payload = DestinationStorePayload()
        let fixedDate = Date(timeIntervalSince1970: 1_764_600_000)
        let customWeb = CustomWebDestination(
            id: "custom:web:marketing-project",
            name: "Marketing Project",
            urlString: "https://claude.ai/project/123",
            prefillMode: .clipboardOnly,
            preferDesktopRouting: true,
            updatedAt: fixedDate
        )
        let customApp = CustomDesktopDestination(
            id: "custom:app:ghostty",
            name: "Ghostty",
            bundleIdentifiers: ["com.mitchellh.ghostty"],
            deliveryBehavior: .pasteIntoActive,
            updatedAt: fixedDate
        )
        DestinationStore.upsertCustomWeb(customWeb, in: &payload)
        DestinationStore.upsertCustomDesktop(customApp, in: &payload)
        DestinationStore.setFolderDefault(customWeb.id, for: "Work/Marketing", in: &payload)
        DestinationStore.setFolderDefault("desktop:cursor", for: "Work/Marketing/Ads", in: &payload)
        DestinationStore.setDesktopBehaviorOverride(.pasteIntoActive, for: "desktop:claude", in: &payload)

        try store.save(payload)
        let reloaded = store.load()
        #expect(reloaded == payload)

        // Rename Work/Marketing -> ClientWork/Growth
        var migrated = reloaded
        let didMigrate = DestinationStore.migrateFolderPrefix(from: "Work/Marketing", to: "ClientWork/Growth", in: &migrated)
        #expect(didMigrate == true)
        #expect(migrated.folderDefaults["Work/Marketing"] == nil)
        #expect(migrated.folderDefaults["ClientWork/Growth"] == customWeb.id)
        #expect(migrated.folderDefaults["ClientWork/Growth/Ads"] == "desktop:cursor")

        // Deleting customWeb cleans folderDefaults referencing it
        DestinationStore.deleteCustomDestination(id: customWeb.id, in: &migrated)
        #expect(migrated.customWebDestinations.isEmpty)
        #expect(migrated.folderDefaults["ClientWork/Growth"] == nil)
        #expect(migrated.folderDefaults["ClientWork/Growth/Ads"] == "desktop:cursor")

        // Removing folder cleans nested defaults
        let didRemove = DestinationStore.removeFolderPrefix("ClientWork/Growth", in: &migrated)
        #expect(didRemove == true)
        #expect(migrated.folderDefaults.isEmpty)
    }

    @Test("Frontmatter target round-trips and RunePack strips private custom destinations")
    func frontmatterAndRunePackPrivacy() throws {
        let builtInPrompt = makePrompt(id: "eng.md", title: "Arch Review", folder: "Eng", target: "desktop:cursor")
        let privatePrompt = makePrompt(id: "sec.md", title: "Internal Memo", folder: "Work", target: "custom:web:secret-portal")
        let rawURLPrompt = makePrompt(id: "proj.md", title: "Project", folder: "Work", target: "https://internal.corp/ai")

        // Frontmatter serialize + parse round-trips URL with colons cleanly
        let serialized = PromptPackCodec.serializeMarkdown(for: rawURLPrompt)
        let parsed = FrontmatterParser.parse(serialized)
        #expect(parsed.fields["target"] == "https://internal.corp/ai")

        // RunePack bundle preserves built-in target, strips private custom ID and raw URL
        let bundle = PromptPackCodec.makeBundle(
            prompts: [builtInPrompt, privatePrompt, rawURLPrompt],
            name: "Shared Team Pack"
        )
        let encoded = try PromptPackCodec.encode(bundle)
        let decoded = try PromptPackCodec.decode(encoded)

        #expect(decoded.prompts.count == 3)
        #expect(decoded.prompts[0].target == "desktop:cursor")
        #expect(decoded.prompts[1].target == nil)
        #expect(decoded.prompts[2].target == nil)

        // Legacy migration helper
        #expect(AIDestinationIDHelpers.migrateLegacyTargetID("claude") == "claude")
        #expect(AIDestinationIDHelpers.migrateLegacyTargetID("chatgpt") == "chatgpt")
        #expect(AIDestinationIDHelpers.migrateLegacyTargetID("perplexity") == "perplexity")
        #expect(AIDestinationIDHelpers.migrateLegacyTargetID("gemini") == "web:gemini")
        #expect(AIDestinationIDHelpers.migrateLegacyTargetID(nil) == "claude")
    }
}
