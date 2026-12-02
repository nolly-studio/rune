import Foundation

/// Atomic JSON persistence for user-defined AI destinations, folder defaults,
/// and per-harness delivery overrides stored at `<Vault>/.rune/destinations.json`.
public struct DestinationStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public init(vaultStore: PromptVaultStore) {
        self.fileURL = vaultStore.destinationsFileURL
    }

    // MARK: - Disk I/O

    public func load() -> DestinationStorePayload {
        (try? loadStrict()) ?? DestinationStorePayload()
    }

    public func loadStrict() throws -> DestinationStorePayload {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return DestinationStorePayload()
        }
        let data = try Data(contentsOf: fileURL)
        if data.isEmpty { return DestinationStorePayload() }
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
        return try decoder.decode(DestinationStorePayload.self, from: data)
    }

    public func save(_ payload: DestinationStorePayload) throws {
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(payload)
        data.append(Data("\n".utf8))
        try data.write(to: fileURL, options: .atomic)
    }

    // MARK: - Pure Payload Mutations

    public static func upsertCustomWeb(
        _ destination: CustomWebDestination,
        in payload: inout DestinationStorePayload
    ) {
        if let idx = payload.customWebDestinations.firstIndex(where: { $0.id == destination.id }) {
            payload.customWebDestinations[idx] = destination
        } else {
            payload.customWebDestinations.append(destination)
        }
    }

    public static func upsertCustomDesktop(
        _ destination: CustomDesktopDestination,
        in payload: inout DestinationStorePayload
    ) {
        if let idx = payload.customDesktopDestinations.firstIndex(where: { $0.id == destination.id }) {
            payload.customDesktopDestinations[idx] = destination
        } else {
            payload.customDesktopDestinations.append(destination)
        }
    }

    public static func deleteCustomDestination(
        id: String,
        in payload: inout DestinationStorePayload
    ) {
        payload.customWebDestinations.removeAll { $0.id == id }
        payload.customDesktopDestinations.removeAll { $0.id == id }
        // Clean up any folder defaults referencing the removed custom destination
        let staleFolders = payload.folderDefaults.compactMap { key, value in
            value == id ? key : nil
        }
        for folder in staleFolders {
            payload.folderDefaults.removeValue(forKey: folder)
        }
    }

    public static func setFolderDefault(
        _ destinationID: String?,
        for folderPath: String,
        in payload: inout DestinationStorePayload
    ) {
        let cleanFolder = normalizeFolderPath(folderPath)
        guard !cleanFolder.isEmpty else { return }

        let cleanID = destinationID?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if cleanID.isEmpty {
            payload.folderDefaults.removeValue(forKey: cleanFolder)
        } else {
            payload.folderDefaults[cleanFolder] = cleanID
        }
    }

    public static func setDesktopBehaviorOverride(
        _ behavior: DesktopDeliveryBehavior?,
        for harnessID: String,
        in payload: inout DestinationStorePayload
    ) {
        if let behavior {
            payload.desktopBehaviorOverrides[harnessID] = behavior
        } else {
            payload.desktopBehaviorOverrides.removeValue(forKey: harnessID)
        }
    }

    @discardableResult
    public static func migrateFolderPrefix(
        from oldFolder: String,
        to newFolder: String,
        in payload: inout DestinationStorePayload
    ) -> Bool {
        let oldPrefix = normalizeFolderPath(oldFolder)
        let newPrefix = normalizeFolderPath(newFolder)
        guard !oldPrefix.isEmpty, oldPrefix != newPrefix else { return false }

        let oldHead = oldPrefix + "/"
        var changed = false
        var updated: [String: String] = [:]

        for (folder, targetID) in payload.folderDefaults {
            if folder == oldPrefix {
                if !newPrefix.isEmpty {
                    updated[newPrefix] = targetID
                }
                changed = true
            } else if folder.hasPrefix(oldHead) {
                let suffix = String(folder.dropFirst(oldHead.count))
                let remapped = newPrefix.isEmpty ? suffix : "\(newPrefix)/\(suffix)"
                updated[remapped] = targetID
                changed = true
            } else {
                updated[folder] = targetID
            }
        }

        if changed {
            payload.folderDefaults = updated
        }
        return changed
    }

    @discardableResult
    public static func removeFolderPrefix(
        _ folderPath: String,
        in payload: inout DestinationStorePayload
    ) -> Bool {
        let normalized = normalizeFolderPath(folderPath)
        guard !normalized.isEmpty else { return false }

        let head = normalized + "/"
        let beforeCount = payload.folderDefaults.count
        payload.folderDefaults = payload.folderDefaults.filter { key, _ in
            key != normalized && !key.hasPrefix(head)
        }
        return payload.folderDefaults.count != beforeCount
    }

    private static func normalizeFolderPath(_ path: String) -> String {
        path
            .split(separator: "/")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != "." && $0 != ".." && !$0.hasPrefix(".") }
            .joined(separator: "/")
    }
}
