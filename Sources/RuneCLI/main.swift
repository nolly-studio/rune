import Foundation
import RuneCore

enum CLIError: LocalizedError {
    case usage(String)

    var errorDescription: String? {
        switch self {
        case .usage(let msg): return msg
        }
    }
}

private let cliVersion = "1.1.0"

private func resolveHomeDirectory(
    environment: [String: String] = ProcessInfo.processInfo.environment
) -> URL {
    if let envHome = environment["HOME"]?.trimmingCharacters(in: .whitespacesAndNewlines),
       !envHome.isEmpty {
        return URL(fileURLWithPath: envHome, isDirectory: true).standardizedFileURL
    }
    return FileManager.default.homeDirectoryForCurrentUser
}

private func resolveUserPath(_ rawPath: String, homeDirectory: URL) -> URL {
    let trimmed = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
    if trimmed == "~" {
        return homeDirectory
    }
    if trimmed.hasPrefix("~/") {
        let relative = String(trimmed.dropFirst(2))
        return homeDirectory.appendingPathComponent(relative).standardizedFileURL
    }
    return URL(fileURLWithPath: trimmed).standardizedFileURL
}

private func printError(_ message: String) {
    FileHandle.standardError.write(Data("rune-cli: \(message)\n".utf8))
}

private func emitJSON<T: Encodable>(_ value: T) throws {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    encoder.dateEncodingStrategy = .iso8601
    var data = try encoder.encode(value)
    data.append(0x0A)
    FileHandle.standardOutput.write(data)
}

