import Foundation
import Testing
@testable import RuneCore

@Suite("Quick Action Tests")
struct QuickActionTests {
    @Test("AITargetApp builds percent-encoded query URLs for prefill targets and base URL for Gemini")
    func aiTargetLaunchURLs() throws {
        let prompt = "Audit SwiftUI + macOS 15? Check a=1&b=2 #craft\nLine two — café"

        for target in [AITargetApp.claude, .chatgpt, .perplexity] {
            let resolution = target.resolveLaunch(for: prompt)
            #expect(resolution.usedQueryPrefill == true)
            #expect(resolution.exceededURLLimit == false)
            #expect(resolution.url == target.launchURL(for: prompt))

            let absolute = resolution.url.absoluteString
            switch target {
            case .claude:
                #expect(absolute.hasPrefix("https://claude.ai/new?q="))
            case .chatgpt:
                #expect(absolute.hasPrefix("https://chatgpt.com/?q="))
            case .perplexity:
                #expect(absolute.hasPrefix("https://www.perplexity.ai/?q="))
            case .gemini:
                Issue.record("Unexpected Gemini in prefill loop")
            }

            // Plus signs must be percent-encoded so web query parsers do not decode them as spaces.
            #expect(absolute.contains("%2B"))
            #expect(!absolute.contains("+"))

            let components = try #require(URLComponents(url: resolution.url, resolvingAgainstBaseURL: false))
            let qValue = components.queryItems?.first(where: { $0.name == "q" })?.value
            #expect(qValue == prompt)
        }

        // Gemini does not support ?q= prefill and always opens its base URL cleanly.
        let gemini = AITargetApp.gemini.resolveLaunch(for: prompt)
        #expect(gemini.url == URL(string: "https://gemini.google.com/app")!)
        #expect(gemini.usedQueryPrefill == false)
        #expect(gemini.exceededURLLimit == false)
        #expect(AITargetApp.gemini.launchURL(for: prompt) == AITargetApp.gemini.baseURL)
    }

    @Test("AITargetApp falls back to base URL and sets exceededURLLimit when prompt exceeds 6,000 chars")
    func aiTargetLengthLimitFallback() {
        let exactLimitPrompt = String(repeating: "a", count: AITargetApp.maxQueryPromptLength)
        let overLimitPrompt = String(repeating: "a", count: AITargetApp.maxQueryPromptLength + 1)

        for target in [AITargetApp.claude, .chatgpt, .perplexity] {
            let atLimit = target.resolveLaunch(for: exactLimitPrompt)
            #expect(atLimit.usedQueryPrefill == true)
            #expect(atLimit.exceededURLLimit == false)
            #expect(atLimit.url != target.baseURL)

            let overLimit = target.resolveLaunch(for: overLimitPrompt)
            #expect(overLimit.usedQueryPrefill == false)
            #expect(overLimit.exceededURLLimit == true)
            #expect(overLimit.url == target.baseURL)
            #expect(target.launchURL(for: overLimitPrompt) == target.baseURL)
        }

        // Empty or whitespace-only prompts return base URL without flagging limit exceeded.
        let blank = AITargetApp.claude.resolveLaunch(for: "   \n\t  ")
        #expect(blank.url == AITargetApp.claude.baseURL)
        #expect(blank.usedQueryPrefill == false)
        #expect(blank.exceededURLLimit == false)

        // Gemini never flags exceededURLLimit because it relies on clipboard directly.
        let longGemini = AITargetApp.gemini.resolveLaunch(for: overLimitPrompt)
        #expect(longGemini.url == AITargetApp.gemini.baseURL)
        #expect(longGemini.usedQueryPrefill == false)
        #expect(longGemini.exceededURLLimit == false)
    }

