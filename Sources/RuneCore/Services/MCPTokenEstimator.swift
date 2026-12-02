import Foundation
#if os(macOS)
import Darwin
#endif

public enum MCPProbeError: LocalizedError, Sendable {
    case emptyCommand
    case executableNotFound(String)
    case launchFailed(String)
    case timedOut(TimeInterval)
    case processExitedEarly(Int32, String)
    case invalidProtocolResponse(String)
    case jsonRPCError(Int, String)
    case unsupportedPlatform

    public var errorDescription: String? {
        switch self {
        case .emptyCommand:
            return "Cannot measure tools: server has no command configured."
        case .executableNotFound(let command):
            return "Could not find executable “\(command)” on PATH."
        case .launchFailed(let message):
            return "Could not start MCP server: \(message)"
        case .timedOut(let seconds):
            return "MCP server did not respond to tools/list within \(Int(seconds.rounded()))s."
        case .processExitedEarly(let code, let stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "MCP server exited before responding (exit code \(code))."
            }
            return "MCP server exited (code \(code)): \(trimmed)"
        case .invalidProtocolResponse(let detail):
            return "MCP server returned an unexpected response: \(detail)"
        case .jsonRPCError(let code, let message):
            return "MCP server returned JSON-RPC error \(code): \(message)"
        case .unsupportedPlatform:
            return "Live stdio MCP measurement is only available on macOS."
        }
    }
}

public struct MCPMetricsCachePayload: Codable, Equatable, Sendable {
    public static let currentVersion = 1
    public var version: Int
    public var metricsByFingerprint: [String: MCPMeasuredMetrics]

    public init(
        version: Int = Self.currentVersion,
        metricsByFingerprint: [String: MCPMeasuredMetrics] = [:]
    ) {
        self.version = version
        self.metricsByFingerprint = metricsByFingerprint
    }
}

/// Estimates startup context token overhead for MCP servers via zero-execution heuristics,
/// with opt-in live stdio JSON-RPC measurement (`initialize` + `tools/list`) cached locally.
public struct MCPTokenEstimator: Sendable {
    public static let defaultHeuristicTokens = 700

    /// Typical startup tool-schema token footprints for widely used MCP servers.
    public static let knownServerHeuristics: [(pattern: String, tokens: Int)] = [
        ("github", 3200),
        ("playwright", 2800),
        ("stripe", 2600),
        ("cloudflare", 2500),
        ("supabase", 2400),
        ("figma", 2200),
        ("linear", 2100),
        ("notion", 1900),
        ("sentry", 1800),
        ("slack", 1600),
        ("puppeteer", 1400),
        ("filesystem", 1100),
        ("rune", 950),
        ("memory", 750),
        ("postgresql", 650),
        ("postgres", 650),
        ("sqlite", 600),
        ("brave-search", 500),
        ("brave", 500),
        ("context7", 500),
        ("sequential-thinking", 450),
        ("fetch", 350)
    ]

    public let homeDirectory: URL

    public init(homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.homeDirectory = homeDirectory
    }

    public var cacheFileURL: URL {
        homeDirectory.appendingPathComponent(".agents/mcp-metrics-cache.json", isDirectory: false)
    }

    // MARK: - Zero-Execution Heuristics

    public static func heuristicTokens(
        name: String,
        command: String? = nil,
        args: [String] = [],
        url: String? = nil
    ) -> Int {
        let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        // 1. Exact or substring match against the server name first
        for entry in knownServerHeuristics {
            if normalizedName == entry.pattern {
                return entry.tokens
            }
        }
        let nameTokens = tokenizeForHeuristic(normalizedName)
        for entry in knownServerHeuristics {
            if nameTokens.contains(entry.pattern) || (entry.pattern.count >= 5 && normalizedName.contains(entry.pattern)) {
                return entry.tokens
            }
        }

        // 2. Inspect command basename, package args, and URL host/path tokens (avoiding false positives
        //    from unrelated parent directory names in filesystem paths).
        var candidateTokens = Set<String>()
        if let command, !command.isEmpty {
            let basename = (command as NSString).lastPathComponent.lowercased()
            if basename == "rune-cli" {
                return 950
            }
            candidateTokens.formUnion(tokenizeForHeuristic(basename))
        }
        for arg in args {
            let trimmed = arg.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !trimmed.isEmpty else { continue }
            // For local filesystem paths, inspect only the filename rather than parent directories
            if trimmed.hasPrefix("/") || trimmed.hasPrefix("./") || trimmed.hasPrefix("../") || trimmed.hasPrefix("~/") {
                let filename = (trimmed as NSString).lastPathComponent
                candidateTokens.formUnion(tokenizeForHeuristic(filename))
            } else {
                candidateTokens.formUnion(tokenizeForHeuristic(trimmed))
            }
        }
        if let url, !url.isEmpty {
            candidateTokens.formUnion(tokenizeForHeuristic(url.lowercased()))
        }

        if !candidateTokens.isEmpty {
            for entry in knownServerHeuristics {
                // Only match "rune" via command/args when explicitly "rune-cli" (handled above) or exact token "rune-mcp"
                if entry.pattern == "rune" { continue }
                if candidateTokens.contains(entry.pattern) {
                    return entry.tokens
                }
            }
        }

        return defaultHeuristicTokens
    }

