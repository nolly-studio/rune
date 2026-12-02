import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

public enum SearchEngine {
    /// Fast literal UTF-8 substring search avoiding Unicode grapheme-cluster scanning on pre-lowercased strings.
    @inline(__always)
    private static func fastContains(_ haystack: String, _ needle: String) -> Bool {
        if needle.isEmpty { return true }
        var h = haystack
        var n = needle
        let result: Bool? = h.withUTF8 { hBuf in
            n.withUTF8 { nBuf in
                guard let hBase = hBuf.baseAddress, let nBase = nBuf.baseAddress else { return false }
                guard nBuf.count <= hBuf.count else { return false }
                return memmem(hBase, hBuf.count, nBase, nBuf.count) != nil
            }
        }
        return result ?? haystack.contains(needle)
    }

    public static func score(query: String, primary: String, secondary: String = "", tags: [String] = []) -> Int {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return 1 }

        let tokens = q.split(separator: " ").map(String.init)
        return scorePrepared(
            loweredQuery: q,
            tokens: tokens,
            primaryLower: primary.lowercased(),
            secondaryLower: secondary.lowercased(),
            tertiaryLower: "",
            tagsJoinedLower: tags.joined(separator: " ").lowercased()
        )
    }

    private static func scorePrepared(
        loweredQuery q: String,
        tokens: [String],
        primaryLower p: String,
        secondaryLower s: String,
        tertiaryLower t: String,
        tagsJoinedLower joinedTags: String
    ) -> Int {
        if q.isEmpty { return 1 }

        if p == q { return 1000 }
        if p.hasPrefix(q) { return 700 }
        if fastContains(p, q) { return 450 }

        var total = 0
        for token in tokens {
            if p.hasPrefix(token) {
                total += 220
            } else if fastContains(p, token) {
                total += 140
            } else if !joinedTags.isEmpty && fastContains(joinedTags, token) {
                total += 110
            } else if (!t.isEmpty && fastContains(t, token)) || (!s.isEmpty && fastContains(s, token)) {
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
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return filtered }
        let tokens = q.split(separator: " ").map(String.init)

        return filtered
            .compactMap { skill -> (Skill, Int)? in
                let sc = scorePrepared(
                    loweredQuery: q,
                    tokens: tokens,
                    primaryLower: skill.name.lowercased(),
                    secondaryLower: skill.description.lowercased(),
                    tertiaryLower: "",
                    tagsJoinedLower: ""
                )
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
        let hashSet = CharacterSet(charactersIn: "#")
        let normalizedTag = tag?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: hashSet)
            .lowercased()

        let parsedQuery = PromptSearchQuery(query)
        let folderPrefix = (folder.flatMap { $0.isEmpty ? nil : $0 + "/" })
        let hasTagFilter = parsedQuery.partialTag != nil || !parsedQuery.tags.isEmpty
        let hasExplicitTag = normalizedTag != nil && !(normalizedTag?.isEmpty ?? true)

        var filtered: [PromptItem] = []
        filtered.reserveCapacity(prompts.count)

        for prompt in prompts {
            if favoritesOnly && !prompt.isFavorite { continue }
            if let folder, !folder.isEmpty {
                if prompt.folder != folder && !(folderPrefix.map { prompt.folder.hasPrefix($0) } ?? false) {
                    continue
                }
            }
            if hasTagFilter {
                guard parsedQuery.matchesNormalizedTags(prompt.searchFields.normalizedTags) else { continue }
            }
            if hasExplicitTag, let normalizedTag {
                if !prompt.searchFields.cleanedTagsLower.contains(normalizedTag) {
                    continue
                }
            }
            filtered.append(prompt)
        }

        let trimmed = parsedQuery.text
        guard !trimmed.isEmpty else {
            return sortPrompts(filtered, by: sort, usage: usage)
        }

        let loweredQuery = trimmed.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let tokens = loweredQuery.split(separator: " ").map(String.init)

        var scored: [(prompt: PromptItem, score: Int, effectiveDate: Date)] = []
        scored.reserveCapacity(min(filtered.count, 128))

        for prompt in filtered {
            let fields = prompt.searchFields
            let baseScore = scorePrepared(
                loweredQuery: loweredQuery,
                tokens: tokens,
                primaryLower: fields.titleLower,
                secondaryLower: fields.bodyLower,
                tertiaryLower: fields.folderLower,
                tagsJoinedLower: fields.tagsJoinedLower
            )
            guard baseScore > 0 else { continue }
            let record = usage[prompt.id]
            let frequencyBonus = min(40, (record?.useCount ?? 0) * 3)
            let effDate = record?.lastUsedAt ?? prompt.updatedAt
            scored.append((prompt, baseScore + frequencyBonus, effDate))
        }

        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.effectiveDate != rhs.effectiveDate { return lhs.effectiveDate > rhs.effectiveDate }
            return lhs.prompt.title.localizedCaseInsensitiveCompare(rhs.prompt.title) == .orderedAscending
        }
        return scored.map(\.prompt)
    }

    /// O(N * K) bounded top-K search for surfaces like Quick Picker that only display a handful of results.
    public static func topPrompts(
        _ prompts: [PromptItem],
        query: String,
        sort: PromptSortOrder = .recentlyUsed,
        usage: [String: PromptUsageRecord] = [:],
        limit: Int
    ) -> [PromptItem] {
        guard limit > 0, !prompts.isEmpty else { return [] }
        if prompts.count <= limit * 4 {
            return Array(filterPrompts(prompts, query: query, sort: sort, usage: usage).prefix(limit))
        }

        let parsedQuery = PromptSearchQuery(query)
        let hasTagFilter = parsedQuery.partialTag != nil || !parsedQuery.tags.isEmpty
        let trimmed = parsedQuery.text.trimmingCharacters(in: .whitespacesAndNewlines)

        if trimmed.isEmpty {
            struct RankedEmpty {
                let prompt: PromptItem
                let primary: Int
                let effDate: Date
                let updatedAt: Date
            }
            var top: [RankedEmpty] = []
            top.reserveCapacity(limit + 1)

            @inline(__always)
            func comesBefore(_ lhs: RankedEmpty, _ rhs: RankedEmpty) -> Bool {
                switch sort {
                case .recentlyUsed:
                    if lhs.effDate != rhs.effDate { return lhs.effDate > rhs.effDate }
                    if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                    return lhs.prompt.title.localizedCaseInsensitiveCompare(rhs.prompt.title) == .orderedAscending
                case .mostUsed:
                    if lhs.primary != rhs.primary { return lhs.primary > rhs.primary }
                    if lhs.effDate != rhs.effDate { return lhs.effDate > rhs.effDate }
                    return lhs.prompt.title.localizedCaseInsensitiveCompare(rhs.prompt.title) == .orderedAscending
                case .recentlyEdited:
                    if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                    return lhs.prompt.title.localizedCaseInsensitiveCompare(rhs.prompt.title) == .orderedAscending
                case .alphabetical:
                    let cmp = lhs.prompt.title.localizedCaseInsensitiveCompare(rhs.prompt.title)
                    if cmp != .orderedSame { return cmp == .orderedAscending }
                    return lhs.updatedAt > rhs.updatedAt
                }
            }

            for prompt in prompts {
                if hasTagFilter && !parsedQuery.matchesNormalizedTags(prompt.searchFields.normalizedTags) {
                    continue
                }
                let rec = usage[prompt.id]
                let candidate = RankedEmpty(
                    prompt: prompt,
                    primary: rec?.useCount ?? 0,
                    effDate: rec?.lastUsedAt ?? prompt.updatedAt,
                    updatedAt: prompt.updatedAt
                )
                if top.count < limit {
                    top.append(candidate)
                    var j = top.count - 1
                    while j > 0 && comesBefore(top[j], top[j - 1]) {
                        top.swapAt(j, j - 1)
                        j -= 1
                    }
                } else if comesBefore(candidate, top[limit - 1]) {
                    top[limit - 1] = candidate
                    var j = limit - 1
                    while j > 0 && comesBefore(top[j], top[j - 1]) {
                        top.swapAt(j, j - 1)
                        j -= 1
                    }
                }
            }
            return top.map(\.prompt)
        }

        let loweredQuery = trimmed.lowercased()
        let tokens = loweredQuery.split(separator: " ").map(String.init)
        struct RankedMatch {
            let prompt: PromptItem
            let score: Int
            let effDate: Date
        }
        var top: [RankedMatch] = []
        top.reserveCapacity(limit + 1)

        @inline(__always)
        func comesBefore(_ lhs: RankedMatch, _ rhs: RankedMatch) -> Bool {
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.effDate != rhs.effDate { return lhs.effDate > rhs.effDate }
            return lhs.prompt.title.localizedCaseInsensitiveCompare(rhs.prompt.title) == .orderedAscending
        }

        for prompt in prompts {
            if hasTagFilter && !parsedQuery.matchesNormalizedTags(prompt.searchFields.normalizedTags) {
                continue
            }
            let fields = prompt.searchFields
            let baseScore = scorePrepared(
                loweredQuery: loweredQuery,
                tokens: tokens,
                primaryLower: fields.titleLower,
                secondaryLower: fields.bodyLower,
                tertiaryLower: fields.folderLower,
                tagsJoinedLower: fields.tagsJoinedLower
            )
            guard baseScore > 0 else { continue }
            let rec = usage[prompt.id]
            let totalScore = baseScore + min(40, (rec?.useCount ?? 0) * 3)
            let candidate = RankedMatch(prompt: prompt, score: totalScore, effDate: rec?.lastUsedAt ?? prompt.updatedAt)
            if top.count < limit {
                top.append(candidate)
                var j = top.count - 1
                while j > 0 && comesBefore(top[j], top[j - 1]) {
                    top.swapAt(j, j - 1)
                    j -= 1
                }
            } else if comesBefore(candidate, top[limit - 1]) {
                top[limit - 1] = candidate
                var j = limit - 1
                while j > 0 && comesBefore(top[j], top[j - 1]) {
                    top.swapAt(j, j - 1)
                    j -= 1
                }
            }
        }
        return top.map(\.prompt)
    }

    private static func sortPrompts(
        _ prompts: [PromptItem],
        by sort: PromptSortOrder,
        usage: [String: PromptUsageRecord]
    ) -> [PromptItem] {
        guard prompts.count > 1 else { return prompts }

        switch sort {
        case .recentlyUsed:
            var keyed = prompts.map { prompt -> (prompt: PromptItem, effDate: Date) in
                (prompt, usage[prompt.id]?.lastUsedAt ?? prompt.updatedAt)
            }
            keyed.sort { lhs, rhs in
                if lhs.effDate != rhs.effDate { return lhs.effDate > rhs.effDate }
                if lhs.prompt.updatedAt != rhs.prompt.updatedAt { return lhs.prompt.updatedAt > rhs.prompt.updatedAt }
                return lhs.prompt.title.localizedCaseInsensitiveCompare(rhs.prompt.title) == .orderedAscending
            }
            return keyed.map(\.prompt)

        case .mostUsed:
            var keyed = prompts.map { prompt -> (prompt: PromptItem, useCount: Int, effDate: Date) in
                let rec = usage[prompt.id]
                return (prompt, rec?.useCount ?? 0, rec?.lastUsedAt ?? prompt.updatedAt)
            }
            keyed.sort { lhs, rhs in
                if lhs.useCount != rhs.useCount { return lhs.useCount > rhs.useCount }
                if lhs.effDate != rhs.effDate { return lhs.effDate > rhs.effDate }
                return lhs.prompt.title.localizedCaseInsensitiveCompare(rhs.prompt.title) == .orderedAscending
            }
            return keyed.map(\.prompt)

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
