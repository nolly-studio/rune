import Foundation

public enum MountedVaultStoreError: LocalizedError, Equatable, Sendable {
    case emptyName
    case emptyPath
    case cannotMountPrimaryVault
    case forbiddenSystemRoot(String)
    case duplicatePath(String)
    case vaultNotFound(String)

    public var errorDescription: String? {
        switch self {
        case .emptyName:
            return "Enter a display name for the mounted vault."
        case .emptyPath:
            return "Choose a folder path for the mounted vault."
        case .cannotMountPrimaryVault:
            return "Your primary prompt vault is already mounted. Choose a different folder."
        case .forbiddenSystemRoot(let path):
            return "“\(path)” cannot be mounted directly as a vault. Choose a dedicated prompt folder or repository."
        case .duplicatePath(let existingName):
            return "That folder is already mounted as “\(existingName)”."
        case .vaultNotFound(let id):
            return "Mounted vault “\(id)” could not be found."
        }
    }
}

/// Atomic JSON persistence for mounted secondary / team vaults stored at
/// `<primaryVault>/.rune/mounted-vaults.json`.
public struct MountedVaultStore: Sendable {
    public let primaryVaultURL: URL
    public let homeDirectory: URL
    public let fileURL: URL

    public init(
        primaryVaultURL: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.primaryVaultURL = primaryVaultURL
        self.homeDirectory = homeDirectory
        self.fileURL = Self.registryFileURL(forPrimaryVault: primaryVaultURL)
    }

    public init(
        vaultStore: PromptVaultStore,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) {
        self.init(primaryVaultURL: vaultStore.vaultURL, homeDirectory: homeDirectory)
    }

    public static func registryFileURL(forPrimaryVault primaryVaultURL: URL) -> URL {
        primaryVaultURL
            .appendingPathComponent(".rune", isDirectory: true)
            .appendingPathComponent("mounted-vaults.json", isDirectory: false)
    }

    // MARK: - Disk I/O

    public func load() -> MountedVaultRegistryPayload {
        (try? loadStrict()) ?? MountedVaultRegistryPayload()
    }

