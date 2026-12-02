import SwiftUI
import AppKit
import RuneCore

// MARK: - Rich Editorial Markdown AST & Parser

struct MarkdownHeadingItem: Identifiable, Hashable {
    let id: Int
    let level: Int
    let text: String

    var scrollAnchorID: String {
        "md-heading-\(id)"
    }
}

enum MarkdownOutlineExtractor {
    @MainActor
    static func headings(from rawMarkdown: String, stripFrontmatter: Bool = false) -> [MarkdownHeadingItem] {
        MarkdownBlockParser.parseCached(rawMarkdown, stripFrontmatter: stripFrontmatter).compactMap { block in
            if case .heading(let id, let level, let text) = block, level <= 3 {
                return MarkdownHeadingItem(id: id, level: level, text: text)
            }
            return nil
        }
    }
}

private enum MarkdownBlock: Identifiable {
    case heading(id: Int, level: Int, text: String)
    case paragraph(id: Int, text: String)
    case list(id: Int, items: [ListItem])
    case codeBlock(id: Int, language: String, code: String)
    case blockquote(id: Int, kind: String?, text: String)
    case table(id: Int, headers: [String], rows: [[String]])
    case divider(id: Int)

    var id: Int {
        switch self {
        case .heading(let id, _, _),
             .paragraph(let id, _),
             .list(let id, _),
             .codeBlock(let id, _, _),
             .blockquote(let id, _, _),
             .table(let id, _, _),
             .divider(let id):
            return id
        }
    }

    struct ListItem: Identifiable {
        enum Marker {
            case bullet
            case ordered(String)
            case checkbox(checked: Bool)
        }
        let id: Int
        let indentLevel: Int
        let marker: Marker
        let text: String
    }
}

private enum MarkdownBlockParser {
    private struct CacheKey: Hashable {
        let markdown: String
        let stripFrontmatter: Bool
    }

    @MainActor
    private static var cache: [CacheKey: [MarkdownBlock]] = [:]
    @MainActor
    private static var cacheOrder: [CacheKey] = []
    private static let maxCacheEntries = 32

