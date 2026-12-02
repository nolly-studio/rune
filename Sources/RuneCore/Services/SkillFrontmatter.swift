import Foundation

// MARK: - Skill Frontmatter Validation

public struct SkillFrontmatterValidation: Equatable, Sendable {
    public struct Issue: Identifiable, Equatable, Sendable {
        public enum Severity: Equatable, Sendable {
            case error
            case warning
        }

        public let id: String
        public let severity: Severity
        public let line: Int?
        public let message: String

        public init(severity: Severity, line: Int? = nil, message: String) {
            self.severity = severity
            self.line = line
            self.message = message
            self.id = "\(severity)-\(line ?? 0)-\(message)"
        }
    }

    public let issues: [Issue]

    public init(issues: [Issue] = []) {
        self.issues = issues
    }

    public var hasErrors: Bool {
        issues.contains { $0.severity == .error }
    }

    public var errors: [Issue] {
        issues.filter { $0.severity == .error }
    }

    public var warnings: [Issue] {
        issues.filter { $0.severity == .warning }
    }
}

// MARK: - Editable Metadata Snapshot

public struct SkillMetadataEdits: Equatable, Sendable {
    public var description: String
    public var shortDescription: String?
    public var argumentHint: String?
    public var license: String?
    public var compatibility: String?
    public var disableModelInvocation: Bool?
    public var userInvocable: Bool?

    public init(
        description: String,
        shortDescription: String? = nil,
        argumentHint: String? = nil,
        license: String? = nil,
        compatibility: String? = nil,
        disableModelInvocation: Bool? = nil,
        userInvocable: Bool? = nil
    ) {
        self.description = description
        self.shortDescription = shortDescription
        self.argumentHint = argumentHint
        self.license = license
        self.compatibility = compatibility
        self.disableModelInvocation = disableModelInvocation
        self.userInvocable = userInvocable
    }
}

// MARK: - Lossless Skill Frontmatter Document & Patcher

/// Parses a `SKILL.md` into its exact raw YAML frontmatter lines and Markdown body,
/// extracts safe structured metadata controls, validates raw YAML edits, and patches
/// ONLY modified keys in-place so complex nested YAML (`hooks:`, `metadata:`, comments,
/// key ordering) round-trips with zero data loss.
public struct SkillFrontmatterDocument: Equatable, Sendable {
    struct TopLevelBlock: Equatable, Sendable {
        let key: String
        let startIndex: Int
        let endIndex: Int // exclusive index in rawFrontmatterLines
    }

    public let hasFrontmatter: Bool
    public let rawFrontmatterLines: [String]
    public let closingDelimiter: String
    public let separatorNewlines: String
    public let hadTrailingNewline: Bool
    public let body: String

    public let name: String
    public let initialEdits: SkillMetadataEdits
    public let preservedKeys: [String]

    let blocks: [TopLevelBlock]

