import Foundation
import RuneCore

/// Precomputed display model for one row in `PromptsLibraryView`.
/// Built once per data/filter/sort change so scrolling and hovering run zero parsing or formatting.
struct PromptRowData: Identifiable, Equatable {
    let id: String
    let prompt: PromptItem
    let title: String
    let meta: String
    let timeLabel: String
    let monogram: PromptMonogram
    let avatarURLs: [URL]
    let isFavorite: Bool
    let isReadOnly: Bool
    let isFromMountedVault: Bool
    let mountedVault: MountedVault?
    let mountedSyncState: VaultSyncState?
}

/// Flat virtualized item for the Prompts library list (group labels + prompt rows).
enum PromptListEntry: Identifiable, Equatable {
    case groupHeader(id: String, label: String, count: Int?, isFirst: Bool)
    case row(PromptRowData)

    var id: String {
        switch self {
        case .groupHeader(let id, _, _, _): return id
        case .row(let data): return data.id
        }
    }

    var height: CGFloat {
        switch self {
        case .groupHeader(_, _, _, let isFirst):
            // 18pt label + 6pt bottom padding, plus 24pt top spacing between groups
            return isFirst ? 24 : 48
        case .row:
            return RuneMetrics.rowHeight
        }
    }
}

/// Complete, precomputed view snapshot for `PromptsLibraryView`.
struct PromptLibrarySnapshot {
    let items: [PromptItem]
    let entries: [PromptListEntry]
    let visibleItemIDs: Set<String>
    let tagSuggestions: [TagSummary]
    let subtitle: String
    let isSectionEmpty: Bool
    let isLibraryEmpty: Bool
}

/// Mutable, `@ObservationIgnored` memoization box owned by `AppModel`.
/// Every getter first reads the relevant `@Observable` revision/state keys on `AppModel`,
/// guaranteeing exact SwiftUI invalidation while avoiding redundant O(N) / O(N log N) recomputation.
@MainActor
final class AppModelDerivedCache {
    struct SortedPromptsKey: Equatable {
        let promptsRev: Int
        let mountedPromptsRev: Int
        let usageRev: Int
        let section: WorkspaceSection
        let query: String
        let sort: PromptSortOrder
    }

    struct PromptLibrarySnapshotKey: Equatable {
        let sortedKey: SortedPromptsKey
        let mountedVaultsRev: Int
        let vaultSyncRev: Int
        let folderTreeRev: Int
        let destinationsRev: Int
        let harnessesRev: Int
        let preferredDestinationID: String
        let preferDesktopWhenInstalled: Bool
        let showsSourceAvatars: Bool
        let dayRolloverRev: Int
    }

    struct FilteredSkillsKey: Equatable {
        let skillsRev: Int
        let query: String
        let filter: SkillFilter
    }

    struct FilteredMCPKey: Equatable {
        let mcpRev: Int
        let query: String
        let harnessFilter: MCPHarness?
    }

    struct ActiveProfileKey: Equatable {
        let profilesRev: Int
        let skillsRev: Int
        let mcpRev: Int
        let lastAppliedProfileID: String?
    }

    struct TagSuggestionsKey: Equatable {
        let promptsRev: Int
        let mountedPromptsRev: Int
        let usageRev: Int
        let section: WorkspaceSection
        let query: String
        let sort: PromptSortOrder
    }

    var sortedPrompts: (key: SortedPromptsKey, value: [PromptItem])?
    var promptLibrarySnapshot: (key: PromptLibrarySnapshotKey, value: PromptLibrarySnapshot)?
    var tagSuggestions: (key: TagSuggestionsKey, value: [TagSummary])?
    var pinnedPrompts: (rev: Int, value: [PromptItem])?
    var allMountedPrompts: (mountedVaultsRev: Int, mountedPromptsRev: Int, value: [PromptItem])?
    var allPrompts: (promptsRev: Int, mountedVaultsRev: Int, mountedPromptsRev: Int, value: [PromptItem])?
    var mountedVaultByID: (rev: Int, value: [String: MountedVault])?
    var allFolderPaths: (folderTreeRev: Int, promptsRev: Int, value: [String])?
    var allTagSummaries: (promptsRev: Int, value: [TagSummary])?
    var skillStats: (rev: Int, value: SkillStats)?
    var filteredSkills: (key: FilteredSkillsKey, value: [Skill])?
    var mcpStats: (rev: Int, value: MCPStats)?
    var activeMCPStats: (rev: Int, harness: MCPHarness?, value: MCPStats)?
    var enabledMCPCount: (rev: Int, value: Int)?
    var filteredMCPServers: (key: FilteredMCPKey, value: [MCPServerRecord])?
    var activeProfile: (key: ActiveProfileKey, value: SkillProfile?)?
    var installedBundleIDs: (rev: Int, value: Set<String>)?
    var installedBuiltInHarnesses: (rev: Int, value: [DesktopHarnessDescriptor])?
    var promptByID: (promptsRev: Int, mountedPromptsRev: Int, value: [String: PromptItem])?
}

