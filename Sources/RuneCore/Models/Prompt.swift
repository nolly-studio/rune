import Foundation

public enum DynamicVariableToken: String, CaseIterable, Codable, Hashable, Sendable {
    case clipboard
    case today
    case now
    case selection

    public var displayLabel: String {
        switch self {
        case .clipboard: return "Clipboard"
        case .today: return "Today"
        case .now: return "Time"
        case .selection: return "Selection"
        }
    }
}

public enum PromptVariableKind: Equatable, Hashable, Sendable {
    case text
    case multiline
    case choice(options: [String])
    case dynamic(DynamicVariableToken)
}

public enum ResolvedVariableSource: Equatable, Hashable, Sendable {
    case userTyped
    case dynamicAuto
    case defaultValue
    case missing
}

public struct PromptVariable: Identifiable, Equatable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    public let kind: PromptVariableKind
    public let defaultValue: String
    public let rawPlaceholder: String

    public init(
        name: String,
        defaultValue: String = "",
        kind: PromptVariableKind = .text,
        rawPlaceholder: String = ""
    ) {
        self.name = name
        self.defaultValue = defaultValue
        self.kind = kind
        self.rawPlaceholder = rawPlaceholder.isEmpty
            ? PromptTemplateEngine.formatPlaceholder(name: name, kind: kind, defaultValue: defaultValue)
            : rawPlaceholder
    }

    public static func == (lhs: PromptVariable, rhs: PromptVariable) -> Bool {
        lhs.name == rhs.name && lhs.kind == rhs.kind && lhs.defaultValue == rhs.defaultValue
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(name)
        hasher.combine(kind)
        hasher.combine(defaultValue)
    }

    public var isDynamic: Bool {
        if case .dynamic = kind { return true }
        return false
    }

    /// Human-friendly label for non-devs: "meeting_notes" -> "Meeting notes"
    public var displayLabel: String {
        if case .dynamic(let token) = kind {
            return token.displayLabel
        }
        let cleaned = name
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
        guard let first = cleaned.first else { return cleaned }
        return first.uppercased() + cleaned.dropFirst()
    }
}

public struct PromptRenderContext: Equatable, Sendable {
    public var clipboardText: String
    public var selectionText: String
    public var now: Date
    public var locale: Locale

    public init(
        clipboardText: String = "",
        selectionText: String = "",
        now: Date = Date(),
        locale: Locale = .current
    ) {
        self.clipboardText = clipboardText
        self.selectionText = selectionText
        self.now = now
        self.locale = locale
    }
}

public struct VariablePreset: Identifiable, Codable, Equatable, Sendable {
    public let id: String
    public var name: String
    public var values: [String: String]
    public var scopePromptID: String?   // nil = global preset usable across any prompt
    public var updatedAt: Date

    public init(
        id: String = UUID().uuidString,
        name: String,
        values: [String: String],
        scopePromptID: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.name = name
        self.values = values
        self.scopePromptID = scopePromptID
        self.updatedAt = updatedAt
    }
}

public struct VariableStatePayload: Codable, Equatable, Sendable {
    public var version: Int             // 1
    public var lastValuesByPromptID: [String: [String: String]]
    public var recentValuesByVarName: [String: [String]] // max 5 per var name
    public var presets: [VariablePreset]

    public init(
        version: Int = 1,
        lastValuesByPromptID: [String: [String: String]] = [:],
        recentValuesByVarName: [String: [String]] = [:],
        presets: [VariablePreset] = []
    ) {
        self.version = version
        self.lastValuesByPromptID = lastValuesByPromptID
        self.recentValuesByVarName = recentValuesByVarName
        self.presets = presets
    }
}

public struct PromptItem: Identifiable, Equatable, Sendable {
    public static let primaryVaultID = "primary"

    public let id: String          // Primary: "Engineering/arch.md"; Secondary: "vault:<vaultID>::Engineering/arch.md"
    public var vaultID: String
    public var isReadOnly: Bool
    public var title: String
    public var folder: String      // "" for vault root, or folder path like "Engineering"
    public var tags: [String]
    public var isFavorite: Bool
    public var body: String
    public var fileURL: URL
    public var updatedAt: Date
    public var extraFrontmatter: [String: String]

