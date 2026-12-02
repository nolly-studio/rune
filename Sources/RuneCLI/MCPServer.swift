import Foundation
import RuneCore

/// Pure-Swift Model Context Protocol (MCP) stdio JSON-RPC 2.0 server (`rune-cli mcp`).
/// Supports both newline-delimited JSON-RPC (MCP stdio standard) and `Content-Length:` header framing.
/// Never writes diagnostic text to stdout; all protocol traffic is strictly JSON-RPC over stdout.
enum RuneMCPServer {
    private static let serverName = "rune"
    private static let serverVersion = "1.1.0"
    private static let defaultProtocolVersion = "2024-11-05"

    private enum Framing {
        case newlineJSON
        case contentLength
    }

    static func run(
        service: RuneVaultAgentService,
        backends: RuneControlBackends = .default
    ) {
        let stdin = FileHandle.standardInput
        var buffer = Data()

        while true {
            let chunk = stdin.availableData
            if chunk.isEmpty {
                // EOF on stdin — clean exit
                break
            }
            buffer.append(chunk)

            while let (messageData, framing) = extractNextMessage(from: &buffer) {
                if let responseData = handleMessage(messageData, service: service, backends: backends) {
                    writeMessage(responseData, framing: framing)
                }
            }
        }
    }

    // MARK: - Framing (Newline JSON & Content-Length)

    private static func extractNextMessage(from buffer: inout Data) -> (Data, Framing)? {
        // Trim leading whitespace/newlines before checking framing style
        while let first = buffer.first, first == 0x0A || first == 0x0D || first == 0x20 || first == 0x09 {
            buffer.removeFirst()
        }
        guard !buffer.isEmpty else { return nil }

        // Content-Length header framing (LSP-style fallback)
        if let prefix = String(data: buffer.prefix(15), encoding: .ascii),
           prefix.lowercased().hasPrefix("content-length:") {
            let separator = Data([0x0D, 0x0A, 0x0D, 0x0A]) // \r\n\r\n
            let lfSeparator = Data([0x0A, 0x0A])            // \n\n
            let headerRange: Range<Data.Index>
            if let r = buffer.range(of: separator) {
                headerRange = r
            } else if let r = buffer.range(of: lfSeparator) {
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
            return (payload, .contentLength)
        }

        // Standard MCP stdio newline-delimited JSON
        guard let newlineIdx = buffer.firstIndex(of: 0x0A) else {
            return nil
        }
        let line = Data(buffer[..<newlineIdx])
        buffer.removeSubrange(...newlineIdx)
        return line.isEmpty ? nil : (line, .newlineJSON)
    }

    private static func writeMessage(_ payload: Data, framing: Framing) {
        switch framing {
        case .newlineJSON:
            var framed = payload
            framed.append(0x0A)
            FileHandle.standardOutput.write(framed)
        case .contentLength:
            let header = Data("Content-Length: \(payload.count)\r\n\r\n".utf8)
            var framed = Data()
            framed.reserveCapacity(header.count + payload.count)
            framed.append(header)
            framed.append(payload)
            FileHandle.standardOutput.write(framed)
        }
    }

    // MARK: - JSON-RPC 2.0 Dispatch

    private static func handleMessage(
        _ data: Data,
        service: RuneVaultAgentService,
        backends: RuneControlBackends
    ) -> Data? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return encodeJSONRPCError(id: NSNull(), code: -32700, message: "Parse error")
        }

        let id = obj["id"]
        guard let method = obj["method"] as? String else {
            guard let id else { return nil }
            return encodeJSONRPCError(id: id, code: -32600, message: "Invalid Request: missing method")
        }

        // Notifications carry no id and must not receive a response
        if id == nil {
            return nil
        }
        let requestID = id!
        let params = obj["params"] as? [String: Any] ?? [:]