    public func loadStrict() throws -> MountedVaultRegistryPayload {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return MountedVaultRegistryPayload()
        }
        let data = try Data(contentsOf: fileURL)
        if data.isEmpty {
            return MountedVaultRegistryPayload()
        }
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
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid ISO8601 date: \(raw)"
            )
        }
        return try decoder.decode(MountedVaultRegistryPayload.self, from: data)
    }

    public func save(_ payload: MountedVaultRegistryPayload) throws {
        var normalized = payload
        if normalized.version <= 0 {
            normalized.version = MountedVaultRegistryPayload.currentVersion
        }
        normalized.vaults = normalized.vaults.map { vault in
            var copy = vault
            copy.path = MountedVault.abbreviatePath(
                vault.resolvedURL(homeDirectory: homeDirectory),
                homeDirectory: homeDirectory
            )
            return copy
        }

        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(normalized)
        data.append(Data("\n".utf8))
        try data.write(to: fileURL, options: .atomic)
    }

    // MARK: - CRUD

    @discardableResult
    public func add(_ vault: MountedVault) throws -> MountedVault {
        var payload = try loadStrict()
        let resolvedURL = try validate(vault, against: payload.vaults, excludingID: nil)

        let trimmedName = vault.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawID = vault.id.trimmingCharacters(in: .whitespacesAndNewlines)
        let baseSlug = MountedVault.slugifyName(rawID.isEmpty ? trimmedName : rawID)
        let uniqueID = Self.uniqueID(startingFrom: baseSlug, existingIDs: Set(payload.vaults.map(\.id)))
        let abbreviatedPath = MountedVault.abbreviatePath(resolvedURL, homeDirectory: homeDirectory)

        let stored = MountedVault(
            id: uniqueID,
            name: trimmedName,
            path: abbreviatedPath,
            accessMode: vault.accessMode,
            isEnabled: vault.isEnabled,
            includeTeamSkills: vault.includeTeamSkills,
            gitRemoteURL: normalizeOptionalString(vault.gitRemoteURL),
            gitBranch: normalizeOptionalString(vault.gitBranch),
            autoSyncOnLaunch: vault.autoSyncOnLaunch,
            lastSyncedAt: vault.lastSyncedAt,
            lastSyncError: normalizeOptionalString(vault.lastSyncError)
        )

        payload.vaults.append(stored)
        try save(payload)
        return stored
    }

    @discardableResult
    public func update(_ vault: MountedVault) throws -> MountedVault {
        var payload = try loadStrict()
        guard let existingIndex = payload.vaults.firstIndex(where: { $0.id == vault.id }) else {
            throw MountedVaultStoreError.vaultNotFound(vault.id)
        }

        let resolvedURL = try validate(vault, against: payload.vaults, excludingID: vault.id)
        let trimmedName = vault.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let abbreviatedPath = MountedVault.abbreviatePath(resolvedURL, homeDirectory: homeDirectory)

        let updated = MountedVault(
            id: vault.id,
            name: trimmedName,
            path: abbreviatedPath,
            accessMode: vault.accessMode,
            isEnabled: vault.isEnabled,
            includeTeamSkills: vault.includeTeamSkills,
            gitRemoteURL: normalizeOptionalString(vault.gitRemoteURL),
            gitBranch: normalizeOptionalString(vault.gitBranch),
            autoSyncOnLaunch: vault.autoSyncOnLaunch,
            lastSyncedAt: vault.lastSyncedAt,
            lastSyncError: normalizeOptionalString(vault.lastSyncError)
        )

        payload.vaults[existingIndex] = updated
        try save(payload)
        return updated
    }

    @discardableResult
    public func remove(id: String) throws -> MountedVault? {
        var payload = try loadStrict()
        guard let existingIndex = payload.vaults.firstIndex(where: { $0.id == id }) else {
            return nil
        }
        let removed = payload.vaults.remove(at: existingIndex)
        try save(payload)
        return removed
    }

    // MARK: - Validation & ID Generation

    /// Validates a candidate `MountedVault` and returns its resolved file URL.
    @discardableResult
    public func validate(
        _ vault: MountedVault,
        against existingVaults: [MountedVault]? = nil,
        excludingID: String? = nil
    ) throws -> URL {
        let trimmedName = vault.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else {
            throw MountedVaultStoreError.emptyName
        }

        let trimmedPath = vault.path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPath.isEmpty else {
            throw MountedVaultStoreError.emptyPath
        }

        // Reject `/` or `~` directly before and after resolution.
        if trimmedPath == "/" || trimmedPath == "~" || trimmedPath == "~/" {
            throw MountedVaultStoreError.forbiddenSystemRoot(trimmedPath)
        }

        let resolvedURL = vault.resolvedURL(homeDirectory: homeDirectory)
        let candidateCanonical = Self.canonicalComparisonPath(for: resolvedURL)
        let homeCanonical = Self.canonicalComparisonPath(for: homeDirectory)
        let homeStandardized = Self.stripTrailingSlash(homeDirectory.standardizedFileURL.path)
        let candidateStandardized = Self.stripTrailingSlash(resolvedURL.standardizedFileURL.path)

        if candidateCanonical == "/" || candidateStandardized == "/" {
            throw MountedVaultStoreError.forbiddenSystemRoot("/")
        }
        if candidateCanonical == homeCanonical || candidateStandardized == homeStandardized {
            throw MountedVaultStoreError.forbiddenSystemRoot("~")
        }

        let primaryCanonical = Self.canonicalComparisonPath(for: primaryVaultURL)
        let primaryStandardized = Self.stripTrailingSlash(primaryVaultURL.standardizedFileURL.path)
        if candidateCanonical == primaryCanonical || candidateStandardized == primaryStandardized {
            throw MountedVaultStoreError.cannotMountPrimaryVault
        }

        let peers = existingVaults ?? load().vaults
        for existing in peers {
            if let excludingID, existing.id == excludingID { continue }
            let existingURL = existing.resolvedURL(homeDirectory: homeDirectory)
            let existingCanonical = Self.canonicalComparisonPath(for: existingURL)
            let existingStandardized = Self.stripTrailingSlash(existingURL.standardizedFileURL.path)
            if candidateCanonical == existingCanonical || candidateStandardized == existingStandardized {
                throw MountedVaultStoreError.duplicatePath(existing.name)
            }
        }

        return resolvedURL
    }

    /// Generates a unique, readable slug ID (`team-engineering`, `team-engineering-2`, …)
    /// that never collides with existing IDs or `"primary"`.
    public static func uniqueID(
        forName name: String,
        existingIDs: Set<String>
    ) -> String {
        uniqueID(startingFrom: MountedVault.slugifyName(name), existingIDs: existingIDs)
    }

    public static func uniqueID(
        startingFrom baseSlug: String,
        existingIDs: Set<String>
    ) -> String {
        let cleanBase = MountedVault.slugifyName(baseSlug)
        let reserved = existingIDs.union([PromptItem.primaryVaultID])
        if !reserved.contains(cleanBase) {
            return cleanBase
        }
        var suffix = 2
        while true {
            let candidate = "\(cleanBase)-\(suffix)"
            if !reserved.contains(candidate) {
                return candidate
            }
            suffix += 1
        }
    }

    // MARK: - Private Helpers

    private func normalizeOptionalString(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        return trimmed
    }

    private static func stripTrailingSlash(_ path: String) -> String {
        var copy = path
        while copy.count > 1 && copy.hasSuffix("/") {
            copy.removeLast()
        }
        return copy
    }

    /// Resolves symlinks on the longest existing ancestor so paths inside `/var` vs `/private/var`
    /// compare identically even before a target directory is created on disk.
    private static func canonicalComparisonPath(for url: URL) -> String {
        let fm = FileManager.default
        let standardized = url.standardizedFileURL
        if fm.fileExists(atPath: standardized.path) {
            return stripTrailingSlash(standardized.resolvingSymlinksInPath().standardizedFileURL.path)
        }

        var cursor = standardized
        var missingTail: [String] = []
        while cursor.path != "/" && !fm.fileExists(atPath: cursor.path) {
            missingTail.append(cursor.lastPathComponent)
            let parent = cursor.deletingLastPathComponent()
            if parent.path == cursor.path { break }
            cursor = parent
        }

        var resolvedBase = cursor.resolvingSymlinksInPath().standardizedFileURL
        for component in missingTail.reversed() {
            resolvedBase.appendPathComponent(component)
        }
        return stripTrailingSlash(resolvedBase.standardizedFileURL.path)
    }
}
