import Foundation

public enum IngestSplitMode: String, CaseIterable, Identifiable, Sendable {
    case auto = "auto"
    case json = "json"
    case csv = "csv"
    case headings = "headings"
    case horizontalRule = "hr"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return "Auto-detect"
        case .json: return "Rune JSON"
        case .csv: return "CSV"
        case .headings: return "# Headings"
        case .horizontalRule: return "--- Dividers"
        }
    }
}

public struct IngestParseResult: Equatable, Sendable {
    public let detectedFormat: String
    public let candidates: [IngestCandidate]

    public init(detectedFormat: String, candidates: [IngestCandidate]) {
        self.detectedFormat = detectedFormat
        self.candidates = candidates
    }
}

public struct IngestCandidate: Identifiable, Equatable, Sendable {
    public let id: String
    public var title: String
    public var folder: String
    public var tags: [String]
    public var source: String
    public var target: String
    public var body: String
    public var isIncluded: Bool

    public init(
        id: String = UUID().uuidString,
        title: String,
        folder: String = "",
        tags: [String] = [],
        source: String = "",
        target: String = "",
        body: String,
        isIncluded: Bool = true
    ) {
        self.id = id
        self.title = title
        self.folder = folder
        self.tags = tags
        self.source = source
        self.target = target
        self.body = body
        self.isIncluded = isIncluded
    }

    public var variableCount: Int {
        PromptTemplateEngine.extractVariables(from: body).count
    }
}

public enum BulkIngestParser {
    /// Generates an optimized copy-paste prompt users can hand to Claude, ChatGPT, or Codex
    /// to clean and structure any messy prompt dump for one-paste import into Rune.
    public static func formatterPrompt(
        convertPlaceholdersToVariables: Bool = true,
        extractSources: Bool = true
    ) -> String {
        let varRule = convertPlaceholdersToVariables
            ? "- Convert fill-in placeholders like [topic], <repo>, or (app name) into Rune template variables using {{snake_case}} or {{snake_case:default}} syntax."
            : "- Preserve any existing placeholders verbatim without rewriting them."

        let sourceRule = extractSources
            ? "- If a prompt includes attribution (e.g. \"Source: @handle\", \"Related: ...\", or a reference URL), move it into the \"source\" field and remove it from \"body\" so copying the prompt stays clean."
            : "- Keep any source lines inside the body as written."

        return """
        Clean and convert my prompt collection below into Rune's bulk-import JSON format.

        Rules:
        - Output ONLY a single valid ```json code block matching the schema below — no commentary before or after.
        - Preserve the exact wording and intent of each prompt, while fixing broken line wraps, squished bullets, or messy copy-paste formatting so every prompt reads cleanly in Markdown.
        - Skip table-of-contents blurbs or pure section divider headings that aren't usable prompts themselves; use section headings as concise "folder" names (strip numbering like "1. ").
        - Give each prompt a crisp, scannable "title" and 1–3 lowercase "tags".
        \(varRule)
        \(sourceRule)

        Schema:
        ```json
        {
          "prompts": [
            {
              "title": "Short descriptive title",
              "folder": "Category Name",
              "tags": ["tag1", "tag2"],
              "source": "optional author or URL",
              "body": "Clean Markdown prompt body..."
            }
          ]
        }
        ```

        Here are my raw prompts to prepare:
        <<< PASTE YOUR PROMPTS HERE >>>
        """
    }

    /// Smart auto-detecting entry point: handles raw or fenced Claude JSON replies,
    /// CSV tables, sectioned Markdown (even `#NoSpace` headings and `#1. Section` folders),
    /// and `---`-delimited Markdown blocks.
    public static func parse(
        _ raw: String,
        mode: IngestSplitMode = .auto
    ) -> IngestParseResult {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return IngestParseResult(detectedFormat: "Empty", candidates: [])
        }

