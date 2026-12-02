import Foundation
import Testing
@testable import RuneCore

@Suite("MCPConfigStore & Patcher Tests")
struct MCPConfigStoreTests {
    private func makeTempHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-mcp-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Lossless JSON preservation for ~/.claude.json, one-time .bak-rune backup, and 0o600 stash")
    func claudeJSONLosslessRoundTripAndStashPermissions() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let store = MCPConfigStore(homeDirectory: home)
        let claudeJSONURL = store.configFileURL(for: .claudeCode)

        let initialJSON = """
        {
          "hasCompletedOnboarding": true,
          "numStartups": 42,
          "oauthAccount": {
            "emailAddress": "dev@example.com",
            "organizationRole": "admin"
          },
          "projects": {
            "/Users/dev/app": {
              "allowedTools": ["Read", "Edit"],
              "hasTrustDialogAccepted": true,
              "mcpServers": {}
            }
          },
          "mcpServers": {
            "github": {
              "command": "npx",
              "args": ["-y", "@modelcontextprotocol/server-github"],
              "env": {
                "GITHUB_TOKEN": "ghp_super_secret_token",
                "LOG_LEVEL": "info"
              },
              "alwaysAllow": ["search_repositories"],
              "timeout": 45
            },
            "filesystem": {
              "command": "npx",
              "args": ["-y", "@modelcontextprotocol/server-filesystem", "/tmp"]
            }
          }
        }
        """
        try Data(initialJSON.utf8).write(to: claudeJSONURL)

