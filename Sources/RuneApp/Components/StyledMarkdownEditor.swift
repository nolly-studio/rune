import SwiftUI
import AppKit

// MARK: - Formatting Command Controller

/// Imperative formatting bridge between the quiet SwiftUI composer bar and the native `NSTextView`.
/// Every mutation goes through `shouldChangeText` / `didChangeText` so macOS Undo (`⌘Z`) works naturally.
@MainActor
final class MarkdownEditorController {
    weak var textView: MarkdownNSTextView?

    enum InlineFormat {
        case bold
        case italic
        case code
    }

    enum BlockFormat {
        case heading
        case bulletList
        case blockquote
        case codeBlock
    }

    func focus() {
        guard let tv = textView, let window = tv.window else { return }
        window.makeFirstResponder(tv)
    }

    func applyInline(_ format: InlineFormat) {
        switch format {
        case .bold:
            wrapSelection(prefix: "**", suffix: "**", placeholder: "bold text")
        case .italic:
            wrapSelection(prefix: "*", suffix: "*", placeholder: "italic text")
        case .code:
            wrapSelection(prefix: "`", suffix: "`", placeholder: "code")
        }
    }

    func applyBlock(_ format: BlockFormat) {
        switch format {
        case .heading:
            toggleLinePrefix("## ")
        case .bulletList:
            toggleLinePrefix("- ")
        case .blockquote:
            toggleLinePrefix("> ")
        case .codeBlock:
            insertCodeBlock()
        }
    }

    func insertVariable() {
        wrapSelection(prefix: "{{", suffix: "}}", placeholder: "variable")
    }

    func selectedText() -> String {
        guard let tv = textView else { return "" }
        let range = tv.selectedRange()
        guard range.length > 0 else { return "" }
        let ns = tv.string as NSString
        guard range.location >= 0, NSMaxRange(range) <= ns.length else { return "" }
        return ns.substring(with: range)
    }

    func insertRawText(_ text: String) {
        guard let tv = textView else { return }
        let ns = tv.string as NSString
        let rawRange = tv.selectedRange()
        let safeLoc = min(max(0, rawRange.location), ns.length)
        let safeLen = min(max(0, rawRange.length), ns.length - safeLoc)
        let safeRange = NSRange(location: safeLoc, length: safeLen)
        let insertedLen = (text as NSString).length
        replaceText(
            in: tv,
            range: safeRange,
            with: text,
            select: NSRange(location: safeLoc + insertedLen, length: 0)
        )
    }

    private func wrapSelection(prefix: String, suffix: String, placeholder: String) {
        guard let tv = textView else { return }
        let range = tv.selectedRange()
        let ns = tv.string as NSString

        if range.length > 0 {
            let selected = ns.substring(with: range)
            // Toggle off if already wrapped
            if selected.hasPrefix(prefix) && selected.hasSuffix(suffix) &&
                selected.count >= prefix.count + suffix.count {
                let innerStart = selected.index(selected.startIndex, offsetBy: prefix.count)
                let innerEnd = selected.index(selected.endIndex, offsetBy: -suffix.count)
                let unwrapped = String(selected[innerStart..<innerEnd])
                replaceText(in: tv, range: range, with: unwrapped, select: NSRange(location: range.location, length: (unwrapped as NSString).length))
                return
            }
            let wrapped = "\(prefix)\(selected)\(suffix)"
            let innerRange = NSRange(location: range.location + (prefix as NSString).length, length: range.length)
            replaceText(in: tv, range: range, with: wrapped, select: innerRange)
        } else {
            let inserted = "\(prefix)\(placeholder)\(suffix)"
            let placeholderRange = NSRange(
                location: range.location + (prefix as NSString).length,
                length: (placeholder as NSString).length
            )
            replaceText(in: tv, range: range, with: inserted, select: placeholderRange)
        }
    }

    private func toggleLinePrefix(_ prefix: String) {
        guard let tv = textView else { return }
        let ns = tv.string as NSString
        let sel = tv.selectedRange()
        let lineRange = ns.lineRange(for: sel)
        let block = ns.substring(with: lineRange)
        let lines = block.components(separatedBy: "\n")
        let hasTrailingNewline = block.hasSuffix("\n")
        let effectiveCount = hasTrailingNewline ? max(1, lines.count - 1) : lines.count

        let allHavePrefix = (0..<effectiveCount).allSatisfy { idx in
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            return trimmed.isEmpty || lines[idx].hasPrefix(prefix)
        }

        var updatedLines = lines
        for idx in 0..<effectiveCount {
            if allHavePrefix {
                if updatedLines[idx].hasPrefix(prefix) {
                    updatedLines[idx].removeFirst(prefix.count)
                }
            } else {
                // Replace existing heading hashes cleanly when toggling heading
                if prefix == "## " && updatedLines[idx].hasPrefix("#") {
                    let stripped = updatedLines[idx].drop(while: { $0 == "#" || $0 == " " })
                    updatedLines[idx] = prefix + stripped
                } else if !updatedLines[idx].hasPrefix(prefix) {
                    updatedLines[idx] = prefix + updatedLines[idx]
                }
            }
        }

        let replacement = updatedLines.joined(separator: "\n")
        let newCursorLoc = min(lineRange.location + (replacement as NSString).length,
                               max(lineRange.location, sel.location + (allHavePrefix ? -(prefix as NSString).length : (prefix as NSString).length)))
        replaceText(in: tv, range: lineRange, with: replacement, select: NSRange(location: newCursorLoc, length: 0))
    }

