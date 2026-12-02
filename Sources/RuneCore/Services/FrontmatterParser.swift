import Foundation

public struct ParsedDocument: Equatable, Sendable {
    public let fields: [String: String]
    public let lists: [String: [String]]
    public let body: String

    public init(fields: [String: String], lists: [String: [String]], body: String) {
        self.fields = fields
        self.lists = lists
        self.body = body
    }
}

public enum FrontmatterParser {
    public static func parse(_ raw: String) -> ParsedDocument {
        var normalized = raw.utf8.contains(13) ? raw.replacingOccurrences(of: "\r\n", with: "\n") : raw
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }

        // Fast check: frontmatter only exists when the first line (trimmed of spaces/tabs) is "---".
        let firstNewline = normalized.firstIndex(of: "\n")
        let firstLine = firstNewline.map { normalized[..<$0] } ?? normalized[...]
        guard firstLine.trimmingCharacters(in: .whitespaces) == "---" else {
            return ParsedDocument(fields: [:], lists: [:], body: normalized)
        }
        guard let afterFirstNewline = firstNewline.map({ normalized.index(after: $0) }) else {
            return ParsedDocument(fields: [:], lists: [:], body: normalized)
        }

        var fmLines: [String] = []
        var cursor = afterFirstNewline
        var bodyStart: String.Index?

        while cursor <= normalized.endIndex {
            let lineEnd = normalized[cursor...].firstIndex(of: "\n") ?? normalized.endIndex
            let lineSlice = normalized[cursor..<lineEnd]
            let trimmedLine = lineSlice.trimmingCharacters(in: .whitespaces)
            if trimmedLine == "---" || trimmedLine == "..." {
                if lineEnd < normalized.endIndex {
                    bodyStart = normalized.index(after: lineEnd)
                } else {
                    bodyStart = normalized.endIndex
                }
                break
            }
            fmLines.append(String(lineSlice))
            if lineEnd == normalized.endIndex {
                break
            }
            cursor = normalized.index(after: lineEnd)
        }

        guard let bodyStart else {
            return ParsedDocument(fields: [:], lists: [:], body: normalized)
        }

        var bodySlice = normalized[bodyStart...]
        if bodySlice.hasPrefix("\n") {
            bodySlice = bodySlice.dropFirst()
        }
        let body = String(bodySlice)

        var fields: [String: String] = [:]
        var lists: [String: [String]] = [:]

        var i = 0
        while i < fmLines.count {
            let line = fmLines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                i += 1
                continue
            }

            // Top-level key: value (not indented)
            if !line.hasPrefix(" "), !line.hasPrefix("\t"), let colonIdx = line.firstIndex(of: ":") {
                let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let rawVal = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)