extension AppModel {
    /// Precomputed, memoized snapshot powering `PromptsLibraryView` so scrolling, hover, selection,
    /// and copy-state animations never re-filter, re-sort, re-parse, or re-format rows.
    var promptLibrarySnapshot: PromptLibrarySnapshot {
        let sortedKey = AppModelDerivedCache.SortedPromptsKey(
            promptsRev: promptsRevision,
            mountedPromptsRev: mountedPromptsRevision,
            usageRev: usageRevision,
            section: section,
            query: searchQuery,
            sort: promptSortOrder
        )
        let key = AppModelDerivedCache.PromptLibrarySnapshotKey(
            sortedKey: sortedKey,
            mountedVaultsRev: mountedVaultsRevision,
            vaultSyncRev: vaultSyncRevision,
            folderTreeRev: folderTreeRevision,
            destinationsRev: destinationsRevision,
            harnessesRev: harnessesRevision,
            preferredDestinationID: preferredDestinationID,
            preferDesktopWhenInstalled: preferDesktopWhenInstalled,
            showsSourceAvatars: showsSourceAvatars,
            dayRolloverRev: dayRolloverRevision
        )
        if let cached = derivedCache.promptLibrarySnapshot, cached.key == key {
            return cached.value
        }

        let items = sortedFilteredPrompts
        let trimmedQuery = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let isSectionEmpty = trimmedQuery.isEmpty && items.isEmpty
        let isLibraryEmpty = isSectionEmpty && prompts.isEmpty
        let showsFolder: Bool = {
            if case .folder = section { return false }
            return true
        }()
        let vaultMap = mountedVaultByID
        let syncMap = vaultSyncStateByID
        let sortOrder = promptSortOrder
        let usage = usageRecords
        let showAvatars = showsSourceAvatars

        func makeRowData(_ prompt: PromptItem) -> PromptRowData {
            let record = usage[prompt.id]
            let displayDate: Date = (sortOrder == .recentlyUsed) ? (record?.lastUsedAt ?? prompt.updatedAt) : prompt.updatedAt
            let byline = prompt.sourceByline
            let varCount = prompt.variables.count
            let showsUsageBadge = (sortOrder == .mostUsed || sortOrder == .recentlyUsed) && (record?.useCount ?? 0) > 0

            var parts: [String] = []
            parts.reserveCapacity(4)
            if let byline {
                parts.append(byline)
            }
            if showsFolder && !prompt.folder.isEmpty {
                parts.append(prompt.folder)
            }
            if varCount > 0 {
                parts.append("\(varCount) \(varCount == 1 ? "variable" : "variables")")
            }
            if showsUsageBadge, let uses = record?.useCount {
                parts.append("Used \(uses)×")
            }
            let meta = parts.isEmpty ? "No variables" : parts.joined(separator: " · ")

            let mountedVault = prompt.isFromMountedVault ? vaultMap[prompt.vaultID] : nil
            let mountedSyncState: VaultSyncState? = mountedVault.map { vault in
                if let existing = syncMap[vault.id] { return existing }
                if !vault.isGitBacked { return .localOnly }
                if vault.lastSyncError != nil { return .error }
                if vault.lastSyncedAt != nil { return .upToDate }
                return .idle
            }

            return PromptRowData(
                id: prompt.id,
                prompt: prompt,
                title: prompt.title,
                meta: meta,
                timeLabel: RuneDates.timeLabel(for: displayDate),
                monogram: PromptMonogram.make(from: byline ?? prompt.title),
                avatarURLs: showAvatars ? prompt.sourceAvatarURLs : [],
                isFavorite: prompt.isFavorite,
                isReadOnly: prompt.isReadOnly,
                isFromMountedVault: prompt.isFromMountedVault,
                mountedVault: mountedVault,
                mountedSyncState: mountedSyncState
            )
        }

        var entries: [PromptListEntry] = []
        if !items.isEmpty {
            if !trimmedQuery.isEmpty {
                entries.reserveCapacity(items.count + 1)
                entries.append(.groupHeader(
                    id: "hdr-results",
                    label: "\(items.count) \(items.count == 1 ? "result" : "results")",
                    count: nil,
                    isFirst: true
                ))
                for prompt in items {
                    entries.append(.row(makeRowData(prompt)))
                }
            } else if sortOrder.usesDayGroups {
                entries.reserveCapacity(items.count + 16)
                var currentLabel: String?
                var groupIndex = 0
                for prompt in items {
                    let effDate = (sortOrder == .recentlyUsed) ? (usage[prompt.id]?.lastUsedAt ?? prompt.updatedAt) : prompt.updatedAt
                    let label = RuneDates.dayLabel(for: effDate)
                    if label != currentLabel {
                        entries.append(.groupHeader(
                            id: "hdr-day-\(label)",
                            label: label,
                            count: nil,
                            isFirst: groupIndex == 0
                        ))
                        currentLabel = label
                        groupIndex += 1
                    }
                    entries.append(.row(makeRowData(prompt)))
                }
            } else {
                entries.reserveCapacity(items.count + 1)
                entries.append(.groupHeader(
                    id: "hdr-flat-\(sortOrder.rawValue)",
                    label: sortOrder == .mostUsed ? "Most used" : "Alphabetical",
                    count: items.count,
                    isFirst: true
                ))
                for prompt in items {
                    entries.append(.row(makeRowData(prompt)))
                }
            }
        }

        let subtitle = computePromptLibrarySubtitle(count: items.count, isSectionEmpty: isSectionEmpty)
        let snapshot = PromptLibrarySnapshot(
            items: items,
            entries: entries,
            visibleItemIDs: Set(items.map(\.id)),
            tagSuggestions: Array(tagSuggestions.prefix(24)),
            subtitle: subtitle,
            isSectionEmpty: isSectionEmpty,
            isLibraryEmpty: isLibraryEmpty
        )
        derivedCache.promptLibrarySnapshot = (key, snapshot)
        return snapshot
    }