    private func insertCodeBlock() {
        guard let tv = textView else { return }
        let ns = tv.string as NSString
        let range = tv.selectedRange()
        let needsLeadingNewline = range.location > 0 && ns.character(at: range.location - 1) != 10
        let lead = needsLeadingNewline ? "\n" : ""

        if range.length > 0 {
            let selected = ns.substring(with: range)
            let block = "\(lead)```\n\(selected)\n```\n"
            let innerLoc = range.location + (lead as NSString).length + 4
            replaceText(in: tv, range: range, with: block, select: NSRange(location: innerLoc, length: range.length))
        } else {
            let block = "\(lead)```\n\n```\n"
            let cursorLoc = range.location + (lead as NSString).length + 4
            replaceText(in: tv, range: range, with: block, select: NSRange(location: cursorLoc, length: 0))
        }
    }

    private func replaceText(in tv: MarkdownNSTextView, range: NSRange, with replacement: String, select: NSRange) {
        tv.window?.makeFirstResponder(tv)
        guard tv.shouldChangeText(in: range, replacementString: replacement) else { return }
        tv.textStorage?.replaceCharacters(in: range, with: replacement)
        tv.didChangeText()
        let maxLen = (tv.string as NSString).length
        let clampedLoc = min(max(0, select.location), maxLen)
        let clampedLen = min(max(0, select.length), maxLen - clampedLoc)
        tv.setSelectedRange(NSRange(location: clampedLoc, length: clampedLen))
    }
}

// MARK: - Live-Styled Full-Height Native macOS Markdown Editor

/// Craft / Bear / iA Writer–grade live-styled native macOS Markdown & YAML editor (`NSTextView`).
/// Fills its container cleanly with native scrolling, centered editorial measure (`maxContentWidth`),
/// bottom typewriter overscroll, pre-compiled regex highlighting, and smart indentation/list continuation.
struct StyledMarkdownEditor: NSViewRepresentable {
    @Binding var text: String
    var placeholder: String = ""
    var isMonospace: Bool = false
    var highlightFrontmatter: Bool = false
    var maxContentWidth: CGFloat? = 700
    var minHorizontalPadding: CGFloat = 40
    var topPadding: CGFloat = 24
    var bottomOverscroll: CGFloat = 140
    var autoFocus: Bool = true
    var controller: MarkdownEditorController? = nil

    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    func makeNSView(context: Context) -> CenteredEditorScrollView {
        let scrollView = CenteredEditorScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomOverscroll, right: 0)

        let textView = MarkdownNSTextView()
        textView.delegate = context.coordinator
        textView.drawsBackground = false
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineFragmentPadding = 0
        textView.textContainer?.widthTracksTextView = true
        textView.insertionPointColor = NSColor(RuneColors.inkPrimary)
        textView.selectedTextAttributes = [
            .backgroundColor: NSColor.selectedTextBackgroundColor
        ]
        textView.placeholderText = placeholder
        textView.string = text

        scrollView.maxContentWidth = maxContentWidth
        scrollView.minHorizontalPadding = minHorizontalPadding
        scrollView.topPadding = topPadding
        scrollView.documentView = textView
        scrollView.updateTextInsets()

        context.coordinator.textView = textView
        controller?.textView = textView
        textView.onAppearanceChange = { [weak coordinator = context.coordinator, weak tv = textView] in
            guard let coordinator, let tv else { return }
            tv.insertionPointColor = NSColor(RuneColors.inkPrimary)
            coordinator.applyHighlighting(to: tv)
        }
        context.coordinator.applyHighlighting(to: textView)

        if autoFocus {
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }

        return scrollView
    }

    func updateNSView(_ scrollView: CenteredEditorScrollView, context: Context) {
        let styleModeChanged = context.coordinator.parent.isMonospace != isMonospace
            || context.coordinator.parent.highlightFrontmatter != highlightFrontmatter
        context.coordinator.parent = self
        controller?.textView = context.coordinator.textView

        scrollView.maxContentWidth = maxContentWidth
        scrollView.minHorizontalPadding = minHorizontalPadding
        scrollView.topPadding = topPadding
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: bottomOverscroll, right: 0)
        scrollView.updateTextInsets()

        guard let textView = scrollView.documentView as? MarkdownNSTextView else { return }
        if textView.placeholderText != placeholder {
            textView.placeholderText = placeholder
            textView.needsDisplay = true
        }
        textView.insertionPointColor = NSColor(RuneColors.inkPrimary)

        if !textView.hasMarkedText(), textView.string != text {
            let selected = textView.selectedRanges
            // Flush undo stack before programmatic replacement so ⌘Z never replays stale character ranges (NSRangeException).
            textView.undoManager?.removeAllActions(withTarget: textView)
            textView.undoManager?.removeAllActions()
            textView.string = text
            context.coordinator.applyHighlighting(to: textView)
            let maxLen = (text as NSString).length
            let safeSelected = selected.compactMap { val -> NSValue? in
                let r = val.rangeValue
                let loc = min(max(0, r.location), maxLen)
                let len = min(max(0, r.length), maxLen - loc)
                return NSValue(range: NSRange(location: loc, length: len))
            }
            if !safeSelected.isEmpty {
                textView.selectedRanges = safeSelected
            }
        } else if styleModeChanged, !textView.hasMarkedText() {
            context.coordinator.applyHighlighting(to: textView)
        }
    }

    // MARK: - Pre-compiled Syntax Regular Expressions

    private enum Patterns {
        static let listMarker = try! NSRegularExpression(pattern: #"^(\s*)(?:[-*•]|\d+[.)])\s+(?:\[[ xX]\]\s+)?"#)
        static let yamlKey = try! NSRegularExpression(pattern: #"^(\s*[A-Za-z0-9_-]+)(:)"#)
        static let bold = try! NSRegularExpression(pattern: #"\*\*([^*\n]+)\*\*"#)
        static let italic = try! NSRegularExpression(pattern: #"(?<!\*)\*([^*\n]+)\*(?!\*)"#)
        static let inlineCode = try! NSRegularExpression(pattern: #"`([^`\n]+)`"#)
        static let link = try! NSRegularExpression(pattern: #"\[([^\]\n]+)\]\(([^)\n]+)\)"#)
        static let variable = try! NSRegularExpression(pattern: #"\{\{[a-zA-Z0-9_-]+(?:\.\.\.)?(?::[^}]+)?\}\}"#)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: StyledMarkdownEditor
        weak var textView: MarkdownNSTextView?
        private var isApplyingHighlight = false

        init(_ parent: StyledMarkdownEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView, !isApplyingHighlight else { return }
            // Never strip IME marked text attributes or commit half-composed CJK/dead-key characters.
            guard !tv.hasMarkedText() else { return }
            parent.text = tv.string
            applyHighlighting(to: tv)
            tv.needsDisplay = true
        }

        func applyHighlighting(to textView: NSTextView) {
            guard let storage = textView.textStorage else { return }
            isApplyingHighlight = true
            defer { isApplyingHighlight = false }

            let raw = storage.string
            let nsString = raw as NSString
            let fullRange = NSRange(location: 0, length: nsString.length)
            let selected = textView.selectedRanges

            let isMono = parent.isMonospace
            let baseFont: NSFont = isMono
                ? .monospacedSystemFont(ofSize: 14, weight: .regular)
                : .systemFont(ofSize: 15.5, weight: .regular)
            let codeFont = NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
            let yamlFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .regular)
            let yamlKeyFont = NSFont.monospacedSystemFont(ofSize: 13, weight: .semibold)

            let bodyParagraph = NSMutableParagraphStyle()
            bodyParagraph.lineSpacing = isMono ? 6 : 7.5
            bodyParagraph.paragraphSpacing = isMono ? 1 : 2

            let primaryColor = NSColor(RuneColors.inkPrimary)
            let secondaryColor = NSColor(RuneColors.inkSecondary)
            let mutedColor = NSColor(RuneColors.inkTertiary)
            let faintMarkerColor = mutedColor.withAlphaComponent(0.65)
            let codeBlockBg = NSColor(RuneColors.codeBlockSurface)
            let chipBg = NSColor(RuneColors.whisperSurface)

            storage.beginEditing()
            storage.setAttributes([
                .font: baseFont,
                .foregroundColor: primaryColor.withAlphaComponent(0.92),
                .paragraphStyle: bodyParagraph,
            ], range: fullRange)

            // Detect YAML frontmatter range (`---` on first line to closing `---`) only when editing raw frontmatter documents
            var frontmatterEndLocation = 0
            if parent.highlightFrontmatter, (raw.hasPrefix("---\n") || raw.hasPrefix("---\r\n")) {
                var cursor = nsString.lineRange(for: NSRange(location: 0, length: 0)).upperBound
                while cursor < nsString.length {
                    let lr = nsString.lineRange(for: NSRange(location: cursor, length: 0))
                    let trimmed = nsString.substring(with: lr).trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed == "---" || trimmed == "..." {
                        frontmatterEndLocation = NSMaxRange(lr)
                        break
                    }
                    cursor = NSMaxRange(lr)
                }
            }

            let yamlParagraph = NSMutableParagraphStyle()
            yamlParagraph.lineSpacing = 4.5

            let codeParagraph = NSMutableParagraphStyle()
            codeParagraph.lineSpacing = 4.5
            codeParagraph.firstLineHeadIndent = 10
            codeParagraph.headIndent = 10

            let quoteParagraph = NSMutableParagraphStyle()
            quoteParagraph.lineSpacing = 6
            quoteParagraph.firstLineHeadIndent = 12
            quoteParagraph.headIndent = 12

            var lineStart = 0
            var inCodeFence = false
            var codeFenceRanges: [NSRange] = []
            var headingRanges: [NSRange] = []

            while lineStart < nsString.length {
                let lineRange = nsString.lineRange(for: NSRange(location: lineStart, length: 0))
                let line = nsString.substring(with: lineRange)
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)

                // 1. YAML Frontmatter block
                if frontmatterEndLocation > 0 && lineStart < frontmatterEndLocation {
                    if trimmed == "---" || trimmed == "..." {
                        storage.addAttributes([
                            .font: yamlFont,
                            .foregroundColor: faintMarkerColor,
                            .paragraphStyle: yamlParagraph,
                        ], range: lineRange)
                    } else {
                        storage.addAttributes([
                            .font: yamlFont,
                            .foregroundColor: secondaryColor,
                            .paragraphStyle: yamlParagraph,
                        ], range: lineRange)
                        if let match = Patterns.yamlKey.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                            let keyRange = NSRange(location: lineRange.location + match.range(at: 1).location, length: match.range(at: 1).length)
                            let colonRange = NSRange(location: lineRange.location + match.range(at: 2).location, length: match.range(at: 2).length)
                            storage.addAttributes([
                                .font: yamlKeyFont,
                                .foregroundColor: primaryColor,
                            ], range: keyRange)
                            storage.addAttribute(.foregroundColor, value: faintMarkerColor, range: colonRange)
                        }
                    }
                    lineStart = NSMaxRange(lineRange)
                    continue
                }

                // 2. Fenced Code Blocks
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    inCodeFence.toggle()
                    codeFenceRanges.append(lineRange)
                    storage.addAttributes([
                        .font: codeFont,
                        .foregroundColor: faintMarkerColor,
                        .backgroundColor: codeBlockBg,
                        .paragraphStyle: codeParagraph,
                    ], range: lineRange)
                    lineStart = NSMaxRange(lineRange)
                    continue
                }

                if inCodeFence {
                    codeFenceRanges.append(lineRange)
                    storage.addAttributes([
                        .font: codeFont,
                        .foregroundColor: primaryColor.withAlphaComponent(0.86),
                        .backgroundColor: codeBlockBg,
                        .paragraphStyle: codeParagraph,
                    ], range: lineRange)
                    lineStart = NSMaxRange(lineRange)
                    continue
                }

                // 3. ATX Headings (# .. ######) — styled in BOTH prose and monospace modes
                if trimmed.hasPrefix("#") {
                    let hashes = trimmed.prefix(while: { $0 == "#" }).count
                    if hashes >= 1 && hashes <= 6 && trimmed.dropFirst(hashes).first == " " {
                        headingRanges.append(lineRange)
                        let headingFont: NSFont
                        let kern: CGFloat
                        if isMono {
                            let size: CGFloat = hashes == 1 ? 17 : (hashes == 2 ? 15.5 : 14)
                            headingFont = .monospacedSystemFont(ofSize: size, weight: .semibold)
                            kern = -0.15
                        } else {
                            let size: CGFloat = hashes == 1 ? 22 : (hashes == 2 ? 18 : (hashes == 3 ? 16 : 15.5))
                            headingFont = .systemFont(ofSize: size, weight: .semibold)
                            kern = hashes == 1 ? -0.45 : (hashes == 2 ? -0.25 : -0.1)
                        }

                        let headingPara = NSMutableParagraphStyle()
                        headingPara.lineSpacing = 4
                        headingPara.paragraphSpacingBefore = lineStart == frontmatterEndLocation ? 6 : (hashes <= 2 ? 14 : 9)
                        headingPara.paragraphSpacing = 3

                        storage.addAttributes([
                            .font: headingFont,
                            .foregroundColor: primaryColor,
                            .paragraphStyle: headingPara,
                            .kern: kern,
                        ], range: lineRange)

                        let leadingSpaces = line.prefix(while: { $0 == " " }).count
                        let markerLen = min(lineRange.length, leadingSpaces + hashes + 1)
                        storage.addAttribute(
                            .foregroundColor,
                            value: faintMarkerColor,
                            range: NSRange(location: lineRange.location, length: markerLen)
                        )
                        lineStart = NSMaxRange(lineRange)
                        continue
                    }
                }

                // 4. Blockquotes
                if trimmed.hasPrefix(">") {
                    storage.addAttributes([
                        .foregroundColor: secondaryColor,
                        .paragraphStyle: quoteParagraph,
                    ], range: lineRange)
                    if let gtOffset = line.firstIndex(of: ">") {
                        let dist = line.distance(from: line.startIndex, to: gtOffset)
                        storage.addAttribute(
                            .foregroundColor,
                            value: faintMarkerColor,
                            range: NSRange(location: lineRange.location + dist, length: 1)
                        )
                    }
                    lineStart = NSMaxRange(lineRange)
                    continue
                }

                // 5. Horizontal Rule
                if trimmed == "---" || trimmed == "***" || trimmed == "___" {
                    storage.addAttribute(.foregroundColor, value: faintMarkerColor, range: lineRange)
                    lineStart = NSMaxRange(lineRange)
                    continue
                }

                // 6. List items (dim marker + subtle hanging indent)
                if let match = Patterns.listMarker.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
                    let absRange = NSRange(location: lineRange.location + match.range.location, length: match.range.length)
                    storage.addAttribute(.foregroundColor, value: mutedColor, range: absRange)
                    if !isMono {
                        let indentSpaces = match.range(at: 1).length
                        let listPara = NSMutableParagraphStyle()
                        listPara.lineSpacing = 7
                        listPara.paragraphSpacing = 2
                        listPara.firstLineHeadIndent = CGFloat(indentSpaces) * 4
                        listPara.headIndent = CGFloat(indentSpaces) * 4 + 16
                        storage.addAttribute(.paragraphStyle, value: listPara, range: lineRange)
                    }
                }

                lineStart = NSMaxRange(lineRange)
            }

            // Body range for inline passes (skip YAML frontmatter, code fences, and preserve heading font sizes)
            let bodyRange = NSRange(
                location: frontmatterEndLocation,
                length: max(0, nsString.length - frontmatterEndLocation)
            )

            func intersects(_ range: NSRange, anyIn ranges: [NSRange]) -> Bool {
                ranges.contains { NSIntersectionRange($0, range).length > 0 }
            }

            if bodyRange.length > 0 {
                // Inline bold `**text**`
                let boldFont: NSFont = isMono
                    ? .monospacedSystemFont(ofSize: 14, weight: .semibold)
                    : .systemFont(ofSize: 15.5, weight: .semibold)
                for match in Patterns.bold.matches(in: raw, range: bodyRange) {
                    guard !intersects(match.range, anyIn: codeFenceRanges) else { continue }
                    if !intersects(match.range, anyIn: headingRanges) {
                        storage.addAttribute(.font, value: boldFont, range: match.range(at: 1))
                    }
                    storage.addAttribute(.foregroundColor, value: primaryColor, range: match.range(at: 1))
                    storage.addAttribute(.foregroundColor, value: faintMarkerColor, range: NSRange(location: match.range.location, length: 2))
                    storage.addAttribute(.foregroundColor, value: faintMarkerColor, range: NSRange(location: NSMaxRange(match.range) - 2, length: 2))
                }

                // Inline italic `*text*`
                if !isMono {
                    let italicFont = NSFontManager.shared.convert(baseFont, toHaveTrait: .italicFontMask)
                    for match in Patterns.italic.matches(in: raw, range: bodyRange) {
                        guard !intersects(match.range, anyIn: codeFenceRanges) else { continue }
                        if intersects(match.range, anyIn: headingRanges) {
                            if let existing = storage.attribute(.font, at: match.range(at: 1).location, effectiveRange: nil) as? NSFont {
                                let headingItalic = NSFontManager.shared.convert(existing, toHaveTrait: .italicFontMask)
                                storage.addAttribute(.font, value: headingItalic, range: match.range(at: 1))
                            }
                        } else {
                            storage.addAttribute(.font, value: italicFont, range: match.range(at: 1))
                        }
                        storage.addAttribute(.foregroundColor, value: faintMarkerColor, range: NSRange(location: match.range.location, length: 1))
                        storage.addAttribute(.foregroundColor, value: faintMarkerColor, range: NSRange(location: NSMaxRange(match.range) - 1, length: 1))
                    }
                }

                // Markdown links `[label](url)`
                for match in Patterns.link.matches(in: raw, range: bodyRange) {
                    guard !intersects(match.range, anyIn: codeFenceRanges) else { continue }
                    storage.addAttributes([
                        .underlineStyle: NSUnderlineStyle.single.rawValue,
                        .underlineColor: mutedColor.withAlphaComponent(0.45),
                        .foregroundColor: primaryColor,
                    ], range: match.range(at: 1))
                    // Dim `[`, `](`, `url`, `)`
                    storage.addAttribute(.foregroundColor, value: faintMarkerColor, range: NSRange(location: match.range.location, length: 1))
                    let urlWrapperStart = NSMaxRange(match.range(at: 1))
                    let urlWrapperLen = NSMaxRange(match.range) - urlWrapperStart
                    storage.addAttribute(.foregroundColor, value: faintMarkerColor, range: NSRange(location: urlWrapperStart, length: urlWrapperLen))
                }

                // Inline code `` `code` `` (clear any underline applied by overlapping link matches)
                for match in Patterns.inlineCode.matches(in: raw, range: bodyRange) {
                    guard !intersects(match.range, anyIn: codeFenceRanges) else { continue }
                    storage.removeAttribute(.underlineStyle, range: match.range)
                    storage.removeAttribute(.underlineColor, range: match.range)
                    storage.addAttributes([
                        .font: codeFont,
                        .backgroundColor: chipBg,
                        .foregroundColor: primaryColor,
                    ], range: match.range)
                }

                // Rune template variables `{{name}}` / `{{name:default}}`
                for match in Patterns.variable.matches(in: raw, range: bodyRange) {
                    storage.addAttributes([
                        .font: NSFont.monospacedSystemFont(ofSize: 14, weight: .medium),
                        .backgroundColor: chipBg,
                        .foregroundColor: primaryColor,
                    ], range: match.range)
                }
            }

            storage.endEditing()
            textView.selectedRanges = selected

            // Match typingAttributes to the caret's current context (heading, code fence, YAML) to avoid typing flicker
            let caretLocation = (selected.first?.rangeValue.location ?? 0)
            let probeIndex = caretLocation > 0 ? min(caretLocation - 1, max(0, nsString.length - 1)) : 0
            let defaultTyping: [NSAttributedString.Key: Any] = [
                .font: baseFont,
                .foregroundColor: primaryColor.withAlphaComponent(0.92),
                .paragraphStyle: bodyParagraph,
            ]
            if nsString.length > 0 && probeIndex < nsString.length {
                let probeRange = NSRange(location: probeIndex, length: 1)
                if (frontmatterEndLocation > 0 && probeIndex < frontmatterEndLocation)
                    || intersects(probeRange, anyIn: codeFenceRanges)
                    || intersects(probeRange, anyIn: headingRanges) {
                    let existing = storage.attributes(at: probeIndex, effectiveRange: nil)
                    var preserved = defaultTyping
                    if let font = existing[.font] { preserved[.font] = font }
                    if let para = existing[.paragraphStyle] { preserved[.paragraphStyle] = para }
                    if let color = existing[.foregroundColor] { preserved[.foregroundColor] = color }
                    textView.typingAttributes = preserved
                } else {
                    textView.typingAttributes = defaultTyping
                }
            } else {
                textView.typingAttributes = defaultTyping
            }
        }
    }
}

// MARK: - Centered Editorial ScrollView Container

final class CenteredEditorScrollView: NSScrollView {
    var maxContentWidth: CGFloat? = 700
    var minHorizontalPadding: CGFloat = 40
    var topPadding: CGFloat = 24

    override func layout() {
        super.layout()
        updateTextInsets()
    }

    func updateTextInsets() {
        guard let textView = documentView as? NSTextView else { return }
        let availableWidth = contentView.bounds.width
        let availableHeight = contentView.bounds.height
        guard availableWidth > 0 else { return }

        if abs(textView.frame.size.width - availableWidth) > 0.5 {
            textView.frame.size.width = availableWidth
        }
        if availableHeight > 0 && abs(textView.minSize.height - availableHeight) > 0.5 {
            textView.minSize = NSSize(width: 0, height: availableHeight)
        }

        let horizontalInset: CGFloat
        if let maxWidth = maxContentWidth {
            horizontalInset = max(minHorizontalPadding, floor((availableWidth - maxWidth) / 2))
        } else {
            horizontalInset = minHorizontalPadding
        }

        let target = NSSize(width: horizontalInset, height: topPadding)
        if textView.textContainerInset != target {
            textView.textContainerInset = target
        }
    }
}

// MARK: - Smart Keyboard Ergonomics NSTextView

final class MarkdownNSTextView: NSTextView {
    var placeholderText: String = ""
    var onAppearanceChange: (() -> Void)?

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        onAppearanceChange?()
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty && !placeholderText.isEmpty {
            let origin = textContainerOrigin
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 15.5),
                .foregroundColor: NSColor(RuneColors.ink4),
            ]
            let drawWidth = max(120, bounds.width - origin.x * 2)
            let rect = NSRect(x: origin.x, y: origin.y, width: drawWidth, height: 96)
            (placeholderText as NSString).draw(in: rect, withAttributes: attrs)
        }
    }

    override func insertTab(_ sender: Any?) {
        insertText("  ", replacementRange: selectedRange())
    }

    override func insertBacktab(_ sender: Any?) {
        let ns = string as NSString
        let sel = selectedRange()
        let lineRange = ns.lineRange(for: sel)
        let line = ns.substring(with: lineRange)
        if line.hasPrefix("  ") {
            let removeRange = NSRange(location: lineRange.location, length: 2)
            if shouldChangeText(in: removeRange, replacementString: "") {
                textStorage?.replaceCharacters(in: removeRange, with: "")
                didChangeText()
                setSelectedRange(NSRange(location: max(lineRange.location, sel.location - 2), length: 0))
            }
        } else if line.hasPrefix("\t") || line.hasPrefix(" ") {
            let removeRange = NSRange(location: lineRange.location, length: 1)
            if shouldChangeText(in: removeRange, replacementString: "") {
                textStorage?.replaceCharacters(in: removeRange, with: "")
                didChangeText()
                setSelectedRange(NSRange(location: max(lineRange.location, sel.location - 1), length: 0))
            }
        }
    }

    override func insertNewline(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length == 0 else {
            super.insertNewline(sender)
            return
        }

        let ns = string as NSString
        let lineRange = ns.lineRange(for: sel)
        let line = ns.substring(with: lineRange).trimmingCharacters(in: .newlines)

        // Bullet list continuation (`- `, `* `)
        if let bulletMatch = line.range(of: #"^(\s*)([-*])\s+(.*)$"#, options: .regularExpression) {
            _ = bulletMatch
            let indent = String(line.prefix(while: { $0 == " " || $0 == "\t" }))
            let rest = line.dropFirst(indent.count)
            let marker = String(rest.prefix(1))
            let content = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)

            if content.isEmpty {
                // Pressing Enter on an empty bullet exits the list cleanly
                let replaceRange = NSRange(location: lineRange.location, length: (line as NSString).length)
                if shouldChangeText(in: replaceRange, replacementString: "") {
                    textStorage?.replaceCharacters(in: replaceRange, with: "")
                    didChangeText()
                    setSelectedRange(NSRange(location: lineRange.location, length: 0))
                }
                return
            } else {
                insertText("\n\(indent)\(marker) ", replacementRange: sel)
                return
            }
        }

        // Ordered list continuation (`1. `, `2. `)
        if let regex = try? NSRegularExpression(pattern: #"^(\s*)(\d+)\.\s+(.*)$"#),
           let match = regex.firstMatch(in: line, range: NSRange(location: 0, length: (line as NSString).length)) {
            let lineNS = line as NSString
            let indent = lineNS.substring(with: match.range(at: 1))
            let num = Int(lineNS.substring(with: match.range(at: 2))) ?? 1
            let content = lineNS.substring(with: match.range(at: 3)).trimmingCharacters(in: .whitespaces)

            if content.isEmpty {
                let replaceRange = NSRange(location: lineRange.location, length: lineNS.length)
                if shouldChangeText(in: replaceRange, replacementString: "") {
                    textStorage?.replaceCharacters(in: replaceRange, with: "")
                    didChangeText()
                    setSelectedRange(NSRange(location: lineRange.location, length: 0))
                }
                return
            } else {
                insertText("\n\(indent)\(num + 1). ", replacementRange: sel)
                return
            }
        }

        super.insertNewline(sender)
    }
}