        switch mode {
        case .json:
            let items = parseJSONFromText(trimmed)
            return IngestParseResult(detectedFormat: "Rune JSON", candidates: items)
        case .csv:
            let items = parseCSV(trimmed)
            return IngestParseResult(detectedFormat: "CSV", candidates: items)
        case .headings:
            let items = parseSmartHeadings(trimmed)
            return IngestParseResult(detectedFormat: "Sectioned Markdown", candidates: items)
        case .horizontalRule:
            let items = parseHorizontalRules(trimmed)
            return IngestParseResult(detectedFormat: "--- Divided Markdown", candidates: items)
        case .auto:
            // 1. Check for JSON (raw JSON or fenced ```json block inside an AI reply)
            let jsonItems = parseJSONFromText(trimmed)
            if !jsonItems.isEmpty {
                return IngestParseResult(detectedFormat: "Rune JSON", candidates: jsonItems)
            }

            // 2. Check for CSV (comma-separated header row with recognizable prompt columns)
            if looksLikeCSV(trimmed) {
                let csvItems = parseCSV(trimmed)
                if !csvItems.isEmpty {
                    return IngestParseResult(detectedFormat: "CSV", candidates: csvItems)
                }
            }

            // 3. Decide between Smart Headings vs Horizontal Rules
            let headingItems = parseSmartHeadings(trimmed)
            let hrItems = parseHorizontalRules(trimmed)

            let hrSeparatorCount = countHorizontalRules(trimmed)
            if headingItems.count >= 2 && headingItems.count >= hrItems.count {
                return IngestParseResult(detectedFormat: "Sectioned Markdown", candidates: headingItems)
            }
            if hrSeparatorCount >= 1 && hrItems.count >= 2 {
                return IngestParseResult(detectedFormat: "--- Divided Markdown", candidates: hrItems)
            }
            if !headingItems.isEmpty {
                return IngestParseResult(detectedFormat: "Markdown", candidates: headingItems)
            }
            return IngestParseResult(detectedFormat: "Plain Text", candidates: hrItems)
        }
    }

    /// Extracts JSON even when wrapped in ```json ... ``` fences or preceded/followed by AI chatter.
    public static func parseJSONFromText(_ raw: String) -> [IngestCandidate] {
        // 1. Try direct JSON first
        if let data = raw.data(using: .utf8) {
            let direct = parseJSON(data)
            if !direct.isEmpty { return direct }
        }

        // 2. Look for fenced ```json ... ``` or ``` ... ``` blocks
        if let regex = try? NSRegularExpression(pattern: #"```(?:json)?\s*\n([\s\S]*?)\n```"#, options: [.caseInsensitive]) {
            let range = NSRange(raw.startIndex..<raw.endIndex, in: raw)
            for match in regex.matches(in: raw, range: range) {
                if let bodyRange = Range(match.range(at: 1), in: raw) {
                    let snippet = String(raw[bodyRange]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if let data = snippet.data(using: .utf8) {
                        let parsed = parseJSON(data)
                        if !parsed.isEmpty { return parsed }
                    }
                }
            }
        }

        // 3. Fallback: try slicing between outermost { ... } or [ ... ]
        for (open, close): (Character, Character) in [("{", "}"), ("[", "]")] {
            if let start = raw.firstIndex(of: open), let end = raw.lastIndex(of: close), start < end {
                let slice = String(raw[start...end])
                if let data = slice.data(using: .utf8) {
                    let parsed = parseJSON(data)
                    if !parsed.isEmpty { return parsed }
                }
            }
        }

        return []
    }

    /// Smart Markdown heading parser supporting:
    /// - Both `# Heading` and `#Heading` (no space, e.g. Notion/X bookmark exports)
    /// - Numbered section dividers (`#1. Mindset & Framing`, `## 2. Product & Planning`) automatically becoming `folder`
    /// - Preserving nested `#` lines inside embedded `--- ... ---` SKILL.md blocks or code fences
    /// - Extracting trailing `Source:` / `Related:` lines into `source` metadata cleanly
    public static func parseSmartHeadings(_ raw: String) -> [IngestCandidate] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)

        struct RawBlock {
            var heading: String
            var isNumberedSection: Bool
            var lines: [String]
        }

        var blocks: [RawBlock] = []
        var current: RawBlock?
        var inCodeFence = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
            }

            if !inCodeFence, let headingText = extractTopLevelHeading(line) {
                if let cur = current {
                    blocks.append(cur)
                }
                let isSection = isNumberedSectionHeading(headingText)
                current = RawBlock(heading: headingText, isNumberedSection: isSection, lines: [])
            } else {
                if current == nil {
                    if !trimmed.isEmpty {
                        current = RawBlock(heading: "", isNumberedSection: false, lines: [line])
                    }
                } else {
                    current?.lines.append(line)
                }
            }
        }
        if let cur = current {
            blocks.append(cur)
        }

        var activeFolder = ""
        var candidates: [IngestCandidate] = []

        for (idx, block) in blocks.enumerated() {
            let cleanedLines = block.lines
            let nonEmptyLines = cleanedLines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }

            // Handle numbered section headings (e.g. "#1. Mindset & Framing", "#5. CI in Two Minutes")
            if block.isNumberedSection {
                let sectionFolder = stripLeadingSectionNumber(block.heading)
                activeFolder = sectionFolder

                // If the numbered section itself has substantial body text (like "#5. CI in Two Minutes" or "#7. Software Factory"),
                // keep it as a prompt inside that folder rather than dropping it!
                let meaningfulBody = nonEmptyLines.filter { !isAttributionLine($0) }
                if !meaningfulBody.isEmpty {
                    let parsed = finalizeCandidate(
                        id: "head-\(idx)",
                        title: sectionFolder,
                        defaultFolder: sectionFolder,
                        rawLines: cleanedLines
                    )
                    candidates.append(parsed)
                }
                continue
            }

            // Skip empty sub-group headers (e.g. "#Altitude: aim at the outcome" with 0 body lines)
            if nonEmptyLines.isEmpty {
                continue
            }

            // Detect top-level collection TOC intro blocks (e.g. "#Prompts v2.5" followed by "Sections: 1. ... · 2. ...")
            let looksLikeTOC = idx == 0 && nonEmptyLines.contains(where: { $0.lowercased().hasPrefix("sections:") })

            var candidate = finalizeCandidate(
                id: "head-\(idx)",
                title: block.heading.isEmpty ? "Imported Prompt \(candidates.count + 1)" : block.heading,
                defaultFolder: activeFolder,
                rawLines: cleanedLines
            )
            if looksLikeTOC {
                // Keep visible in Review step, pre-unchecked so user never accidentally imports a TOC header
                candidate.isIncluded = false
            }
            candidates.append(candidate)
        }

        return candidates
    }

    public static func parseHorizontalRules(_ raw: String) -> [IngestCandidate] {
        let normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        var chunks: [[String]] = []
        var current: [String] = []
        var inCodeFence = false

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") { inCodeFence.toggle() }
            if !inCodeFence && trimmed.count >= 3 && trimmed.allSatisfy({ $0 == "-" }) {
                chunks.append(current)
                current = []
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { chunks.append(current) }

        var results: [IngestCandidate] = []
        for (idx, chunkLines) in chunks.enumerated() {
            let text = chunkLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }

            let cLines = text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
            var title = "Imported Prompt \(results.count + 1)"
            var start = 0
            if let first = cLines.first, let h = extractTopLevelHeading(first) {
                title = h
                start = 1
            }

            results.append(
                finalizeCandidate(
                    id: "hr-\(idx)",
                    title: title,
                    defaultFolder: "",
                    rawLines: Array(cLines[start...])
                )
            )
        }
        return results
    }

    public static func parseFiles(at urls: [URL]) -> [IngestCandidate] {
        let fm = FileManager.default
        var candidates: [IngestCandidate] = []

        func ingestFile(_ fileURL: URL, relativeFolder: String) {
            let ext = fileURL.pathExtension.lowercased()
            if ext == RunePackBundle.fileExtension, let data = try? Data(contentsOf: fileURL) {
                candidates.append(contentsOf: parseJSON(data))
                return
            }
            guard ext == "md" || ext == "txt" || ext == "markdown" else { return }
            guard let raw = try? String(contentsOf: fileURL, encoding: .utf8) else { return }

            let parsed = FrontmatterParser.parse(raw)
            let fallbackTitle = fileURL
                .deletingPathExtension()
                .lastPathComponent
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
            let title = parsed.fields["title"]?.nonEmpty ?? fallbackTitle
            let tags = parsed.lists["tags"] ?? splitTagString(parsed.fields["tags"] ?? "")
            let folder = parsed.fields["folder"]?.nonEmpty ?? relativeFolder
            let source = parsed.fields["source"] ?? ""
            let target = parsed.fields["target"] ?? ""

            candidates.append(IngestCandidate(
                id: "file-\(fileURL.path)",
                title: title,
                folder: folder,
                tags: tags,
                source: source,
                target: target,
                body: parsed.body.trimmingCharacters(in: .whitespacesAndNewlines)
            ))
        }

        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let resolvedRoot = url.resolvingSymlinksInPath().standardizedFileURL
                let rootPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : resolvedRoot.path + "/"
                let baseName = url.lastPathComponent
                if let enumerator = fm.enumerator(at: resolvedRoot, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]) {
                    for case let child as URL in enumerator {
                        var childIsDir: ObjCBool = false
                        if fm.fileExists(atPath: child.path, isDirectory: &childIsDir), !childIsDir.boolValue {
                            let parentPath = child.deletingLastPathComponent().resolvingSymlinksInPath().standardizedFileURL.path
                            let relDir: String
                            if parentPath.hasPrefix(rootPrefix) {
                                relDir = String(parentPath.dropFirst(rootPrefix.count))
                                    .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                            } else {
                                relDir = ""
                            }
                            let folder = relDir.isEmpty ? baseName : "\(baseName)/\(relDir)"
                            let ext = child.pathExtension.lowercased()
                            if ext == "json", let data = try? Data(contentsOf: child) {
                                candidates.append(contentsOf: parseJSON(data))
                            } else if ext == "csv", let text = try? String(contentsOf: child, encoding: .utf8) {
                                candidates.append(contentsOf: parseCSV(text))
                            } else {
                                ingestFile(child, relativeFolder: folder)
                            }
                        }
                    }
                }
            } else {
                let ext = url.pathExtension.lowercased()
                if ext == RunePackBundle.fileExtension, let data = try? Data(contentsOf: url) {
                    candidates.append(contentsOf: parseJSON(data))
                } else if ext == "json", let data = try? Data(contentsOf: url) {
                    candidates.append(contentsOf: parseJSON(data))
                } else if ext == "csv", let text = try? String(contentsOf: url, encoding: .utf8) {
                    candidates.append(contentsOf: parseCSV(text))
                } else {
                    ingestFile(url, relativeFolder: "")
                }
            }
        }

        return candidates
    }

    /// Extracts any bundled skill entries from a `.runepack` file so callers can offer 1-click skill installation.
    public static func extractSkillsFromRunePack(at url: URL) -> [RunePackBundle.SkillEntry] {
        let ext = url.pathExtension.lowercased()
        guard ext == RunePackBundle.fileExtension || ext == "json",
              let data = try? Data(contentsOf: url),
              let bundle = try? PromptPackCodec.decode(data) else {
            return []
        }
        return bundle.skills
    }

    public static func parseJSON(_ data: Data) -> [IngestCandidate] {
        if let bundle = try? PromptPackCodec.decode(data), !bundle.prompts.isEmpty {
            return bundle.prompts.enumerated().compactMap { idx, entry in
                let body = entry.body.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else { return nil }
                let title = entry.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let folder = entry.folder.trimmingCharacters(in: .whitespacesAndNewlines)
                let source = (entry.source ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let rawTarget = (entry.target ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                // Only honor portable built-in targets from shared .runepack files so untrusted packs cannot inject arbitrary URLs.
                let target = AIDestinationIDHelpers.isPortableBuiltInID(rawTarget) ? rawTarget : ""
                return IngestCandidate(
                    id: "runepack-\(idx)-\(PromptPackCodec.sanitizedFilenameStem(from: title, fallback: "prompt"))",
                    title: title.isEmpty ? "Imported Prompt \(idx + 1)" : title,
                    folder: folder,
                    tags: entry.tags,
                    source: source,
                    target: target,
                    body: body
                )
            }
        }

        guard let rawObj = try? JSONSerialization.jsonObject(with: data) else { return [] }
        let items: [[String: Any]]
        if let arr = rawObj as? [[String: Any]] {
            items = arr
        } else if let dict = rawObj as? [String: Any], let arr = dict["prompts"] as? [[String: Any]] {
            items = arr
        } else {
            return []
        }

        return items.enumerated().compactMap { idx, dict in
            let title = (dict["title"] as? String ?? dict["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let body = (dict["body"] as? String ?? dict["prompt"] as? String ?? dict["content"] as? String ?? dict["text"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard let body, !body.isEmpty else { return nil }
            let folder = (dict["folder"] as? String ?? dict["category"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let source = (dict["source"] as? String ?? dict["url"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let tags: [String]
            if let arr = dict["tags"] as? [String] {
                tags = arr
            } else if let str = dict["tags"] as? String {
                tags = splitTagString(str)
            } else {
                tags = []
            }
            return IngestCandidate(
                id: "json-\(idx)",
                title: title?.nonEmpty ?? "Imported Prompt \(idx + 1)",
                folder: folder,
                tags: tags,
                source: source,
                body: body
            )
        }
    }

    public static func parseCSV(_ text: String) -> [IngestCandidate] {
        let rows = parseCSVRows(text)
        guard rows.count >= 2 else { return [] }
        let headers = rows[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

        let titleIdx = headers.firstIndex(where: { ["title", "name", "label"].contains($0) })
        let bodyIdx = headers.firstIndex(where: { ["prompt", "body", "content", "text", "template"].contains($0) })
        let folderIdx = headers.firstIndex(where: { ["folder", "category", "group", "section"].contains($0) })
        let tagsIdx = headers.firstIndex(where: { ["tags", "labels", "keywords"].contains($0) })
        let sourceIdx = headers.firstIndex(where: { ["source", "author", "url", "credit"].contains($0) })

        guard let bIdx = bodyIdx ?? (headers.count >= 2 ? 1 : 0) as Int? else { return [] }

        return rows.dropFirst().enumerated().compactMap { idx, row in
            guard bIdx < row.count else { return nil }
            let body = row[bIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { return nil }
            let title = (titleIdx != nil && titleIdx! < row.count ? row[titleIdx!] : (bIdx > 0 ? row[0] : ""))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let folder = (folderIdx != nil && folderIdx! < row.count ? row[folderIdx!] : "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let source = (sourceIdx != nil && sourceIdx! < row.count ? row[sourceIdx!] : "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let tags = (tagsIdx != nil && tagsIdx! < row.count) ? splitTagString(row[tagsIdx!]) : []
            return IngestCandidate(
                id: "csv-\(idx)",
                title: title.nonEmpty ?? "Imported Prompt \(idx + 1)",
                folder: folder,
                tags: tags,
                source: source,
                body: body
            )
        }
    }

    // MARK: - Private helpers

    private static func finalizeCandidate(
        id: String,
        title: String,
        defaultFolder: String,
        rawLines: [String]
    ) -> IngestCandidate {
        var folder = defaultFolder
        var tags: [String] = []
        var sources: [String] = []
        var bodyLines: [String] = []

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let lower = trimmed.lowercased()

            if bodyLines.isEmpty && lower.hasPrefix("folder:") {
                folder = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
            } else if bodyLines.isEmpty && lower.hasPrefix("category:") {
                folder = String(trimmed.dropFirst(9)).trimmingCharacters(in: .whitespaces)
            } else if bodyLines.isEmpty && lower.hasPrefix("tags:") {
                tags = splitTagString(String(trimmed.dropFirst(5)))
            } else if lower.hasPrefix("source:") {
                let s = String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespaces)
                if !s.isEmpty { sources.append(s) }
            } else if lower.hasPrefix("related:") {
                let s = String(trimmed.dropFirst(8)).trimmingCharacters(in: .whitespaces)
                if !s.isEmpty { sources.append(s) }
            } else {
                bodyLines.append(line)
            }
        }

        let body = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return IngestCandidate(
            id: id,
            title: title,
            folder: folder,
            tags: tags,
            source: sources.joined(separator: " · "),
            body: body
        )
    }

    /// Detects `# Heading`, `## Heading`, and `#Heading` (no space), while ignoring `#tag`-style tokens or `# Design rules## Never` embedded lines.
    private static func extractTopLevelHeading(_ line: String) -> String? {
        guard line.hasPrefix("#") else { return nil }
        // Ignore single-word lowercase hashtags like `#swiftui` or `#tag`
        let strippedHashes = line.drop(while: { $0 == "#" })
        let hashCount = line.distance(from: line.startIndex, to: strippedHashes.startIndex)
        guard hashCount >= 1 && hashCount <= 2 else { return nil }

        let rest = String(strippedHashes).trimmingCharacters(in: .whitespaces)
        guard !rest.isEmpty else { return nil }

        // Don't mistake an inline embedded rule block like `# Design rules## Never-...` for a top-level prompt split
        if rest.contains("## ") || rest.contains("##Never") {
            return nil
        }

        // If there's no space after `#`, require either a digit (`#1. Foo`) or an uppercase letter (`#Think Bigger`)
        // so inline hashtags (`#architecture`) are never mistaken for headings.
        let hadSpace = strippedHashes.first == " "
        if !hadSpace {
            guard let firstChar = rest.first, firstChar.isUppercase || firstChar.isNumber else {
                return nil
            }
        }

        return rest
    }

    private static func isNumberedSectionHeading(_ heading: String) -> Bool {
        heading.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil
    }

    private static func stripLeadingSectionNumber(_ heading: String) -> String {
        heading.replacingOccurrences(of: #"^\d+\.\s+"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespaces)
    }

    private static func isAttributionLine(_ line: String) -> Bool {
        let lower = line.trimmingCharacters(in: .whitespaces).lowercased()
        return lower.hasPrefix("source:") || lower.hasPrefix("related:")
    }

    private static func countHorizontalRules(_ text: String) -> Int {
        text.split(separator: "\n").filter {
            let t = $0.trimmingCharacters(in: .whitespaces)
            return t.count >= 3 && t.allSatisfy({ $0 == "-" })
        }.count
    }

    private static func looksLikeCSV(_ text: String) -> Bool {
        guard let firstLine = text.split(separator: "\n").first else { return false }
        let cols = firstLine.lowercased().split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        guard cols.count >= 2 else { return false }
        let known = Set(["title", "name", "prompt", "body", "content", "text", "folder", "category", "tags"])
        return cols.filter { known.contains($0) }.count >= 2
    }

    private static func splitTagString(_ str: String) -> [String] {
        str.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
            .filter { !$0.isEmpty }
    }

    private static func parseCSVRows(_ input: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(input)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "," {
                    row.append(field)
                    field = ""
                } else if ch == "\n" || ch == "\r" {
                    if ch == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" {
                        i += 1
                    }
                    row.append(field)
                    if !row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
                        rows.append(row)
                    }
                    row = []
                    field = ""
                } else {
                    field.append(ch)
                }
            }
            i += 1
        }
        row.append(field)
        if !row.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            rows.append(row)
        }
        return rows
    }
}

private extension String {
    var nonEmpty: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }
}