private func splitCommaList(_ values: [String]) -> [String] {
    values.flatMap { raw in
        raw.split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

private func printHelp() {
    let text = """
    rune-cli — CLI & MCP server for your Rune prompt vault, skills, profiles, MCP servers & vaults

    Usage:
      rune-cli [--vault <path>] <command> [options]

    Prompt Vault Commands:
      vault                                 Show resolved vault path
      vault list [--json]                   List mounted secondary/team vaults
      vault sync [<id-or-name>] [--json]    Sync one or all Git-backed mounted vaults
      list [--folder F] [--tag T] [--pinned] [--unused] [--json]
      search <query> [--folder F] [--tag T] [--limit N] [--json]
      read <id-or-title> [--render] [--var k=v] [--json]
      save --title <T> [--id existing] [--folder F] [--tags a,b]
           [--target D] [--source S] [--favorite] (--body B | --stdin) [--json]
      tag <id...> [--add a,b] [--remove c] [--set x,y] [--json]
      move <id...> --to <folder> [--json]
      folder list [--json]
      folder create <path>
      folder rename <old> <new> [--json]
      pin <id...> [--unpin] [--json]
      target <id...> --set <destination-id | clear> [--json]
      stats [--json]                        Vault summary, tag audit, usage & skill load

    Profile, Skill, MCP & Setup Pack Commands:
      profile list [--json]
      profile show <name-or-id> [--json]
      profile apply <name-or-id> [--skills-only] [--mcp-only] [--dry-run] [--json]
      profile save <name> [--include-mcp] [--overwrite] [--json]
      profile delete <name-or-id> [--json]
      skills [list] [--json]                Installed skills across AI runtimes
      skills mode <slug-or-name...> <on|name|name-only|slash|user-invocable-only|off> [--json]
      skills link <slug-or-name> --to <claude,codex,cursor,gemini> [--unlink] [--json]
      skills audit [--severity error|warning|info] [--fix-orphans] [--json]
      mcp                                   Start stdio Model Context Protocol (MCP) server
      mcp list [--harness <name>] [--json]
      mcp toggle <server> (--harness <name> | --all-harnesses) (--on | --off) [--json]
      pack export-profile <name-or-id> --out <file.runepack> [--folder F] [--no-mcp] [--json]

    General:
      version                               Print version
      help                                  Show this help
    """
    print(text)
}

// MARK: - v1.1 Control Subcommands

private func runProfileCommand(args: [String], service: RuneVaultAgentService) throws {
    guard let sub = args.first else {
        throw CLIError.usage("Usage: rune-cli profile <list | show | apply | save | delete> ...")
    }
    let subArgs = Array(args.dropFirst())

    switch sub {
    case "list":
        var asJSON = false
        for arg in subArgs {
            if arg == "--json" {
                asJSON = true
            } else {
                throw CLIError.usage("Unknown option '\(arg)' for profile list")
            }
        }
        let profiles = try service.listProfiles()
        if asJSON {
            try emitJSON(profiles)
        } else if profiles.isEmpty {
            print("No profiles saved.")
        } else {
            for p in profiles {
                let marker = p.isActive ? "* " : "  "
                let mcpPart = p.includesMCP ? " · \(p.mcpServerCount) MCP" : ""
                print("\(marker)\(p.name)  [\(p.skillCount) skill(s): \(p.onSkillCount) on, \(p.limitedSkillCount) limited\(mcpPart)]  (\(p.id))")
            }
        }

    case "show":
        var nameParts: [String] = []
        var asJSON = false
        for arg in subArgs {
            if arg == "--json" {
                asJSON = true
            } else if arg.hasPrefix("--") {
                throw CLIError.usage("Unknown option '\(arg)' for profile show")
            } else {
                nameParts.append(arg)
            }
        }
        let nameOrID = nameParts.joined(separator: " ")
        guard !nameOrID.isEmpty else {
            throw CLIError.usage("Usage: rune-cli profile show <name-or-id> [--json]")
        }
        let detail = try service.showProfile(nameOrID: nameOrID)
        if asJSON {
            try emitJSON(detail)
        } else {
            let activeBadge = detail.isActive ? " (active)" : ""
            print("\(detail.name)\(activeBadge)")
            print("ID:       \(detail.id)")
            print("Unlisted: \(detail.defaultUnlistedMode)")
            if detail.modes.isEmpty {
                print("Skills:   (none)")
            } else {
                print("Skills (\(detail.modes.count)):")
                for key in detail.modes.keys.sorted() {
                    print("  - \(key): \(detail.modes[key] ?? "off")")
                }
            }
            if let mcpStates = detail.mcpStates {
                if mcpStates.isEmpty {
                    print("MCP:      (included, empty)")
                } else {
                    print("MCP (\(mcpStates.count)):")
                    for server in mcpStates.keys.sorted() {
                        let states = (mcpStates[server] ?? [:])
                            .keys.sorted()
                            .map { "\($0)=\((mcpStates[server]?[$0] ?? false) ? "on" : "off")" }
                            .joined(separator: ", ")
                        print("  - \(server): \(states)")
                    }
                }
            }
        }

    case "apply":
        var nameParts: [String] = []
        var skillsOnly = false
        var mcpOnly = false
        var dryRun = false
        var asJSON = false
        for arg in subArgs {
            switch arg {
            case "--skills-only":
                skillsOnly = true
            case "--mcp-only":
                mcpOnly = true
            case "--dry-run":
                dryRun = true
            case "--json":
                asJSON = true
            default:
                if arg.hasPrefix("--") {
                    throw CLIError.usage("Unknown option '\(arg)' for profile apply")
                }
                nameParts.append(arg)
            }
        }
        let nameOrID = nameParts.joined(separator: " ")
        guard !nameOrID.isEmpty else {
            throw CLIError.usage("Usage: rune-cli profile apply <name-or-id> [--skills-only] [--mcp-only] [--dry-run] [--json]")
        }
        let result = try service.applyProfile(
            nameOrID: nameOrID,
            skillsOnly: skillsOnly,
            mcpOnly: mcpOnly,
            dryRun: dryRun
        )
        if asJSON {
            try emitJSON(result)
        } else {
            let prefix = result.dryRun ? "Dry run for" : "Applied"
            print("\(prefix) profile “\(result.profileName)”:")
            if result.skillChanges.isEmpty && result.mcpChanges.isEmpty {
                print("  No changes needed.")
            } else {
                for change in result.skillChanges {
                    print("  skill \(change.name): \(change.from) -> \(change.to)")
                }
                for change in result.mcpChanges {
                    print("  mcp \(change.server) [\(change.harness)]: \(change.from ? "on" : "off") -> \(change.to ? "on" : "off")")
                }
            }
            if !result.missingSkills.isEmpty {
                print("  Missing skills (not installed in Claude): \(result.missingSkills.joined(separator: ", "))")
            }
            if !result.missingMCPs.isEmpty {
                print("  Missing MCP servers: \(result.missingMCPs.joined(separator: ", "))")
            }
        }

    case "save":
        var nameParts: [String] = []
        var includeMCP = false
        var overwrite = false
        var asJSON = false
        for arg in subArgs {
            switch arg {
            case "--include-mcp":
                includeMCP = true
            case "--overwrite":
                overwrite = true
            case "--json":
                asJSON = true
            default:
                if arg.hasPrefix("--") {
                    throw CLIError.usage("Unknown option '\(arg)' for profile save")
                }
                nameParts.append(arg)
            }
        }
        let name = nameParts.joined(separator: " ")
        guard !name.isEmpty else {
            throw CLIError.usage("Usage: rune-cli profile save <name> [--include-mcp] [--overwrite] [--json]")
        }
        let saved = try service.saveProfile(name: name, includeMCP: includeMCP, overwrite: overwrite)
        if asJSON {
            try emitJSON(saved)
        } else {
            let mcpSuffix = saved.includesMCP ? ", \(saved.mcpStates?.count ?? 0) MCP server(s)" : ""
            print("Saved profile “\(saved.name)” (\(saved.modes.count) skill(s)\(mcpSuffix)).")
        }

    case "delete":
        var nameParts: [String] = []
        var asJSON = false
        for arg in subArgs {
            if arg == "--json" {
                asJSON = true
            } else if arg.hasPrefix("--") {
                throw CLIError.usage("Unknown option '\(arg)' for profile delete")
            } else {
                nameParts.append(arg)
            }
        }
        let nameOrID = nameParts.joined(separator: " ")
        guard !nameOrID.isEmpty else {
            throw CLIError.usage("Usage: rune-cli profile delete <name-or-id> [--json]")
        }
        let deleted = try service.deleteProfile(nameOrID: nameOrID)
        if asJSON {
            try emitJSON(deleted)
        } else {
            print("Deleted profile “\(deleted.deletedName)” (\(deleted.deletedID)).")
        }

    default:
        throw CLIError.usage("Unknown profile subcommand '\(sub)'. Use: list, show, apply, save, delete.")
    }
}

private func runSkillsCommand(args: [String], service: RuneVaultAgentService) throws {
    // Preserve bare `rune-cli skills [--json]` and `rune-cli skills list [--json]`
    if args.isEmpty || args.first == "--json" || args.first == "list" {
        let tail = (args.first == "list") ? Array(args.dropFirst()) : args
        var asJSON = false
        for arg in tail {
            if arg == "--json" {
                asJSON = true
            } else {
                throw CLIError.usage("Unknown option '\(arg)' for skills list")
            }
        }
        let skills = try service.listSkills()
        if asJSON {
            try emitJSON(skills)
        } else if skills.isEmpty {
            print("No skills installed.")
        } else {
            for s in skills {
                let apps = s.linkedRuntimes.isEmpty ? "unlinked" : s.linkedRuntimes.joined(separator: ",")
                print("\(s.slug)  [\(s.claudeMode) · \(apps) · ~\(s.estimatedTokens) tok]  \(s.description)")
            }
        }
        return
    }

    let sub = args[0]
    let subArgs = Array(args.dropFirst())

    switch sub {
    case "mode":
        var positional: [String] = []
        var asJSON = false
        for arg in subArgs {
            if arg == "--json" {
                asJSON = true
            } else if arg.hasPrefix("--") {
                throw CLIError.usage("Unknown option '\(arg)' for skills mode")
            } else {
                positional.append(arg)
            }
        }
        guard positional.count >= 2, let rawMode = positional.last else {
            throw CLIError.usage("Usage: rune-cli skills mode <slug-or-name...> <on|name|name-only|slash|user-invocable-only|off> [--json]")
        }
        let mode = try RuneVaultAgentService.parseSkillMode(rawMode)
        let skillQueries = splitCommaList(Array(positional.dropLast()))
        guard !skillQueries.isEmpty else {
            throw CLIError.usage("Usage: rune-cli skills mode <slug-or-name...> <on|name|name-only|slash|user-invocable-only|off> [--json]")
        }
        let result = try service.setSkillModes(skills: skillQueries, mode: mode)
        if asJSON {
            try emitJSON(result)
        } else {
            for item in result.updated {
                print("\(item.slug) (\(item.name)): \(item.from) -> \(item.to)")
            }
        }

    case "link":
        var positional: [String] = []
        var rawRuntimes: [String] = []
        var unlink = false
        var asJSON = false
        var idx = 0
        while idx < subArgs.count {
            let arg = subArgs[idx]
            if arg == "--to" {
                guard idx + 1 < subArgs.count else { throw CLIError.usage("Missing runtime list for --to") }
                rawRuntimes.append(subArgs[idx + 1])
                idx += 2
            } else if arg.hasPrefix("--to=") {
                rawRuntimes.append(String(arg.dropFirst("--to=".count)))
                idx += 1
            } else if arg == "--unlink" {
                unlink = true
                idx += 1
            } else if arg == "--json" {
                asJSON = true
                idx += 1
            } else if arg.hasPrefix("--") {
                throw CLIError.usage("Unknown option '\(arg)' for skills link")
            } else {
                positional.append(arg)
                idx += 1
            }
        }
        let slugOrName = positional.joined(separator: " ")
        let runtimeTokens = splitCommaList(rawRuntimes)
        guard !slugOrName.isEmpty, !runtimeTokens.isEmpty else {
            throw CLIError.usage("Usage: rune-cli skills link <slug-or-name> --to <claude,codex,cursor,gemini> [--unlink] [--json]")
        }
        let runtimes = try runtimeTokens.map(RuneVaultAgentService.parseAgentRuntime)
        let result = try service.linkSkill(slugOrName: slugOrName, runtimes: runtimes, enabled: !unlink)
        if asJSON {
            try emitJSON(result)
        } else {
            let verb = unlink ? "Unlinked" : "Linked"
            let current = result.linkedRuntimes.isEmpty ? "none" : result.linkedRuntimes.joined(separator: ",")
            print("\(verb) \(result.slug) (\(result.runtimes.joined(separator: ","))) — active runtimes: \(current)")
        }

    case "audit":
        var minSeverity: SkillAuditSeverity?
        var fixOrphans = false
        var asJSON = false
        var idx = 0
        while idx < subArgs.count {
            let arg = subArgs[idx]
            if arg == "--severity" {
                guard idx + 1 < subArgs.count else { throw CLIError.usage("Missing value for --severity") }
                minSeverity = try RuneVaultAgentService.parseAuditSeverity(subArgs[idx + 1])
                idx += 2
            } else if arg.hasPrefix("--severity=") {
                minSeverity = try RuneVaultAgentService.parseAuditSeverity(String(arg.dropFirst("--severity=".count)))
                idx += 1
            } else if arg == "--fix-orphans" {
                fixOrphans = true
                idx += 1
            } else if arg == "--json" {
                asJSON = true
                idx += 1
            } else {
                throw CLIError.usage("Unknown option '\(arg)' for skills audit")
            }
        }
        let report = try service.auditSkills(minSeverity: minSeverity, fixOrphans: fixOrphans)
        if asJSON {
            try emitJSON(report)
        } else {
            print("Skill health score: \(report.healthScore)/100 (\(report.scannedSkillCount) skill(s) scanned)")
            print("Summary: \(report.errorCount) error(s), \(report.warningCount) warning(s), \(report.infoCount) info · potential savings: ~\(report.potentialTokenSavings) tok")
            if !report.prunedOrphanOverrides.isEmpty {
                print("Pruned orphan overrides: \(report.prunedOrphanOverrides.joined(separator: ", "))")
            }
            if report.findings.isEmpty {
                print("No matching findings.")
            } else {
                for finding in report.findings {
                    let savings = finding.estimatedTokenSavings.map { " (save ~\($0) tok)" } ?? ""
                    print("  [\(finding.severity.rawValue.uppercased())] \(finding.title)\(savings) — \(finding.detail)")
                }
            }
        }

    default:
        throw CLIError.usage("Unknown skills subcommand '\(sub)'. Use: list, mode, link, audit.")
    }
}

private func runMCPCommand(args: [String], service: RuneVaultAgentService) throws {
    // Preserve bare `rune-cli mcp` starting the stdio MCP server.
    if args.isEmpty {
        RuneMCPServer.run(service: service)
        return
    }

    let sub = args[0]
    let subArgs = Array(args.dropFirst())

    switch sub {
    case "list":
        var harness: MCPHarness?
        var asJSON = false
        var idx = 0
        while idx < subArgs.count {
            let arg = subArgs[idx]
            if arg == "--harness" {
                guard idx + 1 < subArgs.count else { throw CLIError.usage("Missing value for --harness") }
                harness = try RuneVaultAgentService.parseMCPHarness(subArgs[idx + 1])
                idx += 2
            } else if arg.hasPrefix("--harness=") {
                harness = try RuneVaultAgentService.parseMCPHarness(String(arg.dropFirst("--harness=".count)))
                idx += 1
            } else if arg == "--json" {
                asJSON = true
                idx += 1
            } else {
                throw CLIError.usage("Unknown option '\(arg)' for mcp list")
            }
        }
        let servers = try service.listMCPs(harness: harness)
        if asJSON {
            try emitJSON(servers)
        } else if servers.isEmpty {
            print("No MCP servers found.")
        } else {
            for s in servers {
                let enabledText = s.enabledHarnesses.isEmpty ? "paused" : s.enabledHarnesses.joined(separator: ",")
                let tokenText = s.measuredToolCount.map { "\($0) tools · \(s.estimatedTokens) tok" } ?? "~\(s.estimatedTokens) tok"
                let envText = s.envKeys.isEmpty ? "" : " · \(s.envKeys.count) env key(s)"
                print("\(s.name)  [\(s.transport) · \(enabledText) · \(tokenText)\(envText)]")
            }
        }

    case "toggle":
        var serverParts: [String] = []
        var harness: MCPHarness?
        var allHarnesses = false
        var turnOn = false
        var turnOff = false
        var asJSON = false
        var idx = 0
        while idx < subArgs.count {
            let arg = subArgs[idx]
            if arg == "--harness" {
                guard idx + 1 < subArgs.count else { throw CLIError.usage("Missing value for --harness") }
                let value = subArgs[idx + 1]
                if value.lowercased() == "all" {
                    allHarnesses = true
                } else {
                    harness = try RuneVaultAgentService.parseMCPHarness(value)
                }
                idx += 2
            } else if arg.hasPrefix("--harness=") {
                let value = String(arg.dropFirst("--harness=".count))
                if value.lowercased() == "all" {
                    allHarnesses = true
                } else {
                    harness = try RuneVaultAgentService.parseMCPHarness(value)
                }
                idx += 1
            } else if arg == "--all-harnesses" {
                allHarnesses = true
                idx += 1
            } else if arg == "--on" {
                turnOn = true
                idx += 1
            } else if arg == "--off" {
                turnOff = true
                idx += 1
            } else if arg == "--json" {
                asJSON = true
                idx += 1
            } else if arg.hasPrefix("--") {
                throw CLIError.usage("Unknown option '\(arg)' for mcp toggle")
            } else {
                serverParts.append(arg)
                idx += 1
            }
        }
        let serverName = serverParts.joined(separator: " ")
        guard !serverName.isEmpty else {
            throw CLIError.usage("Usage: rune-cli mcp toggle <server> (--harness <name> | --all-harnesses) (--on | --off) [--json]")
        }
        if turnOn == turnOff {
            throw CLIError.usage("Specify exactly one of --on or --off for mcp toggle.")
        }
        if allHarnesses && harness != nil {
            throw CLIError.usage("Specify either --harness <name> or --all-harnesses, not both.")
        }
        guard allHarnesses || harness != nil else {
            throw CLIError.usage("Specify --harness <name> or --all-harnesses for mcp toggle.")
        }
        let result = try service.toggleMCP(
            server: serverName,
            harness: harness,
            allHarnesses: allHarnesses,
            enabled: turnOn
        )
        if asJSON {
            try emitJSON(result)
        } else {
            let verb = result.enabled ? "Enabled" : "Disabled"
            print("\(verb) MCP server “\(result.server)” in \(result.harnesses.joined(separator: ", ")).")
        }

    default:
        throw CLIError.usage("Unknown mcp subcommand '\(sub)'. Run 'rune-cli mcp' for the stdio server, or use: list, toggle.")
    }
}

private func runVaultCommand(args: [String], vaultURL: URL, service: RuneVaultAgentService) throws {
    // Preserve bare `rune-cli vault [--json]` behavior printing resolved vault path.
    if args.isEmpty || args == ["--json"] {
        if args.contains("--json") {
            try emitJSON(["vaultPath": vaultURL.path])
        } else {
            print(vaultURL.path)
        }
        return
    }

    let sub = args[0]
    let subArgs = Array(args.dropFirst())

    switch sub {
    case "list":
        var asJSON = false
        for arg in subArgs {
            if arg == "--json" {
                asJSON = true
            } else {
                throw CLIError.usage("Unknown option '\(arg)' for vault list")
            }
        }
        let vaults = try service.listVaults()
        if asJSON {
            try emitJSON(vaults)
        } else if vaults.isEmpty {
            print("No mounted vaults configured.")
        } else {
            for v in vaults {
                let enabledTag = v.isEnabled ? "" : " (disabled)"
                print("\(v.id)  —  \(v.name)\(enabledTag)  [\(v.accessMode) · \(v.syncState) · \(v.promptCount) prompt(s)]  \(v.path)")
            }
        }

    case "sync":
        var targetParts: [String] = []
        var asJSON = false
        for arg in subArgs {
            if arg == "--json" {
                asJSON = true
            } else if arg.hasPrefix("--") {
                throw CLIError.usage("Unknown option '\(arg)' for vault sync")
            } else {
                targetParts.append(arg)
            }
        }
        let target = targetParts.joined(separator: " ")
        let results = try service.syncVault(idOrName: target.isEmpty ? nil : target)
        if asJSON {
            try emitJSON(results)
        } else if results.isEmpty {
            print("No mounted vaults synced.")
        } else {
            for r in results {
                let commits = r.commitsPulled > 0 ? " (+\(r.commitsPulled) commit(s))" : ""
                print("\(r.vaultName) (\(r.vaultID)): \(r.status)\(commits) — \(r.message)")
            }
        }

    default:
        throw CLIError.usage("Unknown vault subcommand '\(sub)'. Use: vault [--json], vault list [--json], vault sync [<id-or-name>] [--json].")
    }
}

private func runPackCommand(args: [String], service: RuneVaultAgentService) throws {
    guard let sub = args.first else {
        throw CLIError.usage("Usage: rune-cli pack export-profile <name-or-id> --out <file.runepack> [--folder F] [--no-mcp] [--json]")
    }
    let subArgs = Array(args.dropFirst())

    switch sub {
    case "export-profile":
        var nameParts: [String] = []
        var outPath: String?
        var folderFilter: String?
        var noMCP = false
        var asJSON = false
        var idx = 0
        while idx < subArgs.count {
            let arg = subArgs[idx]
            if arg == "--out" {
                guard idx + 1 < subArgs.count else { throw CLIError.usage("Missing output path for --out") }
                outPath = subArgs[idx + 1]
                idx += 2
            } else if arg.hasPrefix("--out=") {
                outPath = String(arg.dropFirst("--out=".count))
                idx += 1
            } else if arg == "--folder" {
                guard idx + 1 < subArgs.count else { throw CLIError.usage("Missing value for --folder") }
                folderFilter = subArgs[idx + 1]
                idx += 2
            } else if arg.hasPrefix("--folder=") {
                folderFilter = String(arg.dropFirst("--folder=".count))
                idx += 1
            } else if arg == "--no-mcp" {
                noMCP = true
                idx += 1
            } else if arg == "--json" {
                asJSON = true
                idx += 1
            } else if arg.hasPrefix("--") {
                throw CLIError.usage("Unknown option '\(arg)' for pack export-profile")
            } else {
                nameParts.append(arg)
                idx += 1
            }
        }
        let nameOrID = nameParts.joined(separator: " ")
        guard !nameOrID.isEmpty, let rawOut = outPath, !rawOut.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CLIError.usage("Usage: rune-cli pack export-profile <name-or-id> --out <file.runepack> [--folder F] [--no-mcp] [--json]")
        }
        let outputURL = resolveUserPath(rawOut, homeDirectory: service.homeDirectory)
        let result = try service.exportProfilePack(
            nameOrID: nameOrID,
            outputURL: outputURL,
            folderFilter: folderFilter,
            includeMCP: !noMCP
        )
        if asJSON {
            try emitJSON(result)
        } else {
            print("Exported profile “\(result.profileName)” to \(result.outputPath) (\(result.skillCount) skill(s), \(result.promptCount) prompt(s), \(result.mcpServerCount) MCP server(s), \(result.byteCount) bytes).")
        }

    default:
        throw CLIError.usage("Unknown pack subcommand '\(sub)'. Use: export-profile.")
    }
}

// MARK: - Main Entrypoint

private func runCLI() -> Int32 {
    var args = Array(CommandLine.arguments.dropFirst())
    var explicitVaultPath: String? = nil

    // Parse global --vault flag anywhere before or after subcommand
    var filtered: [String] = []
    var i = 0
    while i < args.count {
        if args[i] == "--vault", i + 1 < args.count {
            explicitVaultPath = args[i + 1]
            i += 2
        } else if args[i].hasPrefix("--vault=") {
            explicitVaultPath = String(args[i].dropFirst("--vault=".count))
            i += 1
        } else {
            filtered.append(args[i])
            i += 1
        }
    }
    args = filtered

    guard let command = args.first else {
        printHelp()
        return 0
    }
    let rest = Array(args.dropFirst())

    if command == "help" || command == "--help" || command == "-h" {
        printHelp()
        return 0
    }
    if command == "version" || command == "--version" {
        print("rune-cli \(cliVersion)")
        return 0
    }

    let homeDirectory = resolveHomeDirectory()
    let vaultURL = RuneVaultAgentService.resolveVaultURL(
        explicitPath: explicitVaultPath,
        homeDirectory: homeDirectory
    )
    let service = RuneVaultAgentService(vaultURL: vaultURL, homeDirectory: homeDirectory)

    do {
        switch command {
        case "vault":
            try runVaultCommand(args: rest, vaultURL: vaultURL, service: service)

        case "mcp":
            try runMCPCommand(args: rest, service: service)

        case "profile":
            try runProfileCommand(args: rest, service: service)

        case "pack":
            try runPackCommand(args: rest, service: service)

        case "list":
            var folder: String?
            var tag: String?
            var pinned = false
            var unused = false
            var asJSON = false
            var idx = 0
            while idx < rest.count {
                switch rest[idx] {
                case "--folder":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --folder") }
                    folder = rest[idx + 1]; idx += 2
                case "--tag":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --tag") }
                    tag = rest[idx + 1]; idx += 2
                case "--pinned", "--favorite":
                    pinned = true; idx += 1
                case "--unused":
                    unused = true; idx += 1
                case "--json":
                    asJSON = true; idx += 1
                default:
                    throw CLIError.usage("Unknown option '\(rest[idx])' for list")
                }
            }
            let items = try service.listPrompts(folder: folder, tag: tag, favoritesOnly: pinned, unusedOnly: unused)
            if asJSON {
                try emitJSON(items)
            } else if items.isEmpty {
                print("No prompts found.")
            } else {
                for p in items {
                    let tags = p.tags.isEmpty ? "" : "  [\(p.tags.map { "#\($0)" }.joined(separator: " "))]"
                    let pin = p.isFavorite ? "★ " : ""
                    print("\(pin)\(p.id)  —  \(p.title)\(tags)")
                }
            }

        case "search":
            var queryParts: [String] = []
            var folder: String?
            var tag: String?
            var limit = 25
            var asJSON = false
            var idx = 0
            while idx < rest.count {
                switch rest[idx] {
                case "--folder":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --folder") }
                    folder = rest[idx + 1]; idx += 2
                case "--tag":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --tag") }
                    tag = rest[idx + 1]; idx += 2
                case "--limit":
                    guard idx + 1 < rest.count, let n = Int(rest[idx + 1]) else { throw CLIError.usage("Invalid value for --limit") }
                    limit = n; idx += 2
                case "--json":
                    asJSON = true; idx += 1
                default:
                    queryParts.append(rest[idx]); idx += 1
                }
            }
            let query = queryParts.joined(separator: " ")
            let items = try service.searchPrompts(query: query, folder: folder, tag: tag, limit: limit)
            if asJSON {
                try emitJSON(items)
            } else if items.isEmpty {
                print("No prompts matched “\(query)”.")
            } else {
                for p in items {
                    let tags = p.tags.isEmpty ? "" : "  [\(p.tags.map { "#\($0)" }.joined(separator: " "))]"
                    print("\(p.id)  —  \(p.title)\(tags)")
                }
            }

        case "read":
            var target: String?
            var render = false
            var values: [String: String] = [:]
            var asJSON = false
            var idx = 0
            while idx < rest.count {
                switch rest[idx] {
                case "--render":
                    render = true; idx += 1
                case "--var":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing k=v for --var") }
                    let pair = rest[idx + 1].split(separator: "=", maxSplits: 1).map(String.init)
                    guard pair.count == 2 else { throw CLIError.usage("Expected --var key=value") }
                    values[pair[0]] = pair[1]
                    idx += 2
                case "--json":
                    asJSON = true; idx += 1
                default:
                    if target == nil { target = rest[idx] } else { target! += " " + rest[idx] }
                    idx += 1
                }
            }
            guard let idOrTitle = target, !idOrTitle.isEmpty else {
                throw CLIError.usage("Usage: rune read <id-or-title> [--render] [--var k=v] [--json]")
            }
            let detail = try service.readPrompt(idOrTitle: idOrTitle, values: values, render: render)
            if asJSON {
                try emitJSON(detail)
            } else {
                print(detail.renderedBody ?? detail.body)
            }

        case "save":
            var id: String?
            var title = ""
            var folder: String?
            var tags: [String]?
            var targetDest: String?
            var source: String?
            var favorite: Bool?
            var body: String?
            var readStdin = false
            var asJSON = false
            var idx = 0
            while idx < rest.count {
                switch rest[idx] {
                case "--id":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --id") }
                    id = rest[idx + 1]; idx += 2
                case "--title":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --title") }
                    title = rest[idx + 1]; idx += 2
                case "--folder":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --folder") }
                    folder = rest[idx + 1]; idx += 2
                case "--tags":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --tags") }
                    tags = splitCommaList([rest[idx + 1]]); idx += 2
                case "--target":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --target") }
                    targetDest = rest[idx + 1]; idx += 2
                case "--source":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --source") }
                    source = rest[idx + 1]; idx += 2
                case "--favorite", "--pin":
                    favorite = true; idx += 1
                case "--body":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing value for --body") }
                    body = rest[idx + 1]; idx += 2
                case "--stdin":
                    readStdin = true; idx += 1
                case "--json":
                    asJSON = true; idx += 1
                default:
                    throw CLIError.usage("Unknown option '\(rest[idx])' for save")
                }
            }
            if readStdin {
                let data = FileHandle.standardInput.readDataToEndOfFile()
                body = String(data: data, encoding: .utf8) ?? ""
            }
            guard let finalBody = body else {
                throw CLIError.usage("Provide prompt text via --body <text> or --stdin")
            }
            guard id != nil || !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw CLIError.usage("Provide --title <title> (or --id <existing-id>)")
            }
            let saved = try service.savePrompt(
                id: id,
                title: title,
                body: finalBody,
                folder: folder,
                tags: tags,
                isFavorite: favorite,
                source: source,
                target: targetDest
            )
            if asJSON {
                try emitJSON(saved)
            } else {
                print("Saved \(saved.id)")
            }

        case "tag":
            var ids: [String] = []
            var addRaw: [String] = []
            var removeRaw: [String] = []
            var setRaw: [String]?
            var asJSON = false
            var idx = 0
            while idx < rest.count {
                switch rest[idx] {
                case "--add":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing tags for --add") }
                    addRaw.append(rest[idx + 1]); idx += 2
                case "--remove":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing tags for --remove") }
                    removeRaw.append(rest[idx + 1]); idx += 2
                case "--set":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing tags for --set") }
                    setRaw = splitCommaList([rest[idx + 1]]); idx += 2
                case "--json":
                    asJSON = true; idx += 1
                default:
                    ids.append(rest[idx]); idx += 1
                }
            }
            guard !ids.isEmpty else {
                throw CLIError.usage("Usage: rune tag <id...> [--add a,b] [--remove c] [--set x,y] [--json]")
            }
            let res = try service.tagPrompts(
                ids: ids,
                add: splitCommaList(addRaw),
                remove: splitCommaList(removeRaw),
                replace: setRaw
            )
            if asJSON {
                try emitJSON(res)
            } else {
                print("Updated tags on \(res.updated.count) prompt(s).")
                if !res.notFound.isEmpty {
                    printError("Not found: \(res.notFound.joined(separator: ", "))")
                }
            }

        case "move":
            var ids: [String] = []
            var toFolder: String?
            var asJSON = false
            var idx = 0
            while idx < rest.count {
                switch rest[idx] {
                case "--to":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing destination folder for --to") }
                    toFolder = rest[idx + 1]; idx += 2
                case "--json":
                    asJSON = true; idx += 1
                default:
                    ids.append(rest[idx]); idx += 1
                }
            }
            guard !ids.isEmpty, let dest = toFolder else {
                throw CLIError.usage("Usage: rune move <id...> --to <folder> [--json]")
            }
            let res = try service.movePrompts(ids: ids, toFolder: dest)
            if asJSON {
                try emitJSON(res)
            } else {
                for item in res.moved {
                    print("\(item.oldID) -> \(item.newID)")
                }
                if !res.notFound.isEmpty {
                    printError("Not found: \(res.notFound.joined(separator: ", "))")
                }
            }

        case "folder":
            guard let sub = rest.first else {
                throw CLIError.usage("Usage: rune folder <list | create <path> | rename <old> <new>>")
            }
            let subArgs = Array(rest.dropFirst())
            let asJSON = subArgs.contains("--json")
            let positional = subArgs.filter { $0 != "--json" }
            switch sub {
            case "list":
                let folders = try service.listFolders()
                if asJSON {
                    try emitJSON(folders)
                } else {
                    for f in folders { print(f) }
                }
            case "create":
                guard let path = positional.first else { throw CLIError.usage("Usage: rune folder create <path>") }
                let created = try service.createFolder(path: path)
                if asJSON {
                    try emitJSON(["folder": created])
                } else {
                    print("Created folder \(created)")
                }
            case "rename":
                guard positional.count >= 2 else { throw CLIError.usage("Usage: rune folder rename <old> <new>") }
                let res = try service.renameFolder(from: positional[0], to: positional[1])
                if asJSON {
                    try emitJSON(res)
                } else {
                    print("Renamed \(res.oldFolder) -> \(res.newFolder) (\(res.remappedPromptCount) prompt(s) migrated)")
                }
            default:
                throw CLIError.usage("Unknown folder subcommand '\(sub)'")
            }

        case "pin":
            let asJSON = rest.contains("--json")
            let unpin = rest.contains("--unpin")
            let ids = rest.filter { !$0.hasPrefix("--") }
            guard !ids.isEmpty else { throw CLIError.usage("Usage: rune pin <id...> [--unpin] [--json]") }
            let res = try service.setPromptMetadata(ids: ids, favorite: !unpin)
            if asJSON {
                try emitJSON(res)
            } else {
                print("\(unpin ? "Unpinned" : "Pinned") \(res.updated.count) prompt(s).")
            }

        case "target":
            var ids: [String] = []
            var setTarget: String?
            var asJSON = false
            var idx = 0
            while idx < rest.count {
                switch rest[idx] {
                case "--set":
                    guard idx + 1 < rest.count else { throw CLIError.usage("Missing destination ID for --set") }
                    setTarget = rest[idx + 1]; idx += 2
                case "--json":
                    asJSON = true; idx += 1
                default:
                    ids.append(rest[idx]); idx += 1
                }
            }
            guard !ids.isEmpty, let dest = setTarget else {
                throw CLIError.usage("Usage: rune target <id...> --set <destination-id | clear> [--json]")
            }
            let clear = dest.lowercased() == "clear" || dest.lowercased() == "none"
            let res = try service.setPromptMetadata(ids: ids, target: clear ? nil : dest, clearTarget: clear)
            if asJSON {
                try emitJSON(res)
            } else {
                print("Updated target on \(res.updated.count) prompt(s).")
            }

        case "stats":
            let stats = try service.vaultStats()
            if rest.contains("--json") {
                try emitJSON(stats)
            } else {
                print("Vault:   \(stats.vaultPath)")
                print("Prompts: \(stats.promptCount) (\(stats.pinnedCount) pinned) across \(stats.folderCount) folder(s)")
                print("Tags:    \(stats.tags.count)")
                if !stats.similarTagGroups.isEmpty {
                    print("Possible duplicate tags:")
                    for group in stats.similarTagGroups {
                        print("  - \(group.tags.joined(separator: ", "))")
                    }
                }
                print("Skills:  \(stats.skillCount) (\(stats.claudeActiveSkillCount) on in Claude, ~\(stats.claudeEstimatedTokens) tok, \(stats.claudeContextLoadBand))")
            }

        case "skills":
            try runSkillsCommand(args: rest, service: service)

        default:
            throw CLIError.usage("Unknown command '\(command)'. Run 'rune-cli help' for usage.")
        }
        return 0
    } catch {
        printError(error.localizedDescription)
        return 1
    }
}

exit(runCLI())