    public init(
        id: String,
        title: String,
        folder: String,
        tags: [String] = [],
        isFavorite: Bool = false,
        body: String,
        fileURL: URL,
        updatedAt: Date = Date(),
        extraFrontmatter: [String: String] = [:],
        vaultID: String = PromptItem.primaryVaultID,
        isReadOnly: Bool = false
    ) {
        self.id = id
        self.vaultID = vaultID
        self.isReadOnly = isReadOnly
        self.title = title
        self.folder = folder
        self.tags = tags
        self.isFavorite = isFavorite
        self.body = body
        self.fileURL = fileURL
        self.updatedAt = updatedAt
        self.extraFrontmatter = extraFrontmatter
    }

    public static func namespacedID(vaultID: String, relativePath: String) -> String {
        if vaultID == primaryVaultID {
            return relativePath
        }
        return "vault:\(vaultID)::\(relativePath)"
    }

    public var variables: [PromptVariable] {
        PromptTemplateEngine.extractVariables(from: body)
    }

    public var hasVariables: Bool {
        !variables.isEmpty
    }

    /// Vault-relative Markdown path even when `id` is namespaced for a secondary mounted vault.
    public var relativePath: String {
        guard id.hasPrefix("vault:"), let sep = id.range(of: "::") else { return id }
        return String(id[sep.upperBound...])
    }

    public var isFromMountedVault: Bool {
        vaultID != Self.primaryVaultID
    }

    /// Optional per-prompt default AI destination stored cleanly in YAML frontmatter as `target:`.
    public var defaultDestinationID: String? {
        get {
            guard let raw = extraFrontmatter["target"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !raw.isEmpty else {
                return nil
            }
            return raw
        }
        set {
            let trimmed = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if trimmed.isEmpty {
                extraFrontmatter.removeValue(forKey: "target")
            } else {
                extraFrontmatter["target"] = trimmed
            }
        }
    }

    public func rendered(
        with values: [String: String],
        context: PromptRenderContext = PromptRenderContext()
    ) -> String {
        PromptTemplateEngine.interpolate(body, values: values, context: context)
    }
}

public enum PromptTemplateEngine {
    /// Matches `{{name}}`, `{{name:default}}`, `{{name...}}`, `{{name...:default}}`,
    /// `{{tone:Pro|Casual|Direct}}`, and dynamic tokens such as `{{today:iso}}` or `{{clipboard}}`.
    public static let placeholderPattern = #"\{\{([a-zA-Z0-9_-]+)(\.\.\.)?(?::([^}]+))?\}\}"#
    private static let placeholderRegex: NSRegularExpression? = try? NSRegularExpression(pattern: placeholderPattern)