// MARK: - Shared Pure Neutral Composer Controls

enum ComposerLayoutMode: String, CaseIterable, Identifiable {
    case write = "Write"
    case split = "Split"

    var id: String { rawValue }
}

/// Segmented Write / Split switcher matching Rune's Pure Neutral segmented aesthetic.
struct ComposerModeToggle: View {
    @Binding var mode: ComposerLayoutMode
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ComposerLayoutMode.allCases) { option in
                let isSelected = mode == option
                Button {
                    if reduceMotion {
                        mode = option
                    } else {
                        withAnimation(.easeOut(duration: 0.14)) {
                            mode = option
                        }
                    }
                } label: {
                    Text(option.rawValue)
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? RuneColors.inkPrimary : RuneColors.inkSecondary)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 5.5)
                        .background(
                            RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                .fill(isSelected ? RuneColors.segmentedThumb : .clear)
                                .shadow(color: isSelected ? .black.opacity(0.06) : .clear, radius: 1.5, x: 0, y: 0.5)
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(RuneColors.segmentedTrack)
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Editor layout")
    }
}

/// Quiet monochrome Bear / Linear–style Markdown formatting ribbon anchored below the composer header.
struct MarkdownFormattingBar: View {
    let controller: MarkdownEditorController
    var showVariableAction: Bool = false
    var isMonospace: Binding<Bool>? = nil
    /// Quiet status at the trailing edge, such as a word count.
    var trailingNote: String? = nil
    /// Optional visual variable builder hook; falls back to inserting a plain `{{variable}}`.
    var onRequestVariableBuilder: (() -> Void)? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            formatButton(label: "H", isSerif: false, weight: .semibold, help: "Toggle Heading (##)") {
                controller.applyBlock(.heading)
            }
            formatButton(label: "B", isSerif: false, weight: .bold, help: "Bold (**text**)") {
                controller.applyInline(.bold)
            }
            formatButton(label: "I", isSerif: true, weight: .regular, italic: true, help: "Italic (*text*)") {
                controller.applyInline(.italic)
            }

