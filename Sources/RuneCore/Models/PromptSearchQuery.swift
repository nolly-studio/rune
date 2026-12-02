import Foundation

/// What someone typed in a prompt search field, split into free text and `#tag` filters.
/// A finished tag (followed by a space) must match exactly; the one still being typed matches by prefix.
public struct PromptSearchQuery: Equatable, Sendable {
    public let text: String
    public let tags: [String]
    public let partialTag: String?
    private let raw: String

    public init(_ raw: String) {
        self.raw = raw
        let words = raw.split(whereSeparator: \.isWhitespace).map(String.init)
        let isTypingLastWord = raw.last.map { !$0.isWhitespace } ?? false

        var textWords: [String] = []
        var tags: [String] = []
        var partialTag: String?
        for (index, word) in words.enumerated() {
            guard word.hasPrefix("#") else {
                textWords.append(word)
                continue
            }
            let tag = Self.normalize(word)
            if index == words.count - 1 && isTypingLastWord {
                partialTag = tag
            } else if !tag.isEmpty {
                tags.append(tag)
            }
        }
        self.text = textWords.joined(separator: " ")
        self.tags = tags
        self.partialTag = partialTag
    }

    public var isEmpty: Bool {
        text.isEmpty && tags.isEmpty && partialTag == nil
    }

    public func matchesTags(_ promptTags: [String]) -> Bool {
        guard !tags.isEmpty || partialTag != nil else { return true }
        let normalized = promptTags.map(Self.normalize).filter { !$0.isEmpty }
        return matchesNormalizedTags(normalized)
    }

    public func matchesNormalizedTags(_ normalizedPromptTags: [String]) -> Bool {
        guard !tags.isEmpty || partialTag != nil else { return true }
        guard tags.allSatisfy(normalizedPromptTags.contains) else { return false }
        if let partialTag {
            return normalizedPromptTags.contains { $0.hasPrefix(partialTag) }
        }
        return true
    }

    /// The query without the tag still being typed.
    public var droppingPartialTag: String {
        guard partialTag != nil, let start = raw.lastIndex(where: \.isWhitespace) else {
            return partialTag == nil ? raw : ""
        }
        return String(raw[...start])
    }

    /// The query with the tag being typed replaced by `tag`, ready for the next word.
    public func completing(with tag: String) -> String {
        droppingPartialTag + "#" + Self.normalize(tag) + " "
    }

    /// Lowercased, without `#`, and with spaces as dashes so any tag can be typed as one word.
    public static func normalize(_ tag: String) -> String {
        tag
            .drop { $0 == "#" || $0.isWhitespace }
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: "-")
            .lowercased()
    }
}