    /// Parses a single regex match produced by `placeholderPattern` into a typed `PromptVariable`.
    public static func parseMatch(in text: String, match: NSTextCheckingResult) -> PromptVariable? {
        guard let fullRange = Range(match.range, in: text),
              let nameRange = Range(match.range(at: 1), in: text) else {
            return nil
        }

        let rawPlaceholder = String(text[fullRange])
        let name = String(text[nameRange])
        let hasEllipsis = match.range(at: 2).location != NSNotFound && match.range(at: 2).length > 0

        var rawDefault = ""
        if match.range(at: 3).location != NSNotFound,
           let defRange = Range(match.range(at: 3), in: text) {
            rawDefault = String(text[defRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 1. Dynamic auto-filled tokens (`clipboard`, `today`, `now`, `selection`)
        if let token = DynamicVariableToken(rawValue: name.lowercased()) {
            return PromptVariable(
                name: name,
                defaultValue: rawDefault,
                kind: .dynamic(token),
                rawPlaceholder: rawPlaceholder
            )
        }

        // 2. Multi-line variables (`{{notes...}}` or `{{notes...:default}}`)
        if hasEllipsis {
            return PromptVariable(
                name: name,
                defaultValue: rawDefault,
                kind: .multiline,
                rawPlaceholder: rawPlaceholder
            )
        }

        // 3. Choice variables (`{{tone:Professional|Casual|Direct}}` with 2+ non-empty options)
        if !rawDefault.isEmpty && rawDefault.contains("|") {
            let options = rawDefault
                .split(separator: "|", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if options.count >= 2 {
                return PromptVariable(
                    name: name,
                    defaultValue: options[0],
                    kind: .choice(options: options),
                    rawPlaceholder: rawPlaceholder
                )
            }
        }

        // 4. Legacy single-line text variable
        return PromptVariable(
            name: name,
            defaultValue: rawDefault,
            kind: .text,
            rawPlaceholder: rawPlaceholder
        )
    }

    /// Extracts unique template variables in order of first appearance.
    public static func extractVariables(from text: String) -> [PromptVariable] {
        guard let regex = placeholderRegex else {
            return []
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: nsRange)

        var seen = Set<String>()
        var result: [PromptVariable] = []

        for match in matches {
            guard let variable = parseMatch(in: text, match: match) else { continue }
            guard !seen.contains(variable.name) else { continue }
            seen.insert(variable.name)
            result.append(variable)
        }
        return result
    }

    /// Resolves a dynamic token against `context`.
    public static func resolveDynamicValue(
        for token: DynamicVariableToken,
        formatHint: String = "",
        context: PromptRenderContext = PromptRenderContext()
    ) -> String {
        switch token {
        case .clipboard:
            return context.clipboardText
        case .selection:
            return context.selectionText
        case .today:
            let hint = formatHint.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if hint == "iso" {
                let formatter = DateFormatter()
                formatter.calendar = Calendar(identifier: .gregorian)
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.timeZone = TimeZone.current
                formatter.dateFormat = "yyyy-MM-dd"
                return formatter.string(from: context.now)
            }
            return context.now.formatted(
                Date.FormatStyle(date: .abbreviated, time: .omitted).locale(context.locale)
            )
        case .now:
            return context.now.formatted(
                Date.FormatStyle(date: .omitted, time: .shortened).locale(context.locale)
            )
        }
    }

    /// Resolves one variable against typed `values` and `context`, returning the output text and its provenance.
    public static func resolve(
        _ variable: PromptVariable,
        values: [String: String],
        context: PromptRenderContext = PromptRenderContext()
    ) -> (text: String, source: ResolvedVariableSource) {
        let manualRaw: String? = {
            if let direct = values[variable.name], !direct.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return direct
            }
            if case .dynamic(let token) = variable.kind,
               let lowered = values[token.rawValue],
               !lowered.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return lowered
            }
            return nil
        }()

        if let manualRaw {
            if case .multiline = variable.kind {
                return (manualRaw.trimmingCharacters(in: .newlines), .userTyped)
            }
            return (manualRaw.trimmingCharacters(in: .whitespacesAndNewlines), .userTyped)
        }

        switch variable.kind {
        case .dynamic(let token):
            let resolved = resolveDynamicValue(for: token, formatHint: variable.defaultValue, context: context)
            if !resolved.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (resolved, .dynamicAuto)
            }
            return (variable.rawPlaceholder, .missing)

        case .choice:
            if !variable.defaultValue.isEmpty {
                return (variable.defaultValue, .defaultValue)
            }
            return (variable.rawPlaceholder, .missing)

        case .text, .multiline:
            if !variable.defaultValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (variable.defaultValue, .defaultValue)
            }
            return (variable.rawPlaceholder, .missing)
        }
    }

    /// Variables that would still be unfilled after interpolation:
    /// - skips `.choice` (always has a default)
    /// - skips `.dynamic(.today)` and `.dynamic(.now)`
    /// - flags `.dynamic(.clipboard)` / `.dynamic(.selection)` only when both context text and manual override are empty
    /// - flags `.text` / `.multiline` when both default value and typed value are empty
    public static func missingVariables(
        in text: String,
        values: [String: String],
        context: PromptRenderContext = PromptRenderContext()
    ) -> [PromptVariable] {
        extractVariables(from: text).filter { variable in
            switch variable.kind {
            case .choice:
                return false
            case .dynamic(.today), .dynamic(.now):
                return false
            case .dynamic(.clipboard), .dynamic(.selection), .text, .multiline:
                return resolve(variable, values: values, context: context).source == .missing
            }
        }
    }