    private static let calloutRegex = try! NSRegularExpression(pattern: #"^\[!(NOTE|TIP|IMPORTANT|WARNING|CAUTION)\]"#)
    private static let orderedListRegex = try! NSRegularExpression(pattern: #"^(\d+)[.)]\s+"#)

    @MainActor
    static func parseCached(_ rawMarkdown: String, stripFrontmatter: Bool = false) -> [MarkdownBlock] {
        let key = CacheKey(markdown: rawMarkdown, stripFrontmatter: stripFrontmatter)
        if let cached = cache[key] {
            return cached
        }
        let parsed = parse(rawMarkdown, stripFrontmatter: stripFrontmatter)
        if cache.count >= maxCacheEntries, let oldest = cacheOrder.first {
            cacheOrder.removeFirst()
            cache.removeValue(forKey: oldest)
        }
        cache[key] = parsed
        cacheOrder.append(key)
        return parsed
    }

    static func parse(_ rawMarkdown: String, stripFrontmatter: Bool = false) -> [MarkdownBlock] {
        let base = stripFrontmatter ? FrontmatterParser.parse(rawMarkdown).body : rawMarkdown
        let stripped = base.utf8.contains(13) ? base.replacingOccurrences(of: "\r\n", with: "\n") : base
        let lines = stripped.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        var blocks: [MarkdownBlock] = []
        var nextID = 0
        var i = 0

        func allocID() -> Int {
            defer { nextID += 1 }
            return nextID
        }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                i += 1
                continue
            }

            // 0. Standalone HTML comment (`<!-- ... -->`) — hidden in rendered Markdown, preserved in source
            if trimmed.hasPrefix("<!--") {
                if trimmed.hasSuffix("-->") {
                    i += 1
                    continue
                }
                if !trimmed.contains("-->") {
                    i += 1
                    while i < lines.count {
                        if lines[i].contains("-->") {
                            i += 1
                            break
                        }
                        i += 1
                    }
                    continue
                }
            }

            // 1. Fenced code block (``` or ~~~, matching closing fence char & minimum length)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                let fenceChar = trimmed.first!
                let fenceLen = trimmed.prefix(while: { $0 == fenceChar }).count
                let lang = String(trimmed.dropFirst(fenceLen)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    let closeTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    let closeLen = closeTrimmed.prefix(while: { $0 == fenceChar }).count
                    if closeLen >= fenceLen && closeTrimmed.dropFirst(closeLen).trimmingCharacters(in: .whitespaces).isEmpty {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                blocks.append(.codeBlock(id: allocID(), language: lang, code: codeLines.joined(separator: "\n")))
                continue
            }

            // 2. Horizontal rule
            if isHorizontalRule(trimmed) {
                blocks.append(.divider(id: allocID()))
                i += 1
                continue
            }

            // 3. ATX Heading (# .. ####)
            if let (level, text) = parseHeading(trimmed) {
                blocks.append(.heading(id: allocID(), level: level, text: text))
                i += 1
                continue
            }

            // 4. Markdown Table (header row + separator row `| --- | --- |`)
            if trimmed.contains("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                let headers = splitTableCells(trimmed)
                i += 2
                var rows: [[String]] = []
                while i < lines.count {
                    let rowTrimmed = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") { break }
                    rows.append(splitTableCells(rowTrimmed))
                    i += 1
                }
                blocks.append(.table(id: allocID(), headers: headers, rows: rows))
                continue
            }

            // 5. Blockquote (> ...)
            if trimmed.hasPrefix(">") {
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    var content = String(qt.dropFirst())
                    if content.hasPrefix(" ") { content.removeFirst() }
                    quoteLines.append(content)
                    i += 1
                }
                var calloutKind: String?
                if let first = quoteLines.first,
                   first.hasPrefix("[!"),
                   let m = calloutRegex.firstMatch(in: first, range: NSRange(first.startIndex..<first.endIndex, in: first)),
                   let fullMatch = Range(m.range, in: first),
                   let kindRange = Range(m.range(at: 1), in: first) {
                    calloutKind = String(first[kindRange])
                    let remainder = String(first[fullMatch.upperBound...]).trimmingCharacters(in: .whitespaces)
                    if remainder.isEmpty {
                        quoteLines.removeFirst()
                    } else {
                        quoteLines[0] = remainder
                    }
                }
                blocks.append(.blockquote(id: allocID(), kind: calloutKind, text: quoteLines.joined(separator: "\n")))
                continue
            }

            // 6. List block (bullets, checkboxes, or ordered items)
            if parseListItem(line, id: 0) != nil {
                var items: [MarkdownBlock.ListItem] = []
                var itemID = 0
                while i < lines.count {
                    let cur = lines[i]
                    if cur.trimmingCharacters(in: .whitespaces).isEmpty {
                        // Look ahead: if next non-empty line is also a list item, continue the same list
                        if i + 1 < lines.count, parseListItem(lines[i + 1], id: 0) != nil {
                            i += 1
                            continue
                        }
                        break
                    }
                    if let item = parseListItem(cur, id: itemID) {
                        items.append(item)
                        itemID += 1
                        i += 1
                    } else if cur.hasPrefix("  ") || cur.hasPrefix("\t"), let last = items.popLast() {
                        // Continuation line of previous list item
                        let merged = MarkdownBlock.ListItem(
                            id: last.id,
                            indentLevel: last.indentLevel,
                            marker: last.marker,
                            text: last.text + " " + cur.trimmingCharacters(in: .whitespaces)
                        )
                        items.append(merged)
                        i += 1
                    } else {
                        break
                    }
                }
                blocks.append(.list(id: allocID(), items: items))
                continue
            }

            // 7. Paragraph (merge contiguous plain lines until blank line or block boundary)
            var paraLines: [String] = []
            while i < lines.count {
                let cur = lines[i]
                let curTrimmed = cur.trimmingCharacters(in: .whitespaces)
                if curTrimmed.isEmpty { break }
                if !paraLines.isEmpty && (
                    curTrimmed.hasPrefix("```") ||
                    isHorizontalRule(curTrimmed) ||
                    parseHeading(curTrimmed) != nil ||
                    curTrimmed.hasPrefix(">") ||
                    parseListItem(cur, id: 0) != nil ||
                    (curTrimmed.contains("|") && i + 1 < lines.count && isTableSeparator(lines[i + 1]))
                ) {
                    break
                }
                paraLines.append(curTrimmed)
                i += 1
            }
            blocks.append(.paragraph(id: allocID(), text: paraLines.joined(separator: "\n")))
        }

        return blocks
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        guard compact.count >= 3 else { return false }
        return compact.allSatisfy({ $0 == "-" }) || compact.allSatisfy({ $0 == "*" }) || compact.allSatisfy({ $0 == "_" })
    }

