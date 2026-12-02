import Foundation

public enum SearchEngine {
    public static func score(query: String, primary: String, secondary: String = "", tags: [String] = []) -> Int {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return 1 }

        let p = primary.lowercased()
        let s = secondary.lowercased()
        let joinedTags = tags.joined(separator: " ").lowercased()

        if p == q { return 1000 }
        if p.hasPrefix(q) { return 700 }
        if p.contains(q) { return 450 }

        let tokens = q.split(separator: " ").map(String.init)
        var total = 0
        for token in tokens {
            if p.hasPrefix(token) {
                total += 220
            } else if p.contains(token) {
                total += 140
            } else if joinedTags.contains(token) {
                total += 110
            } else if s.contains(token) {
                total += 60
            } else if isSubsequence(token, in: p) {
                total += 40
            } else {
                return 0
            }
        }
        return total
    }

    public static func filterSkills(_ skills: [Skill], query: String, filter: SkillFilter) -> [Skill] {
        let filtered = skills.filter { skill in
            switch filter {
            case .all:
                return true
            case .off:
                // A skill Claude cannot see is off too, the same way the library groups it.
                return !skill.isInClaude || filter.matches(skill.mode)
            case .on, .limited:
                return skill.isInClaude && filter.matches(skill.mode)
            }
        }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return filtered }

        return filtered
            .compactMap { skill -> (Skill, Int)? in
                let sc = score(query: trimmed, primary: skill.name, secondary: skill.description)
                return sc > 0 ? (skill, sc) : nil
            }
            .sorted {
                if $0.1 != $1.1 { return $0.1 > $1.1 }
                return $0.0.name.localizedCaseInsensitiveCompare($1.0.name) == .orderedAscending
            }
            .map(\.0)
    }

    public static func filterPrompts(
        _ prompts: [PromptItem],
        query: String,
        folder: String? = nil,
        tag: String? = nil,
        favoritesOnly: Bool = false,
        sort: PromptSortOrder = .recentlyEdited,
        usage: [String: PromptUsageRecord] = [:]
    ) -> [PromptItem] {
        let normalizedTag = tag?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .lowercased()

        let parsedQuery = PromptSearchQuery(query)

        let filtered = prompts.filter { prompt in
            guard parsedQuery.matchesTags(prompt.tags) else { return false }
            if favoritesOnly && !prompt.isFavorite { return false }
            if let folder, !folder.isEmpty {
                if prompt.folder != folder && !prompt.folder.hasPrefix(folder + "/") {
                    return false
                }
            }
            if let normalizedTag, !normalizedTag.isEmpty {
                let matchesTag = prompt.tags.contains { raw in
                    let cleaned = raw
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                        .lowercased()
                    return cleaned == normalizedTag
                }
                if !matchesTag { return false }
            }
            return true
        }

        let trimmed = parsedQuery.text
        guard !trimmed.isEmpty else {
            return sortPrompts(filtered, by: sort, usage: usage)
        }

        return filtered
            .compactMap { prompt -> (PromptItem, Int)? in
                let baseScore = score(
                    query: trimmed,
                    primary: prompt.title,
                    secondary: prompt.body + " " + prompt.folder,
                    tags: prompt.tags
                )
                guard baseScore > 0 else { return nil }
                let frequencyBonus = min(40, (usage[prompt.id]?.useCount ?? 0) * 3)
                return (prompt, baseScore + frequencyBonus)
            }
            .sorted { lhs, rhs in
                if lhs.1 != rhs.1 { return lhs.1 > rhs.1 }
                let lhsDate = usage[lhs.0.id]?.lastUsedAt ?? lhs.0.updatedAt
                let rhsDate = usage[rhs.0.id]?.lastUsedAt ?? rhs.0.updatedAt
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                return lhs.0.title.localizedCaseInsensitiveCompare(rhs.0.title) == .orderedAscending
            }
            .map(\.0)
    }

    private static func sortPrompts(
        _ prompts: [PromptItem],
        by sort: PromptSortOrder,
        usage: [String: PromptUsageRecord]
    ) -> [PromptItem] {
        switch sort {
        case .recentlyUsed:
            return prompts.sorted { lhs, rhs in
                let lhsDate = usage[lhs.id]?.lastUsedAt ?? lhs.updatedAt
                let rhsDate = usage[rhs.id]?.lastUsedAt ?? rhs.updatedAt
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        case .mostUsed:
            return prompts.sorted { lhs, rhs in
                let lhsCount = usage[lhs.id]?.useCount ?? 0
                let rhsCount = usage[rhs.id]?.useCount ?? 0
                if lhsCount != rhsCount { return lhsCount > rhsCount }
                let lhsDate = usage[lhs.id]?.lastUsedAt ?? lhs.updatedAt
                let rhsDate = usage[rhs.id]?.lastUsedAt ?? rhs.updatedAt
                if lhsDate != rhsDate { return lhsDate > rhsDate }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        case .recentlyEdited:
            return prompts.sorted { lhs, rhs in
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
            }
        case .alphabetical:
            return prompts.sorted { lhs, rhs in
                let cmp = lhs.title.localizedCaseInsensitiveCompare(rhs.title)
                if cmp != .orderedSame { return cmp == .orderedAscending }
                return lhs.updatedAt > rhs.updatedAt
            }
        }
    }

    private static func isSubsequence(_ needle: String, in haystack: String) -> Bool {
        var idx = haystack.startIndex
        for ch in needle {
            guard let found = haystack[idx...].firstIndex(of: ch) else { return false }
            idx = haystack.index(after: found)
        }
        return true
    }
}