            ribbonDivider

            iconFormatButton(systemName: "chevron.left.forwardslash.chevron.right", help: "Inline Code (`code`)") {
                controller.applyInline(.code)
            }
            iconFormatButton(systemName: "curlybraces", help: "Fenced Code Block (```)") {
                controller.applyBlock(.codeBlock)
            }

            ribbonDivider

            iconFormatButton(systemName: "list.bullet", help: "Bullet List (- )") {
                controller.applyBlock(.bulletList)
            }
            iconFormatButton(systemName: "text.quote", help: "Blockquote (> )") {
                controller.applyBlock(.blockquote)
            }

            if showVariableAction {
                ribbonDivider

                Button {
                    if let onRequestVariableBuilder {
                        onRequestVariableBuilder()
                    } else {
                        controller.insertVariable()
                    }
                } label: {
                    HStack(spacing: 4.5) {
                        Image(systemName: "plus")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("{{var}}")
                            .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                    }
                    .foregroundStyle(RuneColors.inkSecondary)
                    .padding(.horizontal, 9)
                    .frame(height: 27)
                    .background(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(RuneColors.hoverFill)
                    )
                }
                .buttonStyle(TactilePressStyle(scale: 0.96))
                .help("Insert fill-in template variable (text, choices, long text, or auto-fill)")
                .accessibilityLabel("Insert variable")
            }