    private static func parseHeading(_ trimmed: String) -> (Int, String)? {
        guard trimmed.hasPrefix("#") else { return nil }
        let hashes = trimmed.prefix(while: { $0 == "#" })
        let level = hashes.count
        guard level >= 1 && level <= 6 else { return nil }
        let rest = trimmed.dropFirst(level)
        guard rest.first == " " else { return nil }
        let title = String(rest).trimmingCharacters(in: .whitespaces)
        return title.isEmpty ? nil : (level, title)
    }

    private static func parseListItem(_ line: String, id: Int) -> MarkdownBlock.ListItem? {
        let leadingSpaces = line.prefix(while: { $0 == " " || $0 == "\t" })
        let spaceWidth = leadingSpaces.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let indentLevel = min(3, spaceWidth / 2)
        let rest = String(line.dropFirst(leadingSpaces.count))

        // Task list checkbox: - [ ] or - [x]
        if rest.hasPrefix("- [ ] ") || rest.hasPrefix("* [ ] ") {
            return .init(id: id, indentLevel: indentLevel, marker: .checkbox(checked: false), text: String(rest.dropFirst(6)))
        }
        if rest.hasPrefix("- [x] ") || rest.hasPrefix("- [X] ") || rest.hasPrefix("* [x] ") || rest.hasPrefix("* [X] ") {
            return .init(id: id, indentLevel: indentLevel, marker: .checkbox(checked: true), text: String(rest.dropFirst(6)))
        }

        // Unordered bullet: - , * , •
        if rest.hasPrefix("- ") || rest.hasPrefix("* ") || rest.hasPrefix("• ") {
            return .init(id: id, indentLevel: indentLevel, marker: .bullet, text: String(rest.dropFirst(2)))
        }

        // Ordered list: 1. , 2)
        if let firstByte = rest.utf8.first, firstByte >= 48 && firstByte <= 57,
           let m = orderedListRegex.firstMatch(in: rest, range: NSRange(rest.startIndex..<rest.endIndex, in: rest)),
           let fullMatch = Range(m.range, in: rest) {
            let prefix = String(rest[fullMatch]).trimmingCharacters(in: .whitespaces)
            let body = String(rest[fullMatch.upperBound...])
            return .init(id: id, indentLevel: indentLevel, marker: .ordered(prefix), text: body)
        }

        return nil
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-") && t.contains("|") else { return false }
        let stripped = t.replacingOccurrences(of: "|", with: "")
            .replacingOccurrences(of: "-", with: "")
            .replacingOccurrences(of: ":", with: "")
            .replacingOccurrences(of: " ", with: "")
        return stripped.isEmpty
    }

    private static func splitTableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.split(separator: "|", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
    }
}

// MARK: - Editorial SwiftUI Markdown Renderer

