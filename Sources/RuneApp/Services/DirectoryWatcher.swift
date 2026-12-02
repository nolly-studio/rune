import Foundation
import CoreServices
import RuneCore

struct WatchChangeScope: OptionSet, Equatable, Sendable {
    let rawValue: Int

    static let vault = WatchChangeScope(rawValue: 1 << 0)
    static let skills = WatchChangeScope(rawValue: 1 << 1)
    static let mcp = WatchChangeScope(rawValue: 1 << 2)
    static let mountedVaults = WatchChangeScope(rawValue: 1 << 3)

    static let both: WatchChangeScope = [.vault, .skills]
    static let all: WatchChangeScope = [.vault, .skills, .mcp, .mountedVaults]

    func merged(with other: WatchChangeScope) -> WatchChangeScope {
        union(other)
    }
}

/// Live macOS FSEvents watcher for the active prompt vault, mounted vaults, skill directories,
/// and the 5 MCP harness config files (+ `~/.agents/mcp-stash.json`).
/// Ignores internal Rune metadata paths (`/.rune/`, `.bak-rune`, `/.git/`) and debounces bursts by 300ms.
@MainActor
final class DirectoryWatcher {
    private let eventQueue = DispatchQueue(label: "com.rune.directory-watcher", qos: .utility)
    private let streamBox = StreamBox()
    private let debounceTaskBox = DebounceTaskBox()

    private var pendingScope: WatchChangeScope?
    private var lastVaultURL: URL?
    private var lastSkillStore: SkillStore?
    private var lastMCPStore: MCPConfigStore?
    private var lastMountedVaultURLs: [URL] = []
    private var shouldSuppress: @MainActor () -> Bool = { false }
    private var onChange: (@MainActor (WatchChangeScope) -> Void)?

    private(set) var isRunning: Bool = false

    init() {}

    deinit {
        debounceTaskBox.cancel()
        streamBox.stop()
    }

    func start(
        vaultURL: URL,
        skillStore: SkillStore = SkillStore(),
        mcpStore: MCPConfigStore = MCPConfigStore(),
        mountedVaultURLs: [URL] = [],
        shouldSuppress: @escaping @MainActor () -> Bool = { false },
        onChange: @escaping @MainActor (WatchChangeScope) -> Void
    ) {
        stop()

        self.lastVaultURL = vaultURL
        self.lastSkillStore = skillStore
        self.lastMCPStore = mcpStore
        self.lastMountedVaultURLs = mountedVaultURLs
        self.shouldSuppress = shouldSuppress
        self.onChange = onChange

        let matcher = WatchPathMatcher(
            vaultURL: vaultURL,
            skillStore: skillStore,
            mcpStore: mcpStore,
            mountedVaultURLs: mountedVaultURLs
        )
        let watchPaths = Self.resolveWatchedDirectories(
            vaultURL: vaultURL,
            skillStore: skillStore,
            mcpStore: mcpStore,
            mountedVaultURLs: mountedVaultURLs
        )
        guard !watchPaths.isEmpty else {
            isRunning = false
            return
        }

        let relay = FSEventRelay { [weak self] batch in
            let scope: WatchChangeScope?
            if batch.hadDroppedEvents || batch.hadRootChangeOrUnmount {
                scope = matcher.scope(for: batch.paths) ?? .all
            } else {
                scope = matcher.scope(for: batch.paths)
            }
            let needsRebind = batch.hadRootChangeOrUnmount
            guard scope != nil || needsRebind else { return }
            Task { @MainActor [weak self] in
                if let scope {
                    self?.receiveChange(scope, rebindAfterReload: needsRebind)
                } else if needsRebind {
                    self?.rebindStream()
                }
            }
        }

        let flags = FSEventStreamCreateFlags(
            kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer
        )

        let createdStream: FSEventStreamRef? = withExtendedLifetime(relay) {
            var context = FSEventStreamContext(
                version: 0,
                info: Unmanaged.passUnretained(relay).toOpaque(),
                retain: retainFSEventRelay,
                release: releaseFSEventRelay,
                copyDescription: nil
            )

            return FSEventStreamCreate(
                kCFAllocatorDefault,
                fsEventsCallback,
                &context,
                watchPaths as CFArray,
                FSEventStreamEventId(kFSEventStreamEventIdSinceNow),
                0.15,
                flags
            )
        }

        guard let stream = createdStream else {
            isRunning = false
            return
        }

        FSEventStreamSetDispatchQueue(stream, eventQueue)
        streamBox.replace(with: stream)

        if FSEventStreamStart(stream) {
            isRunning = true
        } else {
            streamBox.stop()
            isRunning = false
        }
    }