    private static func tokenizeForHeuristic(_ text: String) -> Set<String> {
        let separators = CharacterSet.alphanumerics.inverted
        let rawParts = text.components(separatedBy: separators).filter { !$0.isEmpty }
        var tokens = Set(rawParts)
        // Also preserve hyphenated compound names (e.g. "brave-search", "sequential-thinking")
        let nonHyphenSeparators = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-")).inverted
        for part in text.components(separatedBy: nonHyphenSeparators) where !part.isEmpty {
            tokens.insert(part)
        }
        return tokens
    }

    // MARK: - Local Metrics Cache

    public func loadCache() -> [String: MCPMeasuredMetrics] {
        guard let data = try? Data(contentsOf: cacheFileURL) else {
            return [:]
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let payload = try? decoder.decode(MCPMetricsCachePayload.self, from: data) else {
            return [:]
        }
        return payload.metricsByFingerprint
    }

    public func cachedMetrics(for fingerprint: String) -> MCPMeasuredMetrics? {
        loadCache()[fingerprint]
    }

    public func saveMetrics(_ metrics: MCPMeasuredMetrics) throws {
        var map = loadCache()
        map[metrics.fingerprint] = metrics
        try writeCache(map)
    }

    public func removeCachedMetrics(for fingerprint: String) throws {
        var map = loadCache()
        guard map.removeValue(forKey: fingerprint) != nil else { return }
        try writeCache(map)
    }

    private func writeCache(_ map: [String: MCPMeasuredMetrics]) throws {
        let fm = FileManager.default
        let dir = cacheFileURL.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)

        let payload = MCPMetricsCachePayload(
            version: MCPMetricsCachePayload.currentVersion,
            metricsByFingerprint: map
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        var data = try encoder.encode(payload)
        data.append(Data("\n".utf8))
        try data.write(to: cacheFileURL, options: .atomic)
    }

    // MARK: - Opt-In Live Stdio Measurement (macOS Only)

    /// Spawns a local stdio MCP server, performs JSON-RPC 2.0 `initialize` + `tools/list`,
    /// counts tools and total tool-schema characters (`chars / 4`), terminates the process cleanly,
    /// and caches the measurement in `~/.agents/mcp-metrics-cache.json`.
    /// Never called automatically on load — strictly opt-in on user action.
    public func measureStdioServer(
        name: String,
        command: String,
        args: [String],
        env: [String: String] = [:],
        cwd: String? = nil,
        timeoutSeconds: TimeInterval = 4.0
    ) async throws -> MCPMeasuredMetrics {
        #if os(macOS)
        let trimmedCommand = command.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCommand.isEmpty else {
            throw MCPProbeError.emptyCommand
        }

        let fingerprint = MCPServerDefinition(
            name: name,
            transport: .stdio,
            command: trimmedCommand,
            args: args
        ).fingerprint

        let effectiveTimeout = max(0.5, timeoutSeconds)

        let metrics = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<MCPMeasuredMetrics, Error>) in
            let runner = StdioProbeRunner(
                serverName: name,
                fingerprint: fingerprint,
                command: trimmedCommand,
                args: args,
                env: env,
                cwd: cwd,
                homeDirectory: homeDirectory,
                timeoutSeconds: effectiveTimeout,
                continuation: continuation
            )
            runner.start()
        }

        try? saveMetrics(metrics)
        return metrics
        #else
        throw MCPProbeError.unsupportedPlatform
        #endif
    }
}

#if os(macOS)
private final class StdioProbeRunner: @unchecked Sendable {
    private enum Phase {
        case awaitingInitialize
        case awaitingToolsList(expectedID: Int, pageCount: Int)
    }

    private let serverName: String
    private let fingerprint: String
    private let command: String
    private let args: [String]
    private let env: [String: String]
    private let cwd: String?
    private let homeDirectory: URL
    private let timeoutSeconds: TimeInterval