struct MarkdownReaderView: View {
    let markdown: String
    /// Paragraph size in points. Everything else in the block scales from it.
    var bodySize: CGFloat = 14
    /// When set, `{{variable}}` placeholders are drawn as what will be copied: the typed value,
    /// the default, or the name of what is still needed.
    var variableValues: [String: String]? = nil
    /// SwiftUI drops custom text rendering on selectable text, so this is a real trade:
    /// selectable text gets square chip backgrounds, non-selectable text gets rounded chips.
    var isSelectable: Bool = true
    /// Dynamic context (clipboard, selection, date/time, locale) used to resolve `{{today}}`, `{{clipboard}}`, etc.
    var renderContext: PromptRenderContext = PromptRenderContext()
    /// Strip leading YAML frontmatter (`--- ... ---`). Set `true` only for raw `SKILL.md` documents so prompt bodies beginning with a horizontal rule `---` never lose content.
    var stripFrontmatter: Bool = false

    private static let placeholderRegex: NSRegularExpression? = try? NSRegularExpression(pattern: PromptTemplateEngine.placeholderPattern)

    private var scale: CGFloat { bodySize / 14 }

    var body: some View {
        let parsedBlocks = MarkdownBlockParser.parseCached(markdown, stripFrontmatter: stripFrontmatter)
        let definitions: [String: PromptVariable] = variableValues == nil ? [:] : Dictionary(
            PromptTemplateEngine.extractVariables(from: markdown).map { ($0.name, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(parsedBlocks.enumerated()), id: \.element.id) { index, block in
                blockView(block, isFirst: index == 0, variableDefinitions: definitions)
            }
        }
        .modifier(SelectableText(isEnabled: isSelectable))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private func blockView(_ block: MarkdownBlock, isFirst: Bool, variableDefinitions: [String: PromptVariable]) -> some View {
        switch block {
        case .heading(let id, let level, let text):
            inlineText(text, baseSize: headingSize(level), variableDefinitions: variableDefinitions)
                .font(.system(size: headingSize(level), weight: .semibold))
                .tracking(level == 1 ? -0.45 : -0.25)
                .lineSpacing(3 * scale)
                .foregroundStyle(RuneColors.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, isFirst ? 0 : (level <= 2 ? 22 : 16) * scale)
                .padding(.bottom, 8 * scale)
                .id("md-heading-\(id)")

        case .paragraph(_, let text):
            inlineText(text, baseSize: bodySize, variableDefinitions: variableDefinitions)
                .font(.system(size: bodySize))
                .lineSpacing(6.5 * scale)
                .foregroundStyle(RuneColors.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, isFirst ? 0 : 4 * scale)
                .padding(.bottom, 10 * scale)

        case .list(_, let items):
            VStack(alignment: .leading, spacing: 7 * scale) {
                ForEach(items) { item in
                    listItemRow(item, variableDefinitions: variableDefinitions)
                }
            }
            .padding(.top, isFirst ? 0 : 2 * scale)
            .padding(.bottom, 12 * scale)

        case .codeBlock(_, let language, let code):
            CodeBlockCard(language: language, code: resolvedPlainText(code), fontSize: (12 * scale).rounded())
                .padding(.top, isFirst ? 0 : 6)
                .padding(.bottom, 14)

        case .blockquote(_, let kind, let text):
            HStack(alignment: .top, spacing: 12) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(RuneColors.ink4)
                    .frame(width: 2.5)

                VStack(alignment: .leading, spacing: 4) {
                    if let kind {
                        Text(kind.capitalized)
                            .font(.system(size: max(12.5, bodySize - 2.5), weight: .semibold))
                            .foregroundStyle(RuneColors.ink)
                    }
                    inlineText(text, baseSize: bodySize - 0.5, variableDefinitions: variableDefinitions)
                        .font(.system(size: bodySize - 0.5))
                        .lineSpacing(5.5 * scale)
                        .foregroundStyle(RuneColors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            .padding(.top, isFirst ? 0 : 4)
            .padding(.bottom, 12 * scale)

        case .table(_, let headers, let rows):
            MarkdownTableView(
                headers: headers,
                rows: rows,
                bodySize: bodySize,
                renderInline: { cellText, size in
                    inlineText(cellText, baseSize: size, variableDefinitions: variableDefinitions)
                }
            )
            .padding(.top, isFirst ? 0 : 6)
            .padding(.bottom, 14)

        case .divider:
            Rectangle()
                .fill(RuneColors.line)
                .frame(height: 1)
                .padding(.vertical, 14 * scale)
        }
    }

    private func listItemRow(_ item: MarkdownBlock.ListItem, variableDefinitions: [String: PromptVariable]) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10 * scale) {
            Group {
                switch item.marker {
                case .bullet:
                    if item.indentLevel == 0 {
                        Circle()
                            .fill(RuneColors.ink4)
                            .frame(width: 5, height: 5)
                            .offset(y: -3 * scale)
                    } else {
                        Circle()
                            .strokeBorder(RuneColors.ink4, lineWidth: 1)
                            .frame(width: 5, height: 5)
                            .offset(y: -3 * scale)
                    }
                case .ordered(let label):
                    Text(label)
                        .font(.system(size: bodySize))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink3)
                case .checkbox(let checked):
                    Image(systemName: checked ? "checkmark.square.fill" : "square")
                        .font(.system(size: bodySize - 1.5))
                        .foregroundStyle(checked ? RuneColors.statusOn : RuneColors.ink3)
                }
            }
            .frame(minWidth: 16 * scale, alignment: .trailing)

            inlineText(item.text, baseSize: bodySize, variableDefinitions: variableDefinitions)
                .font(.system(size: bodySize))
                .lineSpacing(5.5 * scale)
                .foregroundStyle(RuneColors.ink)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, CGFloat(item.indentLevel) * 18 * scale)
    }

    private func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: return (19 * scale).rounded()
        case 2: return (15.5 * scale).rounded()
        case 3: return bodySize
        default: return max(12.5, bodySize - 1)
        }
    }

    // MARK: - Inline styling

    /// One paragraph of inline Markdown. Chips are drawn rounded by `ChipTextRenderer` when the text
    /// is not selectable, and as plain background runs when it is.
    @ViewBuilder
    private func inlineText(_ text: String, baseSize: CGFloat, variableDefinitions: [String: PromptVariable]) -> some View {
        let attributed = styledInline(text, baseSize: baseSize, variableDefinitions: variableDefinitions)
        if isSelectable {
            Text(squareChipBackgrounds(in: attributed))
        } else {
            roundedChipText(attributed)
                .textRenderer(ChipTextRenderer())
        }
    }

    private func roundedChipText(_ attributed: AttributedString) -> Text {
        var composed = Text(verbatim: "")
        for run in attributed.runs {
            let piece = Text(AttributedString(attributed[run.range]))
            if let chip = run[InlineChipKey.self] {
                composed = composed + piece.customAttribute(InlineChipAttribute(chip: chip))
            } else {
                composed = composed + piece
            }
        }
        return composed
    }

    private func squareChipBackgrounds(in attributed: AttributedString) -> AttributedString {
        var result = attributed
        for run in attributed.runs {
            if let chip = run[InlineChipKey.self] {
                result[run.range].backgroundColor = chip.fill
            }
        }
        return result
    }

    /// Parses inline Markdown (**bold**, *italic*, `code`, [links](url)) and turns code spans and
    /// `{{variable}}` placeholders into chips.
    private func styledInline(_ text: String, baseSize: CGFloat, variableDefinitions: [String: PromptVariable]) -> AttributedString {
        var attr = (try? AttributedString(
            markdown: variableValues == nil ? text : markedVariables(in: text, definitions: variableDefinitions),
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(text)

        let codeSize = max(12.5, (baseSize * 0.87).rounded(.toNearestOrAwayFromZero))
        var chipID = 0

        for run in attr.runs {
            if let presentation = run.inlinePresentationIntent, presentation.contains(.code) {
                attr[run.range].font = .system(size: codeSize, design: .monospaced)
                attr[run.range].foregroundColor = RuneColors.ink
                attr[run.range][InlineChipKey.self] = InlineChip(id: chipID, kind: .code)
                chipID += 1
            }
            if run.link != nil {
                attr[run.range].foregroundColor = RuneColors.ink
                attr[run.range].underlineStyle = Text.LineStyle(pattern: .solid, color: RuneColors.ink4)
            }
        }

        if variableValues != nil {
            // Resolved view: swap each marker pair for a padded chip of the right kind
            while let open = attr.characters.firstIndex(where: { VariableMarker.kind(for: $0) != nil }),
                  let close = attr.characters[open...].firstIndex(of: VariableMarker.close) {
                let kind = VariableMarker.kind(for: attr.characters[open]) ?? .defaultValue
                var token = AttributedString(attr[attr.characters.index(after: open)..<close])
                switch kind {
                case .filled:
                    token.font = .system(size: baseSize, weight: .medium)
                    token.foregroundColor = RuneColors.ink
                case .needed:
                    token.font = .system(size: codeSize, design: .monospaced)
                    token.foregroundColor = RuneColors.statusLimited
                case .defaultValue, .code:
                    token.foregroundColor = RuneColors.ink
                }
                var chip = isSelectable ? token : (AttributedString("\u{2009}") + token + AttributedString("\u{2009}"))
                chip[InlineChipKey.self] = InlineChip(id: chipID, kind: kind)
                chipID += 1
                attr.replaceSubrange(open...close, with: chip)
            }
        } else {
            // Template view (skills, previews): show raw placeholders (including multiline, choice, dynamic) as quiet code chips
            let plain = String(attr.characters)
            if plain.utf8.contains(123), let regex = Self.placeholderRegex {
                let nsRange = NSRange(plain.startIndex..<plain.endIndex, in: plain)
                for match in regex.matches(in: plain, range: nsRange) {
                    guard let swiftRange = Range(match.range, in: plain),
                          let lower = AttributedString.Index(swiftRange.lowerBound, within: attr),
                          let upper = AttributedString.Index(swiftRange.upperBound, within: attr) else {
                        continue
                    }
                    attr[lower..<upper].font = .system(size: codeSize, weight: .medium, design: .monospaced)
                    attr[lower..<upper].foregroundColor = RuneColors.ink
                    attr[lower..<upper][InlineChipKey.self] = InlineChip(id: chipID, kind: .code)
                    chipID += 1
                }
            }
        }

        return attr
    }

    /// Computes character ranges enclosed inside inline Markdown backtick spans (`...`).
    private func inlineCodeRanges(in text: String) -> [Range<String.Index>] {
        var ranges: [Range<String.Index>] = []
        var idx = text.startIndex
        while idx < text.endIndex {
            if text[idx] == "`" {
                var openEnd = idx
                while openEnd < text.endIndex && text[openEnd] == "`" {
                    openEnd = text.index(after: openEnd)
                }
                let tickCount = text.distance(from: idx, to: openEnd)
                let delimiter = String(repeating: "`", count: tickCount)
                if let closeRange = text.range(of: delimiter, range: openEnd..<text.endIndex) {
                    ranges.append(idx..<closeRange.upperBound)
                    idx = closeRange.upperBound
                    continue
                }
                idx = openEnd
            } else {
                idx = text.index(after: idx)
            }
        }
        return ranges
    }

    /// Replaces each placeholder with private-use markers around the text it resolves to, so the
    /// Markdown parser passes it through untouched and `styledInline` can find it afterwards.
    private func markedVariables(in text: String, definitions: [String: PromptVariable]) -> String {
        guard let values = variableValues,
              text.utf8.contains(123),
              let regex = Self.placeholderRegex else {
            return text
        }
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..<text.endIndex, in: text))
        guard !matches.isEmpty else { return text }

        let codeSpans = inlineCodeRanges(in: text)

        var output = ""
        var cursor = text.startIndex
        for match in matches {
            guard let fullRange = Range(match.range, in: text),
                  let parsed = PromptTemplateEngine.parseMatch(in: text, match: match) else {
                continue
            }
            output.append(contentsOf: text[cursor..<fullRange.lowerBound])

            let effectiveVariable: PromptVariable
            if !parsed.isDynamic && parsed.defaultValue.isEmpty,
               let canonical = definitions[parsed.name],
               !canonical.defaultValue.isEmpty {
                effectiveVariable = PromptVariable(
                    name: parsed.name,
                    defaultValue: canonical.defaultValue,
                    kind: canonical.kind,
                    rawPlaceholder: parsed.rawPlaceholder
                )
            } else {
                effectiveVariable = parsed
            }

            let resolved = PromptTemplateEngine.resolve(
                effectiveVariable,
                values: values,
                context: renderContext
            )

            let insideInlineCode = codeSpans.contains { $0.lowerBound <= fullRange.lowerBound && fullRange.upperBound <= $0.upperBound }

            switch resolved.source {
            case .userTyped, .dynamicAuto:
                output.append(VariableMarker.wrap(resolved.text, as: .filled, insideCodeSpan: insideInlineCode))
            case .defaultValue:
                output.append(VariableMarker.wrap(resolved.text, as: .defaultValue, insideCodeSpan: insideInlineCode))
            case .missing:
                output.append(VariableMarker.wrap(effectiveVariable.name, as: .needed, insideCodeSpan: insideInlineCode))
            }
            cursor = fullRange.upperBound
        }
        output.append(contentsOf: text[cursor..<text.endIndex])
        return output
    }

    /// Code blocks are copied verbatim, so they show the same interpolated text the clipboard gets.
    private func resolvedPlainText(_ text: String) -> String {
        guard let values = variableValues else { return text }
        return PromptTemplateEngine.interpolate(text, values: values, context: renderContext)
    }
}