    @Test("AITargetApp metadata and Codable round-trip")
    func aiTargetMetadataAndCodable() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for target in AITargetApp.allCases {
            #expect(!target.displayName.isEmpty)
            #expect(!target.systemImage.isEmpty)
            let data = try encoder.encode(target)
            let decoded = try decoder.decode(AITargetApp.self, from: data)
            #expect(decoded == target)
        }
        #expect(AITargetApp.claude.supportsQueryPrefill)
        #expect(AITargetApp.chatgpt.supportsQueryPrefill)
        #expect(AITargetApp.perplexity.supportsQueryPrefill)
        #expect(!AITargetApp.gemini.supportsQueryPrefill)
    }

    @Test("CaptureDraft.from extracts Markdown headings, plain-text titles, and normalizes line endings")
    func captureDraftInference() throws {
        // 1. Markdown heading + body promotes heading to title and strips it from body
        let markdownText = "# Architecture Review Checklist\r\n\r\nCheck {{component}} for race conditions."
        let mdDraft = CaptureDraft.from(text: markdownText, source: "Safari")
        #expect(mdDraft.title == "Architecture Review Checklist")
        #expect(mdDraft.body == "Check {{component}} for race conditions.")
        #expect(mdDraft.folder == "Inbox")
        #expect(mdDraft.source == "Safari")
        #expect(mdDraft.tags.isEmpty)

        // 2. Deep heading with closing ATX hashes
        let deepHeading = "### Release Notes Prompt ###\n\nSummarize commits since {{tag}}."
        let deepDraft = CaptureDraft.from(text: deepHeading, source: "Clipboard")
        #expect(deepDraft.title == "Release Notes Prompt")
        #expect(deepDraft.body == "Summarize commits since {{tag}}.")

        // 3. Single heading line with no remaining body preserves body text
        let singleHeading = "## Quick SQL Explainer"
        let singleDraft = CaptureDraft.from(text: singleHeading)
        #expect(singleDraft.title == "Quick SQL Explainer")
        #expect(singleDraft.body == "## Quick SQL Explainer")

        // 4. Hashtag without space is not treated as a Markdown heading
        let hashtagText = "#swiftui layout checklist\nVerify Dynamic Type and focus rings."
        let hashtagDraft = CaptureDraft.from(text: hashtagText)
        #expect(hashtagDraft.title == "#swiftui layout checklist")
        #expect(hashtagDraft.body == hashtagText)

        // 5. Plain multi-line text keeps entire body and cleans bullet/quote prefixes for title
        let bulletText = "- Summarize this customer call:\nHighlight blockers, next steps, and owner."
        let bulletDraft = CaptureDraft.from(text: bulletText, source: "Slack")
        #expect(bulletDraft.title == "Summarize this customer call")
        #expect(bulletDraft.body == bulletText)
        #expect(bulletDraft.source == "Slack")

        // 6. Long first line extracts natural first sentence when concise
        let sentenceText = "Rewrite this email for clarity. Keep it warm, under 120 words, and preserve every concrete date or action item mentioned below."
        let sentenceDraft = CaptureDraft.from(text: sentenceText)
        #expect(sentenceDraft.title == "Rewrite this email for clarity.")
        #expect(sentenceDraft.body == sentenceText)

        // 7. Long first line without early sentence boundary truncates cleanly at word boundary
        let longClause = "Analyze every single performance bottleneck across the rendering pipeline and propose concrete diffs without rewriting unrelated subsystems"
        let longDraft = CaptureDraft.from(text: longClause)
        #expect(longDraft.title.hasSuffix("…"))
        #expect(longDraft.title.count <= 64)
        #expect(longDraft.body == longClause)

        // 8. Empty / whitespace text yields empty title and body in Inbox
        let emptyDraft = CaptureDraft.from(text: "   \n\t  ", source: "  Notes  ")
        #expect(emptyDraft.title.isEmpty)
        #expect(emptyDraft.body.isEmpty)
        #expect(emptyDraft.folder == "Inbox")
        #expect(emptyDraft.source == "Notes")

        // 9. Codable round-trip
        let data = try JSONEncoder().encode(mdDraft)
        let decoded = try JSONDecoder().decode(CaptureDraft.self, from: data)
        #expect(decoded == mdDraft)
    }

    @Test("CaptureHotkeyOption and PromptDeliveryMode round-trip and expose clear labels")
    func hotkeyAndDeliveryModeRoundTrips() throws {
        let encoder = JSONEncoder()
        let decoder = JSONDecoder()

        for option in CaptureHotkeyOption.allCases {
            #expect(CaptureHotkeyOption(rawValue: option.rawValue) == option)
            #expect(!option.displayLabel.isEmpty)
            #expect(!option.description.isEmpty)

            let encoded = try encoder.encode(option)
            let decoded = try decoder.decode(CaptureHotkeyOption.self, from: encoded)
            #expect(decoded == option)
        }

        #expect(CaptureHotkeyOption.off.isEnabled == false)
        #expect(CaptureHotkeyOption.off.displayLabel == "Off")
        #expect(CaptureHotkeyOption.optionShiftSpace.isEnabled == true)
        #expect(CaptureHotkeyOption.optionShiftSpace.displayLabel == "⌥⇧Space")
        #expect(CaptureHotkeyOption.cmdShiftJ.displayLabel == "⌘⇧J")
        #expect(CaptureHotkeyOption.controlOptionSpace.displayLabel == "⌃⌥Space")

        for mode in PromptDeliveryMode.allCases {
            #expect(PromptDeliveryMode(rawValue: mode.rawValue) == mode)
            #expect(!mode.label.isEmpty)
            #expect(!mode.shortLabel.isEmpty)

            let encoded = try encoder.encode(mode)
            let decoded = try decoder.decode(PromptDeliveryMode.self, from: encoded)
            #expect(decoded == mode)
        }

        #expect(PromptDeliveryMode.pasteIntoActiveApp.rawValue == "paste")
        #expect(PromptDeliveryMode.copyToClipboard.rawValue == "copy")
    }
}