    func stop() {
        debounceTaskBox.cancel()
        streamBox.stop()
        pendingScope = nil
        pendingRebind = false
        onChange = nil
        shouldSuppress = { false }
        isRunning = false
    }

    // MARK: - Event Debouncing

    private var pendingRebind = false

    private func receiveChange(_ scope: WatchChangeScope, rebindAfterReload: Bool = false) {
        guard isRunning else { return }
        if rebindAfterReload {
            pendingRebind = true
        }
        guard !shouldSuppress() else { return }

        if let current = pendingScope {
            pendingScope = current.merged(with: scope)
        } else {
            pendingScope = scope
        }

        let task = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self, self.isRunning else { return }
            let shouldRebind = self.pendingRebind
            self.pendingRebind = false
            guard !self.shouldSuppress() else {
                self.pendingScope = nil
                return
            }
            guard let resolvedScope = self.pendingScope else { return }
            self.pendingScope = nil
            self.onChange?(resolvedScope)
            if shouldRebind {
                self.rebindStream()
            }
        }
        debounceTaskBox.replace(with: task)
    }

    private func rebindStream() {
        guard isRunning,
              let vaultURL = lastVaultURL,
              let skillStore = lastSkillStore,
              let onChange else { return }
        let mcpStore = lastMCPStore ?? MCPConfigStore(homeDirectory: skillStore.homeDirectory)
        let mountedURLs = lastMountedVaultURLs
        let suppress = shouldSuppress
        start(
            vaultURL: vaultURL,
            skillStore: skillStore,
            mcpStore: mcpStore,
            mountedVaultURLs: mountedURLs,
            shouldSuppress: suppress,
            onChange: onChange
        )
    }

    // MARK: - Watched Directory Resolution

    private static func resolveWatchedDirectories(
        vaultURL: URL,
        skillStore: SkillStore,
        mcpStore: MCPConfigStore,
        mountedVaultURLs: [URL]
    ) -> [String] {
        let fm = FileManager.default
        let homePath = normalizedPath(skillStore.homeDirectory)

        var rawCandidates: [URL] = [
            vaultURL,
            skillStore.canonicalSkillsDirectory,
            skillStore.claudeSettingsURL.deletingLastPathComponent(),
            mcpStore.stashFileURL.deletingLastPathComponent()
        ]
        for runtime in AgentRuntime.allCases {
            rawCandidates.append(skillStore.runtimeSkillsDirectory(for: runtime))
        }
        for mountedURL in mountedVaultURLs {
            rawCandidates.append(mountedURL)
        }

        // Watch MCP harness config parent directories (skipping `~` itself; for `~/.claude.json` watch the file directly).
        var directFileWatches: [String] = []
        for harness in MCPHarness.allCases {
            let configURL = mcpStore.configFileURL(for: harness)
            let parentURL = configURL.deletingLastPathComponent()
            let parentPath = normalizedPath(parentURL)
            if parentPath == homePath {
                directFileWatches.append(normalizedPath(configURL))
            } else {
                rawCandidates.append(parentURL)
            }
        }

        // macOS FSEvents natively accepts paths that do not exist yet and delivers events as soon as they are created.
        // We register every target directory directly (plus any existing non-home parent for immediate leaf creation)
        // so newly created skill folders (~/.agents/skills, ~/.codex/skills, etc.) are picked up without restarting Rune.
        var watchedDirs = Set<String>()
        for candidate in rawCandidates {
            let candidatePath = normalizedPath(candidate)
            if candidatePath != homePath, candidatePath != "/" {
                watchedDirs.insert(candidatePath)
            }
            if !isExistingDirectory(candidate, fm: fm) {
                let parent = candidate.deletingLastPathComponent()
                let parentPath = normalizedPath(parent)
                if parentPath != homePath, parentPath != "/", isExistingDirectory(parent, fm: fm) {
                    watchedDirs.insert(parentPath)
                }
            }
        }
        for filePath in directFileWatches where filePath != homePath && filePath != "/" {
            watchedDirs.insert(filePath)
        }

        // Remove redundant child paths already covered by a watched ancestor directory
        let sorted = watchedDirs.sorted { $0.count < $1.count }
        var deduplicated: [String] = []
        for path in sorted {
            let coveredByAncestor = deduplicated.contains { ancestor in
                path == ancestor || path.hasPrefix(ancestor + "/")
            }
            if !coveredByAncestor {
                deduplicated.append(path)
            }
        }
        return deduplicated
    }

    private static func isExistingDirectory(_ url: URL, fm: FileManager) -> Bool {
        var isDir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &isDir) && isDir.boolValue
    }

    private static func normalizedPath(_ url: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        if path.count > 1 && path.hasSuffix("/") {
            return String(path.dropLast())
        }
        return path
    }
}