private struct SelectableText: ViewModifier {
    let isEnabled: Bool

    func body(content: Content) -> some View {
        if isEnabled {
            content.textSelection(.enabled)
        } else {
            content
        }
    }
}

// MARK: - Inline Chips (code spans and variables)

private struct InlineChip: Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case code
        case filled
        case defaultValue
        case needed
    }

    let id: Int
    let kind: Kind

    var fill: Color {
        switch kind {
        case .code, .defaultValue: return RuneColors.washStrong
        case .filled: return RuneColors.statusOn.opacity(0.14)
        case .needed: return RuneColors.statusLimited.opacity(0.15)
        }
    }
}

private enum InlineChipKey: AttributedStringKey {
    typealias Value = InlineChip
    static let name = "rune.inlineChip"
}

private struct InlineChipAttribute: TextAttribute {
    let chip: InlineChip
}

private enum VariableMarker {
    static let close: Character = "\u{E001}"
    private static let filled: Character = "\u{E000}"
    private static let defaultValue: Character = "\u{E002}"
    private static let needed: Character = "\u{E003}"

    static func kind(for character: Character) -> InlineChip.Kind? {
        switch character {
        case filled: return .filled
        case defaultValue: return .defaultValue
        case needed: return .needed
        default: return nil
        }
    }