                if rawVal == "|" || rawVal == ">" || rawVal == "|-" || rawVal == ">-" || rawVal == "|+" || rawVal == ">+" {
                    var block: [String] = []
                    i += 1
                    while i < fmLines.count {
                        let next = fmLines[i]
                        if next.hasPrefix(" ") || next.hasPrefix("\t") {
                            block.append(next.trimmingCharacters(in: .whitespaces))
                            i += 1
                        } else if next.trimmingCharacters(in: .whitespaces).isEmpty {
                            i += 1
                        } else {
                            break
                        }
                    }
                    let joiner = rawVal.hasPrefix(">") ? " " : "\n"
                    fields[key] = block.joined(separator: joiner)
                    continue
                } else if rawVal.hasPrefix("[") && rawVal.hasSuffix("]") {
                    let inner = String(rawVal.dropFirst().dropLast())
                    let items = parseInlineList(inner)
                        .map { stripQuotes($0.trimmingCharacters(in: .whitespaces)) }
                        .filter { !$0.isEmpty }
                    lists[key] = items
                    fields[key] = items.joined(separator: ", ")
                } else if rawVal.isEmpty {
                    // Possible YAML bullet list on subsequent lines
                    var items: [String] = []
                    var j = i + 1
                    while j < fmLines.count {
                        let nextTrimmed = fmLines[j].trimmingCharacters(in: .whitespaces)
                        if nextTrimmed.hasPrefix("- ") {
                            items.append(stripQuotes(String(nextTrimmed.dropFirst(2)).trimmingCharacters(in: .whitespaces)))
                            j += 1
                        } else if nextTrimmed.isEmpty {
                            j += 1
                        } else {
                            break
                        }
                    }
                    if !items.isEmpty {
                        lists[key] = items
                        fields[key] = items.joined(separator: ", ")
                        i = j
                        continue
                    } else {
                        fields[key] = ""
                    }
                } else {
                    fields[key] = stripQuotes(rawVal)
                }
            }
            i += 1
        }

        return ParsedDocument(fields: fields, lists: lists, body: body)
    }

    public static func serialize(
        title: String,
        tags: [String],
        isFavorite: Bool,
        extraFields: [String: String] = [:],
        body: String
    ) -> String {
        var lines: [String] = ["---"]
        lines.append("title: \(yamlQuoteIfNeeded(title))")

        let cleanTags = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "") }
            .filter { !$0.isEmpty }
        if !cleanTags.isEmpty {
            lines.append("tags: [\(cleanTags.map(yamlQuoteIfNeeded).joined(separator: ", "))]")
        }
        if isFavorite {
            lines.append("favorite: true")
        }

        for key in extraFields.keys.sorted() {
            guard key != "title", key != "tags", key != "favorite",
                  let val = extraFields[key], !val.isEmpty else { continue }
            lines.append("\(key): \(yamlQuoteIfNeeded(val))")
        }

        lines.append("---")
        lines.append("")
        let trimmedBody = body.trimmingCharacters(in: .newlines)
        if !trimmedBody.isEmpty {
            lines.append(trimmedBody)
        }
        return lines.joined(separator: "\n") + "\n"
    }

    private static func parseInlineList(_ inner: String) -> [String] {
        var items: [String] = []
        var current = ""
        var quoteChar: Character? = nil
        var escaped = false

        for ch in inner {
            if escaped {
                current.append(ch)
                escaped = false
                continue
            }
            if let q = quoteChar {
                if q == "\"" && ch == "\\" {
                    current.append(ch)
                    escaped = true
                } else if ch == q {
                    current.append(ch)
                    quoteChar = nil
                } else {
                    current.append(ch)
                }
            } else {
                if ch == "\"" || ch == "'" {
                    quoteChar = ch
                    current.append(ch)
                } else if ch == "," {
                    items.append(current)
                    current = ""
                } else {
                    current.append(ch)
                }
            }
        }
        if !current.trimmingCharacters(in: .whitespaces).isEmpty {
            items.append(current)
        }
        return items
    }

    private static func stripQuotes(_ value: String) -> String {
        if value.count >= 2 {
            if value.hasPrefix("\"") && value.hasSuffix("\"") {
                let inner = value.dropFirst().dropLast()
                var result = ""
                var idx = inner.startIndex
                while idx < inner.endIndex {
                    let ch = inner[idx]
                    let next = inner.index(after: idx)
                    if ch == "\\" && next < inner.endIndex {
                        switch inner[next] {
                        case "\"": result.append("\"")
                        case "\\": result.append("\\")
                        case "n": result.append("\n")
                        case "r": result.append("\r")
                        case "t": result.append("\t")
                        default:
                            result.append(ch)
                            result.append(inner[next])
                        }
                        idx = inner.index(after: next)
                    } else {
                        result.append(ch)
                        idx = next
                    }
                }
                return result
            }
            if value.hasPrefix("'") && value.hasSuffix("'") {
                return String(value.dropFirst().dropLast())
                    .replacingOccurrences(of: "''", with: "'")
            }
        }
        return value
    }

    private static func yamlQuoteIfNeeded(_ value: String) -> String {
        let needsQuotes = value.isEmpty ||
            value.contains(":") ||
            value.contains("#") ||
            value.contains(",") ||
            value.contains("[") ||
            value.contains("]") ||
            value.contains("{") ||
            value.contains("}") ||
            value.contains("\"") ||
            value.contains("'") ||
            value.contains("\n") ||
            value.contains("\r") ||
            value.contains("\t") ||
            value.contains("\\") ||
            value.hasPrefix(" ") ||
            value.hasSuffix(" ") ||
            value.hasPrefix("-") ||
            value == "---" ||
            value == "..."
        guard needsQuotes else { return value }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n")
            .replacingOccurrences(of: "\r", with: "\\r")
            .replacingOccurrences(of: "\t", with: "\\t")
        return "\"\(escaped)\""
    }
}
