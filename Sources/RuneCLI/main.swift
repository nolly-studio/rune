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
    rune-cli — CLI & MCP server for your Rune prompt vault and skills

    Usage:
      rune-cli [--vault <path>] <command> [options]

    Commands:
      vault                                 Show resolved vault path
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
      skills list [--json]                  Installed skills across AI runtimes
      mcp                                   Start stdio Model Context Protocol (MCP) server
      version                               Print version
      help                                  Show this help
    """
    print(text)
}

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
        print("rune-cli 1.0.0")
        return 0
    }

    let vaultURL = RuneVaultAgentService.resolveVaultURL(explicitPath: explicitVaultPath)
    let service = RuneVaultAgentService(vaultURL: vaultURL)

    do {
        switch command {
        case "vault":
            if rest.contains("--json") {
                try emitJSON(["vaultPath": vaultURL.path])
            } else {
                print(vaultURL.path)
            }

        case "mcp":
            RuneMCPServer.run(service: service)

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
            let asJSON = rest.contains("--json")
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