    /// Wraps resolved text in markers, escaping anything Markdown would read as formatting.
    /// Inside inline backtick code spans, Markdown does not unescape backslashes, so we avoid backslash escaping and neutralize raw backticks instead.
    static func wrap(_ text: String, as kind: InlineChip.Kind, insideCodeSpan: Bool = false) -> String {
        let opener: Character
        switch kind {
        case .filled: opener = filled
        case .needed: opener = needed
        case .defaultValue, .code: opener = defaultValue
        }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var escaped = ""
        for character in normalized where character != close && Self.kind(for: character) == nil {
            if insideCodeSpan {
                if character == "`" {
                    escaped.append("'")
                } else {
                    escaped.append(character)
                }
            } else {
                if "\\`*_[]<>~".contains(character) {
                    escaped.append("\\")
                }
                escaped.append(character)
            }
        }
        return String(opener) + escaped + String(close)
    }
}

/// Draws a rounded fill behind every chip run. A chip that wraps gets one rounded piece per line.
private struct ChipTextRenderer: TextRenderer {
    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var current: InlineChip?
            var bounds = CGRect.null

            func flush(into context: inout GraphicsContext) {
                guard let chip = current, !bounds.isNull else { return }
                let rect = bounds.insetBy(dx: 0, dy: -1)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: min(5.5, rect.height / 3), style: .continuous),
                    with: .color(chip.fill)
                )
            }

            for run in line {
                let chip = run[InlineChipAttribute.self]?.chip
                if chip != current {
                    flush(into: &context)
                    current = chip
                    bounds = .null
                }
                if chip != nil {
                    bounds = bounds.union(run.typographicBounds.rect)
                }
            }
            flush(into: &context)

            for run in line {
                context.draw(run)
            }
        }
    }
}

