import Foundation

/// Pure-Swift `skills.sh` directory browser, GitHub skill stager/installer, and update checker.
/// Uses only `URLSession` + `CryptoKit` (via `SkillLockStore`) with zero shell/`npx` subprocesses.
public struct SkillsRegistryService: Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Curated Offline / Default Popular Skills

    public static let curatedFallbackSkills: [RegistrySkillSummary] = [
        RegistrySkillSummary(
            id: "anthropics/skills/frontend-design",
            skillId: "frontend-design",
            name: "frontend-design",
            source: "anthropics/skills",
            installs: nil,
            description: "Create distinctive, production-grade web interfaces with strong typography and craft."
        ),
        RegistrySkillSummary(
            id: "anthropics/skills/docx",
            skillId: "docx",
            name: "docx",
            source: "anthropics/skills",
            installs: nil,
            description: "Create, edit, and analyze formatted Word documents (.docx) with clean layout and comments."
        ),
        RegistrySkillSummary(
            id: "anthropics/skills/pdf",
            skillId: "pdf",
            name: "pdf",
            source: "anthropics/skills",
            installs: nil,
            description: "Extract text and tables, merge, fill forms, and generate polished PDF files."
        ),
        RegistrySkillSummary(
            id: "anthropics/skills/pptx",
            skillId: "pptx",
            name: "pptx",
            source: "anthropics/skills",
            installs: nil,
            description: "Design and edit structured PowerPoint slide decks with clear visual hierarchy."
        ),
        RegistrySkillSummary(
            id: "anthropics/skills/xlsx",
            skillId: "xlsx",
            name: "xlsx",
            source: "anthropics/skills",
            installs: nil,
            description: "Build and audit spreadsheets with reliable formulas, formatting, and summaries."
        ),
        RegistrySkillSummary(
            id: "anthropics/skills/skill-creator",
            skillId: "skill-creator",
            name: "skill-creator",
            source: "anthropics/skills",
            installs: nil,
            description: "Guide for designing, structuring, and refining reusable AI agent skills."
        ),
        RegistrySkillSummary(
            id: "vercel-labs/agent-skills/web-design-guidelines",
            skillId: "web-design-guidelines",
            name: "web-design-guidelines",
            source: "vercel-labs/agent-skills",
            installs: nil,
            description: "Review UI code for accessibility, interaction quality, and web interface best practices."
        ),
        RegistrySkillSummary(
            id: "vercel-labs/agent-skills/vercel-react-best-practices",
            skillId: "vercel-react-best-practices",
            name: "vercel-react-best-practices",
            source: "vercel-labs/agent-skills",
            installs: nil,
            description: "Performance and architecture best practices for modern React and Next.js applications."
        )
    ]

    // MARK: - Search

    public func search(query: String) async throws -> [RegistrySkillSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)

        var components = URLComponents(string: "https://skills.sh/api/search")!
        components.queryItems = [
            URLQueryItem(name: "q", value: trimmed),
            URLQueryItem(name: "limit", value: "30")
        ]

        guard let url = components.url else {
            return filteredFallback(for: trimmed)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        request.setValue("Rune-macOS", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                if trimmed.isEmpty {
                    return Self.curatedFallbackSkills
                }
                let fallback = filteredFallback(for: trimmed)
                if !fallback.isEmpty { return fallback }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                throw SkillRegistryError.httpError(statusCode: status, message: "skills.sh search unavailable")
            }

            let decoded = try Self.decodeSearchResponse(data)
            if decoded.isEmpty && trimmed.isEmpty {
                return Self.curatedFallbackSkills
            }
            return decoded
        } catch let error as SkillRegistryError {
            if trimmed.isEmpty {
                return Self.curatedFallbackSkills
            }
            throw error
        } catch {
            let fallback = filteredFallback(for: trimmed)
            if trimmed.isEmpty || !fallback.isEmpty {
                return fallback
            }
            throw SkillRegistryError.networkError(error.localizedDescription)
        }
    }

    /// Defensively decodes both `{ "skills": [...] }` (or `results`/`data`) and top-level `[...]` JSON arrays.
    public static func decodeSearchResponse(_ data: Data) throws -> [RegistrySkillSummary] {
        guard !data.isEmpty else { return [] }
        let jsonObject: Any
        do {
            jsonObject = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw SkillRegistryError.decodingError(error.localizedDescription)
        }

        let rawArray: [Any]
        if let topArray = jsonObject as? [Any] {
            rawArray = topArray
        } else if let dict = jsonObject as? [String: Any] {
            if let skills = dict["skills"] as? [Any] {
                rawArray = skills
            } else if let results = dict["results"] as? [Any] {
                rawArray = results
            } else if let nested = dict["data"] as? [Any] {
                rawArray = nested
            } else {
                rawArray = []
            }
        } else {
            throw SkillRegistryError.decodingError("Expected JSON array or object with skills list")
        }

        var summaries: [RegistrySkillSummary] = []
        var seenIDs: Set<String> = []

        for item in rawArray {
            guard let dict = item as? [String: Any] else { continue }
            guard let summary = parseSearchSummaryDict(dict) else { continue }
            if seenIDs.insert(summary.id).inserted {
                summaries.append(summary)
            }
        }

        return summaries
    }

    private static func parseSearchSummaryDict(_ dict: [String: Any]) -> RegistrySkillSummary? {
        let rawID = (dict["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSource = (
            (dict["source"] as? String) ??
            (dict["topSource"] as? String) ??
            (dict["repo"] as? String) ??
            (dict["repository"] as? String)
        )?.trimmingCharacters(in: .whitespacesAndNewlines)

        let explicitSkillId = (
            (dict["skillId"] as? String) ??
            (dict["skill_id"] as? String) ??
            (dict["slug"] as? String)
        )?.trimmingCharacters(in: .whitespacesAndNewlines)

        let rawName = (
            (dict["name"] as? String) ??
            (dict["title"] as? String)
        )?.trimmingCharacters(in: .whitespacesAndNewlines)

        // Infer source and skillId from composite id ("owner/repo/skill") when fields are partial
        var resolvedSource = rawSource ?? ""
        var resolvedSkillId = explicitSkillId ?? ""

        if let rawID, !rawID.isEmpty {
            let parts = rawID.split(separator: "/").map(String.init)
            if resolvedSource.isEmpty && parts.count >= 2 {
                resolvedSource = "\(parts[0])/\(parts[1])"
            }
            if resolvedSkillId.isEmpty {
                resolvedSkillId = parts.last ?? rawID
            }
        }

        if resolvedSkillId.isEmpty, let rawName, !rawName.isEmpty {
            resolvedSkillId = SkillStore.slugifySkillName(rawName)
        }

        guard !resolvedSource.isEmpty, !resolvedSkillId.isEmpty else {
            return nil
        }

        let resolvedName = (rawName?.isEmpty == false ? rawName! : resolvedSkillId)
        let resolvedID = (rawID?.isEmpty == false ? rawID! : "\(resolvedSource)/\(resolvedSkillId)")

        let installs: Int? = {
            if let num = dict["installs"] as? Int { return num }
            if let num = dict["installCount"] as? Int { return num }
            if let num = dict["downloads"] as? Int { return num }
            if let num = dict["installs"] as? Double { return Int(num) }
            if let str = dict["installs"] as? String, let parsed = Int(str) { return parsed }
            return nil
        }()

        let description = (
            (dict["description"] as? String) ??
            (dict["summary"] as? String)
        )?.trimmingCharacters(in: .whitespacesAndNewlines)

        return RegistrySkillSummary(
            id: resolvedID,
            skillId: resolvedSkillId,
            name: resolvedName,
            source: resolvedSource,
            installs: installs,
            description: description?.isEmpty == true ? nil : description
        )
    }

    private func filteredFallback(for query: String) -> [RegistrySkillSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return Self.curatedFallbackSkills }
        let tokens = trimmed.split(separator: " ").map(String.init)
        return Self.curatedFallbackSkills.filter { item in
            let haystack = "\(item.name) \(item.skillId) \(item.source) \(item.description ?? "")".lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }
    }

    // MARK: - Source Parsing

    public func parseSource(_ input: String) throws -> ParsedSkillSource {
        try Self.parseSource(input)
    }

    public static func parseSource(_ input: String) throws -> ParsedSkillSource {
        var trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw SkillRegistryError.invalidSource(trimmed)
        }

        // Allow pasting an entire `npx skills add <source> [--skill <name>] [-y]` command cleanly
        var extractedCLISkillFlag: String? = nil
        for prefix in ["npx skills add ", "npx skills i ", "npx skills install "] {
            if trimmed.lowercased().hasPrefix(prefix) {
                let rest = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                let tokens = rest.split(whereSeparator: \.isWhitespace).map(String.init)
                var positionalSource: String? = nil
                var idx = 0
                while idx < tokens.count {
                    let token = tokens[idx]
                    if (token == "--skill" || token == "-s"), idx + 1 < tokens.count {
                        extractedCLISkillFlag = tokens[idx + 1]
                        idx += 2
                        continue
                    }
                    if token.hasPrefix("--skill=") {
                        extractedCLISkillFlag = String(token.dropFirst("--skill=".count))
                        idx += 1
                        continue
                    }
                    if token.hasPrefix("-") {
                        idx += 1
                        continue
                    }
                    if positionalSource == nil {
                        positionalSource = token
                    }
                    idx += 1
                }
                trimmed = positionalSource ?? ""
                break
            }
        }

        guard !trimmed.isEmpty,
              !trimmed.unicodeScalars.contains(where: { $0.value < 0x20 || $0.value == 0x7F }) else {
            throw SkillRegistryError.invalidSource(trimmed)
        }

        let lowered = trimmed.lowercased()

        // 1. Explicit SSH / custom git protocols -> CLI escape hatch
        if lowered.hasPrefix("git@") ||
            lowered.hasPrefix("ssh://") ||
            lowered.hasPrefix("git://") ||
            lowered.hasPrefix("file://") ||
            lowered.hasPrefix("gitlab:") ||
            lowered.hasPrefix("bitbucket:") {
            throw SkillRegistryError.unsupportedRemoteSource(cliCommand: makeSafeCLICommand(for: trimmed))
        }

        // 2. HTTP / HTTPS URLs
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://") {
            guard let url = URL(string: trimmed), let host = url.host?.lowercased() else {
                throw SkillRegistryError.invalidSource(trimmed)
            }

            let pathParts = url.path
                .split(separator: "/")
                .map(String.init)
                .filter { !$0.isEmpty }

            if host == "skills.sh" || host == "www.skills.sh" {
                if pathParts.count >= 2 && pathParts[0].lowercased() == "p" {
                    let packID = pathParts[1]
                    guard isValidSlugToken(packID) else {
                        throw SkillRegistryError.invalidSource(trimmed)
                    }
                    return .skillsPack(packID: packID)
                }
                guard pathParts.count >= 2 else {
                    throw SkillRegistryError.invalidSource(trimmed)
                }
                let owner = pathParts[0]
                let repo = stripGitSuffix(pathParts[1])
                let skill = (pathParts.count >= 3 ? pathParts[2] : nil) ?? extractedCLISkillFlag
                guard isValidSlugToken(owner), isValidSlugToken(repo) else {
                    throw SkillRegistryError.invalidSource(trimmed)
                }
                return .github(owner: owner, repo: repo, skillFilter: skill)
            }

            if host == "github.com" || host == "www.github.com" {
                guard pathParts.count >= 2 else {
                    throw SkillRegistryError.invalidSource(trimmed)
                }
                let owner = pathParts[0]
                let rawRepoPart = pathParts[1]
                let repoParts = rawRepoPart.split(separator: "@", maxSplits: 1).map(String.init)
                let repo = stripGitSuffix(repoParts[0])
                var skillFilter = (repoParts.count == 2 && !repoParts[1].isEmpty ? repoParts[1] : nil) ?? extractedCLISkillFlag
                var branch: String? = nil
                var subpath: String? = nil

                if pathParts.count >= 4 && (pathParts[2] == "tree" || pathParts[2] == "blob") {
                    branch = pathParts[3]
                    if pathParts.count > 4 {
                        var subParts = Array(pathParts[4...])
                        if pathParts[2] == "blob", subParts.last?.caseInsensitiveCompare("SKILL.md") == .orderedSame {
                            subParts.removeLast()
                        }
                        if !subParts.isEmpty {
                            subpath = subParts.joined(separator: "/")
                        }
                    }
                } else if pathParts.count >= 3 {
                    let third = pathParts[2].lowercased()
                    let reserved: Set<String> = ["issues", "pulls", "actions", "releases", "wiki", "settings", "commits", "branches"]
                    if !reserved.contains(third) && skillFilter == nil {
                        skillFilter = pathParts[2]
                    }
                }

                guard isValidSlugToken(owner), isValidSlugToken(repo) else {
                    throw SkillRegistryError.invalidSource(trimmed)
                }
                return .github(owner: owner, repo: repo, skillFilter: skillFilter, branch: branch, subpath: subpath)
            }

            // Any other host (GitLab, Bitbucket, self-hosted git, enterprise) -> CLI escape hatch
            throw SkillRegistryError.unsupportedRemoteSource(cliCommand: makeSafeCLICommand(for: trimmed))
        }

        // 3. Domainless shorthand with `skills.sh/...` or `github.com/...`
        if lowered.hasPrefix("skills.sh/") || lowered.hasPrefix("github.com/") {
            let parsed = try parseSource("https://\(trimmed)")
            if let flag = extractedCLISkillFlag, case .github(let o, let r, nil, let b, let s) = parsed {
                return .github(owner: o, repo: r, skillFilter: flag, branch: b, subpath: s)
            }
            return parsed
        }

        // 4. Shorthand `owner/repo`, `owner/repo@skill`, or `owner/repo/skill`
        if trimmed.contains(":") {
            throw SkillRegistryError.unsupportedRemoteSource(cliCommand: makeSafeCLICommand(for: trimmed))
        }

        let atParts = trimmed.split(separator: "@", maxSplits: 1).map(String.init)
        let repoSegment = atParts[0]
        let atSkill = atParts.count == 2 && !atParts[1].isEmpty ? atParts[1] : nil

        let slashParts = repoSegment.split(separator: "/").map(String.init)
        guard slashParts.count == 2 || (slashParts.count == 3 && atSkill == nil) else {
            throw SkillRegistryError.invalidSource(trimmed)
        }

        let owner = slashParts[0]
        let repo = stripGitSuffix(slashParts[1])
        let skillFilter = atSkill ?? (slashParts.count == 3 ? slashParts[2] : nil) ?? extractedCLISkillFlag

        guard isValidSlugToken(owner), isValidSlugToken(repo) else {
            throw SkillRegistryError.invalidSource(trimmed)
        }

        return .github(owner: owner, repo: repo, skillFilter: skillFilter)
    }

    private static func makeSafeCLICommand(for source: String) -> String {
        let safeCharacters = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._/:@+-~%")
        if source.unicodeScalars.allSatisfy({ safeCharacters.contains($0) }) {
            return "npx skills add \(source)"
        }
        let escaped = source.replacingOccurrences(of: "'", with: "'\\''")
        return "npx skills add '\(escaped)'"
    }

    private static func stripGitSuffix(_ value: String) -> String {
        value.hasSuffix(".git") ? String(value.dropLast(4)) : value
    }

    private static func isValidSlugToken(_ token: String) -> Bool {
        guard !token.isEmpty, token != ".", token != ".." else { return false }
        return token.unicodeScalars.allSatisfy { scalar in
            (scalar.value >= 65 && scalar.value <= 90) ||
            (scalar.value >= 97 && scalar.value <= 122) ||
            (scalar.value >= 48 && scalar.value <= 57) ||
            scalar == "-" || scalar == "_" || scalar == "."
        }
    }

    // MARK: - Staging & Download (Pure Swift URLSession)

    public func stageInstall(
        sourceInput: String,
        skillId: String? = nil,
        skillStore: SkillStore = SkillStore()
    ) async throws -> [StagedSkillInstall] {
        let parsed = try Self.parseSource(sourceInput)
        return try await stageInstall(source: parsed, skillId: skillId, skillStore: skillStore)
    }

    public func stageInstall(
        source: ParsedSkillSource,
        skillId: String? = nil,
        skillStore: SkillStore = SkillStore()
    ) async throws -> [StagedSkillInstall] {
        switch source {
        case .skillsPack(let packID):
            return try await stageSkillsPack(packID: packID, skillStore: skillStore)
        case .github(let owner, let repo, let parsedFilter, let explicitBranch, let subpath):
            let effectiveFilter = skillId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? skillId?.trimmingCharacters(in: .whitespacesAndNewlines)
                : parsedFilter
            return try await stageGitHubSource(
                owner: owner,
                repo: repo,
                skillFilter: effectiveFilter,
                explicitBranch: explicitBranch,
                subpath: subpath,
                skillStore: skillStore
            )
        }
    }

    private func stageSkillsPack(packID: String, skillStore: SkillStore) async throws -> [StagedSkillInstall] {
        guard Self.isValidSlugToken(packID),
              let encodedPackID = packID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed),
              let url = URL(string: "https://skills.sh/p/\(encodedPackID)") else {
            throw SkillRegistryError.packResolutionFailed(packID)
        }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Rune-macOS", forHTTPHeaderField: "User-Agent")
        request.setValue("application/json, text/html;q=0.9", forHTTPHeaderField: "Accept")

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw SkillRegistryError.networkError(error.localizedDescription)
        }

        guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            throw SkillRegistryError.packResolutionFailed(packID)
        }

        var targets: [ParsedSkillSource] = []

        // 1. Try JSON payload (if skills.sh returns JSON pack entries) — restrict to direct GitHub skills (no recursive packs)
        if let summaries = try? Self.decodeSearchResponse(data), !summaries.isEmpty {
            for summary in summaries {
                if let parsed = try? Self.parseSource("\(summary.source)@\(summary.skillId)"),
                   case .github = parsed {
                    targets.append(parsed)
                }
            }
        }

        // 2. Fallback: scrape `skills.sh/<owner>/<repo>/<skill>` references from HTML
        if targets.isEmpty, let html = String(data: data, encoding: .utf8) {
            let pattern = #"https://skills\.sh/([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)/([A-Za-z0-9._-]+)"#
            if let regex = try? NSRegularExpression(pattern: pattern) {
                let ns = html as NSString
                let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
                var seen: Set<String> = []
                for match in matches where match.numberOfRanges == 4 {
                    let owner = ns.substring(with: match.range(at: 1))
                    let repo = ns.substring(with: match.range(at: 2))
                    let skill = ns.substring(with: match.range(at: 3))
                    guard owner.lowercased() != "p", owner.lowercased() != "api" else { continue }
                    let key = "\(owner)/\(repo)/\(skill)".lowercased()
                    if seen.insert(key).inserted {
                        targets.append(.github(owner: owner, repo: repo, skillFilter: skill))
                    }
                }
            }
        }

        guard !targets.isEmpty else {
            throw SkillRegistryError.packResolutionFailed(packID)
        }

        var staged: [StagedSkillInstall] = []
        for target in targets.prefix(12) {
            guard case .github(let owner, let repo, let skillFilter, let branch, let subpath) = target else { continue }
            let batch = try await stageGitHubSource(
                owner: owner,
                repo: repo,
                skillFilter: skillFilter,
                explicitBranch: branch,
                subpath: subpath,
                skillStore: skillStore
            )
            staged.append(contentsOf: batch)
        }

        guard !staged.isEmpty else {
            throw SkillRegistryError.packResolutionFailed(packID)
        }
        return staged
    }

    private struct GitHubTreeResponse: Decodable, Sendable {
        struct Entry: Decodable, Sendable {
            let path: String
            let type: String
            let sha: String
            let mode: String?
            let size: Int?
        }
        let sha: String
        let tree: [Entry]
    }

    private struct GitHubRepoMetadata: Decodable, Sendable {
        let defaultBranch: String?

        private enum CodingKeys: String, CodingKey {
            case defaultBranch = "default_branch"
        }
    }

    private func fetchGitHubDefaultBranch(owner: String, repo: String) async throws -> String? {
        guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue("Rune-macOS", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse else { return nil }
        if http.statusCode == 403 || http.statusCode == 429 {
            let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining")
            if remaining == "0" || http.statusCode == 429 {
                throw SkillRegistryError.rateLimited(resetHint: nil)
            }
            return nil
        }
        guard (200...299).contains(http.statusCode) else { return nil }
        let decoded = try? JSONDecoder().decode(GitHubRepoMetadata.self, from: data)
        let branch = decoded?.defaultBranch?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (branch?.isEmpty == false) ? branch : nil
    }

    private func fetchGitHubTree(
        owner: String,
        repo: String,
        explicitBranch: String?
    ) async throws -> (branch: String, tree: GitHubTreeResponse) {
        var candidateBranches = explicitBranch.map { [$0] } ?? ["main", "master"]
        var checkedDefaultBranch = explicitBranch != nil
        var lastError: SkillRegistryError = .repositoryNotFound("\(owner)/\(repo)")

        var idx = 0
        while idx < candidateBranches.count {
            let branch = candidateBranches[idx]
            idx += 1
            let encodedBranch = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
            guard let url = URL(string: "https://api.github.com/repos/\(owner)/\(repo)/git/trees/\(encodedBranch)?recursive=1") else {
                continue
            }

            var request = URLRequest(url: url)
            request.timeoutInterval = 15
            request.setValue("Rune-macOS", forHTTPHeaderField: "User-Agent")
            request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")

            let data: Data
            let response: URLResponse
            do {
                (data, response) = try await session.data(for: request)
            } catch {
                throw SkillRegistryError.networkError(error.localizedDescription)
            }

            guard let http = response as? HTTPURLResponse else {
                throw SkillRegistryError.networkError("Invalid HTTP response")
            }

            switch http.statusCode {
            case 200...299:
                do {
                    let decoded = try JSONDecoder().decode(GitHubTreeResponse.self, from: data)
                    return (branch, decoded)
                } catch {
                    throw SkillRegistryError.decodingError(error.localizedDescription)
                }
            case 403, 429:
                let remaining = http.value(forHTTPHeaderField: "X-RateLimit-Remaining")
                if remaining == "0" || http.statusCode == 429 {
                    throw SkillRegistryError.rateLimited(resetHint: nil)
                }
                lastError = .httpError(statusCode: http.statusCode, message: "Access denied for \(owner)/\(repo)")
            case 404:
                lastError = .repositoryNotFound("\(owner)/\(repo)")
                if idx == candidateBranches.count, !checkedDefaultBranch {
                    checkedDefaultBranch = true
                    if let fallbackDefault = try await fetchGitHubDefaultBranch(owner: owner, repo: repo),
                       !candidateBranches.contains(fallbackDefault) {
                        candidateBranches.append(fallbackDefault)
                    }
                }
                continue
            default:
                lastError = .httpError(statusCode: http.statusCode, message: "GitHub API error")
            }
        }

        throw lastError
    }

    private func stageGitHubSource(
        owner: String,
        repo: String,
        skillFilter: String?,
        explicitBranch: String?,
        subpath: String?,
        skillStore: SkillStore
    ) async throws -> [StagedSkillInstall] {
        let (branch, treeResponse) = try await fetchGitHubTree(owner: owner, repo: repo, explicitBranch: explicitBranch)
        let blobs = treeResponse.tree.filter { $0.type == "blob" }
        let treeSHAByPath = Dictionary(
            treeResponse.tree.filter { $0.type == "tree" }.map { ($0.path, $0.sha) },
            uniquingKeysWith: { first, _ in first }
        )

        // Locate all SKILL.md files in the repo
        var skillEntries = blobs.filter { entry in
            entry.path == "SKILL.md" || entry.path.hasSuffix("/SKILL.md")
        }

        if let subpath, !subpath.isEmpty {
            let cleanSub = subpath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            skillEntries = skillEntries.filter { entry in
                entry.path == "\(cleanSub)/SKILL.md" || entry.path.hasPrefix("\(cleanSub)/")
            }
        }

        guard !skillEntries.isEmpty else {
            throw SkillRegistryError.noSkillsFound("\(owner)/\(repo)")
        }

        // Filter to a specific skill if requested
        if let filter = skillFilter, !filter.isEmpty {
            let lowerFilter = filter.lowercased()
            let slugFilter = SkillStore.slugifySkillName(filter)
            let matched = skillEntries.filter { entry in
                let dirPath = directoryPrefix(forSkillMarkdownPath: entry.path)
                let folderName = dirPath.isEmpty ? repo : (dirPath as NSString).lastPathComponent
                return folderName.lowercased() == lowerFilter ||
                    SkillStore.slugifySkillName(folderName) == slugFilter ||
                    dirPath.lowercased() == lowerFilter ||
                    dirPath.lowercased().hasSuffix("/\(lowerFilter)")
            }

            if !matched.isEmpty {
                skillEntries = matched
            } else if skillEntries.count > 1 {
                throw SkillRegistryError.skillNotFound(skillId: filter, source: "\(owner)/\(repo)")
            }
        }

        // Cap multi-skill repo preview batches to keep downloads responsive
        let limitedEntries = Array(skillEntries.prefix(20))
        let canonicalSource = "\(owner)/\(repo)"
        let sourceURL = "https://github.com/\(owner)/\(repo).git"
        let fm = FileManager.default

        var stagedResults: [StagedSkillInstall] = []
        for skillEntry in limitedEntries {
            let dirPrefix = directoryPrefix(forSkillMarkdownPath: skillEntry.path)
            let rawFolderSlug = dirPrefix.isEmpty ? repo : (dirPrefix as NSString).lastPathComponent
            let remoteTreeSHA = dirPrefix.isEmpty ? skillEntry.sha : (treeSHAByPath[dirPrefix] ?? skillEntry.sha)

            let skillBlobs = selectBlobsForSkill(dirPrefix: dirPrefix, allBlobs: blobs)
            let downloadedFiles = try await downloadBlobsInParallel(
                owner: owner,
                repo: repo,
                branch: branch,
                dirPrefix: dirPrefix,
                blobs: skillBlobs
            )

            // Reject case-insensitive path collisions (e.g. SKILL.md + skill.md on APFS) before review
            var seenLowercasePaths = Set<String>()
            for path in downloadedFiles.keys {
                let normalized = path.replacingOccurrences(of: "\\", with: "/")
                guard Self.isSafeRelativePath(normalized) else {
                    throw SkillRegistryError.invalidSkillPackage("Unsafe file path “\(path)” in skill package.")
                }
                guard seenLowercasePaths.insert(normalized.lowercased()).inserted else {
                    throw SkillRegistryError.invalidSkillPackage("Conflicting file paths differing only by letter case (“\(path)”).")
                }
            }

            let prefixWithSlash = dirPrefix.isEmpty ? "" : dirPrefix + "/"
            let executablePaths = Set(skillBlobs.compactMap { blob -> String? in
                guard blob.mode == "100755" else { return nil }
                let rel = prefixWithSlash.isEmpty ? blob.path : String(blob.path.dropFirst(prefixWithSlash.count))
                return rel.isEmpty ? nil : rel
            })

            guard let skillMDData = downloadedFiles["SKILL.md"],
                  let rawSkillMarkdown = String(data: skillMDData, encoding: .utf8) else {
                throw SkillRegistryError.invalidSkillPackage("Missing readable UTF-8 SKILL.md")
            }

            let parsed = FrontmatterParser.parse(rawSkillMarkdown)
            let frontmatterName = parsed.fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let slugSource = (dirPrefix.isEmpty && !frontmatterName.isEmpty) ? frontmatterName : rawFolderSlug
            let slug = SkillStore.slugifySkillName(slugSource)
            let displayName = frontmatterName.isEmpty ? slug : frontmatterName
            let description = parsed.fields["description"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

            let computedHash = SkillLockStore.computeContentHash(files: downloadedFiles)
            let safety = SkillSafetyReport.analyze(files: downloadedFiles, executablePaths: executablePaths)
            let existingPath = skillStore.canonicalSkillsDirectory
                .appendingPathComponent(slug, isDirectory: true)
                .appendingPathComponent("SKILL.md")
                .path
            let alreadyInstalled = fm.fileExists(atPath: existingPath)

            stagedResults.append(
                StagedSkillInstall(
                    slug: slug,
                    name: displayName,
                    description: description,
                    source: canonicalSource,
                    sourceURL: sourceURL,
                    skillPath: skillEntry.path,
                    rawSkillMarkdown: rawSkillMarkdown,
                    files: downloadedFiles,
                    computedHash: computedHash,
                    safety: safety,
                    alreadyInstalled: alreadyInstalled,
                    remoteTreeSHA: remoteTreeSHA
                )
            )
        }

        return stagedResults.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func directoryPrefix(forSkillMarkdownPath skillPath: String) -> String {
        if skillPath == "SKILL.md" { return "" }
        if skillPath.hasSuffix("/SKILL.md") {
            return String(skillPath.dropLast("/SKILL.md".count))
        }
        return (skillPath as NSString).deletingLastPathComponent
    }

    private func selectBlobsForSkill(
        dirPrefix: String,
        allBlobs: [GitHubTreeResponse.Entry]
    ) -> [GitHubTreeResponse.Entry] {
        let maxFileBytes = 2 * 1024 * 1024
        let maxFilesPerSkill = 80

        let matching: [GitHubTreeResponse.Entry]
        if dirPrefix.isEmpty {
            // Root-level skill: fetch SKILL.md and standard skill asset subfolders only
            let allowedSubfolders = ["references/", "scripts/", "assets/", "examples/", "resources/"]
            matching = allBlobs.filter { entry in
                if entry.path == "SKILL.md" { return true }
                return allowedSubfolders.contains(where: { entry.path.hasPrefix($0) })
            }
        } else {
            let prefixWithSlash = dirPrefix + "/"
            matching = allBlobs.filter { $0.path.hasPrefix(prefixWithSlash) }
        }

        return Array(
            matching
                .filter { ($0.size ?? 0) <= maxFileBytes }
                .prefix(maxFilesPerSkill)
        )
    }

    private func downloadBlobsInParallel(
        owner: String,
        repo: String,
        branch: String,
        dirPrefix: String,
        blobs: [GitHubTreeResponse.Entry]
    ) async throws -> [String: Data] {
        let session = self.session
        let prefixWithSlash = dirPrefix.isEmpty ? "" : dirPrefix + "/"

        return try await withThrowingTaskGroup(of: (String, Data).self) { group in
            for blob in blobs {
                let relativePath = prefixWithSlash.isEmpty
                    ? blob.path
                    : String(blob.path.dropFirst(prefixWithSlash.count))
                guard !relativePath.isEmpty else { continue }

                group.addTask {
                    let encodedPath = blob.path
                        .split(separator: "/")
                        .map { segment in
                            String(segment).addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? String(segment)
                        }
                        .joined(separator: "/")

                    let encodedBranch = branch.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? branch
                    guard let url = URL(string: "https://raw.githubusercontent.com/\(owner)/\(repo)/\(encodedBranch)/\(encodedPath)") else {
                        throw SkillRegistryError.invalidSkillPackage("Invalid remote file path: \(blob.path)")
                    }

                    var request = URLRequest(url: url)
                    request.timeoutInterval = 20
                    request.setValue("Rune-macOS", forHTTPHeaderField: "User-Agent")

                    let (data, response) = try await session.data(for: request)
                    guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                        throw SkillRegistryError.httpError(statusCode: code, message: "Could not download \(relativePath)")
                    }
                    return (relativePath, data)
                }
            }

            var files: [String: Data] = [:]
            for try await (relativePath, data) in group {
                files[relativePath] = data
            }
            return files
        }
    }

    // MARK: - Atomic Commit & Lockfile Update

    @discardableResult
    public func commitInstall(
        _ staged: StagedSkillInstall,
        targetRuntimes: [AgentRuntime],
        skillStore: SkillStore = SkillStore()
    ) throws -> Skill {
        let fm = FileManager.default
        let safeSlug = SkillStore.slugifySkillName(staged.slug)
        guard !safeSlug.isEmpty else {
            throw SkillRegistryError.invalidSkillPackage("Empty skill slug.")
        }

        // Validate every relative path and reject case-insensitive collisions before touching disk
        var rawFiles = staged.files
        if rawFiles["SKILL.md"] == nil {
            rawFiles["SKILL.md"] = Data(staged.rawSkillMarkdown.utf8)
        }
        var filesToWrite: [String: Data] = [:]
        var seenLowercasePaths = Set<String>()
        for (relativePath, data) in rawFiles {
            let normalized = relativePath.replacingOccurrences(of: "\\", with: "/")
            guard Self.isSafeRelativePath(normalized) else {
                throw SkillRegistryError.invalidSkillPackage("Unsafe file path “\(relativePath)” in skill package.")
            }
            guard seenLowercasePaths.insert(normalized.lowercased()).inserted else {
                throw SkillRegistryError.invalidSkillPackage("Conflicting file paths differing only by letter case (“\(relativePath)”).")
            }
            filesToWrite[normalized] = data
        }

        try fm.createDirectory(at: skillStore.canonicalSkillsDirectory, withIntermediateDirectories: true)

        // Write into a temporary staging folder first for atomic install
        let tempDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(".rune-stage-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer {
            if fm.fileExists(atPath: tempDir.path) {
                try? fm.removeItem(at: tempDir)
            }
        }

        for relativePath in filesToWrite.keys.sorted() {
            guard let data = filesToWrite[relativePath] else { continue }
            let destFile = tempDir.appendingPathComponent(relativePath, isDirectory: false)
            try fm.createDirectory(at: destFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: destFile, options: .atomic)
        }

        let finalDir = skillStore.canonicalSkillsDirectory.appendingPathComponent(safeSlug, isDirectory: true)
        if let attrs = try? fm.attributesOfItem(atPath: finalDir.path) {
            if (attrs[.type] as? FileAttributeType) == .typeSymbolicLink {
                try fm.removeItem(at: finalDir)
                try fm.moveItem(at: tempDir, to: finalDir)
            } else {
                _ = try fm.replaceItemAt(finalDir, withItemAt: tempDir, backupItemName: nil, options: [])
            }
        } else {
            try fm.moveItem(at: tempDir, to: finalDir)
        }

        // Symlink selected AI tool runtimes
        let stub = Skill(
            id: safeSlug,
            folderName: safeSlug,
            name: staged.name,
            description: staged.description,
            markdownFileURL: finalDir.appendingPathComponent("SKILL.md"),
            displaySourcePath: "~/.agents/skills/\(safeSlug)",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: Dictionary(uniqueKeysWithValues: AgentRuntime.allCases.map { ($0, AgentLinkState.notInstalled) }),
            rawMarkdown: staged.rawSkillMarkdown
        )

        for runtime in targetRuntimes {
            try skillStore.setAgentEnabled(runtime, enabled: true, for: stub)
        }

        // Losslessly update ~/.agents/.skill-lock.json
        let lockStore = SkillLockStore(homeDirectory: skillStore.homeDirectory)
        let nowISO = SkillLockStore.iso8601Timestamp()
        let existingEntry = lockStore.entry(forSlug: safeSlug)

        let lockEntry = SkillLockEntry(
            source: staged.source,
            sourceType: "github",
            sourceUrl: staged.sourceURL,
            skillPath: staged.skillPath,
            computedHash: staged.computedHash,
            skillFolderHash: staged.remoteTreeSHA ?? existingEntry?.skillFolderHash,
            installedAt: existingEntry?.installedAt.isEmpty == false ? existingEntry!.installedAt : nowISO,
            updatedAt: nowISO
        )

        let agentIDs = targetRuntimes.map(\.rawValue)
        try lockStore.upsertEntry(
            lockEntry,
            forSlug: safeSlug,
            lastSelectedAgents: agentIDs.isEmpty ? nil : agentIDs
        )

        let reloaded = try skillStore.loadSkills()
        if let installed = reloaded.first(where: { $0.folderName == safeSlug }) {
            return installed
        }
        return stub
    }

    public static func isSafeRelativePath(_ path: String) -> Bool {
        let normalized = path.replacingOccurrences(of: "\\", with: "/")
        guard !normalized.isEmpty, !normalized.hasPrefix("/"), !normalized.hasPrefix("~") else { return false }
        let components = normalized.split(separator: "/", omittingEmptySubsequences: false)
        return !components.contains { $0 == ".." || $0 == "." || $0.isEmpty || $0.hasPrefix(".") }
    }

    // MARK: - Update Checking

    public func checkForUpdates(skills: [Skill]) async -> [SkillUpdateStatus] {
        // Group GitHub-locked skills by repository to avoid duplicate API requests
        struct RepoKey: Hashable, Sendable {
            let owner: String
            let repo: String
        }

        var skillsByRepo: [RepoKey: [Skill]] = [:]
        for skill in skills {
            guard let lock = skill.lockEntry,
                  lock.sourceType.lowercased() == "github",
                  let parsed = try? Self.parseSource(lock.source),
                  case .github(let owner, let repo, _, _, _) = parsed else {
                continue
            }
            skillsByRepo[RepoKey(owner: owner, repo: repo), default: []].append(skill)
        }

        guard !skillsByRepo.isEmpty else { return [] }

        return await withTaskGroup(of: [SkillUpdateStatus].self) { group in
            for (repoKey, repoSkills) in skillsByRepo {
                group.addTask {
                    guard let (_, treeResponse) = try? await self.fetchGitHubTree(
                        owner: repoKey.owner,
                        repo: repoKey.repo,
                        explicitBranch: nil
                    ) else {
                        return []
                    }

                    let treeSHAByPath = Dictionary(
                        treeResponse.tree.filter { $0.type == "tree" }.map { ($0.path, $0.sha) },
                        uniquingKeysWith: { first, _ in first }
                    )
                    let blobSHAByPath = Dictionary(
                        treeResponse.tree.filter { $0.type == "blob" }.map { ($0.path, $0.sha) },
                        uniquingKeysWith: { first, _ in first }
                    )

                    var statuses: [SkillUpdateStatus] = []
                    for skill in repoSkills {
                        guard let lock = skill.lockEntry else { continue }
                        let remoteHash = Self.resolveRemoteFolderHash(
                            lock: lock,
                            folderName: skill.folderName,
                            treeSHAByPath: treeSHAByPath,
                            blobSHAByPath: blobSHAByPath
                        )
                        let localHash = lock.skillFolderHash
                        if let status = Self.evaluateUpdateStatus(
                            skillName: skill.name,
                            source: lock.source,
                            localHash: localHash,
                            remoteHash: remoteHash
                        ) {
                            statuses.append(status)
                        }
                    }
                    return statuses
                }
            }

            var allStatuses: [SkillUpdateStatus] = []
            for await batch in group {
                allStatuses.append(contentsOf: batch)
            }
            return allStatuses.sorted { $0.skillName.localizedCaseInsensitiveCompare($1.skillName) == .orderedAscending }
        }
    }

    public static func evaluateUpdateStatus(
        skillName: String,
        source: String,
        localHash: String?,
        remoteHash: String?
    ) -> SkillUpdateStatus? {
        guard let local = localHash?.trimmingCharacters(in: .whitespacesAndNewlines), !local.isEmpty,
              let remote = remoteHash?.trimmingCharacters(in: .whitespacesAndNewlines), !remote.isEmpty else {
            return nil
        }
        return SkillUpdateStatus(
            skillName: skillName,
            source: source,
            localHash: local,
            remoteHash: remote,
            hasUpdate: local != remote
        )
    }

    private static func resolveRemoteFolderHash(
        lock: SkillLockEntry,
        folderName: String,
        treeSHAByPath: [String: String],
        blobSHAByPath: [String: String]
    ) -> String? {
        if let skillPath = lock.skillPath, !skillPath.isEmpty {
            if skillPath == "SKILL.md" {
                return blobSHAByPath["SKILL.md"]
            }
            if skillPath.hasSuffix("/SKILL.md") {
                let dir = String(skillPath.dropLast("/SKILL.md".count))
                return treeSHAByPath[dir] ?? blobSHAByPath[skillPath]
            }
            return treeSHAByPath[skillPath] ?? blobSHAByPath[skillPath]
        }

        // Fallback: match folder name in tree deterministically
        if let direct = treeSHAByPath["skills/\(folderName)"] ?? treeSHAByPath[folderName] {
            return direct
        }
        let sortedMatches = treeSHAByPath.keys
            .filter { $0.hasSuffix("/\(folderName)") }
            .sorted()
        if let firstKey = sortedMatches.first {
            return treeSHAByPath[firstKey]
        }
        return nil
    }
}