    public static func parse(_ raw: String, fallbackName: String = "") -> SkillFrontmatterDocument {
        let hadTrailingNewline = raw.hasSuffix("\n")
        var normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        let bodyWithoutTrailingNewline: String = {
            if hadTrailingNewline && normalized.hasSuffix("\n") {
                return String(normalized.dropLast())
            }
            return normalized
        }()

        let splitNormalized = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let hasOpeningDelimiter = splitNormalized.first?.trimmingCharacters(in: .whitespaces) == "---"
        guard hasOpeningDelimiter else {
            return SkillFrontmatterDocument(
                hasFrontmatter: false,
                rawFrontmatterLines: [],
                closingDelimiter: "---",
                separatorNewlines: "\n\n",
                hadTrailingNewline: hadTrailingNewline,
                body: bodyWithoutTrailingNewline,
                name: fallbackName,
                initialEdits: SkillMetadataEdits(description: ""),
                preservedKeys: [],
                blocks: []
            )
        }

        let allLines = Array(splitNormalized.dropFirst())

        var closeIdx: Int?
        var closingDelimiter = "---"
        for (idx, line) in allLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closeIdx = idx
                closingDelimiter = trimmed
                break
            }
        }

        guard let endIdx = closeIdx else {
            // Unclosed frontmatter — treat as raw body without crashing
            return SkillFrontmatterDocument(
                hasFrontmatter: false,
                rawFrontmatterLines: [],
                closingDelimiter: "---",
                separatorNewlines: "\n\n",
                hadTrailingNewline: hadTrailingNewline,
                body: bodyWithoutTrailingNewline,
                name: fallbackName,
                initialEdits: SkillMetadataEdits(description: ""),
                preservedKeys: [],
                blocks: []
            )
        }

        let fmLines = Array(allLines[..<endIdx])
        var afterCloseLines = endIdx + 1 < allLines.count ? Array(allLines[(endIdx + 1)...]) : []
        if hadTrailingNewline && afterCloseLines.last == "" {
            afterCloseLines.removeLast()
        }

        // Preserve exact blank-line gap between closing `---` and Markdown body
        var blankPrefixCount = 0
        while blankPrefixCount < afterCloseLines.count && afterCloseLines[blankPrefixCount].isEmpty {
            blankPrefixCount += 1
        }
        let bodyLines = Array(afterCloseLines.dropFirst(blankPrefixCount))
        let body = bodyLines.joined(separator: "\n")
        let separatorNewlines = bodyLines.isEmpty
            ? String(repeating: "\n", count: blankPrefixCount)
            : String(repeating: "\n", count: blankPrefixCount + 1)

        // Identify top-level YAML key spans inside fmLines
        let blocks = scanTopLevelBlocks(in: fmLines)
        let parsedFlat = FrontmatterParser.parse(normalized)

        let name = parsedFlat.fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? fallbackName
        let description = parsedFlat.fields["description"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        let blockByKey = Dictionary(blocks.map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })

        let argumentHint: String? = blockByKey["argument-hint"] != nil ? (parsedFlat.fields["argument-hint"] ?? "") : nil
        let license: String? = blockByKey["license"] != nil ? (parsedFlat.fields["license"] ?? "") : nil
        let compatibility: String? = blockByKey["compatibility"] != nil ? (parsedFlat.fields["compatibility"] ?? "") : nil

        let disableModelInvocation: Bool? = blockByKey["disable-model-invocation"].flatMap { _ in
            parseYAMLBool(parsedFlat.fields["disable-model-invocation"])
        }
        let userInvocable: Bool? = blockByKey["user-invocable"].flatMap { _ in
            parseYAMLBool(parsedFlat.fields["user-invocable"])
        }

        // Inspect nested `metadata:` block for flat `short-description` + other preserved subkeys
        var shortDescription: String? = nil
        var preservedKeys: [String] = []
        let handledTopKeys: Set<String> = [
            "name", "description", "argument-hint", "license",
            "compatibility", "disable-model-invocation", "user-invocable", "metadata"
        ]

        for block in blocks {
            if block.key == "metadata" {
                let subkeys = scanMetadataDirectChildren(in: fmLines, block: block)
                for sub in subkeys {
                    if sub.key == "short-description" && sub.isSimpleScalar {
                        shortDescription = sub.scalarValue
                    } else {
                        preservedKeys.append("metadata.\(sub.key)")
                    }
                }
                if subkeys.isEmpty {
                    preservedKeys.append("metadata")
                }
            } else if !handledTopKeys.contains(block.key) {
                preservedKeys.append(block.key)
            }
        }

        let edits = SkillMetadataEdits(
            description: description,
            shortDescription: shortDescription,
            argumentHint: argumentHint,
            license: license,
            compatibility: compatibility,
            disableModelInvocation: disableModelInvocation,
            userInvocable: userInvocable
        )

        return SkillFrontmatterDocument(
            hasFrontmatter: true,
            rawFrontmatterLines: fmLines,
            closingDelimiter: closingDelimiter,
            separatorNewlines: separatorNewlines,
            hadTrailingNewline: hadTrailingNewline,
            body: body,
            name: name.isEmpty ? fallbackName : name,
            initialEdits: edits,
            preservedKeys: preservedKeys,
            blocks: blocks
        )
    }

    /// Reconstructs the full `SKILL.md`, patching ONLY the YAML keys whose values actually changed.
    /// Untouched keys, complex nested blocks (`hooks:`, `metadata:`), comments, and formatting stay byte-identical.
    public func applying(edits: SkillMetadataEdits, body newBody: String) -> String {
        let metadataChanged = (edits != initialEdits)

        if !hasFrontmatter {
            if !metadataChanged {
                return finalizeTrailingNewline(newBody)
            }
            var lines: [String] = ["---"]
            if !name.isEmpty {
                lines.append("name: \(Self.yamlSafeScalar(name))")
            }
            lines.append(contentsOf: Self.formatYAMLField(key: "description", value: edits.description, preferFoldedIfLong: true))
            if let arg = edits.argumentHint?.trimmingCharacters(in: .whitespacesAndNewlines), !arg.isEmpty {
                lines.append(contentsOf: Self.formatYAMLField(key: "argument-hint", value: arg, preferFoldedIfLong: false))
            }
            if let lic = edits.license?.trimmingCharacters(in: .whitespacesAndNewlines), !lic.isEmpty {
                lines.append(contentsOf: Self.formatYAMLField(key: "license", value: lic, preferFoldedIfLong: false))
            }
            if let compat = edits.compatibility?.trimmingCharacters(in: .whitespacesAndNewlines), !compat.isEmpty {
                lines.append(contentsOf: Self.formatYAMLField(key: "compatibility", value: compat, preferFoldedIfLong: false))
            }
            if let disable = edits.disableModelInvocation {
                lines.append("disable-model-invocation: \(disable ? "true" : "false")")
            }
            if let invocable = edits.userInvocable {
                lines.append("user-invocable: \(invocable ? "true" : "false")")
            }
            if let shortDesc = edits.shortDescription?.trimmingCharacters(in: .whitespacesAndNewlines), !shortDesc.isEmpty {
                lines.append("metadata:")
                lines.append("  short-description: \(Self.yamlSafeScalar(shortDesc.replacingOccurrences(of: "\n", with: " ")))")
            }
            lines.append("---")
            let prefix = lines.joined(separator: "\n") + (newBody.isEmpty ? "" : "\n\n")
            return finalizeTrailingNewline(prefix + newBody)
        }

        var lines = rawFrontmatterLines

        if metadataChanged {
            if edits.description != initialEdits.description {
                let newLines = Self.formatYAMLField(
                    key: "description",
                    value: edits.description,
                    preferFoldedIfLong: true
                )
                lines = Self.replaceOrAppendTopLevelBlock(key: "description", with: newLines, in: lines)
            }

            if edits.argumentHint != initialEdits.argumentHint {
                let trimmed = edits.argumentHint?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if trimmed.isEmpty {
                    lines = Self.removeTopLevelBlock(key: "argument-hint", in: lines)
                } else {
                    let newLines = Self.formatYAMLField(key: "argument-hint", value: trimmed, preferFoldedIfLong: false)
                    lines = Self.replaceOrAppendTopLevelBlock(key: "argument-hint", with: newLines, in: lines)
                }
            }

            if edits.license != initialEdits.license {
                let trimmed = edits.license?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if trimmed.isEmpty {
                    lines = Self.removeTopLevelBlock(key: "license", in: lines)
                } else {
                    let newLines = Self.formatYAMLField(key: "license", value: trimmed, preferFoldedIfLong: false)
                    lines = Self.replaceOrAppendTopLevelBlock(key: "license", with: newLines, in: lines)
                }
            }

            if edits.compatibility != initialEdits.compatibility {
                let trimmed = edits.compatibility?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if trimmed.isEmpty {
                    lines = Self.removeTopLevelBlock(key: "compatibility", in: lines)
                } else {
                    let newLines = Self.formatYAMLField(key: "compatibility", value: trimmed, preferFoldedIfLong: false)
                    lines = Self.replaceOrAppendTopLevelBlock(key: "compatibility", with: newLines, in: lines)
                }
            }

            if edits.disableModelInvocation != initialEdits.disableModelInvocation {
                if let newDisable = edits.disableModelInvocation {
                    lines = Self.replaceOrAppendTopLevelBlock(
                        key: "disable-model-invocation",
                        with: ["disable-model-invocation: \(newDisable ? "true" : "false")"],
                        in: lines
                    )
                } else {
                    lines = Self.removeTopLevelBlock(key: "disable-model-invocation", in: lines)
                }
            }

            if edits.userInvocable != initialEdits.userInvocable {
                if let newInvocable = edits.userInvocable {
                    lines = Self.replaceOrAppendTopLevelBlock(
                        key: "user-invocable",
                        with: ["user-invocable: \(newInvocable ? "true" : "false")"],
                        in: lines
                    )
                } else {
                    lines = Self.removeTopLevelBlock(key: "user-invocable", in: lines)
                }
            }

            if edits.shortDescription != initialEdits.shortDescription {
                let trimmed = edits.shortDescription?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if trimmed.isEmpty {
                    lines = Self.removeMetadataSubkey(key: "short-description", in: lines)
                } else {
                    lines = Self.patchMetadataSubkey(key: "short-description", value: trimmed, in: lines)
                }
            }
        }

        var result = "---\n"
        if !lines.isEmpty {
            result += lines.joined(separator: "\n") + "\n"
        }
        result += closingDelimiter
        if !newBody.isEmpty {
            result += separatorNewlines.isEmpty ? "\n\n" : separatorNewlines
            result += newBody
        } else {
            result += separatorNewlines
        }
        return finalizeTrailingNewline(result)
    }

    private func finalizeTrailingNewline(_ text: String) -> String {
        if hadTrailingNewline {
            return text + "\n"
        }
        return text
    }

    // MARK: - Live Raw YAML Validator

    public static func validate(raw: String, originalName: String? = nil) -> SkillFrontmatterValidation {
        var normalized = raw.replacingOccurrences(of: "\r\n", with: "\n")
        if normalized.hasPrefix("\u{FEFF}") {
            normalized.removeFirst()
        }
        var issues: [SkillFrontmatterValidation.Issue] = []

        if normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.append(.init(severity: .error, line: 1, message: "SKILL.md is empty."))
            return SkillFrontmatterValidation(issues: issues)
        }

        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        guard let firstLine = lines.first else {
            issues.append(.init(severity: .error, line: 1, message: "SKILL.md is empty."))
            return SkillFrontmatterValidation(issues: issues)
        }

        guard firstLine.trimmingCharacters(in: .whitespaces) == "---" else {
            issues.append(.init(
                severity: .warning,
                line: 1,
                message: "No YAML frontmatter (---) at line 1. Agent runtimes need name: and description:."
            ))
            return SkillFrontmatterValidation(issues: issues)
        }

        var closeIdx: Int?
        for idx in 1..<lines.count {
            let trimmed = lines[idx].trimmingCharacters(in: .whitespaces)
            if trimmed == "---" || trimmed == "..." {
                closeIdx = idx
                break
            }
        }

        guard let endIdx = closeIdx else {
            issues.append(.init(
                severity: .error,
                line: 1,
                message: "Unclosed YAML frontmatter — add a closing --- line before the Markdown body."
            ))
            return SkillFrontmatterValidation(issues: issues)
        }

        var inBlockScalar = false
        var blockScalarBaseIndent = 0
        var hasNameKey = false

        for idx in 1..<endIdx {
            let lineNum = idx + 1
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                continue
            }

            if line.hasPrefix("\t") {
                issues.append(.init(
                    severity: .error,
                    line: lineNum,
                    message: "Line \(lineNum) starts with a tab — YAML indentation requires spaces."
                ))
                continue
            }

            let indent = line.prefix(while: { $0 == " " }).count

            if inBlockScalar {
                if indent > blockScalarBaseIndent {
                    continue
                } else {
                    inBlockScalar = false
                }
            }

            if indent == 0 {
                guard let colonIdx = line.firstIndex(of: ":") else {
                    issues.append(.init(
                        severity: .error,
                        line: lineNum,
                        message: "Line \(lineNum) is missing a YAML key: value (or needs 2-space indentation if continuing the previous field)."
                    ))
                    continue
                }

                let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                if key.isEmpty || key.contains(" ") {
                    issues.append(.init(
                        severity: .error,
                        line: lineNum,
                        message: "Line \(lineNum) has an invalid YAML key “\(key)”."
                    ))
                    continue
                }

                if key == "name" {
                    hasNameKey = true
                }

                let rawVal = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                if rawVal == "|" || rawVal == ">" || rawVal == "|-" || rawVal == ">-" || rawVal == "|+" || rawVal == ">+" {
                    inBlockScalar = true
                    blockScalarBaseIndent = 0
                    continue
                }

                // Check unquoted mid-line `: ` (common YAML syntax trap)
                if !rawVal.isEmpty,
                   !rawVal.hasPrefix("\""), !rawVal.hasPrefix("'"),
                   !rawVal.hasPrefix("["), !rawVal.hasPrefix("{"),
                   rawVal.contains(": ") {
                    issues.append(.init(
                        severity: .warning,
                        line: lineNum,
                        message: "Line \(lineNum) (\(key):) contains an unquoted “: ” — wrap the value in quotes or use >- to keep YAML valid across runtimes."
                    ))
                }
            } else {
                // Indented line: check for nested block scalar starters (e.g. `  description: >-`)
                if let colonIdx = line.firstIndex(of: ":") {
                    let rawVal = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                    if rawVal == "|" || rawVal == ">" || rawVal == "|-" || rawVal == ">-" {
                        inBlockScalar = true
                        blockScalarBaseIndent = indent
                    }
                }
            }
        }

        let parsed = FrontmatterParser.parse(normalized)
        let parsedName = parsed.fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !hasNameKey || parsedName.isEmpty {
            issues.append(.init(
                severity: .error,
                line: 2,
                message: "Frontmatter requires a non-empty name: identifier."
            ))
        } else if let originalName, !originalName.isEmpty, parsedName != originalName {
            issues.append(.init(
                severity: .warning,
                line: nil,
                message: "Renaming name: from “\(originalName)” to “\(parsedName)” will migrate Claude settings overrides on save."
            ))
        }

        return SkillFrontmatterValidation(issues: issues)
    }

    // MARK: - Block Scanning & YAML Formatting Helpers

    private static func scanTopLevelBlocks(in fmLines: [String]) -> [TopLevelBlock] {
        var starts: [(key: String, idx: Int)] = []
        var inBlockScalar = false

        for (idx, line) in fmLines.enumerated() {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }

            let isIndented = line.hasPrefix(" ") || line.hasPrefix("\t")
            if inBlockScalar {
                if isIndented { continue }
                inBlockScalar = false
            }

            if !isIndented, let colonIdx = line.firstIndex(of: ":") {
                let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let rawVal = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
                if rawVal == "|" || rawVal == ">" || rawVal == "|-" || rawVal == ">-" || rawVal == "|+" || rawVal == ">+" {
                    inBlockScalar = true
                }
                if !key.isEmpty {
                    starts.append((key, idx))
                }
            }
        }

        var blocks: [TopLevelBlock] = []
        for (i, item) in starts.enumerated() {
            var end = (i + 1 < starts.count) ? starts[i + 1].idx : fmLines.count
            // Trim trailing blank/comment lines out of this block so untouched spacing & comments stay intact
            while end > item.idx + 1 {
                let prev = fmLines[end - 1].trimmingCharacters(in: .whitespaces)
                if prev.isEmpty || prev.hasPrefix("#") {
                    end -= 1
                } else {
                    break
                }
            }
            blocks.append(TopLevelBlock(key: item.key, startIndex: item.idx, endIndex: end))
        }
        return blocks
    }

    private struct MetadataChild {
        let key: String
        let lineIndex: Int
        let indent: String
        let isSimpleScalar: Bool
        let scalarValue: String
    }

    private static func scanMetadataDirectChildren(in fmLines: [String], block: TopLevelBlock) -> [MetadataChild] {
        guard block.endIndex > block.startIndex + 1 else { return [] }
        // Determine base indent of direct children inside `metadata:`
        var childIndentCount: Int?
        for idx in (block.startIndex + 1)..<block.endIndex {
            let line = fmLines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") { continue }
            let spaces = line.prefix(while: { $0 == " " }).count
            if spaces > 0 {
                childIndentCount = min(childIndentCount ?? spaces, spaces)
            }
        }
        guard let baseIndent = childIndentCount else { return [] }

        var children: [MetadataChild] = []
        var idx = block.startIndex + 1
        while idx < block.endIndex {
            let line = fmLines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty || trimmed.hasPrefix("#") {
                idx += 1
                continue
            }
            let spaces = line.prefix(while: { $0 == " " }).count
            if spaces == baseIndent, let colonIdx = line.firstIndex(of: ":") {
                let key = String(line[..<colonIdx]).trimmingCharacters(in: .whitespaces)
                let rawVal = String(line[line.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)

                // Check whether the next non-empty line is deeper indented (nested map/block)
                var hasNestedLines = false
                if idx + 1 < block.endIndex {
                    let next = fmLines[idx + 1]
                    let nextTrimmed = next.trimmingCharacters(in: .whitespaces)
                    if !nextTrimmed.isEmpty && next.prefix(while: { $0 == " " }).count > baseIndent {
                        hasNestedLines = true
                    }
                }

                let isBlockIndicator = rawVal == "|" || rawVal == ">" || rawVal == "|-" || rawVal == ">-"
                let isSimple = !rawVal.isEmpty && !hasNestedLines && !isBlockIndicator && !rawVal.hasPrefix("[") && !rawVal.hasPrefix("{")
                children.append(MetadataChild(
                    key: key,
                    lineIndex: idx,
                    indent: String(repeating: " ", count: baseIndent),
                    isSimpleScalar: isSimple,
                    scalarValue: isSimple ? stripYAMLQuotes(rawVal) : ""
                ))
            }
            idx += 1
        }
        return children
    }

    private static func replaceOrAppendTopLevelBlock(key: String, with replacement: [String], in lines: [String]) -> [String] {
        var updated = lines
        let blocks = scanTopLevelBlocks(in: updated)
        if let existing = blocks.first(where: { $0.key == key }) {
            updated.replaceSubrange(existing.startIndex..<existing.endIndex, with: replacement)
        } else {
            updated.append(contentsOf: replacement)
        }
        return updated
    }

    private static func removeTopLevelBlock(key: String, in lines: [String]) -> [String] {
        var updated = lines
        let blocks = scanTopLevelBlocks(in: updated)
        if let existing = blocks.first(where: { $0.key == key }) {
            updated.removeSubrange(existing.startIndex..<existing.endIndex)
        }
        return updated
    }

    private static func patchMetadataSubkey(key: String, value: String, in lines: [String]) -> [String] {
        var updated = lines
        let blocks = scanTopLevelBlocks(in: updated)
        let sanitized = value.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        guard let metaBlock = blocks.first(where: { $0.key == "metadata" }) else {
            updated.append("metadata:")
            updated.append("  \(key): \(yamlSafeScalar(sanitized))")
            return updated
        }
        let children = scanMetadataDirectChildren(in: updated, block: metaBlock)
        if let target = children.first(where: { $0.key == key && $0.isSimpleScalar }) {
            updated[target.lineIndex] = "\(target.indent)\(key): \(yamlSafeScalar(sanitized))"
        } else {
            let indent = children.first?.indent ?? "  "
            updated.insert("\(indent)\(key): \(yamlSafeScalar(sanitized))", at: metaBlock.endIndex)
        }
        return updated
    }

    private static func removeMetadataSubkey(key: String, in lines: [String]) -> [String] {
        var updated = lines
        let blocks = scanTopLevelBlocks(in: updated)
        guard let metaBlock = blocks.first(where: { $0.key == "metadata" }) else { return updated }
        let children = scanMetadataDirectChildren(in: updated, block: metaBlock)
        guard let target = children.first(where: { $0.key == key && $0.isSimpleScalar }) else { return updated }
        if children.count == 1 {
            // Only subkey in metadata block — remove the whole metadata block if no comments remain inside
            let hasOtherContent = ((metaBlock.startIndex + 1)..<metaBlock.endIndex).contains { idx in
                idx != target.lineIndex && !updated[idx].trimmingCharacters(in: .whitespaces).isEmpty
            }
            if !hasOtherContent {
                updated.removeSubrange(metaBlock.startIndex..<metaBlock.endIndex)
                return updated
            }
        }
        updated.remove(at: target.lineIndex)
        return updated
    }

    private static func formatYAMLField(key: String, value: String, preferFoldedIfLong: Bool) -> [String] {
        let normalized = value.replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // Preserve explicit newlines safely using literal block `|-`
        if normalized.contains("\n") {
            let contentLines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
                .map { $0.isEmpty ? "" : "  \($0)" }
            return ["\(key): |-"] + contentLines
        }

        // Fold long prose descriptions cleanly at word boundaries using `>-`
        if preferFoldedIfLong && normalized.count > 100 {
            let wrapped = wrapWords(normalized, maxWidth: 96).map { "  \($0)" }
            return ["\(key): >-"] + wrapped
        }

        return ["\(key): \(yamlSafeScalar(normalized))"]
    }

    private static func wrapWords(_ text: String, maxWidth: Int) -> [String] {
        let words = text.split(separator: " ", omittingEmptySubsequences: false).map(String.init)
        var lines: [String] = []
        var current = ""

        for word in words {
            if current.isEmpty {
                current = word
            } else if current.count + 1 + word.count <= maxWidth {
                current += " " + word
            } else {
                lines.append(current)
                current = word
            }
        }
        if !current.isEmpty {
            lines.append(current)
        }
        return lines.isEmpty ? [""] : lines
    }

    private static func yamlSafeScalar(_ value: String) -> String {
        if value.isEmpty { return "\"\"" }
        let lower = value.lowercased()
        let reservedWords: Set<String> = ["true", "false", "yes", "no", "null", "~"]
        let dangerousLeadingChars = CharacterSet(charactersIn: "-?:,[]{}#&*!|>'\"%@`")
        let startsDangerous = value.unicodeScalars.first.map { dangerousLeadingChars.contains($0) } ?? false

        let needsQuotes = reservedWords.contains(lower) ||
            startsDangerous ||
            value.contains(": ") ||
            value.hasSuffix(":") ||
            value.contains(" #") ||
            value.contains("\t") ||
            value.hasPrefix(" ") ||
            value.hasSuffix(" ")

        guard needsQuotes else { return value }
        let escaped = value
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        return "\"\(escaped)\""
    }

    private static func stripYAMLQuotes(_ value: String) -> String {
        if value.count >= 2 {
            if value.hasPrefix("\"") && value.hasSuffix("\"") {
                return String(value.dropFirst().dropLast())
                    .replacingOccurrences(of: "\\\"", with: "\"")
                    .replacingOccurrences(of: "\\\\", with: "\\")
            }
            if value.hasPrefix("'") && value.hasSuffix("'") {
                return String(value.dropFirst().dropLast())
                    .replacingOccurrences(of: "''", with: "'")
            }
        }
        return value
    }

    private static func parseYAMLBool(_ raw: String?) -> Bool? {
        guard let lower = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
        switch lower {
        case "true", "yes", "on": return true
        case "false", "no", "off": return false
        default: return nil
        }
    }
}
