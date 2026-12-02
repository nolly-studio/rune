import Foundation

/// Atomic JSON persistence for prompt usage statistics (`<Vault>/.rune/usage.json`).
public struct UsageTrackerStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public init(vaultStore: PromptVaultStore) {
        self.fileURL = vaultStore.usageFileURL
    }

    public func load() -> [String: PromptUsageRecord] {
        (try? loadStrict()) ?? [:]
    }

    public func loadStrict() throws -> [String: PromptUsageRecord] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return [:] }
        let data = try Data(contentsOf: fileURL)
        if data.isEmpty { return [:] }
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
        let payload = try decoder.decode(PromptUsagePayload.self, from: data)
        return payload.records
    }

    public func save(_ records: [String: PromptUsageRecord]) throws {
        let fm = FileManager.default
        let parentDir = fileURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        let payload = PromptUsagePayload(version: PromptUsagePayload.currentVersion, records: records)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(payload)
        data.append(Data("\n".utf8))
        try data.write(to: fileURL, options: .atomic)
    }

    public func recordUsage(
        for promptID: String,
        in records: [String: PromptUsageRecord],
        at date: Date = Date()
    ) -> [String: PromptUsageRecord] {
        var updated = records
        let previous = updated[promptID]
        let nextCount = (previous?.useCount ?? 0) + 1
        let nextDate = previous.map { max($0.lastUsedAt, date) } ?? date
        updated[promptID] = PromptUsageRecord(useCount: nextCount, lastUsedAt: nextDate)
        return updated
    }

    public func migrateID(
        from oldID: String,
        to newID: String,
        in records: [String: PromptUsageRecord]
    ) -> [String: PromptUsageRecord] {
        guard oldID != newID, let existing = records[oldID] else {
            return records
        }
        var updated = records
        updated.removeValue(forKey: oldID)
        updated[newID] = merge(existing, with: updated[newID])
        return updated
    }

    public func migrateFolderPrefix(
        from oldFolder: String,
        to newFolder: String,
        in records: [String: PromptUsageRecord]
    ) -> [String: PromptUsageRecord] {
        let cleanOld = normalizePrefix(oldFolder)
        let cleanNew = normalizePrefix(newFolder)
        guard !cleanOld.isEmpty, cleanOld != cleanNew else { return records }

        let oldPrefix = cleanOld + "/"
        var updated: [String: PromptUsageRecord] = [:]
        updated.reserveCapacity(records.count)

        for (key, record) in records {
            if key.hasPrefix(oldPrefix) {
                let suffix = String(key.dropFirst(oldPrefix.count))
                let migratedKey = cleanNew.isEmpty ? suffix : "\(cleanNew)/\(suffix)"
                updated[migratedKey] = merge(record, with: updated[migratedKey])
            } else {
                updated[key] = merge(record, with: updated[key])
            }
        }
        return updated
    }

    private func merge(_ lhs: PromptUsageRecord, with rhs: PromptUsageRecord?) -> PromptUsageRecord {
        guard let rhs else { return lhs }
        return PromptUsageRecord(
            useCount: lhs.useCount + rhs.useCount,
            lastUsedAt: max(lhs.lastUsedAt, rhs.lastUsedAt)
        )
    }

    private func normalizePrefix(_ folder: String) -> String {
        folder
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." }
            .joined(separator: "/")
    }
}