    private let lock = NSLock()
    private let queue = DispatchQueue(label: "com.rune.mcp.probe", qos: .userInitiated)
    private var retainedSelf: StdioProbeRunner?
    private var continuation: CheckedContinuation<MCPMeasuredMetrics, Error>?
    private var didFinish = false
    private var phase: Phase = .awaitingInitialize
    private var stdoutBuffer = Data()
    private var stderrBuffer = Data()
    private var accumulatedTools: [[String: Any]] = []

    private let process = Process()
    private let stdinPipe = Pipe()
    private let stdoutPipe = Pipe()
    private let stderrPipe = Pipe()
    private var timeoutTimer: DispatchSourceTimer?

    init(
        serverName: String,
        fingerprint: String,
        command: String,
        args: [String],
        env: [String: String],
        cwd: String?,
        homeDirectory: URL,
        timeoutSeconds: TimeInterval,
        continuation: CheckedContinuation<MCPMeasuredMetrics, Error>
    ) {
        self.serverName = serverName
        self.fingerprint = fingerprint
        self.command = command
        self.args = args
        self.env = env
        self.cwd = cwd
        self.homeDirectory = homeDirectory
        self.timeoutSeconds = timeoutSeconds
        self.continuation = continuation
    }

    func start() {
        lock.lock()
        retainedSelf = self
        lock.unlock()
        queue.async { [self] in
            do {
                try configureAndLaunchProcess()
            } catch {
                finish(.failure(error))
            }
        }
    }

    private func configureAndLaunchProcess() throws {
        var mergedEnv = ProcessInfo.processInfo.environment
        let extraPaths = [
            "/opt/homebrew/bin",
            "/opt/homebrew/sbin",
            "/usr/local/bin",
            homeDirectory.appendingPathComponent(".local/bin").path,
            "/usr/bin",
            "/bin"
        ]
        let existingPath = mergedEnv["PATH"] ?? ""
        let existingComponents = Set(existingPath.split(separator: ":").map(String.init))
        let missingExtras = extraPaths.filter { !existingComponents.contains($0) }
        if !missingExtras.isEmpty {
            mergedEnv["PATH"] = existingPath.isEmpty
                ? missingExtras.joined(separator: ":")
                : existingPath + ":" + missingExtras.joined(separator: ":")
        }
        for (k, v) in env {
            mergedEnv[k] = v
        }

        let resolved = resolveExecutable(command: command, args: args, searchPath: mergedEnv["PATH"] ?? "")
        guard let resolved else {
            throw MCPProbeError.executableNotFound(command)
        }

        process.executableURL = resolved.executableURL
        process.arguments = resolved.arguments
        process.environment = mergedEnv

        if let cwd, !cwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let expanded = expandTilde(cwd)
            if FileManager.default.fileExists(atPath: expanded.path) {
                process.currentDirectoryURL = expanded
            }
        }

