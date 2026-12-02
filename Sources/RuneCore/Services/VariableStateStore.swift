import Foundation

/// Atomic JSON persistence for prompt variable values, per-variable recents, and named presets
/// stored at `<Vault>/.rune/variable-state.json`.
public struct VariableStateStore: Sendable {
    public static let maxRecentsPerVariable = 5

    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public init(vaultStore: PromptVaultStore) {
        self.fileURL = vaultStore.variableStateFileURL
    }

    // MARK: - Disk I/O

    public static let maxStoredRecentValueLength = 4_000

    public func load() -> VariableStatePayload {
        (try? loadStrict()) ?? VariableStatePayload()
    }

    /// Loads `variable-state.json`, returning an empty payload only when the file does not exist.
    /// Throws on read or decode failures so disk-backed mutators never silently wipe corrupted or transiently unavailable state.
    public func loadStrict() throws -> VariableStatePayload {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return VariableStatePayload()
        }
        let data = try Data(contentsOf: fileURL)
        if data.isEmpty { return VariableStatePayload() }
        let decoder = Self.makeJSONDecoder()
        return try decoder.decode(VariableStatePayload.self, from: data)
    }

    public func save(_ payload: VariableStatePayload) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(payload)
        data.append(Data("\n".utf8))
        try data.write(to: fileURL, options: .atomic)
    }

    private static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let raw = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: raw) { return date }
            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: raw) { return date }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO8601 date: \(raw)")
        }
        return decoder
    }

    // MARK: - Disk-Backed Operations

    @discardableResult
    public func recordUsedValues(_ values: [String: String], for promptID: String) throws -> VariableStatePayload {
        var payload = try loadStrict()
        Self.recordUsedValues(values, for: promptID, in: &payload)
        try save(payload)
        return payload
    }

    @discardableResult
    public func clearLastValues(for promptID: String) throws -> VariableStatePayload {
        var payload = try loadStrict()
        Self.clearLastValues(for: promptID, in: &payload)
        try save(payload)
        return payload
    }

    @discardableResult
    public func savePreset(_ preset: VariablePreset) throws -> VariableStatePayload {
        var payload = try loadStrict()
        Self.upsertPreset(preset, in: &payload)
        try save(payload)
        return payload
    }

    @discardableResult
    public func deletePreset(id: String) throws -> VariableStatePayload {
        var payload = try loadStrict()
        Self.deletePreset(id: id, in: &payload)
        try save(payload)
        return payload
    }

    @discardableResult
    public func migratePromptID(from oldID: String, to newID: String) throws -> VariableStatePayload {
        var payload = try loadStrict()
        if Self.migratePromptID(from: oldID, to: newID, in: &payload) {
            try save(payload)
        }
        return payload
    }

    @discardableResult
    public func migrateFolderPrefix(from oldFolder: String, to newFolder: String) throws -> VariableStatePayload {
        var payload = try loadStrict()
        if Self.migrateFolderPrefix(from: oldFolder, to: newFolder, in: &payload) {
            try save(payload)
        }
        return payload
    }

    // MARK: - Pure Payload Mutations

    /// Pushes a single value onto the deduplicated recents list for `varName` (capped at `maxRecentsPerVariable`).
    public static func pushRecentValue(
        _ value: String,
        for varName: String,
        in payload: inout VariableStatePayload
    ) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !varName.isEmpty,
              trimmed.count <= maxStoredRecentValueLength else { return }

        var existing = payload.recentValuesByVarName[varName] ?? []
        existing.removeAll { $0 == trimmed }
        existing.insert(trimmed, at: 0)
        if existing.count > maxRecentsPerVariable {
            existing = Array(existing.prefix(maxRecentsPerVariable))
        }
        payload.recentValuesByVarName[varName] = existing
    }

    /// Saves the prompt's non-empty typed values and updates per-variable recent history.
    public static func recordUsedValues(
        _ values: [String: String],
        for promptID: String,
        in payload: inout VariableStatePayload
    ) {
        guard !promptID.isEmpty else { return }

        var cleaned: [String: String] = [:]
        for key in values.keys.sorted() {
            guard let raw = values[key] else { continue }
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // Never persist ephemeral clipboard/selection contents or massive pastes in plaintext JSON
            let loweredKey = key.lowercased()
            if loweredKey == DynamicVariableToken.clipboard.rawValue || loweredKey == DynamicVariableToken.selection.rawValue {
                continue
            }
            guard trimmed.count <= maxStoredRecentValueLength else { continue }
            cleaned[key] = raw.trimmingCharacters(in: .newlines)
            pushRecentValue(trimmed, for: key, in: &payload)
        }

        if cleaned.isEmpty {
            payload.lastValuesByPromptID.removeValue(forKey: promptID)
        } else {
            payload.lastValuesByPromptID[promptID] = cleaned
        }
    }

    public static func clearLastValues(for promptID: String, in payload: inout VariableStatePayload) {
        payload.lastValuesByPromptID.removeValue(forKey: promptID)
    }

    public static func upsertPreset(_ preset: VariablePreset, in payload: inout VariableStatePayload) {
        if let idx = payload.presets.firstIndex(where: { $0.id == preset.id }) {
            payload.presets[idx] = preset
        } else {
            payload.presets.insert(preset, at: 0)
        }
    }

    public static func deletePreset(id: String, in payload: inout VariableStatePayload) {
        payload.presets.removeAll { $0.id == id }
    }

    /// Returns presets scoped to `promptID` first, followed by global presets (`scopePromptID == nil`),
    /// each group ordered newest-first.
    public static func presets(
        matching promptID: String,
        in payload: VariableStatePayload
    ) -> [VariablePreset] {
        let scoped = payload.presets
            .filter { $0.scopePromptID == promptID }
            .sorted { $0.updatedAt > $1.updatedAt }
        let global = payload.presets
            .filter { $0.scopePromptID == nil }
            .sorted { $0.updatedAt > $1.updatedAt }
        return scoped + global
    }

    @discardableResult
    public static func migratePromptID(
        from oldID: String,
        to newID: String,
        in payload: inout VariableStatePayload
    ) -> Bool {
        guard !oldID.isEmpty, !newID.isEmpty, oldID != newID else { return false }
        var changed = false

        if let existing = payload.lastValuesByPromptID.removeValue(forKey: oldID) {
            payload.lastValuesByPromptID[newID] = existing
            changed = true
        }

        for idx in payload.presets.indices where payload.presets[idx].scopePromptID == oldID {
            payload.presets[idx].scopePromptID = newID
            changed = true
        }

        return changed
    }

    @discardableResult
    public static func migrateFolderPrefix(
        from oldFolder: String,
        to newFolder: String,
        in payload: inout VariableStatePayload
    ) -> Bool {
        let oldPrefix = normalizeFolderPath(oldFolder)
        let newPrefix = normalizeFolderPath(newFolder)
        guard !oldPrefix.isEmpty, oldPrefix != newPrefix else { return false }

        let oldHead = oldPrefix + "/"
        var changed = false

        func remapped(_ path: String) -> String? {
            guard path.hasPrefix(oldHead) else { return nil }
            let suffix = String(path.dropFirst(oldHead.count))
            return newPrefix.isEmpty ? suffix : "\(newPrefix)/\(suffix)"
        }

        var remappedEntries: [(oldKey: String, newKey: String, values: [String: String])] = []
        for (key, vals) in payload.lastValuesByPromptID {
            if let nextKey = remapped(key) {
                remappedEntries.append((key, nextKey, vals))
            }
        }
        if !remappedEntries.isEmpty {
            for entry in remappedEntries {
                payload.lastValuesByPromptID.removeValue(forKey: entry.oldKey)
            }
            for entry in remappedEntries {
                payload.lastValuesByPromptID[entry.newKey] = entry.values
            }
            changed = true
        }

        for idx in payload.presets.indices {
            if let scope = payload.presets[idx].scopePromptID, let nextScope = remapped(scope) {
                payload.presets[idx].scopePromptID = nextScope
                changed = true
            }
        }

        return changed
    }

    private static func normalizeFolderPath(_ path: String) -> String {
        path
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
            .joined(separator: "/")
    }
}