private struct CodeBlockCard: View {
    let language: String
    let code: String
    var fontSize: CGFloat = 12
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "code" : language.lowercased())
                    .font(.system(size: 12.5, design: .monospaced))
                    .foregroundStyle(RuneColors.inkTertiary)
                Spacer()
                Button {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    pb.setString(code, forType: .string)
                    copied = true
                    Task {
                        try? await Task.sleep(for: .seconds(1.2))
                        copied = false
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: copied ? "checkmark" : "doc.on.doc")
                            .font(.system(size: 10))
                        Text(copied ? "Copied" : "Copy")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(copied ? RuneColors.statusOn : RuneColors.inkSecondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copied ? "Copied code block" : "Copy code block")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)

            Rectangle().fill(RuneColors.hairline).frame(height: 1)

            ScrollView(.horizontal, showsIndicators: true) {
                Text(code)
                    .font(.system(size: fontSize, design: .monospaced))
                    .lineSpacing(5)
                    .foregroundStyle(RuneColors.inkPrimary.opacity(0.9))
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(RuneColors.codeBlockSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(RuneColors.hairline, lineWidth: 0.75)
                )
        )
    }
}

private struct MarkdownTableView<CellContent: View>: View {
    let headers: [String]
    let rows: [[String]]
    let bodySize: CGFloat
    let renderInline: (String, CGFloat) -> CellContent