        process.standardInput = stdinPipe
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        // Arm timeout before launching so even a hung startup terminates cleanly.
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + timeoutSeconds)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.finish(.failure(MCPProbeError.timedOut(self.timeoutSeconds)))
        }
        lock.lock()
        timeoutTimer = timer
        lock.unlock()
        timer.resume()

        stderrPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            guard let self else {
                handle.readabilityHandler = nil
                return
            }
            self.lock.lock()
            if self.stderrBuffer.count < 4096 {
                let remaining = 4096 - self.stderrBuffer.count
                self.stderrBuffer.append(chunk.prefix(remaining))
            }
            self.lock.unlock()
        }

        stdoutPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let chunk = handle.availableData
            if chunk.isEmpty {
                handle.readabilityHandler = nil
                return
            }
            guard let self else {
                handle.readabilityHandler = nil
                return
            }
            self.queue.async {
                self.handleStdoutChunk(chunk)
            }
        }

        process.terminationHandler = { [weak self] proc in
            guard let self else { return }
            // Brief hop on our serial queue so any final buffered stdout frames process first.
            self.queue.asyncAfter(deadline: .now() + 0.05) {
                let stderrText: String = {
                    self.lock.lock()
                    defer { self.lock.unlock() }
                    return String(data: self.stderrBuffer, encoding: .utf8) ?? ""
                }()
                self.finish(.failure(MCPProbeError.processExitedEarly(proc.terminationStatus, stderrText)))
            }
        }

        do {
            try process.run()
        } catch {
            throw MCPProbeError.launchFailed(error.localizedDescription)
        }

        let initPayload: [String: Any] = [
            "jsonrpc": "2.0",
            "id": 1,
            "method": "initialize",
            "params": [
                "protocolVersion": "2024-11-05",
                "capabilities": [:] as [String: Any],
                "clientInfo": [
                    "name": "rune",
                    "version": "1.1.0"
                ]
            ]
        ]
        try sendJSONRPC(initPayload)
    }

    private func handleStdoutChunk(_ chunk: Data) {
        lock.lock()
        let finished = didFinish
        lock.unlock()
        guard !finished else { return }

        stdoutBuffer.append(chunk)

        while let frameData = extractNextJSONRPCFrame(from: &stdoutBuffer) {
            processIncomingFrame(frameData)
            lock.lock()
            let nowFinished = didFinish
            lock.unlock()
            if nowFinished { return }
        }
    }

    private func processIncomingFrame(_ data: Data) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            // Some servers emit non-JSON startup banners on stdout; ignore them safely.
            return
        }

        switch phase {
        case .awaitingInitialize:
            guard matchesRequestID(obj["id"], expected: 1) else { return }
            if let err = obj["error"] as? [String: Any] {
                let code = (err["code"] as? Int) ?? -1
                let msg = (err["message"] as? String) ?? "Initialize failed"
                finish(.failure(MCPProbeError.jsonRPCError(code, msg)))
                return
            }

            phase = .awaitingToolsList(expectedID: 2, pageCount: 1)
            let initializedNotification: [String: Any] = [
                "jsonrpc": "2.0",
                "method": "notifications/initialized"
            ]
            let toolsListRequest: [String: Any] = [
                "jsonrpc": "2.0",
                "id": 2,
                "method": "tools/list",
                "params": [:] as [String: Any]
            ]
            do {
                try sendJSONRPC(initializedNotification)
                try sendJSONRPC(toolsListRequest)
            } catch {
                finish(.failure(MCPProbeError.launchFailed(error.localizedDescription)))
            }

        case .awaitingToolsList(let expectedID, let pageCount):
            guard matchesRequestID(obj["id"], expected: expectedID) else { return }
            if let err = obj["error"] as? [String: Any] {
                let code = (err["code"] as? Int) ?? -1
                let msg = (err["message"] as? String) ?? "tools/list failed"
                finish(.failure(MCPProbeError.jsonRPCError(code, msg)))
                return
            }
            guard let result = obj["result"] as? [String: Any] else {
                finish(.failure(MCPProbeError.invalidProtocolResponse("Missing 'result' object for tools/list.")))
                return
            }

            let pageTools = (result["tools"] as? [[String: Any]]) ?? []
            accumulatedTools.append(contentsOf: pageTools)

            if let nextCursor = result["nextCursor"] as? String,
               !nextCursor.isEmpty,
               pageCount < 5 {
                let nextID = expectedID + 1
                phase = .awaitingToolsList(expectedID: nextID, pageCount: pageCount + 1)
                let nextRequest: [String: Any] = [
                    "jsonrpc": "2.0",
                    "id": nextID,
                    "method": "tools/list",
                    "params": ["cursor": nextCursor]
                ]
                do {
                    try sendJSONRPC(nextRequest)
                } catch {
                    finish(.failure(MCPProbeError.launchFailed(error.localizedDescription)))
                }
                return
            }

            let toolNames = accumulatedTools.compactMap { $0["name"] as? String }
            let schemaChars: Int
            if let encoded = try? JSONSerialization.data(
                withJSONObject: accumulatedTools,
                options: [.sortedKeys, .withoutEscapingSlashes]
            ) {
                schemaChars = accumulatedTools.isEmpty ? 0 : encoded.count
            } else {
                schemaChars = 0
            }
            let estimatedTokens = schemaChars == 0 ? 0 : max(1, Int((Double(schemaChars) / 4.0).rounded()))

            let metrics = MCPMeasuredMetrics(
                serverName: serverName,
                fingerprint: fingerprint,
                toolCount: accumulatedTools.count,
                toolNames: toolNames,
                schemaCharCount: schemaChars,
                estimatedTokens: estimatedTokens,
                measuredAt: Date()
            )
            finish(.success(metrics))
        }
    }

    private func sendJSONRPC(_ object: [String: Any]) throws {
        var data = try JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes])
        data.append(0x0A)
        try stdinPipe.fileHandleForWriting.write(contentsOf: data)
    }

    private func extractNextJSONRPCFrame(from buffer: inout Data) -> Data? {
        while let first = buffer.first, first == 0x0A || first == 0x0D || first == 0x20 || first == 0x09 {
            buffer.removeFirst()
        }
        guard !buffer.isEmpty else { return nil }

        // Support Content-Length framing (LSP-style)
        if let prefix = String(data: buffer.prefix(15), encoding: .ascii),
           prefix.lowercased().hasPrefix("content-length:") {
            let crlfSep = Data([0x0D, 0x0A, 0x0D, 0x0A])
            let lfSep = Data([0x0A, 0x0A])
            let headerRange: Range<Data.Index>
            if let r = buffer.range(of: crlfSep) {
                headerRange = r
            } else if let r = buffer.range(of: lfSep) {
                headerRange = r
            } else {
                return nil
            }
            let headerText = String(data: buffer[..<headerRange.lowerBound], encoding: .utf8) ?? ""
            guard let lengthLine = headerText
                    .split(whereSeparator: \.isNewline)
                    .first(where: { $0.lowercased().hasPrefix("content-length:") }),
                  let length = Int(lengthLine.split(separator: ":", maxSplits: 1).last?.trimmingCharacters(in: .whitespaces) ?? ""),
                  length >= 0 else {
                buffer.removeSubrange(..<headerRange.upperBound)
                return nil
            }
            let bodyStart = headerRange.upperBound
            guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else {
                return nil
            }
            let bodyEnd = buffer.index(bodyStart, offsetBy: length)
            let payload = Data(buffer[bodyStart..<bodyEnd])
            buffer.removeSubrange(..<bodyEnd)
            return payload
        }

        // Standard MCP stdio newline-delimited JSON
        guard let newlineIdx = buffer.firstIndex(of: 0x0A) else {
            return nil
        }
        let line = Data(buffer[..<newlineIdx])
        buffer.removeSubrange(...newlineIdx)
        return line.isEmpty ? nil : line
    }

    private func matchesRequestID(_ raw: Any?, expected: Int) -> Bool {
        if let intVal = raw as? Int { return intVal == expected }
        if let numVal = raw as? NSNumber { return numVal.intValue == expected }
        if let strVal = raw as? String { return strVal == String(expected) }
        return false
    }

    private func resolveExecutable(command: String, args: [String], searchPath: String) -> (executableURL: URL, arguments: [String])? {
        let fm = FileManager.default
        if command.hasPrefix("/") || command.hasPrefix("~/") {
            let url = expandTilde(command)
            guard fm.isExecutableFile(atPath: url.path) else { return nil }
            return (url, args)
        }
        if command.contains("/") {
            let baseURL: URL
            if let cwd, !cwd.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                baseURL = expandTilde(cwd)
            } else {
                baseURL = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
            }
            let url = baseURL.appendingPathComponent(command).standardizedFileURL
            guard fm.isExecutableFile(atPath: url.path) else { return nil }
            return (url, args)
        }

        for dir in searchPath.split(separator: ":") {
            let candidate = URL(fileURLWithPath: String(dir), isDirectory: true)
                .appendingPathComponent(command, isDirectory: false)
            if fm.isExecutableFile(atPath: candidate.path) {
                return (candidate, args)
            }
        }

        return nil
    }

    private func expandTilde(_ path: String) -> URL {
        if path == "~" {
            return homeDirectory
        }
        if path.hasPrefix("~/") {
            return homeDirectory.appendingPathComponent(String(path.dropFirst(2)))
        }
        return URL(fileURLWithPath: path)
    }

    private func finish(_ result: Result<MCPMeasuredMetrics, Error>) {
        lock.lock()
        guard !didFinish else {
            lock.unlock()
            return
        }
        didFinish = true
        let cont = continuation
        continuation = nil
        let timer = timeoutTimer
        timeoutTimer = nil
        let keepAlive = retainedSelf
        retainedSelf = nil
        lock.unlock()

        timer?.cancel()
        stdoutPipe.fileHandleForReading.readabilityHandler = nil
        stderrPipe.fileHandleForReading.readabilityHandler = nil
        process.terminationHandler = nil
        try? stdinPipe.fileHandleForWriting.close()

        terminateProcessCleanly()

        cont?.resume(with: result)
        _ = keepAlive
    }

    private func terminateProcessCleanly() {
        guard process.isRunning else { return }
        let pid = process.processIdentifier
        process.terminate()

        // Give the child process up to 150ms to exit gracefully on SIGTERM, then SIGKILL fallback.
        let deadline = Date().addingTimeInterval(0.15)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.015)
        }
        if process.isRunning && pid > 0 {
            Darwin.kill(pid, SIGKILL)
            let killDeadline = Date().addingTimeInterval(0.1)
            while process.isRunning && Date() < killDeadline {
                Thread.sleep(forTimeInterval: 0.01)
            }
        }
    }
}
#endif