// MARK: - Path Filtering & Classification

private struct WatchPathMatcher: Sendable {
    let vaultRoot: String
    let mountedVaultRoots: [String]
    let skillDirectories: [String]
    let claudeSettingsPath: String
    let mcpExactFilePaths: Set<String>
    let mcpAllowedFileNames: Set<String>
    let claudeAppSupportRoot: String

    init(
        vaultURL: URL,
        skillStore: SkillStore,
        mcpStore: MCPConfigStore,
        mountedVaultURLs: [URL]
    ) {
        self.vaultRoot = Self.normalize(vaultURL)
        self.mountedVaultRoots = mountedVaultURLs.map { Self.normalize($0) }
        var dirs: [String] = [Self.normalize(skillStore.canonicalSkillsDirectory)]
        for runtime in AgentRuntime.allCases {
            dirs.append(Self.normalize(skillStore.runtimeSkillsDirectory(for: runtime)))
        }
        self.skillDirectories = dirs
        self.claudeSettingsPath = Self.normalize(skillStore.claudeSettingsURL)

        var mcpPaths = Set<String>()
        var mcpNames = Set<String>()
        let watchedMCPURLs = MCPHarness.allCases.map { mcpStore.configFileURL(for: $0) } + [mcpStore.stashFileURL]
        for url in watchedMCPURLs {
            let standardized = Self.stripTrailingSlash(url.standardizedFileURL.path)
            let resolved = Self.normalize(url)
            mcpPaths.insert(standardized)
            mcpPaths.insert(resolved)
            mcpNames.insert(url.lastPathComponent)
            mcpNames.insert(URL(fileURLWithPath: resolved).lastPathComponent)
        }
        self.mcpExactFilePaths = mcpPaths
        self.mcpAllowedFileNames = mcpNames
        self.claudeAppSupportRoot = Self.normalize(
            mcpStore.configFileURL(for: .claudeDesktop).deletingLastPathComponent()
        )
    }

    func scope(for rawPaths: [String]) -> WatchChangeScope? {
        var result: WatchChangeScope = []

        for raw in rawPaths {
            // Fast-path filter high-volume runtime logs, caches, and Git internals before symlink resolution syscalls.
            if raw.contains("/.claude/projects/")
                || raw.contains("/.claude/debug/")
                || raw.contains("/.claude/todos/")
                || raw.contains("/.claude/file-history/")
                || raw.contains("/.claude/shell-snapshots/")
                || raw.contains("/.git/")
                || raw.hasSuffix("/.git")
                || raw.hasSuffix("/.DS_Store")
                || raw.hasSuffix(".icloud") {
                continue
            }

            // Fast-path filter high-volume Chromium/Electron cache writes inside ~/Library/Application Support/Claude
            if raw.hasPrefix(claudeAppSupportRoot + "/") {
                let lastComponent = (raw as NSString).lastPathComponent
                guard mcpAllowedFileNames.contains(lastComponent) else { continue }
            }

            let rawStandardized = Self.stripTrailingSlash(URL(fileURLWithPath: raw).standardizedFileURL.path)
            if mcpExactFilePaths.contains(rawStandardized) {
                result.insert(.mcp)
                continue
            }

            let path = Self.normalize(URL(fileURLWithPath: raw))
            guard !Self.shouldIgnore(path) else { continue }

            if mcpExactFilePaths.contains(path) {
                result.insert(.mcp)
                continue
            }

            if path == vaultRoot || path.hasPrefix(vaultRoot + "/") {
                result.insert(.vault)
                continue
            }

            if mountedVaultRoots.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                result.insert(.mountedVaults)
                continue
            }

            if path == claudeSettingsPath || skillDirectories.contains(where: { path == $0 || path.hasPrefix($0 + "/") }) {
                result.insert(.skills)
            }
        }