        switch method {
        case "initialize":
            let clientVersion = (params["protocolVersion"] as? String) ?? defaultProtocolVersion
            let result: [String: Any] = [
                "protocolVersion": clientVersion,
                "capabilities": [
                    "tools": ["listChanged": false]
                ],
                "serverInfo": [
                    "name": serverName,
                    "version": serverVersion
                ]
            ]
            return encodeJSONRPCResult(id: requestID, result: result)

        case "ping":
            return encodeJSONRPCResult(id: requestID, result: [:])

        case "tools/list":
            return encodeJSONRPCResult(id: requestID, result: ["tools": toolDefinitions()])

        case "tools/call":
            guard let name = params["name"] as? String else {
                return encodeJSONRPCError(id: requestID, code: -32602, message: "Missing tool name")
            }
            let args = params["arguments"] as? [String: Any] ?? [:]
            let result = executeTool(name: name, arguments: args, service: service, backends: backends)
            return encodeJSONRPCResult(id: requestID, result: result)

        default:
            return encodeJSONRPCError(id: requestID, code: -32601, message: "Method not found: \(method)")
        }
    }

    // MARK: - Tool Schemas & Execution

    private static func toolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "rune_list_prompts",
                "description": "List prompts in the user's Rune vault with titles, folders, tags, pinned status, targets, variables, and usage counts. Filter optionally by folder, tag, pinned, or unused.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "folder": ["type": "string", "description": "Optional relative folder path (e.g. 'Engineering')"],
                        "tag": ["type": "string", "description": "Optional tag name without '#'"],
                        "favorites_only": ["type": "boolean", "description": "Only return pinned/favorite prompts"],
                        "unused_only": ["type": "boolean", "description": "Only return prompts with 0 recorded uses"]
                    ]
                ]
            ],
            [
                "name": "rune_search_prompts",
                "description": "Search the user's Rune prompt vault by keywords, #tags, folder, or pinned state.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "query": ["type": "string", "description": "Search query text (supports #tag tokens)"],
                        "folder": ["type": "string", "description": "Optional folder filter"],
                        "tag": ["type": "string", "description": "Optional exact tag filter"],
                        "favorites_only": ["type": "boolean"],
                        "limit": ["type": "integer", "description": "Max results (default 25)"]
                    ],
                    "required": ["query"]
                ]
            ],
            [
                "name": "rune_read_prompt",
                "description": "Read a Rune prompt's full body, variables, and metadata by relative ID or title. Optionally render template variables.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id_or_title": ["type": "string", "description": "Relative vault path (e.g. 'Engineering/arch-review.md') or prompt title"],
                        "render": ["type": "boolean", "description": "If true, also return renderedBody with variables interpolated"],
                        "values": ["type": "object", "additionalProperties": ["type": "string"], "description": "Optional variable values when render is true"]
                    ],
                    "required": ["id_or_title"]
                ]
            ],
            [
                "name": "rune_save_prompt",
                "description": "Create a new prompt in Rune or update an existing prompt by ID. Supports Rune variables ({{name}}, {{name:default}}, {{notes...}}, {{a|b|c}}, {{clipboard}}, {{today:iso}}) and frontmatter metadata.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id": ["type": "string", "description": "Existing prompt ID to update. Omit to create a new prompt."],
                        "title": ["type": "string", "description": "Prompt title"],
                        "body": ["type": "string", "description": "Prompt Markdown body (without YAML frontmatter)"],
                        "folder": ["type": "string", "description": "Relative folder path (empty string for vault root)"],
                        "tags": ["type": "array", "items": ["type": "string"], "description": "Short lowercase tags"],
                        "favorite": ["type": "boolean", "description": "Pin/favorite status"],
                        "source": ["type": "string", "description": "Credit or source note (e.g. 'Created with Claude')"],
                        "target": ["type": "string", "description": "Optional default AI destination ID (e.g. 'claude', 'chatgpt', 'perplexity', 'desktop:cursor', 'desktop:codex', 'web:gemini')"]
                    ],
                    "required": ["title", "body"]
                ]
            ],
            [
                "name": "rune_tag_prompts",
                "description": "Add, remove, or replace tags on one or more Rune prompts safely while preserving all frontmatter and body text.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "ids": ["type": "array", "items": ["type": "string"], "description": "Prompt IDs or titles to update"],
                        "add": ["type": "array", "items": ["type": "string"], "description": "Tags to add"],
                        "remove": ["type": "array", "items": ["type": "string"], "description": "Tags to remove (case-insensitive)"],
                        "replace": ["type": "array", "items": ["type": "string"], "description": "If provided, replaces each prompt's tag list entirely"]
                    ],
                    "required": ["ids"]
                ]
            ],
            [
                "name": "rune_move_prompts",
                "description": "Move one or more prompts to another folder (or '' for vault root) while atomically migrating Rune usage history and saved variable presets.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "ids": ["type": "array", "items": ["type": "string"], "description": "Prompt IDs or titles to move"],
                        "to_folder": ["type": "string", "description": "Target folder path (use '' for vault root)"]
                    ],
                    "required": ["ids", "to_folder"]
                ]
            ],
            [
                "name": "rune_rename_folder",
                "description": "Rename or move a prompt folder while atomically migrating usage stats, variable presets, and folder default AI destinations.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "from": ["type": "string", "description": "Existing relative folder path"],
                        "to": ["type": "string", "description": "New relative folder path"]
                    ],
                    "required": ["from", "to"]
                ]
            ],
            [
                "name": "rune_set_prompt_metadata",
                "description": "Update pinned status, default AI destination (target:), or source credit on one or more prompts.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "ids": ["type": "array", "items": ["type": "string"]],
                        "favorite": ["type": "boolean"],
                        "target": ["type": "string", "description": "Destination ID or 'clear' to remove"],
                        "source": ["type": "string", "description": "Source credit or empty string to clear"]
                    ],
                    "required": ["ids"]
                ]
            ],
            [
                "name": "rune_vault_stats",
                "description": "Inspect Rune vault organization: folders, tag counts, likely near-duplicate tags, most-used prompts, unused prompts, and skill context load.",
                "inputSchema": [
                    "type": "object",
                    "properties": [:]
                ]
            ],
            [
                "name": "rune_list_skills",
                "description": "List installed agent skills visible in Rune with their Claude mode, linked AI runtimes, token cost, load band, and script presence.",
                "inputSchema": [
                    "type": "object",
                    "properties": [:]
                ]
            ],
            [
                "name": "rune_list_profiles",
                "description": "List saved Rune skill profiles with active indicator, skill mode counts, default unlisted mode, and whether MCP server states are included.",
                "inputSchema": [
                    "type": "object",
                    "properties": [:]
                ]
            ],
            [
                "name": "rune_apply_profile",
                "description": "Apply a saved Rune profile by exact ID, name, or unique prefix. Supports dry-run diff preview and optional skills-only or MCP-only filtering.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "name_or_id": ["type": "string", "description": "Profile ID, exact name, or unique name prefix"],
                        "skills_only": ["type": "boolean", "description": "Only apply skill mode overrides (leave MCP servers unchanged)"],
                        "mcp_only": ["type": "boolean", "description": "Only apply MCP server states (leave skill modes unchanged)"],
                        "dry_run": ["type": "boolean", "description": "Return the exact diff of changes without modifying disk"]
                    ],
                    "required": ["name_or_id"]
                ]
            ],
            [
                "name": "rune_save_profile",
                "description": "Snapshot current active Claude skill modes (and optionally MCP server enablement) as a named Rune profile.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "name": ["type": "string", "description": "Profile name"],
                        "include_mcp": ["type": "boolean", "description": "Also snapshot per-harness MCP server enablement states"],
                        "overwrite": ["type": "boolean", "description": "Replace an existing profile with the same name"]
                    ],
                    "required": ["name"]
                ]
            ],
            [
                "name": "rune_set_skill_mode",
                "description": "Set the Claude Code auto-trigger mode for one or more skills (matched by folder slug or frontmatter name).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "skills": ["type": "array", "items": ["type": "string"], "description": "Skill slugs or names to update"],
                        "mode": ["type": "string", "description": "Target mode: 'on', 'name-only' ('name'), 'user-invocable-only' ('slash'), or 'off'"]
                    ],
                    "required": ["skills", "mode"]
                ]
            ],
            [
                "name": "rune_link_skill",
                "description": "Link or safely unlink a canonical skill (~/.agents/skills) across AI runtimes (claude, codex, cursor, gemini). Protects non-symlink local folders.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "skill": ["type": "string", "description": "Skill folder slug or frontmatter name"],
                        "runtimes": ["type": "array", "items": ["type": "string"], "description": "Target runtimes: claude, codex, cursor, gemini"],
                        "enabled": ["type": "boolean", "description": "True to symlink into runtimes, false to remove symlinks"]
                    ],
                    "required": ["skill", "runtimes", "enabled"]
                ]
            ],
            [
                "name": "rune_audit_skills",
                "description": "Run local static health and trigger-overlap audit across installed skills, optionally filtering by minimum severity or pruning orphan overrides.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "min_severity": ["type": "string", "description": "Optional minimum severity filter: 'error', 'warning', or 'info'"],
                        "fix_orphans": ["type": "boolean", "description": "Prune stale skillOverrides entries for uninstalled skills before auditing"]
                    ]
                ]
            ],
            [
                "name": "rune_list_mcps",
                "description": "List configured MCP servers across AI harnesses with transport, harness states, token estimates, and env key names (all secret values strictly scrubbed).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "harness": ["type": "string", "description": "Optional harness filter: claude-desktop, claude-code, cursor, codex, gemini"]
                    ]
                ]
            ],
            [
                "name": "rune_toggle_mcp",
                "description": "Enable or disable (stash) an MCP server in a specific harness or across all configured harnesses.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "server": ["type": "string", "description": "MCP server name"],
                        "harness": ["type": "string", "description": "Target harness (claude-desktop, claude-code, cursor, codex, gemini) or 'all'"],
                        "enabled": ["type": "boolean", "description": "True to enable, false to disable/stash"]
                    ],
                    "required": ["server", "harness", "enabled"]
                ]
            ],
            [
                "name": "rune_list_vaults",
                "description": "List secondary/team mounted prompt vaults with access mode, sync state, and prompt/skill counts.",
                "inputSchema": [
                    "type": "object",
                    "properties": [:]
                ]
            ],
            [
                "name": "rune_sync_vault",
                "description": "Sync one mounted Git-backed vault by ID or name, or sync all enabled Git-backed mounted vaults when omitted.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "id_or_name": ["type": "string", "description": "Optional mounted vault ID or name; omit to sync all"]
                    ]
                ]
            ]
        ]
    }

    private static func executeTool(
        name: String,
        arguments: [String: Any],
        service: RuneVaultAgentService,
        backends: RuneControlBackends
    ) -> [String: Any] {
        do {
            let payloadJSON: String
            switch name {
            case "rune_list_prompts":
                let res = try service.listPrompts(
                    folder: arguments["folder"] as? String,
                    tag: arguments["tag"] as? String,
                    favoritesOnly: (arguments["favorites_only"] as? Bool) ?? false,
                    unusedOnly: (arguments["unused_only"] as? Bool) ?? false
                )
                payloadJSON = try encodePrettyJSON(res)

            case "rune_search_prompts":
                let query = (arguments["query"] as? String) ?? ""
                let res = try service.searchPrompts(
                    query: query,
                    folder: arguments["folder"] as? String,
                    tag: arguments["tag"] as? String,
                    favoritesOnly: (arguments["favorites_only"] as? Bool) ?? false,
                    limit: (arguments["limit"] as? Int) ?? 25
                )
                payloadJSON = try encodePrettyJSON(res)

            case "rune_read_prompt":
                guard let idOrTitle = arguments["id_or_title"] as? String else {
                    return toolError("Missing required parameter 'id_or_title'.")
                }
                let render = (arguments["render"] as? Bool) ?? false
                let values = (arguments["values"] as? [String: String]) ?? [:]
                let res = try service.readPrompt(idOrTitle: idOrTitle, values: values, render: render)
                payloadJSON = try encodePrettyJSON(res)

            case "rune_save_prompt":
                guard let title = arguments["title"] as? String,
                      let body = arguments["body"] as? String else {
                    return toolError("Missing required parameters 'title' and 'body'.")
                }
                let res = try service.savePrompt(
                    id: arguments["id"] as? String,
                    title: title,
                    body: body,
                    folder: arguments["folder"] as? String,
                    tags: arguments["tags"] as? [String],
                    isFavorite: arguments["favorite"] as? Bool,
                    source: arguments["source"] as? String,
                    target: arguments["target"] as? String
                )
                payloadJSON = try encodePrettyJSON(res)

            case "rune_tag_prompts":
                guard let ids = arguments["ids"] as? [String], !ids.isEmpty else {
                    return toolError("Missing required non-empty array 'ids'.")
                }
                let res = try service.tagPrompts(
                    ids: ids,
                    add: (arguments["add"] as? [String]) ?? [],
                    remove: (arguments["remove"] as? [String]) ?? [],
                    replace: arguments["replace"] as? [String]
                )
                payloadJSON = try encodePrettyJSON(res)

            case "rune_move_prompts":
                guard let ids = arguments["ids"] as? [String], !ids.isEmpty,
                      let toFolder = arguments["to_folder"] as? String else {
                    return toolError("Missing required parameters 'ids' and 'to_folder'.")
                }
                let res = try service.movePrompts(ids: ids, toFolder: toFolder)
                payloadJSON = try encodePrettyJSON(res)

            case "rune_rename_folder":
                guard let from = arguments["from"] as? String,
                      let to = arguments["to"] as? String else {
                    return toolError("Missing required parameters 'from' and 'to'.")
                }
                let res = try service.renameFolder(from: from, to: to)
                payloadJSON = try encodePrettyJSON(res)

            case "rune_set_prompt_metadata":
                guard let ids = arguments["ids"] as? [String], !ids.isEmpty else {
                    return toolError("Missing required non-empty array 'ids'.")
                }
                let rawTarget = arguments["target"] as? String
                let clearTarget = rawTarget?.lowercased() == "clear" || rawTarget?.lowercased() == "none"
                let rawSource = arguments["source"] as? String
                let clearSource = rawSource != nil && rawSource!.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let res = try service.setPromptMetadata(
                    ids: ids,
                    favorite: arguments["favorite"] as? Bool,
                    target: clearTarget ? nil : rawTarget,
                    clearTarget: clearTarget,
                    source: clearSource ? nil : rawSource,
                    clearSource: clearSource
                )
                payloadJSON = try encodePrettyJSON(res)

            case "rune_vault_stats":
                let res = try service.vaultStats()
                payloadJSON = try encodePrettyJSON(res)

            case "rune_list_skills":
                let res = try service.listSkills()
                payloadJSON = try encodePrettyJSON(res)

            case "rune_list_profiles":
                let res = try service.listProfiles(backends: backends)
                payloadJSON = try encodePrettyJSON(res)

            case "rune_apply_profile":
                guard let nameOrID = arguments["name_or_id"] as? String else {
                    return toolError("Missing required parameter 'name_or_id'.")
                }
                let res = try service.applyProfile(
                    nameOrID: nameOrID,
                    skillsOnly: (arguments["skills_only"] as? Bool) ?? false,
                    mcpOnly: (arguments["mcp_only"] as? Bool) ?? false,
                    dryRun: (arguments["dry_run"] as? Bool) ?? false,
                    backends: backends
                )
                payloadJSON = try encodePrettyJSON(res)

            case "rune_save_profile":
                guard let profileName = arguments["name"] as? String else {
                    return toolError("Missing required parameter 'name'.")
                }
                let res = try service.saveProfile(
                    name: profileName,
                    includeMCP: (arguments["include_mcp"] as? Bool) ?? false,
                    overwrite: (arguments["overwrite"] as? Bool) ?? false,
                    backends: backends
                )
                payloadJSON = try encodePrettyJSON(res)

            case "rune_set_skill_mode":
                guard let skills = arguments["skills"] as? [String], !skills.isEmpty,
                      let rawMode = arguments["mode"] as? String else {
                    return toolError("Missing required parameters 'skills' (non-empty array) and 'mode'.")
                }
                let mode = try RuneVaultAgentService.parseSkillMode(rawMode)
                let res = try service.setSkillModes(skills: skills, mode: mode)
                payloadJSON = try encodePrettyJSON(res)

            case "rune_link_skill":
                guard let skill = arguments["skill"] as? String,
                      let rawRuntimes = arguments["runtimes"] as? [String], !rawRuntimes.isEmpty,
                      let enabled = arguments["enabled"] as? Bool else {
                    return toolError("Missing required parameters 'skill', 'runtimes' (non-empty array), and 'enabled'.")
                }
                let runtimes = try rawRuntimes.map(RuneVaultAgentService.parseAgentRuntime)
                let res = try service.linkSkill(slugOrName: skill, runtimes: runtimes, enabled: enabled)
                payloadJSON = try encodePrettyJSON(res)

            case "rune_audit_skills":
                let minSeverity: SkillAuditSeverity?
                if let rawSeverity = arguments["min_severity"] as? String,
                   !rawSeverity.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    minSeverity = try RuneVaultAgentService.parseAuditSeverity(rawSeverity)
                } else {
                    minSeverity = nil
                }
                let res = try service.auditSkills(
                    minSeverity: minSeverity,
                    fixOrphans: (arguments["fix_orphans"] as? Bool) ?? false,
                    backends: backends
                )
                payloadJSON = try encodePrettyJSON(res)

            case "rune_list_mcps":
                let harness: MCPHarness?
                if let rawHarness = arguments["harness"] as? String,
                   !rawHarness.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    harness = try RuneVaultAgentService.parseMCPHarness(rawHarness)
                } else {
                    harness = nil
                }
                let res = try service.listMCPs(harness: harness, backends: backends)
                payloadJSON = try encodePrettyJSON(res)

            case "rune_toggle_mcp":
                guard let server = arguments["server"] as? String,
                      let rawHarness = arguments["harness"] as? String,
                      let enabled = arguments["enabled"] as? Bool else {
                    return toolError("Missing required parameters 'server', 'harness', and 'enabled'.")
                }
                let trimmedHarness = rawHarness.trimmingCharacters(in: .whitespacesAndNewlines)
                let allHarnesses = trimmedHarness.lowercased() == "all"
                let parsedHarness = allHarnesses ? nil : try RuneVaultAgentService.parseMCPHarness(trimmedHarness)
                let res = try service.toggleMCP(
                    server: server,
                    harness: parsedHarness,
                    allHarnesses: allHarnesses,
                    enabled: enabled,
                    backends: backends
                )
                payloadJSON = try encodePrettyJSON(res)

            case "rune_list_vaults":
                let res = try service.listVaults(backends: backends)
                payloadJSON = try encodePrettyJSON(res)

            case "rune_sync_vault":
                let res = try service.syncVault(
                    idOrName: arguments["id_or_name"] as? String,
                    backends: backends
                )
                payloadJSON = try encodePrettyJSON(res)

            default:
                return toolError("Unknown tool: \(name)")
            }

            return [
                "content": [
                    ["type": "text", "text": payloadJSON]
                ],
                "isError": false
            ]
        } catch {
            return toolError(error.localizedDescription)
        }
    }

    private static func toolError(_ message: String) -> [String: Any] {
        [
            "content": [
                ["type": "text", "text": message]
            ],
            "isError": true
        ]
    }

    private static func encodePrettyJSON<T: Encodable>(_ value: T) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(value)
        return String(data: data, encoding: .utf8) ?? "{}"
    }

    private static func encodeJSONRPCResult(id: Any, result: [String: Any]) -> Data? {
        let envelope: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "result": result
        ]
        return try? JSONSerialization.data(withJSONObject: envelope, options: [.withoutEscapingSlashes])
    }

    private static func encodeJSONRPCError(id: Any, code: Int, message: String) -> Data? {
        let envelope: [String: Any] = [
            "jsonrpc": "2.0",
            "id": id,
            "error": [
                "code": code,
                "message": message
            ]
        ]
        return try? JSONSerialization.data(withJSONObject: envelope, options: [.withoutEscapingSlashes])
    }
}
