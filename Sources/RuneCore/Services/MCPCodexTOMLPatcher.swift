import Foundation

/// Pure-Swift lossless reader and patcher for Codex's `~/.codex/config.toml` `[mcp_servers.<name>]` sections.
/// Preserves all comments, blank lines, and unrelated TOML keys/tables verbatim.
public enum MCPCodexTOMLPatcher: Sendable {

    // MARK: - Section Parsing

    private struct TableSection {
        let headerLineIndex: Int
        /// Inclusive end line index belonging to this table section (excludes trailing blank lines
        /// and detached header comments belonging to the following section).
        let contentEndLineIndex: Int
        /// Exclusive raw boundary up to the next table header or EOF.
        let rawEndLineIndex: Int
        let segments: [String]
        let isArrayOfTables: Bool

        var mcpServerName: String? {
            guard !isArrayOfTables, segments.count >= 2, segments[0] == "mcp_servers" else {
                return nil
            }
            return segments[1]
        }

        var mcpSubpath: [String] {
            guard mcpServerName != nil else { return [] }
            return Array(segments.dropFirst(2))
        }
    }

    // MARK: - Public API

    /// Parses all `[mcp_servers.<name>]` definitions (including `.env` and `.http_headers` subtables)
    /// from a Codex TOML document.
    public static func parseServers(from toml: String) -> [String: MCPServerDefinition] {
        let lines = splitLines(toml)
        let sections = scanTableSections(in: lines)

        struct Builder {
            var command: String?
            var args: [String] = []
            var url: String?
            var explicitType: String?
            var cwd: String?
            var env: [String: String] = [:]
            var headers: [String: String] = [:]
        }

        var builders: [String: Builder] = [:]

        for section in sections {
            guard let serverName = section.mcpServerName else { continue }
            var builder = builders[serverName] ?? Builder()

            let bodyLines: [String]
            if section.headerLineIndex + 1 <= section.contentEndLineIndex {
                bodyLines = Array(lines[(section.headerLineIndex + 1)...section.contentEndLineIndex])
            } else {
                bodyLines = []
            }

            let assignments = parseAssignments(in: bodyLines)
            let subpath = section.mcpSubpath

            if subpath.isEmpty {
                for (keySegments, rawValue) in assignments {
                    guard let first = keySegments.first else { continue }
                    if keySegments.count == 1 {
                        switch first {
                        case "command":
                            if let str = parseStringValue(rawValue) {
                                builder.command = str
                            }
                        case "args":
                            if let arr = parseStringArrayValue(rawValue) {
                                builder.args = arr
                            }
                        case "url":
                            if let str = parseStringValue(rawValue) {
                                builder.url = str
                            }
                        case "type", "transport":
                            if let str = parseStringValue(rawValue) {
                                builder.explicitType = str
                            }
                        case "cwd":
                            if let str = parseStringValue(rawValue) {
                                builder.cwd = str
                            }
                        case "env":
                            if let map = parseInlineTableStringMap(rawValue) {
                                for (k, v) in map { builder.env[k] = v }
                            }
                        case "http_headers", "headers":
                            if let map = parseInlineTableStringMap(rawValue) {
                                for (k, v) in map { builder.headers[k] = v }
                            }
                        default:
                            break
                        }
                    } else if keySegments.count >= 2 {
                        let subKey = keySegments.dropFirst().joined(separator: ".")
                        if first == "env", let str = parseScalarAsString(rawValue) {
                            builder.env[subKey] = str
                        } else if (first == "http_headers" || first == "headers"),
                                  let str = parseScalarAsString(rawValue) {
                            builder.headers[subKey] = str
                        }
                    }
                }
            } else if subpath == ["env"] {
                for (keySegments, rawValue) in assignments {
                    let key = keySegments.joined(separator: ".")
                    if !key.isEmpty, let str = parseScalarAsString(rawValue) {
                        builder.env[key] = str
                    }
                }
            } else if subpath == ["http_headers"] || subpath == ["headers"] {
                for (keySegments, rawValue) in assignments {
                    let key = keySegments.joined(separator: ".")
                    if !key.isEmpty, let str = parseScalarAsString(rawValue) {
                        builder.headers[key] = str
                    }
                }
            }

            builders[serverName] = builder
        }

        var result: [String: MCPServerDefinition] = [:]
        for (name, b) in builders {
            let transport = MCPServerDefinition.inferTransport(
                explicitType: b.explicitType,
                command: b.command,
                url: b.url
            )
            result[name] = MCPServerDefinition(
                name: name,
                transport: transport,
                command: b.command,
                args: b.args,
                url: b.url,
                env: b.env,
                headers: b.headers,
                cwd: b.cwd
            )
        }
        return result
    }