    /// Replaces template variables with user values, dynamic context values, or defaults.
    public static func interpolate(
        _ text: String,
        values: [String: String],
        context: PromptRenderContext = PromptRenderContext()
    ) -> String {
        guard let regex = placeholderRegex else {
            return text
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: nsRange)
        guard !matches.isEmpty else { return text }

        // First-occurrence definitions allow later bare references like `{{tone}}` to inherit
        // a default declared earlier as `{{tone:Professional|Casual|Direct}}`.
        var definitions: [String: PromptVariable] = [:]
        for match in matches {
            guard let parsed = parseMatch(in: text, match: match) else { continue }
            if definitions[parsed.name] == nil {
                definitions[parsed.name] = parsed
            }
        }

        var output = ""
        var cursor = text.startIndex

        for match in matches {
            guard let fullRange = Range(match.range, in: text),
                  let parsed = parseMatch(in: text, match: match) else {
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

            let resolved = resolve(effectiveVariable, values: values, context: context)
            output.append(resolved.text)
            cursor = fullRange.upperBound
        }

        output.append(contentsOf: text[cursor..<text.endIndex])
        return output
    }

    /// Converts an arbitrary label into a valid `[a-zA-Z0-9_-]` placeholder name.
    /// Names that are already valid keep their original casing; others are lowercased with `_`.
    public static func sanitizeVariableName(_ raw: String, fallback: String = "variable") -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }

        let validScalars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        if trimmed.unicodeScalars.allSatisfy({ validScalars.contains($0) }) {
            return trimmed
        }

        let lowered = trimmed.lowercased()
        let alnum = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789")
        var result = ""
        var prevSep = false
        for scalar in lowered.unicodeScalars {
            if alnum.contains(scalar) {
                result.unicodeScalars.append(scalar)
                prevSep = false
            } else if (scalar == "_" || scalar == "-" || CharacterSet.whitespacesAndNewlines.contains(scalar) || scalar == "/" || scalar == "."),
                      !prevSep, !result.isEmpty {
                result.append("_")
                prevSep = true
            }
        }
        while result.hasSuffix("_") { result.removeLast() }
        return result.isEmpty ? fallback : result
    }

    /// Builds canonical Rune Markdown placeholder syntax for the visual variable builder.
    public static func formatPlaceholder(
        name: String,
        kind: PromptVariableKind,
        defaultValue: String = ""
    ) -> String {
        switch kind {
        case .dynamic(let token):
            let hint = defaultValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "}", with: "")
            if token == .today && !hint.isEmpty {
                return "{{\(token.rawValue):\(hint)}}"
            }
            return "{{\(token.rawValue)}}"

        case .multiline:
            let cleanName = sanitizeVariableName(name, fallback: "notes")
            let cleanDefault = defaultValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "}", with: "")
            if cleanDefault.isEmpty {
                return "{{\(cleanName)...}}"
            }
            return "{{\(cleanName)...:\(cleanDefault)}}"

        case .choice(let options):
            let cleanName = sanitizeVariableName(name, fallback: "choice")
            let cleanOptions = options
                .map {
                    $0.trimmingCharacters(in: .whitespacesAndNewlines)
                        .replacingOccurrences(of: "}", with: "")
                        .replacingOccurrences(of: "|", with: "")
                }
                .filter { !$0.isEmpty }
            if cleanOptions.count >= 2 {
                return "{{\(cleanName):\(cleanOptions.joined(separator: "|"))}}"
            }
            if let single = cleanOptions.first {
                return "{{\(cleanName):\(single)}}"
            }
            return "{{\(cleanName)}}"

        case .text:
            let cleanName = sanitizeVariableName(name, fallback: "variable")
            let cleanDefault = defaultValue
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "}", with: "")
            if cleanDefault.isEmpty {
                return "{{\(cleanName)}}"
            }
            return "{{\(cleanName):\(cleanDefault)}}"
        }
    }
}