    private var headerSize: CGFloat { max(12.5, (bodySize * 0.93).rounded()) }
    private var cellSize: CGFloat { max(12.5, (bodySize * 0.96).rounded()) }

    var body: some View {
        let needsHorizontalScroll = headers.count >= 4
        let tableContent = VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(headers.enumerated()), id: \.offset) { _, header in
                    renderInline(header, headerSize)
                        .font(.system(size: headerSize, weight: .semibold))
                        .foregroundStyle(RuneColors.inkPrimary)
                        .frame(minWidth: needsHorizontalScroll ? 140 : nil, maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                }
            }
            .background(RuneColors.whisperSurface)

            Rectangle().fill(RuneColors.hairline).frame(height: 1)

            ForEach(Array(rows.enumerated()), id: \.offset) { rowIdx, row in
                HStack(alignment: .top, spacing: 0) {
                    ForEach(0..<headers.count, id: \.self) { colIdx in
                        let cell = colIdx < row.count ? row[colIdx] : ""
                        renderInline(cell, cellSize)
                            .font(.system(size: cellSize))
                            .foregroundStyle(RuneColors.inkSecondary)
                            .frame(minWidth: needsHorizontalScroll ? 140 : nil, maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                    }
                }
                if rowIdx < rows.count - 1 {
                    Rectangle().fill(RuneColors.hairline).frame(height: 1)
                }
            }
        }

        Group {
            if needsHorizontalScroll {
                ScrollView(.horizontal, showsIndicators: true) {
                    tableContent
                }
            } else {
                tableContent
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(RuneColors.hairline, lineWidth: 0.75)
        )
    }
}
