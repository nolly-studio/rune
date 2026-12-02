import Foundation
import CryptoKit

public enum SkillLockStoreError: LocalizedError, Equatable, Sendable {
    case invalidLockfileJSON(URL)

    public var errorDescription: String? {
        switch self {
        case .invalidLockfileJSON(let url):
            return "Could not read \(url.path) as a JSON object. No lockfile changes were written."
        }
    }
}

/// Losslessly reads and updates `~/.agents/.skill-lock.json` while preserving unknown top-level keys
/// and per-entry fields written by `npx skills` or other tools.
public struct SkillLockStore: Sendable {
    public let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    public var lockFileURL: URL {
        homeDirectory.appendingPathComponent(".agents/.skill-lock.json", isDirectory: false)
    }

    public func loadLockFile() -> SkillLockFile {
        guard let data = try? Data(contentsOf: lockFileURL),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return SkillLockFile()
        }

        let version = (root["version"] as? Int) ?? 1
        let lastSelectedAgents = root["lastSelectedAgents"] as? [String]
        let rawSkills = (root["skills"] as? [String: Any]) ?? [:]

        var skills: [String: SkillLockEntry] = [:]
        for (slug, value) in rawSkills {
            guard let dict = value as? [String: Any] else { continue }
            guard let source = dict["source"] as? String else { continue }
            let sourceType = (dict["sourceType"] as? String) ?? "github"
            let sourceUrl = dict["sourceUrl"] as? String
            let skillPath = dict["skillPath"] as? String
            let computedHash = dict["computedHash"] as? String
            let skillFolderHash = dict["skillFolderHash"] as? String
            let installedAt = (dict["installedAt"] as? String) ?? ""
            let updatedAt = (dict["updatedAt"] as? String) ?? installedAt

            skills[slug] = SkillLockEntry(
                source: source,
                sourceType: sourceType,
                sourceUrl: sourceUrl,
                skillPath: skillPath,
                computedHash: computedHash,
                skillFolderHash: skillFolderHash,
                installedAt: installedAt,
                updatedAt: updatedAt
            )
        }

        return SkillLockFile(
            version: version,
            skills: skills,
            lastSelectedAgents: lastSelectedAgents
        )
    }

    public func entry(forSlug slug: String) -> SkillLockEntry? {
        loadLockFile().skills[slug]
    }

    /// Upserts a skill lock entry while preserving every unknown top-level key and untouched skill entry.
    public func upsertEntry(
        _ entry: SkillLockEntry,
        forSlug slug: String,
        lastSelectedAgents: [String]? = nil
    ) throws {
        var root = try readMutableRootObject()

        if root["version"] == nil {
            root["version"] = 1
        }

        var skillsDict = (root["skills"] as? [String: Any]) ?? [:]
        var entryDict = (skillsDict[slug] as? [String: Any]) ?? [:]

        entryDict["source"] = entry.source
        entryDict["sourceType"] = entry.sourceType
        if let sourceUrl = entry.sourceUrl {
            entryDict["sourceUrl"] = sourceUrl
        }
        if let skillPath = entry.skillPath {
            entryDict["skillPath"] = skillPath
        }
        if let computedHash = entry.computedHash {
            entryDict["computedHash"] = computedHash
        }
        if let skillFolderHash = entry.skillFolderHash {
            entryDict["skillFolderHash"] = skillFolderHash
        }
        entryDict["installedAt"] = entry.installedAt
        entryDict["updatedAt"] = entry.updatedAt

        skillsDict[slug] = entryDict
        root["skills"] = skillsDict

        if let lastSelectedAgents {
            root["lastSelectedAgents"] = lastSelectedAgents
        }

        try writeRootObject(root)
    }

    /// Removes a skill entry from the lockfile if present, preserving all other keys and skills.
    public func removeEntry(forSlug slug: String) throws {
        let fm = FileManager.default
        guard fm.fileExists(atPath: lockFileURL.path) else { return }

        var root = try readMutableRootObject()
        guard var skillsDict = root["skills"] as? [String: Any],
              skillsDict[slug] != nil else {
            return
        }

        skillsDict.removeValue(forKey: slug)
        root["skills"] = skillsDict
        try writeRootObject(root)
    }

    /// Computes a deterministic SHA-256 hex digest over sorted `(relativePath, bytes)` pairs.
    public static func computeContentHash(files: [String: Data]) -> String {
        var hasher = SHA256()
        for path in files.keys.sorted() {
            guard let data = files[path] else { continue }
            hasher.update(data: Data(path.utf8))
            hasher.update(data: Data([0]))
            let lengthMarker = "\(data.count)\n"
            hasher.update(data: Data(lengthMarker.utf8))
            hasher.update(data: data)
            hasher.update(data: Data([0]))
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Computes a deterministic SHA-256 hex digest for all non-hidden files inside a skill folder.
    public static func computeDirectoryHash(at directoryURL: URL) -> String? {
        let fm = FileManager.default
        let resolvedDir = directoryURL.resolvingSymlinksInPath().standardizedFileURL
        guard let enumerator = fm.enumerator(
            at: resolvedDir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]
        ) else {
            return nil
        }

        let basePath = resolvedDir.path.hasSuffix("/") ? resolvedDir.path : resolvedDir.path + "/"
        var files: [String: Data] = [:]

        for case let fileURL as URL in enumerator {
            guard (try? fileURL.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else {
                continue
            }
            let fullPath = fileURL.resolvingSymlinksInPath().standardizedFileURL.path
            guard fullPath.hasPrefix(basePath) else { continue }
            let relativePath = String(fullPath.dropFirst(basePath.count))
            guard !relativePath.isEmpty, let data = try? Data(contentsOf: fileURL) else { continue }
            files[relativePath] = data
        }

        guard !files.isEmpty else { return nil }
        return computeContentHash(files: files)
    }

    public static func iso8601Timestamp(_ date: Date = Date()) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    // MARK: - Private JSON Helpers

    private func readMutableRootObject() throws -> [String: Any] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: lockFileURL.path) else {
            return ["version": 1, "skills": [String: Any]()]
        }
        let existingData = try Data(contentsOf: lockFileURL)
        guard !existingData.isEmpty else {
            return ["version": 1, "skills": [String: Any]()]
        }
        guard let parsed = try JSONSerialization.jsonObject(with: existingData) as? [String: Any] else {
            throw SkillLockStoreError.invalidLockfileJSON(lockFileURL)
        }
        return parsed
    }

    private func writeRootObject(_ root: [String: Any]) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: lockFileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var data = try JSONSerialization.data(
            withJSONObject: root,
            options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        )
        data.append(Data("\n".utf8))
        try data.write(to: lockFileURL, options: .atomic)
    }
}
