import Foundation

public enum PromptDeliveryMode: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case pasteIntoActiveApp = "paste"
    case copyToClipboard = "copy"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .pasteIntoActiveApp:
            return "Paste directly into active app (when enabled)"
        case .copyToClipboard:
            return "Copy to clipboard only"
        }
    }

    public var shortLabel: String {
        switch self {
        case .pasteIntoActiveApp:
            return "Paste"
        case .copyToClipboard:
            return "Copy"
        }
    }
}

public enum CaptureHotkeyOption: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case off = "off"
    case optionShiftSpace = "optionShiftSpace"
    case cmdShiftJ = "cmdShiftJ"
    case controlOptionSpace = "controlOptionSpace"

    public var id: String { rawValue }

    public var isEnabled: Bool {
        self != .off
    }

    /// Every key to hold, in the order it is drawn. Empty when off.
    public var keys: [String] {
        switch self {
        case .off: return []
        case .optionShiftSpace: return ["⌥", "⇧", "Space"]
        case .cmdShiftJ: return ["⌘", "⇧", "J"]
        case .controlOptionSpace: return ["⌃", "⌥", "Space"]
        }
    }

    public var displayLabel: String {
        isEnabled ? keys.joined() : "Off"
    }

    public var description: String {
        switch self {
        case .off: return "Off"
        case .optionShiftSpace: return "⌥⇧Space (Recommended)"
        case .cmdShiftJ: return "⌘⇧J"
        case .controlOptionSpace: return "⌃⌥Space"
        }
    }
}

public struct AILaunchResolution: Equatable, Sendable {
    public let url: URL
    public let usedQueryPrefill: Bool
    public let exceededURLLimit: Bool

    public init(url: URL, usedQueryPrefill: Bool, exceededURLLimit: Bool) {
        self.url = url
        self.usedQueryPrefill = usedQueryPrefill
        self.exceededURLLimit = exceededURLLimit
    }
}

public enum AITargetApp: String, CaseIterable, Codable, Equatable, Identifiable, Sendable {
    case claude
    case chatgpt
    case perplexity
    case gemini

    /// Prompts longer than this threshold open the target's base URL and rely on the clipboard copy.
    public static let maxQueryPromptLength = 6_000

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .chatgpt: return "ChatGPT"
        case .perplexity: return "Perplexity"
        case .gemini: return "Gemini"
        }
    }

    public var systemImage: String {
        switch self {
        case .claude: return "sparkles"
        case .chatgpt: return "bubble.left.and.bubble.right"
        case .perplexity: return "magnifyingglass.circle"
        case .gemini: return "wand.and.stars"
        }
    }

    public var supportsQueryPrefill: Bool {
        self != .gemini
    }

    public var baseURL: URL {
        switch self {
        case .claude: return URL(string: "https://claude.ai/new")!
        case .chatgpt: return URL(string: "https://chatgpt.com/")!
        case .perplexity: return URL(string: "https://www.perplexity.ai/")!
        case .gemini: return URL(string: "https://gemini.google.com/app")!
        }
    }

    /// Resolves the target launch URL along with whether query prefill was used or skipped due to the 6,000-char limit.
    public func resolveLaunch(for promptText: String) -> AILaunchResolution {
        guard supportsQueryPrefill else {
            return AILaunchResolution(url: baseURL, usedQueryPrefill: false, exceededURLLimit: false)
        }

        let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return AILaunchResolution(url: baseURL, usedQueryPrefill: false, exceededURLLimit: false)
        }

        if trimmed.count > Self.maxQueryPromptLength {
            return AILaunchResolution(url: baseURL, usedQueryPrefill: false, exceededURLLimit: true)
        }

        guard let encodedQuery = Self.percentEncodeQueryValue(trimmed),
              var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return AILaunchResolution(url: baseURL, usedQueryPrefill: false, exceededURLLimit: false)
        }

        components.percentEncodedQuery = "q=\(encodedQuery)"
        guard let url = components.url else {
            return AILaunchResolution(url: baseURL, usedQueryPrefill: false, exceededURLLimit: false)
        }

        return AILaunchResolution(url: url, usedQueryPrefill: true, exceededURLLimit: false)
    }

    public func launchURL(for promptText: String) -> URL? {
        resolveLaunch(for: promptText).url
    }

    private static let strictQueryValueAllowed: CharacterSet = {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=?#")
        return allowed
    }()

    private static func percentEncodeQueryValue(_ value: String) -> String? {
        value.addingPercentEncoding(withAllowedCharacters: strictQueryValueAllowed)
    }
}