            Spacer(minLength: 8)

            if let trailingNote {
                Text(trailingNote)
                    .font(.system(size: 12.5))
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink4)
                    .lineLimit(1)
                    .padding(.trailing, 6)
            }

            if let isMono = isMonospace {
                Button {
                    if reduceMotion {
                        isMono.wrappedValue.toggle()
                    } else {
                        withAnimation(.easeOut(duration: 0.14)) {
                            isMono.wrappedValue.toggle()
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Text(isMono.wrappedValue ? "Mono" : "Prose")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(RuneColors.inkSecondary)
                    .padding(.horizontal, 9)
                    .frame(height: 27)
                    .background(
                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                            .fill(RuneColors.hoverFill)
                    )
                }
                .buttonStyle(TactilePressStyle(scale: 0.96))
                .help(isMono.wrappedValue ? "Switch to editorial prose typography" : "Switch to monospace source typography")
                .accessibilityLabel(isMono.wrappedValue ? "Monospace typography, switch to prose" : "Prose typography, switch to monospace")
            }
        }
        .padding(.leading, -8)
        .frame(height: 32)
    }

    private var ribbonDivider: some View {
        Rectangle()
            .fill(RuneColors.hairline)
            .frame(width: 1, height: 15)
            .padding(.horizontal, 5)
    }

    private func formatButton(
        label: String,
        isSerif: Bool,
        weight: Font.Weight,
        italic: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 13, weight: weight, design: isSerif ? .serif : .default))
                .italic(italic)
                .foregroundStyle(RuneColors.inkSecondary)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(ComposerIconButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    private func iconFormatButton(systemName: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(RuneColors.inkSecondary)
                .frame(width: 30, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(ComposerIconButtonStyle())
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct ComposerIconButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(configuration.isPressed ? RuneColors.selectionFill : (isHovered ? RuneColors.hoverFill : .clear))
            )
            .scaleEffect(!reduceMotion && configuration.isPressed ? 0.95 : 1.0)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.1), value: configuration.isPressed)
            .onHover { isHovered = $0 }
    }
}