        let initialRoot = try #require(
            JSONSerialization.jsonObject(with: Data(initialJSON.utf8)) as? [String: Any]
        )
        let initialProjectsData = try JSONSerialization.data(
            withJSONObject: try #require(initialRoot["projects"]),
            options: [.sortedKeys, .withoutEscapingSlashes]
        )

        #expect(!store.hasBackupFile(for: .claudeCode))

        // Disable github in Claude Code -> stashed in ~/.agents/mcp-stash.json with 0o600, backup created once
        try store.setServerEnabled("github", in: .claudeCode, enabled: false)

        #expect(store.hasBackupFile(for: .claudeCode))
        let backupContent = try String(contentsOf: store.backupFileURL(for: .claudeCode), encoding: .utf8)
        #expect(backupContent == initialJSON)

        // Check stash file permissions are strictly 0o600
        let stashAttrs = try FileManager.default.attributesOfItem(atPath: store.stashFileURL.path)
        let posixMode = try #require(stashAttrs[.posixPermissions] as? NSNumber).intValue & 0o777
        #expect(posixMode == 0o600)

        // Verify unrelated keys & sibling server remain intact after disabling
        let afterDisableData = try Data(contentsOf: claudeJSONURL)
        let afterDisableRoot = try #require(JSONSerialization.jsonObject(with: afterDisableData) as? [String: Any])
        #expect(afterDisableRoot["hasCompletedOnboarding"] as? Bool == true)
        #expect(afterDisableRoot["numStartups"] as? Int == 42)
        let afterDisableProjectsData = try JSONSerialization.data(
            withJSONObject: try #require(afterDisableRoot["projects"]),
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
        #expect(afterDisableProjectsData == initialProjectsData)
        let disabledServersMap = try #require(afterDisableRoot["mcpServers"] as? [String: Any])
        #expect(disabledServersMap["github"] == nil)
        #expect(disabledServersMap["filesystem"] != nil)

        // Verify loadServers shows github as disabledStashed
        let serversWhilePaused = try store.loadServers()
        let pausedGithub = try #require(serversWhilePaused.first { $0.name == "github" })
        #expect(pausedGithub.state(in: .claudeCode) == .disabledStashed)
        #expect(!pausedGithub.isEnabled(in: .claudeCode))

        // Re-enable github -> restored verbatim (including custom keys alwaysAllow & timeout)
        try store.setServerEnabled("github", in: .claudeCode, enabled: true)

        // Backup should NOT have been overwritten by the second write
        let backupAfterSecondWrite = try String(contentsOf: store.backupFileURL(for: .claudeCode), encoding: .utf8)
        #expect(backupAfterSecondWrite == initialJSON)

        let afterEnableData = try Data(contentsOf: claudeJSONURL)
        let afterEnableRoot = try #require(JSONSerialization.jsonObject(with: afterEnableData) as? [String: Any])
        let restoredServersMap = try #require(afterEnableRoot["mcpServers"] as? [String: Any])
        let restoredGithub = try #require(restoredServersMap["github"] as? [String: Any])
        #expect(restoredGithub["command"] as? String == "npx")
        #expect(restoredGithub["alwaysAllow"] as? [String] == ["search_repositories"])
        #expect(restoredGithub["timeout"] as? Int == 45)
        let restoredEnv = try #require(restoredGithub["env"] as? [String: String])
        #expect(restoredEnv["GITHUB_TOKEN"] == "ghp_super_secret_token")

        let afterEnableProjectsData = try JSONSerialization.data(
            withJSONObject: try #require(afterEnableRoot["projects"]),
            options: [.sortedKeys, .withoutEscapingSlashes]
        )
        #expect(afterEnableProjectsData == initialProjectsData)
    }

    @Test("Symlink preservation when harness config file is symlinked (Stow/Chezmoi dotfiles)")
    func symlinkPreservation() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let fm = FileManager.default
        let dotfilesDir = home.appendingPathComponent("dotfiles", isDirectory: true)
        try fm.createDirectory(at: dotfilesDir, withIntermediateDirectories: true)

        let realTarget = dotfilesDir.appendingPathComponent("cursor-mcp.json", isDirectory: false)
        let seedJSON = """
        {
          "mcpServers": {
            "linear": {
              "command": "npx",
              "args": ["-y", "linear-mcp"]
            }
          }
        }
        """
        try Data(seedJSON.utf8).write(to: realTarget)

        let store = MCPConfigStore(homeDirectory: home)
        let cursorConfigURL = store.configFileURL(for: .cursor)
        try fm.createDirectory(at: cursorConfigURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.createSymbolicLink(atPath: cursorConfigURL.path, withDestinationPath: "../dotfiles/cursor-mcp.json")

        // Disable then re-enable through symlink
        try store.setServerEnabled("linear", in: .cursor, enabled: false)

        let linkAttrsAfterDisable = try fm.attributesOfItem(atPath: cursorConfigURL.path)
        #expect(linkAttrsAfterDisable[.type] as? FileAttributeType == .typeSymbolicLink)
        #expect(try fm.destinationOfSymbolicLink(atPath: cursorConfigURL.path) == "../dotfiles/cursor-mcp.json")

        let realTargetAfterDisable = try String(contentsOf: realTarget, encoding: .utf8)
        #expect(!realTargetAfterDisable.contains("\"linear\""))

        try store.setServerEnabled("linear", in: .cursor, enabled: true)

        let linkAttrsAfterEnable = try fm.attributesOfItem(atPath: cursorConfigURL.path)
        #expect(linkAttrsAfterEnable[.type] as? FileAttributeType == .typeSymbolicLink)
        let realTargetAfterEnable = try String(contentsOf: realTarget, encoding: .utf8)
        #expect(realTargetAfterEnable.contains("\"linear\""))
    }

    @Test("Lossless Codex TOML disable/enable round-trip preserving comments, quoted keys, and unrelated tables")
    func codexTOMLLosslessRoundTrip() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let store = MCPConfigStore(homeDirectory: home)
        let codexURL = store.configFileURL(for: .codex)
        try FileManager.default.createDirectory(at: codexURL.deletingLastPathComponent(), withIntermediateDirectories: true)

        let originalTOML = """
        # Global Codex preferences
        model = "gpt-5"
        approval_policy = "on-request"

        [features]
        web_search = true

        [mcp_servers.github]
        command = "npx"
        args = ["-y", "@modelcontextprotocol/server-github"]
        startup_timeout_sec = 30

        [mcp_servers.github.env]
        GITHUB_TOKEN = "ghp_codex_secret"
        LOG_LEVEL = "debug"

        # Custom quoted server with hyphen and dot
        [mcp_servers."my.custom-server"]
        url = "https://mcp.example.com/sse"

        [mcp_servers."my.custom-server".http_headers]
        Authorization = "Bearer abc123"

        # Fast profile comment must stay intact!
        [profiles.fast]
        model = "o4-mini"
        """
        try Data((originalTOML + "\n").utf8).write(to: codexURL)

        // Verify initial parsing catches both normal and quoted keys
        let initialServers = try store.loadServers()
        #expect(initialServers.count == 2)
        let ghInitial = try #require(initialServers.first { $0.name == "github" })
        #expect(ghInitial.transport == .stdio)
        #expect(ghInitial.command == "npx")
        #expect(ghInitial.args == ["-y", "@modelcontextprotocol/server-github"])
        #expect(ghInitial.state(in: .codex) == .enabled)

        let quotedInitial = try #require(initialServers.first { $0.name == "my.custom-server" })
        #expect(quotedInitial.transport == .sse)
        #expect(quotedInitial.url == "https://mcp.example.com/sse")
        #expect(quotedInitial.state(in: .codex) == .enabled)

        // Disable github in Codex
        try store.setServerEnabled("github", in: .codex, enabled: false)
        #expect(store.hasBackupFile(for: .codex))

        let pausedTOML = try String(contentsOf: codexURL, encoding: .utf8)
        #expect(!pausedTOML.contains("[mcp_servers.github]"))
        #expect(!pausedTOML.contains("[mcp_servers.github.env]"))
        #expect(!pausedTOML.contains("ghp_codex_secret"))
        // Unrelated comments, tables, and sibling server must be preserved verbatim
        #expect(pausedTOML.contains("# Global Codex preferences"))
        #expect(pausedTOML.contains("model = \"gpt-5\""))
        #expect(pausedTOML.contains("[features]\nweb_search = true"))
        #expect(pausedTOML.contains("# Custom quoted server with hyphen and dot"))
        #expect(pausedTOML.contains("[mcp_servers.\"my.custom-server\"]"))
        #expect(pausedTOML.contains("# Fast profile comment must stay intact!\n[profiles.fast]\nmodel = \"o4-mini\""))

        // Also disable the quoted-key server and verify `# Fast profile` comment STILL stays intact
        try store.setServerEnabled("my.custom-server", in: .codex, enabled: false)
        let bothPausedTOML = try String(contentsOf: codexURL, encoding: .utf8)
        #expect(!bothPausedTOML.contains("[mcp_servers.\"my.custom-server\"]"))
        #expect(bothPausedTOML.contains("# Fast profile comment must stay intact!\n[profiles.fast]\nmodel = \"o4-mini\""))

        // Re-enable both verbatim from stash
        try store.setServerEnabled("github", in: .codex, enabled: true)
        try store.setServerEnabled("my.custom-server", in: .codex, enabled: true)

        let restoredTOML = try String(contentsOf: codexURL, encoding: .utf8)
        #expect(restoredTOML.contains("startup_timeout_sec = 30"))
        #expect(restoredTOML.contains("GITHUB_TOKEN = \"ghp_codex_secret\""))
        #expect(restoredTOML.contains("[mcp_servers.\"my.custom-server\".http_headers]"))
        #expect(restoredTOML.contains("Authorization = \"Bearer abc123\""))

        let restoredServers = try store.loadServers()
        #expect(restoredServers.first(where: { $0.name == "github" })?.isEnabled(in: .codex) == true)
        #expect(restoredServers.first(where: { $0.name == "my.custom-server" })?.isEnabled(in: .codex) == true)
    }

    @Test("Cross-harness cloning converts Cursor JSON to Claude Desktop JSON and Codex TOML cleanly")
    func crossHarnessClone() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let store = MCPConfigStore(homeDirectory: home)
        let cursorDef = MCPServerDefinition(
            name: "postgres",
            transport: .stdio,
            command: "npx",
            args: ["-y", "@modelcontextprotocol/server-postgres", "postgresql://localhost/app"],
            env: ["PGPASSWORD": "local-dev-password", "PGUSER": "postgres"]
        )
        try store.saveServerDefinition(cursorDef, into: .cursor)

        // Clone into Claude Desktop JSON (not previously configured there)
        try store.setServerEnabled("postgres", in: .claudeDesktop, enabled: true)
        let claudeDesktopURL = store.configFileURL(for: .claudeDesktop)
        let desktopData = try Data(contentsOf: claudeDesktopURL)
        let desktopRoot = try #require(JSONSerialization.jsonObject(with: desktopData) as? [String: Any])
        let desktopServers = try #require(desktopRoot["mcpServers"] as? [String: Any])
        let desktopPG = try #require(desktopServers["postgres"] as? [String: Any])
        #expect(desktopPG["command"] as? String == "npx")
        #expect(desktopPG["args"] as? [String] == cursorDef.args)
        #expect((desktopPG["env"] as? [String: String])?["PGPASSWORD"] == "local-dev-password")

        // Clone into Codex TOML (JSON -> TOML conversion)
        try store.setServerEnabled("postgres", in: .codex, enabled: true)
        let codexDef = try #require(try store.readRawServerDefinition(name: "postgres", harness: .codex))
        #expect(codexDef.transport == .stdio)
        #expect(codexDef.command == "npx")
        #expect(codexDef.args == cursorDef.args)
        #expect(codexDef.env == cursorDef.env)

        // Clone an HTTP server with headers from Codex TOML -> Claude Code JSON
        let remoteDef = MCPServerDefinition(
            name: "remote-api",
            transport: .http,
            url: "https://api.example.com/mcp",
            headers: ["Authorization": "Bearer tok_xyz"]
        )
        try store.saveServerDefinition(remoteDef, into: .codex)
        try store.setServerEnabled("remote-api", in: .claudeCode, enabled: true)

        let claudeCodeRemote = try #require(try store.readRawServerDefinition(name: "remote-api", harness: .claudeCode))
        #expect(claudeCodeRemote.transport == .http)
        #expect(claudeCodeRemote.url == "https://api.example.com/mcp")
        #expect(claudeCodeRemote.headers["Authorization"] == "Bearer tok_xyz")
    }

    @Test("applyMCPStates applies profile toggles, handles missing servers gracefully, and supports full Undo")
    func applyMCPStatesAndUndo() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let store = MCPConfigStore(homeDirectory: home)
        try store.saveServerDefinition(
            MCPServerDefinition(name: "github", transport: .stdio, command: "npx", args: ["-y", "gh-mcp"]),
            into: [.claudeCode, .cursor]
        )
        try store.saveServerDefinition(
            MCPServerDefinition(name: "postgres", transport: .stdio, command: "npx", args: ["-y", "pg-mcp"]),
            into: [.claudeCode]
        )
        // Pause postgres initially so we test enabling from stash
        try store.setServerEnabled("postgres", in: .claudeCode, enabled: false)

        let targetStates: [String: [String: Bool]] = [
            "github": [MCPHarness.claudeCode.rawValue: false],
            "postgres": [MCPHarness.claudeCode.rawValue: true],
            "not-installed-here": [MCPHarness.claudeCode.rawValue: true]
        ]

        let result = try store.applyMCPStates(targetStates)
        #expect(result.missingServers == ["not-installed-here"])
        #expect(!result.warnings.isEmpty)
        #expect(result.appliedChanges.count == 2)
        #expect(result.previousStates["github"]?[MCPHarness.claudeCode.rawValue] == true)
        #expect(result.previousStates["postgres"]?[MCPHarness.claudeCode.rawValue] == false)
        #expect(result.previousStates["not-installed-here"] == nil)

        let afterApply = try store.loadServers()
        let ghAfter = try #require(afterApply.first { $0.name == "github" })
        let pgAfter = try #require(afterApply.first { $0.name == "postgres" })
        #expect(!ghAfter.isEnabled(in: .claudeCode))
        #expect(ghAfter.isEnabled(in: .cursor)) // untouched harness stays enabled
        #expect(pgAfter.isEnabled(in: .claudeCode))

        // Undo using previousStates
        let undoResult = try store.applyMCPStates(result.previousStates)
        #expect(undoResult.missingServers.isEmpty)
        #expect(undoResult.warnings.isEmpty)
        #expect(undoResult.appliedChanges.count == 2)

        let afterUndo = try store.loadServers()
        #expect(afterUndo.first(where: { $0.name == "github" })?.isEnabled(in: .claudeCode) == true)
        #expect(afterUndo.first(where: { $0.name == "postgres" })?.isEnabled(in: .claudeCode) == false)
    }

    @Test("Secret masking exposes only envKeys and secretEnvKeys on MCPServerRecord without leaking raw values")
    func secretMaskingAndRawLocalAccess() throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        let store = MCPConfigStore(homeDirectory: home)
        let secretToken = "ghp_ultra_secret_value_99999"
        let dbPassword = "super-secret-db-password"

        try store.saveServerDefinition(
            MCPServerDefinition(
                name: "secured",
                transport: .stdio,
                command: "node",
                args: ["server.js"],
                env: [
                    "GITHUB_TOKEN": secretToken,
                    "OPENAI_API_KEY": "sk-test-secret",
                    "DB_PASSWORD": dbPassword,
                    "AUTH_BEARER": "bearer-xyz",
                    "SESSION_COOKIE": "sid=abc",
                    "PRIVATE_SIGNING_PEM": "-----BEGIN-----",
                    "LOG_LEVEL": "info",
                    "NODE_ENV": "production"
                ]
            ),
            into: .claudeCode
        )

        let records = try store.loadServers()
        let record = try #require(records.first { $0.name == "secured" })

        #expect(record.envKeys == [
            "AUTH_BEARER",
            "DB_PASSWORD",
            "GITHUB_TOKEN",
            "LOG_LEVEL",
            "NODE_ENV",
            "OPENAI_API_KEY",
            "PRIVATE_SIGNING_PEM",
            "SESSION_COOKIE"
        ])
        #expect(record.secretEnvKeys == Set([
            "AUTH_BEARER",
            "DB_PASSWORD",
            "GITHUB_TOKEN",
            "OPENAI_API_KEY",
            "PRIVATE_SIGNING_PEM",
            "SESSION_COOKIE"
        ]))
        #expect(!record.secretEnvKeys.contains("LOG_LEVEL"))
        #expect(!record.secretEnvKeys.contains("NODE_ENV"))

        // Encoded MCPServerRecord must NEVER contain any raw secret values
        let encodedRecord = try JSONEncoder().encode(record)
        let encodedString = String(data: encodedRecord, encoding: .utf8) ?? ""
        #expect(!encodedString.contains(secretToken))
        #expect(!encodedString.contains(dbPassword))
        #expect(!encodedString.contains("sk-test-secret"))

        // Local click-to-reveal reads the raw definition on demand
        let raw = try #require(try store.readRawServerDefinition(name: "secured", harness: .claudeCode))
        #expect(raw.env["GITHUB_TOKEN"] == secretToken)
        #expect(raw.env["LOG_LEVEL"] == "info")
    }

    @Test("Static heuristic token estimator returns expected footprints and refuses malformed JSON writes")
    func heuristicsAndMalformedJSONProtection() throws {
        #expect(MCPTokenEstimator.heuristicTokens(name: "github") == 3200)
        #expect(MCPTokenEstimator.heuristicTokens(name: "playwright") == 2800)
        #expect(MCPTokenEstimator.heuristicTokens(name: "filesystem") == 1100)
        #expect(MCPTokenEstimator.heuristicTokens(name: "postgres") == 650)
        #expect(MCPTokenEstimator.heuristicTokens(name: "linear") == 2100)
        #expect(MCPTokenEstimator.heuristicTokens(name: "notion") == 1900)
        #expect(MCPTokenEstimator.heuristicTokens(name: "slack") == 1600)
        #expect(MCPTokenEstimator.heuristicTokens(name: "rune") == 950)
        #expect(MCPTokenEstimator.heuristicTokens(name: "my-custom-internal-tool") == 700)
        // Infers from package args when server name is generic
        #expect(MCPTokenEstimator.heuristicTokens(name: "gh", command: "npx", args: ["-y", "@modelcontextprotocol/server-github"]) == 3200)

        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = MCPConfigStore(homeDirectory: home)
        let cursorURL = store.configFileURL(for: .cursor)
        try FileManager.default.createDirectory(at: cursorURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{ not valid json".utf8).write(to: cursorURL)

        #expect(throws: MCPConfigStoreError.self) {
            try store.saveServerDefinition(
                MCPServerDefinition(name: "demo", transport: .stdio, command: "echo"),
                into: .cursor
            )
        }
        // Corrupted file must remain untouched and no .bak-rune backup should be created on rejected write
        #expect(try String(contentsOf: cursorURL, encoding: .utf8) == "{ not valid json")
        #expect(!store.hasBackupFile(for: .cursor))
    }

    #if os(macOS)
    @Test("Live stdio probe queries initialize + tools/list, caches metrics, and attaches them on reload")
    func liveStdioProbeAndMetricsCache() async throws {
        let home = try makeTempHome()
        defer { try? FileManager.default.removeItem(at: home) }

        // Create a tiny self-contained mock stdio MCP server using /usr/bin/python3
        let scriptURL = home.appendingPathComponent("mock-mcp-server.py", isDirectory: false)
        let mockServerPython = """
        #!/usr/bin/env python3
        import json, sys

        sys.stderr.write("mock-mcp starting up\\n")
        sys.stderr.flush()

        for raw_line in sys.stdin:
            line = raw_line.strip()
            if not line:
                continue
            req = json.loads(line)
            req_id = req.get("id")
            method = req.get("method")
            if req_id is None:
                continue
            if method == "initialize":
                resp = {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "protocolVersion": "2024-11-05",
                        "capabilities": {"tools": {}},
                        "serverInfo": {"name": "mock-mcp", "version": "1.0.0"}
                    }
                }
            elif method == "tools/list":
                resp = {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "result": {
                        "tools": [
                            {
                                "name": "search_docs",
                                "description": "Search project documentation and architecture guides.",
                                "inputSchema": {
                                    "type": "object",
                                    "properties": {
                                        "query": {"type": "string", "description": "Search terms"}
                                    },
                                    "required": ["query"]
                                }
                            },
                            {
                                "name": "create_issue",
                                "description": "Create a tracked engineering issue with labels and priority.",
                                "inputSchema": {
                                    "type": "object",
                                    "properties": {
                                        "title": {"type": "string"},
                                        "body": {"type": "string"}
                                    },
                                    "required": ["title"]
                                }
                            },
                            {
                                "name": "list_repos",
                                "description": "List accessible repositories for the authenticated account.",
                                "inputSchema": {"type": "object", "properties": {}}
                            }
                        ]
                    }
                }
            else:
                resp = {
                    "jsonrpc": "2.0",
                    "id": req_id,
                    "error": {"code": -32601, "message": "Method not found"}
                }
            sys.stdout.write(json.dumps(resp) + "\\n")
            sys.stdout.flush()
        """
        try Data(mockServerPython.utf8).write(to: scriptURL)
        try FileManager.default.setAttributes([.posixPermissions: NSNumber(value: Int16(0o755))], ofItemAtPath: scriptURL.path)

        let store = MCPConfigStore(homeDirectory: home)
        try store.saveServerDefinition(
            MCPServerDefinition(
                name: "mock-docs",
                transport: .stdio,
                command: "/usr/bin/python3",
                args: [scriptURL.path]
            ),
            into: .claudeCode
        )

        // Before measurement: loadServers must use heuristic (never auto-spawn!)
        let beforeServers = try store.loadServers()
        let before = try #require(beforeServers.first { $0.name == "mock-docs" })
        #expect(before.isEstimateHeuristic == true)
        #expect(before.measuredToolCount == nil)
        #expect(before.estimatedTokens == MCPTokenEstimator.defaultHeuristicTokens)

        // Opt-in live measurement
        let estimator = MCPTokenEstimator(homeDirectory: home)
        let metrics = try await estimator.measureStdioServer(
            name: "mock-docs",
            command: "/usr/bin/python3",
            args: [scriptURL.path],
            timeoutSeconds: 4.0
        )

        #expect(metrics.toolCount == 3)
        #expect(metrics.toolNames == ["search_docs", "create_issue", "list_repos"])
        #expect(metrics.schemaCharCount > 100)
        #expect(metrics.estimatedTokens > 25)
        #expect(FileManager.default.fileExists(atPath: estimator.cacheFileURL.path))

        // Subsequent loadServers picks up cached exact measurement automatically
        let afterServers = try store.loadServers()
        let after = try #require(afterServers.first { $0.name == "mock-docs" })
        #expect(after.isEstimateHeuristic == false)
        #expect(after.measuredToolCount == 3)
        #expect(after.estimatedTokens == metrics.estimatedTokens)

        // Missing executable fails cleanly with executableNotFound
        await #expect(throws: MCPProbeError.self) {
            _ = try await estimator.measureStdioServer(
                name: "missing",
                command: "definitely-nonexistent-mcp-binary-rune-test",
                args: [],
                timeoutSeconds: 2.0
            )
        }
    }
    #endif
}