    /// Parses a single stashed TOML server block back into a normalized `MCPServerDefinition`.
    public static func parseSingleServerBlock(_ block: String, fallbackName: String) -> MCPServerDefinition? {
        let parsed = parseServers(from: block)
        if let exact = parsed[fallbackName] {
            return exact
        }
        if let first = parsed.values.first {
            return MCPServerDefinition(
                name: fallbackName,
                transport: first.transport,
                command: first.command,
                args: first.args,
                url: first.url,
                env: first.env,
                headers: first.headers,
                cwd: first.cwd
            )
        }
        return nil
    }

    /// Extracts the exact verbatim TOML text for `[mcp_servers.<name>]` and all its subtables without modifying the document.
    public static func extractServerBlock(named serverName: String, from toml: String) -> String? {
        let lines = splitLines(toml)
        let sections = scanTableSections(in: lines).filter { $0.mcpServerName == serverName }
        guard !sections.isEmpty else { return nil }
        let lineEnding = detectLineEnding(in: toml)
        let blocks = sections.map { section in
            lines[section.headerLineIndex...section.contentEndLineIndex].joined(separator: lineEnding)
        }
        return blocks.joined(separator: lineEnding + lineEnding)
    }

    /// Removes `[mcp_servers.<name>]` and all its subtables from `toml`, preserving all comments,
    /// formatting, and unrelated TOML sections verbatim. Returns the updated TOML and the removed block (if any).
    public static func removeServer(named serverName: String, from toml: String) -> (updatedTOML: String, removedBlock: String?) {
        let lines = splitLines(toml)
        let matchingSections = scanTableSections(in: lines).filter { $0.mcpServerName == serverName }
        guard !matchingSections.isEmpty else {
            return (toml, nil)
        }

        let lineEnding = detectLineEnding(in: toml)
        let hadTrailingNewline = toml.hasSuffix("\n")

        let removedBlocks = matchingSections.map { section in
            lines[section.headerLineIndex...section.contentEndLineIndex].joined(separator: lineEnding)
        }
        let removedBlock = removedBlocks.joined(separator: lineEnding + lineEnding)

        var indicesToDrop = Set<Int>()
        for section in matchingSections {
            for i in section.headerLineIndex...section.contentEndLineIndex {
                indicesToDrop.insert(i)
            }
            // Also drop immediately following blank lines up to the next non-blank line so we don't leave extra gaps.
            var cursor = section.contentEndLineIndex + 1
            while cursor < lines.count && lines[cursor].trimmingCharacters(in: .whitespaces).isEmpty {
                indicesToDrop.insert(cursor)
                cursor += 1
            }
        }

        var keptLines: [String] = []
        keptLines.reserveCapacity(lines.count)
        for (idx, line) in lines.enumerated() where !indicesToDrop.contains(idx) {
            keptLines.append(line)
        }

        // Trim leading blank lines created if the removed server was at the top of the file.
        while let first = keptLines.first, first.trimmingCharacters(in: .whitespaces).isEmpty {
            keptLines.removeFirst()
        }
        // Trim trailing blank lines created if the removed server was at the bottom of the file.
        while let last = keptLines.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            keptLines.removeLast()
        }

        // Collapse accidental runs of 3+ blank lines left at splice points down to a single blank line.
        var normalizedLines: [String] = []
        normalizedLines.reserveCapacity(keptLines.count)
        var blankRun = 0
        for line in keptLines {
            if line.trimmingCharacters(in: .whitespaces).isEmpty {
                blankRun += 1
                if blankRun <= 1 {
                    normalizedLines.append(line)
                }
            } else {
                blankRun = 0
                normalizedLines.append(line)
            }
        }

        if normalizedLines.isEmpty {
            return ("", removedBlock)
        }

