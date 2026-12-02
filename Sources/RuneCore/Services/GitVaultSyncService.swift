import Foundation
#if os(macOS)
import Darwin
import os
#endif

public struct GitRepoInfo: Equatable, Sendable {
    public let isGitRepository: Bool
    public let branch: String?
    public let remoteURL: String?
    public let isDirty: Bool
    public let headShortSHA: String?
    public let headCommitDate: Date?

    public init(
        isGitRepository: Bool,
        branch: String? = nil,
        remoteURL: String? = nil,
        isDirty: Bool = false,
        headShortSHA: String? = nil,
        headCommitDate: Date? = nil
    ) {
        self.isGitRepository = isGitRepository
        self.branch = branch
        self.remoteURL = remoteURL
        self.isDirty = isDirty
        self.headShortSHA = headShortSHA
        self.headCommitDate = headCommitDate
    }

    public static let nonGit = GitRepoInfo(isGitRepository: false)
}

public enum GitSyncResult: Equatable, Sendable {
    case updated(commitsPulled: Int)
    case alreadyUpToDate
    case dirtyWorkingTree
    case divergedBranch
    case authFailed(String)
    case networkError(String)
    case missingOnDisk
    case localOnly
    case unsupportedPlatform

    public var vaultSyncState: VaultSyncState {
        switch self {
        case .updated, .alreadyUpToDate:
            return .upToDate
        case .dirtyWorkingTree:
            return .dirtyLocal
        case .divergedBranch:
            return .diverged
        case .missingOnDisk:
            return .missingOnDisk
        case .localOnly:
            return .localOnly
        case .authFailed, .networkError, .unsupportedPlatform:
            return .error
        }
    }

    public var errorMessage: String? {
        switch self {
        case .updated, .alreadyUpToDate, .localOnly:
            return nil
        case .dirtyWorkingTree:
            return "Working tree has uncommitted changes. Commit or stash them before syncing."
        case .divergedBranch:
            return "Local branch has diverged from remote and cannot fast-forward safely."
        case .authFailed(let detail):
            return detail.isEmpty ? "Git authentication failed in non-interactive mode." : detail
        case .networkError(let detail):
            return detail.isEmpty ? "Could not reach the Git remote." : detail
        case .missingOnDisk:
            return "Vault folder was not found on this Mac."
        case .unsupportedPlatform:
            return "Git vault syncing is only available on macOS."
        }
    }
}

public enum GitVaultSyncError: LocalizedError, Equatable, Sendable {
    case unsupportedPlatform
    case gitNotAvailable
    case invalidRemoteURL(String)
    case invalidBranchName(String)
    case destinationAlreadyExists(URL)
    case authFailed(String)
    case networkError(String)
    case timedOut(seconds: TimeInterval)
    case commandFailed(status: Int32, message: String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedPlatform:
            return "Git vault operations are only supported on macOS."
        case .gitNotAvailable:
            return "Git (/usr/bin/git) is not available on this Mac."
        case .invalidRemoteURL(let raw):
            return "“\(raw)” is not an allowed Git remote URL. Use https://, http://, ssh://, git@host:path, or file://."
        case .invalidBranchName(let raw):
            return "“\(raw)” is not a valid Git branch name."
        case .destinationAlreadyExists(let url):
            return "Destination folder “\(url.lastPathComponent)” already exists and is not empty."
        case .authFailed(let detail):
            return "Git authentication failed: \(detail)"
        case .networkError(let detail):
            return "Git network error: \(detail)"
        case .timedOut(let seconds):
            return "Git operation timed out after \(Int(seconds)) seconds."
        case .commandFailed(_, let message):
            return message.isEmpty ? "Git command failed." : message
        }
    }
}

/// Safe, non-interactive `/usr/bin/git` service for inspecting, cloning, and fast-forward syncing
/// secondary / team Git vaults. Never prompts on stdin, never runs destructive resets or merges.
public struct GitVaultSyncService: Sendable {
    public static let defaultTimeoutSeconds: TimeInterval = 30.0
    public static let defaultGitPath = "/usr/bin/git"

    public let timeoutSeconds: TimeInterval
    public let gitExecutablePath: String