    private func computePromptLibrarySubtitle(count: Int, isSectionEmpty: Bool) -> String {
        let noun = count == 1 ? "prompt" : "prompts"
        if isSectionEmpty {
            switch section {
            case .prompts, .skills, .mcps: return "Everything you reuse with AI, in one place"
            case .pinned: return "The prompts you reach for most"
            case .mountedVault: return "No prompts in this mounted vault yet"
            case .folder, .tag: return ""
            }
        }
        switch section {
        case .pinned:
            return "\(count) \(noun) you reach for most"
        case .folder(let folderPath):
            if let inherited = folderDefaultDestination(for: folderPath) {
                return "\(count) \(noun) in this folder · Sends to \(inherited.displayName)"
            }
            return "\(count) \(noun) in this folder"
        case .tag:
            return "\(count) \(noun) with this tag"
        case .mountedVault(let vaultID):
            guard let vault = mountedVault(forID: vaultID) else {
                return "\(count) \(noun) in mounted vault"
            }
            var parts = ["\(count) \(noun)"]
            parts.append(vault.accessMode == .readOnly ? "Read-only" : "Read & write")
            if let branch = vault.gitBranch, !branch.isEmpty {
                parts.append(branch)
            }
            let state = syncState(forMountedVaultID: vaultID)
            switch state {
            case .syncing: parts.append("Syncing…")
            case .upToDate: parts.append("Up to date")
            case .dirtyLocal: parts.append("Local edits")
            case .diverged: parts.append("Branch diverged")
            case .missingOnDisk: parts.append("Missing on disk")
            case .error: parts.append("Sync error")
            case .localOnly: parts.append("Local folder")
            case .idle: break
            }
            return parts.joined(separator: " · ")
        case .prompts, .skills, .mcps:
            let folders = allFolderPaths.count
            let total = prompts.count
            let promptWord = total == 1 ? "prompt" : "prompts"
            if folders == 0 {
                return "\(total) \(promptWord)"
            }
            return "\(total) \(promptWord) across \(folders) \(folders == 1 ? "folder" : "folders")"
        }
    }
}