        var updated = normalizedLines.joined(separator: lineEnding)
        if hadTrailingNewline || !updated.hasSuffix(lineEnding) {
            updated += lineEnding
        }
        return (updated, removedBlock)
    }

    /// Inserts or replaces `[mcp_servers.<name>]` with a verbatim TOML block (for lossless restore from stash).
    public static func upsertRawServerBlock(_ rawBlock: String, named serverName: String, in toml: String) -> String {
        let lineEnding = detectLineEnding(in: toml.isEmpty ? rawBlock : toml)
        let (cleaned, _) = removeServer(named: serverName, from: toml)
        let trimmedBlock = rawBlock.trimmingCharacters(in: .newlines)
        guard !trimmedBlock.isEmpty else { return cleaned }

        let trimmedCleaned = cleaned.trimmingCharacters(in: .newlines)
        if trimmedCleaned.isEmpty {
            return trimmedBlock + lineEnding
        }
        return trimmedCleaned + lineEnding + lineEnding + trimmedBlock + lineEnding
    }

    /// Inserts or replaces `[mcp_servers.<name>]` from a normalized `MCPServerDefinition`.
    public static func upsertServerDefinition(_ definition: MCPServerDefinition, in toml: String) -> String {
        let rendered = renderServerDefinition(definition)
        return upsertRawServerBlock(rendered, named: definition.name, in: toml)
    }

    /// Renders a normalized `MCPServerDefinition` into clean Codex TOML syntax.
    public static func renderServerDefinition(_ definition: MCPServerDefinition) -> String {
        let key = formatTOMLKey(definition.name)
        var lines: [String] = []
        lines.append("[mcp_servers.\(key)]")

        switch definition.transport {
        case .stdio:
            if let command = definition.command, !command.isEmpty {
                lines.append("command = \(formatTOMLString(command))")
            }
            if !definition.args.isEmpty {
                let renderedArgs = definition.args.map(formatTOMLString).joined(separator: ", ")
                lines.append("args = [\(renderedArgs)]")
            }
            if let cwd = definition.cwd, !cwd.isEmpty {
                lines.append("cwd = \(formatTOMLString(cwd))")
            }
        case .http, .sse:
            if let url = definition.url, !url.isEmpty {
                lines.append("url = \(formatTOMLString(url))")
            }
        case .unknown:
            if let command = definition.command, !command.isEmpty {
                lines.append("command = \(formatTOMLString(command))")
                if !definition.args.isEmpty {
                    let renderedArgs = definition.args.map(formatTOMLString).joined(separator: ", ")
                    lines.append("args = [\(renderedArgs)]")
                }
            } else if let url = definition.url, !url.isEmpty {
                lines.append("url = \(formatTOMLString(url))")
            }
            if let cwd = definition.cwd, !cwd.isEmpty {
                lines.append("cwd = \(formatTOMLString(cwd))")
            }
        }

        if !definition.env.isEmpty {
            lines.append("")
            lines.append("[mcp_servers.\(key).env]")
            for envKey in definition.env.keys.sorted() {
                if let value = definition.env[envKey] {
                    lines.append("\(formatTOMLKey(envKey)) = \(formatTOMLString(value))")
                }
            }
        }

        if !definition.headers.isEmpty {
            lines.append("")
            lines.append("[mcp_servers.\(key).http_headers]")
            for headerKey in definition.headers.keys.sorted() {
                if let value = definition.headers[headerKey] {
                    lines.append("\(formatTOMLKey(headerKey)) = \(formatTOMLString(value))")
                }
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Formatting Helpers

    public static func formatTOMLKey(_ key: String) -> String {
        guard !key.isEmpty else { return "\"\"" }
        let isBare = key.unicodeScalars.allSatisfy { scalar in
            (scalar >= "A" && scalar <= "Z")
                || (scalar >= "a" && scalar <= "z")
                || (scalar >= "0" && scalar <= "9")
                || scalar == "_"
                || scalar == "-"
        }
        return isBare ? key : formatTOMLString(key)
    }

    public static func formatTOMLString(_ value: String) -> String {
        var escaped = "\""
        escaped.reserveCapacity(value.count + 2)
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\\": escaped += "\\\\"
            case "\"": escaped += "\\\""
            case "\n": escaped += "\\n"
            case "\r": escaped += "\\r"
            case "\t": escaped += "\\t"
            case "\u{08}": escaped += "\\b"
            case "\u{0C}": escaped += "\\f"
            default:
                if scalar.value < 0x20 || scalar.value == 0x7F {
                    let hex = String(scalar.value, radix: 16, uppercase: true)
                    let padded = String(repeating: "0", count: max(0, 4 - hex.count)) + hex
                    escaped += "\\u\(padded)"
                } else {
                    escaped.unicodeScalars.append(scalar)
                }
            }
        }
        escaped += "\""
        return escaped
    }

    // MARK: - Line & Section Scanning

    private static func detectLineEnding(in text: String) -> String {
        text.contains("\r\n") ? "\r\n" : "\n"
    }

    private static func splitLines(_ text: String) -> [String] {
        guard !text.isEmpty else { return [] }
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        var lines = normalized.components(separatedBy: "\n")
        // Drop the empty trailing element produced by a final newline so line indices stay exact.
        if normalized.hasSuffix("\n") && lines.last == "" {
            lines.removeLast()
        }
        return lines
    }

    private enum MultilineStringMode {
        case none
        case basic   // """
        case literal // '''
    }

    private static func scanTableSections(in lines: [String]) -> [TableSection] {
        var headers: [(lineIndex: Int, segments: [String], isArrayOfTables: Bool)] = []
        var mlMode: MultilineStringMode = .none

        for (idx, line) in lines.enumerated() {
            if mlMode == .none {
                if let parsed = parseTableHeader(line) {
                    headers.append((idx, parsed.segments, parsed.isArrayOfTables))
                    continue
                }
            }
            mlMode = advanceMultilineStringState(line: line, current: mlMode)
        }

        var sections: [TableSection] = []
        sections.reserveCapacity(headers.count)

        for i in headers.indices {
            let start = headers[i].lineIndex
            let rawEnd = (i + 1 < headers.count) ? headers[i + 1].lineIndex : lines.count
            let contentEnd = computeContentEnd(
                headerIndex: start,
                rawEndExclusive: rawEnd,
                hasNextSection: i + 1 < headers.count,
                lines: lines
            )
            sections.append(
                TableSection(
                    headerLineIndex: start,
                    contentEndLineIndex: contentEnd,
                    rawEndLineIndex: rawEnd,
                    segments: headers[i].segments,
                    isArrayOfTables: headers[i].isArrayOfTables
                )
            )
        }

        return sections
    }

    /// Finds the last line belonging to this table section while keeping detached `# comments`
    /// that introduce the NEXT table section intact in the document.
    private static func computeContentEnd(
        headerIndex: Int,
        rawEndExclusive: Int,
        hasNextSection: Bool,
        lines: [String]
    ) -> Int {
        guard rawEndExclusive > headerIndex + 1 else { return headerIndex }

        var cursor = rawEndExclusive - 1

        // Strip trailing blank lines before next section / EOF.
        while cursor > headerIndex && lines[cursor].trimmingCharacters(in: .whitespaces).isEmpty {
            cursor -= 1
        }

        if hasNextSection {
            // If comment lines sit right before the next header (after a blank line separating them
            // from this section's content), they annotate the NEXT table header — keep them out of this block.
            var commentCursor = cursor
            while commentCursor > headerIndex
                    && lines[commentCursor].trimmingCharacters(in: .whitespaces).hasPrefix("#") {
                commentCursor -= 1
            }
            if commentCursor < cursor {
                let separatedByBlank = commentCursor > headerIndex
                    && lines[commentCursor].trimmingCharacters(in: .whitespaces).isEmpty
                if separatedByBlank {
                    cursor = commentCursor
                    while cursor > headerIndex && lines[cursor].trimmingCharacters(in: .whitespaces).isEmpty {
                        cursor -= 1
                    }
                }
            }
        }

        return max(headerIndex, cursor)
    }

    private static func advanceMultilineStringState(line: String, current: MultilineStringMode) -> MultilineStringMode {
        var mode = current
        let chars = Array(line)
        var i = 0
        var inSingleLineBasic = false
        var inSingleLineLiteral = false

        while i < chars.count {
            switch mode {
            case .none:
                if inSingleLineBasic {
                    if chars[i] == "\\" {
                        i += 2
                        continue
                    }
                    if chars[i] == "\"" {
                        inSingleLineBasic = false
                    }
                    i += 1
                } else if inSingleLineLiteral {
                    if chars[i] == "'" {
                        inSingleLineLiteral = false
                    }
                    i += 1
                } else {
                    if chars[i] == "#" {
                        return .none
                    }
                    if i + 2 < chars.count && chars[i] == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                        mode = .basic
                        i += 3
                    } else if i + 2 < chars.count && chars[i] == "'" && chars[i + 1] == "'" && chars[i + 2] == "'" {
                        mode = .literal
                        i += 3
                    } else if chars[i] == "\"" {
                        inSingleLineBasic = true
                        i += 1
                    } else if chars[i] == "'" {
                        inSingleLineLiteral = true
                        i += 1
                    } else {
                        i += 1
                    }
                }
            case .basic:
                if chars[i] == "\\" {
                    i += 2
                    continue
                }
                if i + 2 < chars.count && chars[i] == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                    mode = .none
                    i += 3
                } else {
                    i += 1
                }
            case .literal:
                if i + 2 < chars.count && chars[i] == "'" && chars[i + 1] == "'" && chars[i + 2] == "'" {
                    mode = .none
                    i += 3
                } else {
                    i += 1
                }
            }
        }
        return mode
    }

    private static func parseTableHeader(_ line: String) -> (segments: [String], isArrayOfTables: Bool)? {
        let stripped = stripInlineComment(from: line).trimmingCharacters(in: .whitespaces)
        guard stripped.hasPrefix("[") else { return nil }

        let isArray: Bool
        let inner: Substring
        if stripped.hasPrefix("[[") && stripped.hasSuffix("]]") && stripped.count >= 4 {
            isArray = true
            inner = stripped.dropFirst(2).dropLast(2)
        } else if stripped.hasSuffix("]") && stripped.count >= 2 {
            isArray = false
            inner = stripped.dropFirst().dropLast()
        } else {
            return nil
        }

        guard let segments = parseDottedKey(String(inner)), !segments.isEmpty else {
            return nil
        }
        return (segments, isArray)
    }

    // MARK: - Key / Value Parsing

    private static func parseAssignments(in bodyLines: [String]) -> [([String], String)] {
        var results: [([String], String)] = []
        var idx = 0

        while idx < bodyLines.count {
            let line = bodyLines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                idx += 1
                continue
            }

            guard let eqIndex = findAssignmentEqualsIndex(in: line) else {
                idx += 1
                continue
            }

            let rawKey = String(line[..<eqIndex]).trimmingCharacters(in: .whitespaces)
            guard let keySegments = parseDottedKey(rawKey), !keySegments.isEmpty else {
                idx += 1
                continue
            }

            var valuePart = String(line[line.index(after: eqIndex)...]).trimmingCharacters(in: .whitespaces)

            // Collect multi-line arrays, multi-line strings, or multi-line inline tables if incomplete.
            while !isValueComplete(valuePart) && idx + 1 < bodyLines.count {
                idx += 1
                valuePart += "\n" + bodyLines[idx]
            }

            results.append((keySegments, valuePart.trimmingCharacters(in: .whitespacesAndNewlines)))
            idx += 1
        }

        return results
    }

    private static func findAssignmentEqualsIndex(in line: String) -> String.Index? {
        var inBasic = false
        var inLiteral = false
        var escaped = false
        var idx = line.startIndex

        while idx < line.endIndex {
            let ch = line[idx]
            if inBasic {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inBasic = false
                }
            } else if inLiteral {
                if ch == "'" {
                    inLiteral = false
                }
            } else {
                if ch == "#" { return nil }
                if ch == "\"" { inBasic = true }
                else if ch == "'" { inLiteral = true }
                else if ch == "=" { return idx }
            }
            idx = line.index(after: idx)
        }
        return nil
    }

    private static func isValueComplete(_ value: String) -> Bool {
        let chars = Array(value)
        var i = 0
        var bracketDepth = 0
        var braceDepth = 0
        var mlMode: MultilineStringMode = .none
        var inBasic = false
        var inLiteral = false

        while i < chars.count {
            let ch = chars[i]
            switch mlMode {
            case .basic:
                if ch == "\\" {
                    i += 2
                    continue
                }
                if i + 2 < chars.count && ch == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                    mlMode = .none
                    i += 3
                } else {
                    i += 1
                }
            case .literal:
                if i + 2 < chars.count && ch == "'" && chars[i + 1] == "'" && chars[i + 2] == "'" {
                    mlMode = .none
                    i += 3
                } else {
                    i += 1
                }
            case .none:
                if inBasic {
                    if ch == "\\" {
                        i += 2
                        continue
                    }
                    if ch == "\"" { inBasic = false }
                    i += 1
                } else if inLiteral {
                    if ch == "'" { inLiteral = false }
                    i += 1
                } else {
                    if ch == "#" {
                        // Skip to end of line
                        while i < chars.count && chars[i] != "\n" { i += 1 }
                        continue
                    }
                    if i + 2 < chars.count && ch == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                        mlMode = .basic
                        i += 3
                    } else if i + 2 < chars.count && ch == "'" && chars[i + 1] == "'" && chars[i + 2] == "'" {
                        mlMode = .literal
                        i += 3
                    } else if ch == "\"" {
                        inBasic = true
                        i += 1
                    } else if ch == "'" {
                        inLiteral = true
                        i += 1
                    } else if ch == "[" {
                        bracketDepth += 1
                        i += 1
                    } else if ch == "]" {
                        bracketDepth = max(0, bracketDepth - 1)
                        i += 1
                    } else if ch == "{" {
                        braceDepth += 1
                        i += 1
                    } else if ch == "}" {
                        braceDepth = max(0, braceDepth - 1)
                        i += 1
                    } else {
                        i += 1
                    }
                }
            }
        }

        return mlMode == .none && bracketDepth == 0 && braceDepth == 0
    }

    private static func stripInlineComment(from text: String) -> String {
        let chars = Array(text)
        var inBasic = false
        var inLiteral = false
        var escaped = false
        for i in chars.indices {
            let ch = chars[i]
            if inBasic {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inBasic = false
                }
            } else if inLiteral {
                if ch == "'" {
                    inLiteral = false
                }
            } else {
                if ch == "#" {
                    return String(chars[..<i])
                } else if ch == "\"" {
                    inBasic = true
                } else if ch == "'" {
                    inLiteral = true
                }
            }
        }
        return text
    }

    private static func parseDottedKey(_ input: String) -> [String]? {
        let chars = Array(input)
        var i = 0
        var segments: [String] = []

        func skipWhitespace() {
            while i < chars.count && (chars[i] == " " || chars[i] == "\t") {
                i += 1
            }
        }

        skipWhitespace()
        guard i < chars.count else { return nil }

        while i < chars.count {
            skipWhitespace()
            guard i < chars.count else { return nil }

            let segment: String
            if chars[i] == "\"" {
                guard let (decoded, nextIndex) = readBasicString(chars, from: i) else { return nil }
                segment = decoded
                i = nextIndex
            } else if chars[i] == "'" {
                guard let (decoded, nextIndex) = readLiteralString(chars, from: i) else { return nil }
                segment = decoded
                i = nextIndex
            } else {
                let start = i
                while i < chars.count && chars[i] != "." && chars[i] != " " && chars[i] != "\t" {
                    i += 1
                }
                let bare = String(chars[start..<i])
                guard !bare.isEmpty else { return nil }
                segment = bare
            }

            segments.append(segment)
            skipWhitespace()

            if i < chars.count {
                guard chars[i] == "." else { return nil }
                i += 1
                skipWhitespace()
                guard i < chars.count else { return nil }
            }
        }

        return segments
    }

    private static func parseScalarAsString(_ rawValue: String) -> String? {
        if let str = parseStringValue(rawValue) {
            return str
        }
        let clean = stripInlineComment(from: rawValue).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, !clean.hasPrefix("["), !clean.hasPrefix("{") else {
            return nil
        }
        return clean
    }

    private static func parseStringValue(_ rawValue: String) -> String? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(trimmed)
        guard !chars.isEmpty else { return nil }

        if chars.count >= 6 && chars[0] == "\"" && chars[1] == "\"" && chars[2] == "\"" {
            return readMultilineBasicString(chars, from: 0)?.0
        }
        if chars.count >= 6 && chars[0] == "'" && chars[1] == "'" && chars[2] == "'" {
            return readMultilineLiteralString(chars, from: 0)?.0
        }
        if chars[0] == "\"" {
            return readBasicString(chars, from: 0)?.0
        }
        if chars[0] == "'" {
            return readLiteralString(chars, from: 0)?.0
        }
        return nil
    }

    private static func parseStringArrayValue(_ rawValue: String) -> [String]? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(trimmed)
        guard chars.first == "[" else { return nil }

        var i = 1
        var items: [String] = []

        func skipTrivia() {
            while i < chars.count {
                let ch = chars[i]
                if ch == " " || ch == "\t" || ch == "\n" || ch == "\r" {
                    i += 1
                } else if ch == "#" {
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                } else {
                    break
                }
            }
        }

        while i < chars.count {
            skipTrivia()
            guard i < chars.count else { return nil }
            if chars[i] == "]" {
                return items
            }

            if i + 2 < chars.count && chars[i] == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                guard let (decoded, next) = readMultilineBasicString(chars, from: i) else { return nil }
                items.append(decoded)
                i = next
            } else if i + 2 < chars.count && chars[i] == "'" && chars[i + 1] == "'" && chars[i + 2] == "'" {
                guard let (decoded, next) = readMultilineLiteralString(chars, from: i) else { return nil }
                items.append(decoded)
                i = next
            } else if chars[i] == "\"" {
                guard let (decoded, next) = readBasicString(chars, from: i) else { return nil }
                items.append(decoded)
                i = next
            } else if chars[i] == "'" {
                guard let (decoded, next) = readLiteralString(chars, from: i) else { return nil }
                items.append(decoded)
                i = next
            } else {
                // Non-string scalar element inside args array: read until comma or closing bracket
                let start = i
                while i < chars.count && chars[i] != "," && chars[i] != "]" && chars[i] != "#" && chars[i] != "\n" {
                    i += 1
                }
                let token = String(chars[start..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
                if !token.isEmpty {
                    items.append(token)
                }
            }

            skipTrivia()
            if i < chars.count && chars[i] == "," {
                i += 1
            } else if i < chars.count && chars[i] == "]" {
                return items
            } else {
                return nil
            }
        }
        return nil
    }

    private static func parseInlineTableStringMap(_ rawValue: String) -> [String: String]? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        let chars = Array(trimmed)
        guard chars.first == "{" else { return nil }

        var i = 1
        var map: [String: String] = [:]

        func skipWhitespace() {
            while i < chars.count && (chars[i] == " " || chars[i] == "\t" || chars[i] == "\n" || chars[i] == "\r") {
                i += 1
            }
        }

        while i < chars.count {
            skipWhitespace()
            guard i < chars.count else { return nil }
            if chars[i] == "}" {
                return map
            }

            // Read key up to '='
            let keyStart = i
            var inBasic = false
            var inLiteral = false
            var escaped = false
            while i < chars.count {
                let ch = chars[i]
                if inBasic {
                    if escaped { escaped = false }
                    else if ch == "\\" { escaped = true }
                    else if ch == "\"" { inBasic = false }
                } else if inLiteral {
                    if ch == "'" { inLiteral = false }
                } else {
                    if ch == "=" { break }
                    if ch == "\"" { inBasic = true }
                    else if ch == "'" { inLiteral = true }
                }
                i += 1
            }
            guard i < chars.count && chars[i] == "=" else { return nil }
            let rawKey = String(chars[keyStart..<i]).trimmingCharacters(in: .whitespaces)
            guard let keySegments = parseDottedKey(rawKey), !keySegments.isEmpty else { return nil }
            let key = keySegments.joined(separator: ".")
            i += 1 // skip '='

            skipWhitespace()
            guard i < chars.count else { return nil }

            let value: String
            if chars[i] == "\"" {
                guard let (decoded, next) = readBasicString(chars, from: i) else { return nil }
                value = decoded
                i = next
            } else if chars[i] == "'" {
                guard let (decoded, next) = readLiteralString(chars, from: i) else { return nil }
                value = decoded
                i = next
            } else {
                let valStart = i
                while i < chars.count && chars[i] != "," && chars[i] != "}" {
                    i += 1
                }
                value = String(chars[valStart..<i]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            map[key] = value

            skipWhitespace()
            if i < chars.count && chars[i] == "," {
                i += 1
            } else if i < chars.count && chars[i] == "}" {
                return map
            } else {
                return nil
            }
        }
        return nil
    }

    private static func readBasicString(_ chars: [Character], from start: Int) -> (String, Int)? {
        guard start < chars.count, chars[start] == "\"" else { return nil }
        var i = start + 1
        var output = ""

        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                return (output, i + 1)
            }
            if ch == "\\" {
                guard i + 1 < chars.count else { return nil }
                let esc = chars[i + 1]
                switch esc {
                case "\"": output.append("\""); i += 2
                case "\\": output.append("\\"); i += 2
                case "n": output.append("\n"); i += 2
                case "r": output.append("\r"); i += 2
                case "t": output.append("\t"); i += 2
                case "b": output.append("\u{08}"); i += 2
                case "f": output.append("\u{0C}"); i += 2
                case "u":
                    guard i + 5 < chars.count else { return nil }
                    let hex = String(chars[(i + 2)...(i + 5)])
                    guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else { return nil }
                    output.unicodeScalars.append(scalar)
                    i += 6
                case "U":
                    guard i + 9 < chars.count else { return nil }
                    let hex = String(chars[(i + 2)...(i + 9)])
                    guard let code = UInt32(hex, radix: 16), let scalar = UnicodeScalar(code) else { return nil }
                    output.unicodeScalars.append(scalar)
                    i += 10
                default:
                    output.append(esc)
                    i += 2
                }
            } else {
                output.append(ch)
                i += 1
            }
        }
        return nil
    }

    private static func readLiteralString(_ chars: [Character], from start: Int) -> (String, Int)? {
        guard start < chars.count, chars[start] == "'" else { return nil }
        var i = start + 1
        let contentStart = i
        while i < chars.count {
            if chars[i] == "'" {
                return (String(chars[contentStart..<i]), i + 1)
            }
            i += 1
        }
        return nil
    }

    private static func readMultilineBasicString(_ chars: [Character], from start: Int) -> (String, Int)? {
        guard start + 2 < chars.count,
              chars[start] == "\"", chars[start + 1] == "\"", chars[start + 2] == "\"" else {
            return nil
        }
        var i = start + 3
        // TOML trims an immediate newline after the opening delimiter
        if i < chars.count && chars[i] == "\n" {
            i += 1
        } else if i + 1 < chars.count && chars[i] == "\r" && chars[i + 1] == "\n" {
            i += 2
        }

        var output = ""
        while i < chars.count {
            if i + 2 < chars.count && chars[i] == "\"" && chars[i + 1] == "\"" && chars[i + 2] == "\"" {
                return (output, i + 3)
            }
            if chars[i] == "\\" {
                guard i + 1 < chars.count else { return nil }
                let esc = chars[i + 1]
                switch esc {
                case "\"": output.append("\""); i += 2
                case "\\": output.append("\\"); i += 2
                case "n": output.append("\n"); i += 2
                case "r": output.append("\r"); i += 2
                case "t": output.append("\t"); i += 2
                case "\n", "\r", " ", "\t":
                    // Line-ending backslash trims newline and following whitespace
                    i += 1
                    while i < chars.count && (chars[i] == " " || chars[i] == "\t" || chars[i] == "\n" || chars[i] == "\r") {
                        i += 1
                    }
                default:
                    output.append(esc)
                    i += 2
                }
            } else {
                output.append(chars[i])
                i += 1
            }
        }
        return nil
    }

    private static func readMultilineLiteralString(_ chars: [Character], from start: Int) -> (String, Int)? {
        guard start + 2 < chars.count,
              chars[start] == "'", chars[start + 1] == "'", chars[start + 2] == "'" else {
            return nil
        }
        var i = start + 3
        if i < chars.count && chars[i] == "\n" {
            i += 1
        } else if i + 1 < chars.count && chars[i] == "\r" && chars[i + 1] == "\n" {
            i += 2
        }
        let contentStart = i
        while i + 2 < chars.count {
            if chars[i] == "'" && chars[i + 1] == "'" && chars[i + 2] == "'" {
                return (String(chars[contentStart..<i]), i + 3)
            }
            i += 1
        }
        return nil
    }
}