        return result.isEmpty ? nil : result
    }

    private static func shouldIgnore(_ path: String) -> Bool {
        if path.contains("/.rune/") || path.hasSuffix("/.rune") {
            return true
        }
        if path.contains("/.git/") || path.hasSuffix("/.git") {
            return true
        }
        if path.contains(".bak-rune") {
            return true
        }
        if path.contains("/.rune-rename-") {
            return true
        }
        if path.hasSuffix("/.DS_Store") {
            return true
        }
        return false
    }

    private static func stripTrailingSlash(_ path: String) -> String {
        if path.count > 1 && path.hasSuffix("/") {
            return String(path.dropLast())
        }
        return path
    }

    private static func normalize(_ url: URL) -> String {
        stripTrailingSlash(url.resolvingSymlinksInPath().standardizedFileURL.path)
    }
}

// MARK: - C Callback & Thread-Safe Boxes

private struct FSEventBatch: Sendable {
    let paths: [String]
    let hadRootChangeOrUnmount: Bool
    let hadDroppedEvents: Bool
}

private final class FSEventRelay: Sendable {
    let onBatch: @Sendable (FSEventBatch) -> Void

    init(onBatch: @escaping @Sendable (FSEventBatch) -> Void) {
        self.onBatch = onBatch
    }
}

// File-scope on purpose: closures written inside DirectoryWatcher inherit its main-actor isolation,
// and FSEvents releases a stopped stream on its own queue, which traps at runtime.
private func retainFSEventRelay(_ info: UnsafeRawPointer?) -> UnsafeRawPointer? {
    guard let info else { return nil }
    _ = Unmanaged<FSEventRelay>.fromOpaque(info).retain()
    return info
}

private func releaseFSEventRelay(_ info: UnsafeRawPointer?) {
    guard let info else { return }
    Unmanaged<FSEventRelay>.fromOpaque(info).release()
}

private let fsEventsCallback: FSEventStreamCallback = { _, clientCallBackInfo, numEvents, eventPaths, eventFlags, _ in
    guard let info = clientCallBackInfo, numEvents > 0 else { return }
    let relay = Unmanaged<FSEventRelay>.fromOpaque(info).takeUnretainedValue()
    let cPaths = eventPaths.assumingMemoryBound(to: UnsafePointer<CChar>.self)
    var paths: [String] = []
    paths.reserveCapacity(numEvents)
    var hadRootChangeOrUnmount = false
    var hadDroppedEvents = false

    let rootOrMountMask = FSEventStreamEventFlags(
        kFSEventStreamEventFlagRootChanged
            | kFSEventStreamEventFlagUnmount
            | kFSEventStreamEventFlagMount
    )
    let droppedMask = FSEventStreamEventFlags(
        kFSEventStreamEventFlagMustScanSubDirs
            | kFSEventStreamEventFlagUserDropped
            | kFSEventStreamEventFlagKernelDropped
    )

    for idx in 0..<numEvents {
        paths.append(String(cString: cPaths[idx]))
        let flag = eventFlags[idx]
        if (flag & rootOrMountMask) != 0 {
            hadRootChangeOrUnmount = true
        }
        if (flag & droppedMask) != 0 {
            hadDroppedEvents = true
        }
    }
    relay.onBatch(FSEventBatch(
        paths: paths,
        hadRootChangeOrUnmount: hadRootChangeOrUnmount,
        hadDroppedEvents: hadDroppedEvents
    ))
}

private final class StreamBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stream: FSEventStreamRef?

    func replace(with newStream: FSEventStreamRef?) {
        lock.lock()
        let previous = stream
        stream = newStream
        lock.unlock()

        if let previous {
            FSEventStreamStop(previous)
            FSEventStreamInvalidate(previous)
            FSEventStreamRelease(previous)
        }
    }

    func stop() {
        replace(with: nil)
    }

    deinit {
        stop()
    }
}

private final class DebounceTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Task<Void, Never>?

    func replace(with newTask: Task<Void, Never>?) {
        lock.lock()
        let previous = task
        task = newTask
        lock.unlock()

        previous?.cancel()
    }

    func cancel() {
        replace(with: nil)
    }

    deinit {
        cancel()
    }
}