public struct CaptureDraft: Codable, Equatable, Sendable {
    public var title: String
    public var folder: String
    public var tags: [String]
    public var source: String
    public var body: String

    public init(
        title: String = "",
        folder: String = "Inbox",
        tags: [String] = [],
        source: String = "",
        body: String = ""
    ) {
        self.title = title
        self.folder = folder
        self.tags = tags
        self.source = source
        self.body = body
    }

    /// Infers a clean title and body from highlighted text or clipboard content.
    public static func from(text: String, source: String = "") -> CaptureDraft {
        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else {
            return CaptureDraft(title: "", folder: "Inbox", tags: [], source: cleanSource, body: "")
        }

        let lines = normalized.components(separatedBy: "\n")
        guard let firstNonEmptyIndex = lines.firstIndex(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else {
            return CaptureDraft(title: "", folder: "Inbox", tags: [], source: cleanSource, body: "")
        }

        let firstLine = lines[firstNonEmptyIndex].trimmingCharacters(in: .whitespacesAndNewlines)

        // If the captured text begins with a Markdown heading, promote it to the prompt title
        // and avoid duplicating it in the body when additional body content follows.
        if let headingText = stripMarkdownHeadingPrefix(from: firstLine) {
            let remainingLines = Array(lines.dropFirst(firstNonEmptyIndex + 1))
            let remainingBody = remainingLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            let inferredTitle = conciseTitle(from: headingText)
            let inferredBody = remainingBody.isEmpty ? normalized : remainingBody
            return CaptureDraft(
                title: inferredTitle,
                folder: "Inbox",
                tags: [],
                source: cleanSource,
                body: inferredBody
            )
        }

        let cleanedFirstLine = stripListOrQuotePrefix(from: firstLine)
        let inferredTitle = conciseTitle(from: cleanedFirstLine)
        return CaptureDraft(
            title: inferredTitle,
            folder: "Inbox",
            tags: [],
            source: cleanSource,
            body: normalized
        )
    }

    private static func stripMarkdownHeadingPrefix(from line: String) -> String? {
        guard line.hasPrefix("#") else { return nil }
        var idx = line.startIndex
        var hashCount = 0
        while idx < line.endIndex && line[idx] == "#" && hashCount < 6 {
            hashCount += 1
            idx = line.index(after: idx)
        }
        guard hashCount > 0,
              idx < line.endIndex,
              line[idx] == " " || line[idx] == "\t" else { return nil }
        let remainder = line[idx...].trimmingCharacters(in: .whitespacesAndNewlines)
        // Strip optional closing ATX hashes (e.g. "## Title ##")
        let strippedClosing = remainder.replacingOccurrences(of: #"\s+#+$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return strippedClosing.isEmpty ? nil : strippedClosing
    }

    private static func stripListOrQuotePrefix(from line: String) -> String {
        let stripped = line.replacingOccurrences(
            of: #"^(?:>+\s*|[-*•]\s+|\d+[.)]\s+)"#,
            with: "",
            options: .regularExpression
        )
        let trimmed = stripped.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? line : trimmed
    }

    private static func conciseTitle(from raw: String, maxLength: Int = 64) -> String {
        let collapsed = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ":"))
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard collapsed.count > maxLength else {
            return collapsed
        }

        // Prefer a natural first sentence when it fits comfortably.
        if let sentenceEnd = collapsed.firstIndex(where: { $0 == "." || $0 == "!" || $0 == "?" }) {
            let candidate = String(collapsed[...sentenceEnd]).trimmingCharacters(in: .whitespacesAndNewlines)
            if candidate.count >= 12 && candidate.count <= maxLength {
                return candidate
            }
        }

        // Otherwise truncate cleanly at a word boundary.
        let hardPrefix = String(collapsed.prefix(maxLength - 1))
        if let lastSpace = hardPrefix.lastIndex(of: " "),
           hardPrefix.distance(from: hardPrefix.startIndex, to: lastSpace) >= 16 {
            let trimmed = String(hardPrefix[..<lastSpace])
                .trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-"))
            return trimmed + "…"
        }

        return hardPrefix.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