    public init(
        timeoutSeconds: TimeInterval = GitVaultSyncService.defaultTimeoutSeconds,
        gitExecutablePath: String = GitVaultSyncService.defaultGitPath
    ) {
        self.timeoutSeconds = max(1.0, timeoutSeconds)
        self.gitExecutablePath = gitExecutablePath
    }

    // MARK: - Strict Validation (Cross-Platform)

    /// Validates a Git remote URL against an explicit allowlist of schemes and rejects option injection.
    /// Allowed formats: `https://`, `http://`, `ssh://`, `git@<host>:<path>`, or `file://`.
    @discardableResult
    public static func validateRemoteURL(_ rawURL: String) throws -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw GitVaultSyncError.invalidRemoteURL(rawURL)
        }

        // Reject leading hyphen (git option injection such as `--upload-pack=...` or `-u`)
        if trimmed.hasPrefix("-") {
            throw GitVaultSyncError.invalidRemoteURL(rawURL)
        }

        // Reject any ASCII control characters (NUL, newlines, tabs, etc.)
        if trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) {
            throw GitVaultSyncError.invalidRemoteURL(rawURL)
        }

        let lowered = trimmed.lowercased()

        // 1. Standard URL schemes: https://, http://, ssh://
        if lowered.hasPrefix("https://") || lowered.hasPrefix("http://") || lowered.hasPrefix("ssh://") {
            if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
                throw GitVaultSyncError.invalidRemoteURL(rawURL)
            }
            guard let components = URLComponents(string: trimmed),
                  let host = components.host,
                  !host.isEmpty,
                  !host.hasPrefix("-") else {
                throw GitVaultSyncError.invalidRemoteURL(rawURL)
            }
            let path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !path.isEmpty else {
                throw GitVaultSyncError.invalidRemoteURL(rawURL)
            }
            return trimmed
        }

        // 2. Local file:// URL (primarily for offline tests & local bare repositories)
        if lowered.hasPrefix("file://") {
            let afterScheme = String(trimmed.dropFirst("file://".count))
            guard !afterScheme.isEmpty, afterScheme.hasPrefix("/") else {
                throw GitVaultSyncError.invalidRemoteURL(rawURL)
            }
            return trimmed
        }

        // 3. SCP-style SSH syntax: git@<host>:<path>
        if trimmed.hasPrefix("git@") {
            if trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) != nil {
                throw GitVaultSyncError.invalidRemoteURL(rawURL)
            }
            let remainder = String(trimmed.dropFirst("git@".count))
            guard let colonIdx = remainder.firstIndex(of: ":") else {
                throw GitVaultSyncError.invalidRemoteURL(rawURL)
            }
            let host = String(remainder[..<colonIdx])
            let repoPath = String(remainder[remainder.index(after: colonIdx)...])
            let validHostChars = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
            guard !host.isEmpty,
                  !host.hasPrefix("-"),
                  !host.hasPrefix("."),
                  host.unicodeScalars.allSatisfy({ validHostChars.contains($0) }),
                  !repoPath.isEmpty,
                  !repoPath.hasPrefix("-"),
                  !repoPath.hasPrefix("/") else {
                throw GitVaultSyncError.invalidRemoteURL(rawURL)
            }
            return trimmed
        }

        throw GitVaultSyncError.invalidRemoteURL(rawURL)
    }

    /// Validates a Git branch name and rejects option injection (`-` prefix) and malformed refs.
    @discardableResult
    public static func validateBranchName(_ rawBranch: String) throws -> String {
        let trimmed = rawBranch.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("-"),
              !trimmed.hasPrefix("/"),
              !trimmed.hasSuffix("/"),
              !trimmed.hasPrefix("."),
              !trimmed.hasSuffix("."),
              !trimmed.hasSuffix(".lock"),
              !trimmed.contains(".."),
              !trimmed.contains("@{"),
              !trimmed.contains("//"),
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else {
            throw GitVaultSyncError.invalidBranchName(rawBranch)
        }

        let forbidden = CharacterSet(charactersIn: "~^:?*[\\")
        if trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F || forbidden.contains($0) }) {
            throw GitVaultSyncError.invalidBranchName(rawBranch)
        }
        return trimmed
    }

    // MARK: - Inspect Repository

    public func inspectRepository(at url: URL) -> GitRepoInfo {
        #if os(macOS)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return .nonGit
        }

        // Require `.git` directly in this folder (directory or worktree/submodule file)
        // so a plain folder inside a parent git repository isn't misclassified.
        let dotGitURL = url.appendingPathComponent(".git")
        guard fm.fileExists(atPath: dotGitURL.path) else {
            return .nonGit
        }

        let inspectTimeout = min(timeoutSeconds, 10.0)
        guard let inside = try? runGitBlocking(
            arguments: ["rev-parse", "--is-inside-work-tree"],
            currentDirectoryURL: url,
            timeoutSeconds: inspectTimeout
        ), inside.exitCode == 0, inside.stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "true" else {
            return .nonGit
        }

        let branch: String? = {
            if let sym = try? runGitBlocking(
                arguments: ["symbolic-ref", "--short", "-q", "HEAD"],
                currentDirectoryURL: url,
                timeoutSeconds: inspectTimeout
            ), sym.exitCode == 0 {
                let text = sym.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            }
            if let abbrev = try? runGitBlocking(
                arguments: ["rev-parse", "--abbrev-ref", "HEAD"],
                currentDirectoryURL: url,
                timeoutSeconds: inspectTimeout
            ), abbrev.exitCode == 0 {
                let text = abbrev.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty && text != "HEAD" { return text }
            }
            return nil
        }()

        let remoteURL: String? = {
            if let origin = try? runGitBlocking(
                arguments: ["remote", "get-url", "origin"],
                currentDirectoryURL: url,
                timeoutSeconds: inspectTimeout
            ), origin.exitCode == 0 {
                let text = origin.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            }
            if let remotes = try? runGitBlocking(
                arguments: ["remote"],
                currentDirectoryURL: url,
                timeoutSeconds: inspectTimeout
            ), remotes.exitCode == 0 {
                let firstRemote = remotes.stdout
                    .split(whereSeparator: \.isNewline)
                    .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                    .first(where: { !$0.isEmpty })
                if let firstRemote,
                   let remoteOut = try? runGitBlocking(
                    arguments: ["remote", "get-url", "--", firstRemote],
                    currentDirectoryURL: url,
                    timeoutSeconds: inspectTimeout
                   ), remoteOut.exitCode == 0 {
                    let text = remoteOut.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !text.isEmpty { return text }
                }
            }
            return nil
        }()

        let isDirty: Bool = {
            guard let status = try? runGitBlocking(
                arguments: ["status", "--porcelain"],
                currentDirectoryURL: url,
                timeoutSeconds: inspectTimeout
            ), status.exitCode == 0 else {
                return false
            }
            return !status.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }()

        let headShortSHA: String? = {
            guard let sha = try? runGitBlocking(
                arguments: ["rev-parse", "--short", "HEAD"],
                currentDirectoryURL: url,
                timeoutSeconds: inspectTimeout
            ), sha.exitCode == 0 else {
                return nil
            }
            let text = sha.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }()

        let headCommitDate: Date? = {
            guard let dateOut = try? runGitBlocking(
                arguments: ["show", "-s", "--format=%cI", "HEAD"],
                currentDirectoryURL: url,
                timeoutSeconds: inspectTimeout
            ), dateOut.exitCode == 0 else {
                return nil
            }
            let text = dateOut.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let iso = ISO8601DateFormatter()
            iso.formatOptions = [.withInternetDateTime]
            return iso.date(from: text)
        }()

        return GitRepoInfo(
            isGitRepository: true,
            branch: branch,
            remoteURL: remoteURL,
            isDirty: isDirty,
            headShortSHA: headShortSHA,
            headCommitDate: headCommitDate
        )
        #else
        return .nonGit
        #endif
    }

    // MARK: - Clone Repository

    public func cloneRepository(
        remoteURL: String,
        to destinationURL: URL,
        branch: String? = nil
    ) async throws -> GitRepoInfo {
        let validatedURL = try Self.validateRemoteURL(remoteURL)
        let validatedBranch: String?
        if let branch, !branch.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            validatedBranch = try Self.validateBranchName(branch)
        } else {
            validatedBranch = nil
        }

        #if os(macOS)
        let fm = FileManager.default
        if fm.fileExists(atPath: destinationURL.path) {
            let contents = (try? fm.contentsOfDirectory(atPath: destinationURL.path)) ?? []
            if !contents.isEmpty {
                throw GitVaultSyncError.destinationAlreadyExists(destinationURL)
            }
        }

        let parentDir = destinationURL.deletingLastPathComponent()
        try fm.createDirectory(at: parentDir, withIntermediateDirectories: true)

        var args = ["clone"]
        if let validatedBranch {
            args.append(contentsOf: ["--branch", validatedBranch])
        }
        // `--` guarantees neither remoteURL nor destination path can be parsed as git options.
        args.append(contentsOf: ["--", validatedURL, destinationURL.path])

        let result = try await runGitAsync(
            arguments: args,
            currentDirectoryURL: parentDir,
            timeoutSeconds: timeoutSeconds
        )

        if result.exitCode != 0 {
            let detail = Self.conciseErrorMessage(stdout: result.stdout, stderr: result.stderr)
            if Self.isAuthFailure(detail) {
                throw GitVaultSyncError.authFailed(detail)
            }
            if Self.isNetworkFailure(detail) {
                throw GitVaultSyncError.networkError(detail)
            }
            throw GitVaultSyncError.commandFailed(status: result.exitCode, message: detail)
        }

        return inspectRepository(at: destinationURL)
        #else
        _ = validatedURL
        _ = validatedBranch
        throw GitVaultSyncError.unsupportedPlatform
        #endif
    }

    // MARK: - Sync Repository (Fetch + Fast-Forward Pull Only)

    public func syncRepository(at url: URL) async throws -> GitSyncResult {
        #if os(macOS)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return .missingOnDisk
        }

        let dotGitURL = url.appendingPathComponent(".git")
        guard fm.fileExists(atPath: dotGitURL.path) else {
            return .localOnly
        }

        // Verify this repo actually has a configured remote; pure local git repos stay `.localOnly`.
        let remotesResult = try await runGitAsync(
            arguments: ["remote"],
            currentDirectoryURL: url,
            timeoutSeconds: min(timeoutSeconds, 10.0)
        )
        if remotesResult.exitCode != 0 {
            return .localOnly
        }
        let configuredRemotes = remotesResult.stdout
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if configuredRemotes.isEmpty {
            return .localOnly
        }

        // Check working tree cleanliness FIRST before touching anything.
        let statusResult = try await runGitAsync(
            arguments: ["status", "--porcelain"],
            currentDirectoryURL: url,
            timeoutSeconds: min(timeoutSeconds, 10.0)
        )
        if statusResult.exitCode == 0,
           !statusResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .dirtyWorkingTree
        }

        // Snapshot HEAD before syncing so we can count pulled commits accurately.
        let beforeSHAResult = try await runGitAsync(
            arguments: ["rev-parse", "--verify", "HEAD"],
            currentDirectoryURL: url,
            timeoutSeconds: min(timeoutSeconds, 10.0)
        )
        let beforeSHA: String? = beforeSHAResult.exitCode == 0
            ? beforeSHAResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        // Step 1: git fetch --prune
        let fetchResult: GitProcessOutput
        do {
            fetchResult = try await runGitAsync(
                arguments: ["fetch", "--prune"],
                currentDirectoryURL: url,
                timeoutSeconds: timeoutSeconds
            )
        } catch GitVaultSyncError.timedOut(let seconds) {
            return .networkError("Git fetch timed out after \(Int(seconds)) seconds.")
        }

        if fetchResult.exitCode != 0 {
            let detail = Self.conciseErrorMessage(stdout: fetchResult.stdout, stderr: fetchResult.stderr)
            if Self.isAuthFailure(detail) {
                return .authFailed(detail)
            }
            return .networkError(detail)
        }

        // Step 2: git pull --ff-only (never resets or creates merge commits)
        let pullResult: GitProcessOutput
        do {
            pullResult = try await runGitAsync(
                arguments: ["pull", "--ff-only"],
                currentDirectoryURL: url,
                timeoutSeconds: timeoutSeconds
            )
        } catch GitVaultSyncError.timedOut(let seconds) {
            return .networkError("Git pull timed out after \(Int(seconds)) seconds.")
        }

        if pullResult.exitCode != 0 {
            let detail = Self.conciseErrorMessage(stdout: pullResult.stdout, stderr: pullResult.stderr)
            if Self.isDirtyFailure(detail) {
                return .dirtyWorkingTree
            }
            if Self.isDivergedFailure(detail) {
                return .divergedBranch
            }
            if Self.isAuthFailure(detail) {
                return .authFailed(detail)
            }
            return .networkError(detail)
        }

        // Compare HEAD before vs after to report exact commits pulled.
        let afterSHAResult = try await runGitAsync(
            arguments: ["rev-parse", "--verify", "HEAD"],
            currentDirectoryURL: url,
            timeoutSeconds: min(timeoutSeconds, 10.0)
        )
        let afterSHA: String? = afterSHAResult.exitCode == 0
            ? afterSHAResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        if beforeSHA == afterSHA {
            return .alreadyUpToDate
        }

        let commitsPulled: Int
        if let beforeSHA, let afterSHA {
            let countOut = try? await runGitAsync(
                arguments: ["rev-list", "--count", "\(beforeSHA)..\(afterSHA)"],
                currentDirectoryURL: url,
                timeoutSeconds: min(timeoutSeconds, 10.0)
            )
            let parsed = countOut.flatMap { Int($0.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) }
            commitsPulled = max(1, parsed ?? 1)
        } else if afterSHA != nil {
            let countOut = try? await runGitAsync(
                arguments: ["rev-list", "--count", "HEAD"],
                currentDirectoryURL: url,
                timeoutSeconds: min(timeoutSeconds, 10.0)
            )
            let parsed = countOut.flatMap { Int($0.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) }
            commitsPulled = max(1, parsed ?? 1)
        } else {
            commitsPulled = 1
        }

        return .updated(commitsPulled: commitsPulled)
        #else
        return .unsupportedPlatform
        #endif
    }

    /// Synchronous counterpart to `syncRepository(at:)` for CLI / MCP commands running outside an async task.
    /// Executes non-interactive `git fetch --prune` + `git pull --ff-only` with `GIT_TERMINAL_PROMPT=0`.
    public func syncRepositoryBlocking(at url: URL) throws -> GitSyncResult {
        #if os(macOS)
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else {
            return .missingOnDisk
        }

        let dotGitURL = url.appendingPathComponent(".git")
        guard fm.fileExists(atPath: dotGitURL.path) else {
            return .localOnly
        }

        let quickTimeout = min(timeoutSeconds, 10.0)
        let remotesResult = try runGitBlocking(
            arguments: ["remote"],
            currentDirectoryURL: url,
            timeoutSeconds: quickTimeout
        )
        if remotesResult.exitCode != 0 {
            return .localOnly
        }
        let configuredRemotes = remotesResult.stdout
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if configuredRemotes.isEmpty {
            return .localOnly
        }

        let statusResult = try runGitBlocking(
            arguments: ["status", "--porcelain"],
            currentDirectoryURL: url,
            timeoutSeconds: quickTimeout
        )
        if statusResult.exitCode == 0,
           !statusResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .dirtyWorkingTree
        }

        let beforeSHAResult = try runGitBlocking(
            arguments: ["rev-parse", "--verify", "HEAD"],
            currentDirectoryURL: url,
            timeoutSeconds: quickTimeout
        )
        let beforeSHA: String? = beforeSHAResult.exitCode == 0
            ? beforeSHAResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        let fetchResult: GitProcessOutput
        do {
            fetchResult = try runGitBlocking(
                arguments: ["fetch", "--prune"],
                currentDirectoryURL: url,
                timeoutSeconds: timeoutSeconds
            )
        } catch GitVaultSyncError.timedOut(let seconds) {
            return .networkError("Git fetch timed out after \(Int(seconds)) seconds.")
        }

        if fetchResult.exitCode != 0 {
            let detail = Self.conciseErrorMessage(stdout: fetchResult.stdout, stderr: fetchResult.stderr)
            if Self.isAuthFailure(detail) {
                return .authFailed(detail)
            }
            return .networkError(detail)
        }

        let pullResult: GitProcessOutput
        do {
            pullResult = try runGitBlocking(
                arguments: ["pull", "--ff-only"],
                currentDirectoryURL: url,
                timeoutSeconds: timeoutSeconds
            )
        } catch GitVaultSyncError.timedOut(let seconds) {
            return .networkError("Git pull timed out after \(Int(seconds)) seconds.")
        }

        if pullResult.exitCode != 0 {
            let detail = Self.conciseErrorMessage(stdout: pullResult.stdout, stderr: pullResult.stderr)
            if Self.isDirtyFailure(detail) {
                return .dirtyWorkingTree
            }
            if Self.isDivergedFailure(detail) {
                return .divergedBranch
            }
            if Self.isAuthFailure(detail) {
                return .authFailed(detail)
            }
            return .networkError(detail)
        }

        let afterSHAResult = try runGitBlocking(
            arguments: ["rev-parse", "--verify", "HEAD"],
            currentDirectoryURL: url,
            timeoutSeconds: quickTimeout
        )
        let afterSHA: String? = afterSHAResult.exitCode == 0
            ? afterSHAResult.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil

        if beforeSHA == afterSHA {
            return .alreadyUpToDate
        }

        let commitsPulled: Int
        if let beforeSHA, let afterSHA {
            let countOut = try? runGitBlocking(
                arguments: ["rev-list", "--count", "\(beforeSHA)..\(afterSHA)"],
                currentDirectoryURL: url,
                timeoutSeconds: quickTimeout
            )
            let parsed = countOut.flatMap { Int($0.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) }
            commitsPulled = max(1, parsed ?? 1)
        } else if afterSHA != nil {
            let countOut = try? runGitBlocking(
                arguments: ["rev-list", "--count", "HEAD"],
                currentDirectoryURL: url,
                timeoutSeconds: quickTimeout
            )
            let parsed = countOut.flatMap { Int($0.stdout.trimmingCharacters(in: .whitespacesAndNewlines)) }
            commitsPulled = max(1, parsed ?? 1)
        } else {
            commitsPulled = 1
        }

        return .updated(commitsPulled: commitsPulled)
        #else
        return .unsupportedPlatform
        #endif
    }

    // MARK: - Error Classification Helpers

    private static func conciseErrorMessage(stdout: String, stderr: String) -> String {
        let combined = [stderr, stdout]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")

        let lines = combined
            .split(whereSeparator: \.isNewline)
            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        if let fatal = lines.first(where: { $0.lowercased().hasPrefix("fatal:") || $0.lowercased().hasPrefix("error:") }) {
            return fatal
        }
        return lines.prefix(2).joined(separator: " ")
    }

    private static func isAuthFailure(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "authentication failed",
            "permission denied",
            "could not read username",
            "could not read password",
            "terminal prompts disabled",
            "publickey",
            "host key verification failed",
            "access denied",
            "returned error: 401",
            "returned error: 403",
            "invalid username",
            "could not read from remote repository"
        ]
        return markers.contains(where: { lower.contains($0) })
    }

    private static func isNetworkFailure(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "could not resolve host",
            "failed to connect",
            "unable to access",
            "connection refused",
            "connection reset",
            "network is unreachable",
            "timed out",
            "ssl certificate",
            "could not resolve proxy",
            "early eof"
        ]
        return markers.contains(where: { lower.contains($0) })
    }

    private static func isDivergedFailure(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "not possible to fast-forward",
            "cannot fast-forward",
            "non-fast-forward",
            "diverging",
            "divergent branches",
            "have diverged",
            "not currently on a branch",
            "no tracking information"
        ]
        return markers.contains(where: { lower.contains($0) })
    }

    private static func isDirtyFailure(_ text: String) -> Bool {
        let lower = text.lowercased()
        let markers = [
            "would be overwritten",
            "uncommitted changes",
            "local changes"
        ]
        return markers.contains(where: { lower.contains($0) })
    }

    // MARK: - macOS Subprocess Runner

    #if os(macOS)
    private struct GitProcessOutput: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    private final class ProcessControlState: @unchecked Sendable {
        private struct Storage {
            var process: Process?
            var cancelled = false
            var timedOut = false
            var finished = false
        }

        private let lock = OSAllocatedUnfairLock(initialState: Storage())

        func attach(_ process: Process) -> Bool {
            lock.withLock { state in
                if state.cancelled {
                    return false
                }
                state.process = process
                return true
            }
        }

        func cancel() {
            let running: Process? = lock.withLock { state in
                state.cancelled = true
                return state.finished ? nil : state.process
            }
            if let running, running.isRunning {
                running.terminate()
            }
        }

        func markTimedOut() -> Process? {
            lock.withLock { state in
                guard !state.finished else { return nil }
                state.timedOut = true
                return state.process
            }
        }

        func markFinished() -> (cancelled: Bool, timedOut: Bool) {
            lock.withLock { state in
                state.finished = true
                state.process = nil
                return (state.cancelled, state.timedOut)
            }
        }
    }

    private func buildGitEnvironment() -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes"
        env["SSH_BATCH_MODE"] = "yes"
        env["GCM_INTERACTIVE"] = "never"
        env["LC_ALL"] = "C"
        return env
    }

    private func runGitAsync(
        arguments: [String],
        currentDirectoryURL: URL?,
        timeoutSeconds: TimeInterval
    ) async throws -> GitProcessOutput {
        try Task.checkCancellation()
        let control = ProcessControlState()
        let executablePath = gitExecutablePath
        let env = buildGitEnvironment()

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        let output = try Self.executeGitProcess(
                            executablePath: executablePath,
                            arguments: arguments,
                            currentDirectoryURL: currentDirectoryURL,
                            environment: env,
                            timeoutSeconds: timeoutSeconds,
                            control: control
                        )
                        continuation.resume(returning: output)
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            control.cancel()
        }
    }

    private func runGitBlocking(
        arguments: [String],
        currentDirectoryURL: URL?,
        timeoutSeconds: TimeInterval
    ) throws -> GitProcessOutput {
        let control = ProcessControlState()
        return try Self.executeGitProcess(
            executablePath: gitExecutablePath,
            arguments: arguments,
            currentDirectoryURL: currentDirectoryURL,
            environment: buildGitEnvironment(),
            timeoutSeconds: timeoutSeconds,
            control: control
        )
    }

    private static func executeGitProcess(
        executablePath: String,
        arguments: [String],
        currentDirectoryURL: URL?,
        environment: [String: String],
        timeoutSeconds: TimeInterval,
        control: ProcessControlState
    ) throws -> GitProcessOutput {
        guard FileManager.default.isExecutableFile(atPath: executablePath) else {
            throw GitVaultSyncError.gitNotAvailable
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: executablePath)
        process.arguments = arguments
        if let currentDirectoryURL {
            process.currentDirectoryURL = currentDirectoryURL
        }
        process.environment = environment
        process.standardInput = FileHandle.nullDevice

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        guard control.attach(process) else {
            throw CancellationError()
        }

        do {
            try process.run()
        } catch {
            _ = control.markFinished()
            throw GitVaultSyncError.commandFailed(status: -1, message: error.localizedDescription)
        }

        let stdoutBox = OSAllocatedUnfairLock(initialState: Data())
        let stderrBox = OSAllocatedUnfairLock(initialState: Data())
        let drainGroup = DispatchGroup()

        drainGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
            stdoutBox.withLock { $0 = data }
            drainGroup.leave()
        }

        drainGroup.enter()
        DispatchQueue.global(qos: .utility).async {
            let data = stderrPipe.fileHandleForReading.readDataToEndOfFile()
            stderrBox.withLock { $0 = data }
            drainGroup.leave()
        }

        let timeoutWorkItem = DispatchWorkItem {
            if let running = control.markTimedOut(), running.isRunning {
                let pid = running.processIdentifier
                running.terminate()
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1.0) {
                    if running.isRunning && pid > 0 {
                        kill(pid, SIGKILL)
                    }
                }
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + timeoutSeconds,
            execute: timeoutWorkItem
        )

        process.waitUntilExit()
        timeoutWorkItem.cancel()
        drainGroup.wait()

        try? stdoutPipe.fileHandleForReading.close()
        try? stderrPipe.fileHandleForReading.close()

        let finalState = control.markFinished()
        if finalState.timedOut {
            throw GitVaultSyncError.timedOut(seconds: timeoutSeconds)
        }
        if finalState.cancelled {
            throw CancellationError()
        }

        let stdoutData = stdoutBox.withLock { $0 }
        let stderrData = stderrBox.withLock { $0 }
        let stdoutText = String(decoding: stdoutData, as: UTF8.self)
        let stderrText = String(decoding: stderrData, as: UTF8.self)

        return GitProcessOutput(
            exitCode: process.terminationStatus,
            stdout: stdoutText,
            stderr: stderrText
        )
    }
    #endif
}
