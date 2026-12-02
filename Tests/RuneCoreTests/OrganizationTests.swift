import Foundation
import Testing
@testable import RuneCore

@Suite("Organization Tests")
struct OrganizationTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-org-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func makePrompt(
        id: String,
        title: String,
        folder: String = "",
        tags: [String] = [],
        isFavorite: Bool = false,
        body: String = "Body text",
        updatedAt: Date
    ) -> PromptItem {
        PromptItem(
            id: id,
            title: title,
            folder: folder,
            tags: tags,
            isFavorite: isFavorite,
            body: body,
            fileURL: URL(fileURLWithPath: "/tmp/\(id)"),
            updatedAt: updatedAt
        )
    }

    @Test("buildFolderTree scans empty nested folders, ignores hidden directories, and computes inclusive counts")
    func folderTreeIncludesEmptyAndCounts() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let store = PromptVaultStore(vaultURL: vaultDir)
        try store.ensureVaultReady(seedIfEmpty: false)

        // Create nested prompts and empty folders + a hidden directory that must be ignored
        _ = try store.createPrompt(title: "Root Spec", folder: "Engineering", body: "Root eng")
        _ = try store.createPrompt(title: "SwiftUI Audit", folder: "Engineering/iOS/SwiftUI", body: "UI")
        _ = try store.createPrompt(title: "API Review", folder: "Engineering/Backend", body: "API")
        _ = try store.createFolder(relativePath: "Archive/2025")
        _ = try store.createFolder(relativePath: "Inbox")

        let hiddenDir = vaultDir.appendingPathComponent(".hidden-dir", isDirectory: true)
        try FileManager.default.createDirectory(at: hiddenDir, withIntermediateDirectories: true)

        let prompts = try store.loadPrompts()
        let tree = store.buildFolderTree(prompts: prompts)

        #expect(tree.map(\.name) == ["Archive", "Engineering", "Inbox"])
        #expect(tree.allSatisfy { $0.depth == 0 })

        // Empty folder + empty nested child
        let archive = try #require(tree.first(where: { $0.name == "Archive" }))
        #expect(archive.promptCount == 0)
        #expect(archive.children.count == 1)
        #expect(archive.children[0].fullPath == "Archive/2025")
        #expect(archive.children[0].depth == 1)
        #expect(archive.children[0].promptCount == 0)

        // Inclusive counts cascade upward through all ancestors
        let engineering = try #require(tree.first(where: { $0.name == "Engineering" }))
        #expect(engineering.promptCount == 3)
        #expect(engineering.children.map(\.name) == ["Backend", "iOS"])

        let ios = try #require(engineering.children.first(where: { $0.name == "iOS" }))
        #expect(ios.fullPath == "Engineering/iOS")
        #expect(ios.depth == 1)
        #expect(ios.promptCount == 1)
        #expect(ios.children.count == 1)
        #expect(ios.children[0].fullPath == "Engineering/iOS/SwiftUI")
        #expect(ios.children[0].depth == 2)
        #expect(ios.children[0].promptCount == 1)

        // Flat sorted picker paths include empty nested folders
        let flat = store.allFolderPaths(prompts: prompts)
        #expect(flat == [
            "Archive",
            "Archive/2025",
            "Engineering",
            "Engineering/Backend",
            "Engineering/iOS",
            "Engineering/iOS/SwiftUI",
            "Inbox"
        ])
    }

    @Test("Folder CRUD: createFolder, renameFolder with ID remap & guards, and deleteFolder")
    func folderCRUDAndRenameRemap() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let store = PromptVaultStore(vaultURL: vaultDir)
        try store.ensureVaultReady(seedIfEmpty: false)

        let createdPath = try store.createFolder(relativePath: "Work/Clients")
        #expect(createdPath == "Work/Clients")

        let p1 = try store.createPrompt(title: "Status Update", folder: "Work", body: "Weekly status")
        let p2 = try store.createPrompt(title: "Client Pitch", folder: "Work/Clients", body: "Pitch deck")

        // Guard: cannot move folder into its own subfolder
        #expect(throws: VaultFolderError.cannotMoveIntoSubfolder(from: "Work", to: "Work/Sub")) {
            _ = try store.renameFolder(from: "Work", to: "Work/Sub")
        }

        // Guard: cannot rename onto an existing folder
        _ = try store.createFolder(relativePath: "Existing")
        #expect(throws: VaultFolderError.folderAlreadyExists("Existing")) {
            _ = try store.renameFolder(from: "Work", to: "Existing")
        }

        // Atomic rename returns exact oldPromptID -> newPromptID remap
        let remap = try store.renameFolder(from: "Work", to: "Projects")
        #expect(remap[p1.id] == "Projects/status-update.md")
        #expect(remap[p2.id] == "Projects/Clients/client-pitch.md")
        #expect(remap.count == 2)

        let reloaded = try store.loadPrompts()
        #expect(Set(reloaded.map(\.id)) == ["Projects/status-update.md", "Projects/Clients/client-pitch.md"])

        // Delete folder removes folder & contained prompts
        try store.deleteFolder(relativePath: "Projects")
        #expect(try store.loadPrompts().isEmpty)
        #expect(!FileManager.default.fileExists(atPath: store.folderURL(for: "Projects").path))
    }

    @Test("duplicatePrompt preserves metadata/body with Copy suffix and resets favorite")
    func duplicatePromptBehavior() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let store = PromptVaultStore(vaultURL: vaultDir)
        try store.ensureVaultReady(seedIfEmpty: false)

        let original = try store.createPrompt(
            title: "Architecture Review",
            folder: "Engineering",
            tags: ["architecture", "review"],
            isFavorite: true,
            extraFrontmatter: ["source": "@architect"],
            body: "Critique {{system}} thoroughly."
        )

        let copy = try store.duplicatePrompt(original)
        #expect(copy.id != original.id)
        #expect(copy.title == "Architecture Review Copy")
        #expect(copy.folder == "Engineering")
        #expect(copy.tags == ["architecture", "review"])
        #expect(copy.extraFrontmatter["source"] == "@architect")
        #expect(copy.body == "Critique {{system}} thoroughly.")
        #expect(copy.isFavorite == false)

        let all = try store.loadPrompts()
        #expect(all.count == 2)
    }

    @Test("batchMove and batchAddTag update multiple prompts safely without duplicating tags")
    func batchMoveAndAddTag() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let store = PromptVaultStore(vaultURL: vaultDir)
        try store.ensureVaultReady(seedIfEmpty: false)

        let p1 = try store.createPrompt(title: "Email Draft", folder: "Inbox", tags: ["Writing"], body: "Draft {{topic}}")
        let p2 = try store.createPrompt(title: "Release Notes", folder: "Docs", tags: ["changelog"], body: "Notes {{ver}}")

        let moved = try store.batchMove(prompts: [p1, p2], toFolder: "Shared/Comms")
        #expect(moved.count == 2)
        #expect(moved[0].oldID == p1.id)
        #expect(moved[0].saved.id == "Shared/Comms/email-draft.md")
        #expect(moved[1].oldID == p2.id)
        #expect(moved[1].saved.id == "Shared/Comms/release-notes.md")

        let reloadedAfterMove = try store.loadPrompts()
        #expect(reloadedAfterMove.allSatisfy { $0.folder == "Shared/Comms" })

        // Adding "#writing" skips p1 (case-insensitive duplicate) and adds "writing" to p2
        let tagged = try store.batchAddTag("#writing", to: reloadedAfterMove)
        let taggedByTitle = Dictionary(uniqueKeysWithValues: tagged.map { ($0.title, $0) })
        #expect(taggedByTitle["Email Draft"]?.tags == ["Writing"])
        #expect(taggedByTitle["Release Notes"]?.tags == ["changelog", "writing"])

        // Batch move back to Vault Root ("")
        let movedRoot = try store.batchMove(prompts: tagged, toFolder: "")
        #expect(movedRoot.allSatisfy { $0.saved.folder.isEmpty })
    }

    @Test("UsageTrackerStore persists atomically and migrates individual IDs and folder prefixes")
    func usageTrackerPersistenceAndMigration() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let vaultStore = PromptVaultStore(vaultURL: vaultDir)
        let usageStore = UsageTrackerStore(vaultStore: vaultStore)

        let t1 = Date(timeIntervalSince1970: 1_750_000_000)
        let t2 = Date(timeIntervalSince1970: 1_750_001_000)

        var records = usageStore.load()
        #expect(records.isEmpty)

        records = usageStore.recordUsage(for: "Work/standup.md", in: records, at: t1)
        records = usageStore.recordUsage(for: "Work/standup.md", in: records, at: t2)
        records = usageStore.recordUsage(for: "Work/Sub/retro.md", in: records, at: t1)
        records = usageStore.recordUsage(for: "Personal/journal.md", in: records, at: t1)

        try usageStore.save(records)
        #expect(FileManager.default.fileExists(atPath: vaultStore.usageFileURL.path))

        let reloaded = usageStore.load()
        #expect(reloaded["Work/standup.md"]?.useCount == 2)
        #expect(reloaded["Work/standup.md"]?.lastUsedAt == t2)
        #expect(reloaded["Work/Sub/retro.md"]?.useCount == 1)

        // Migrate single ID
        let singleMigrated = usageStore.migrateID(
            from: "Personal/journal.md",
            to: "Notes/journal.md",
            in: reloaded
        )
        #expect(singleMigrated["Personal/journal.md"] == nil)
        #expect(singleMigrated["Notes/journal.md"]?.useCount == 1)

        // Migrate folder prefix
        let folderMigrated = usageStore.migrateFolderPrefix(
            from: "Work",
            to: "Team/Ops",
            in: singleMigrated
        )
        #expect(folderMigrated["Work/standup.md"] == nil)
        #expect(folderMigrated["Work/Sub/retro.md"] == nil)
        #expect(folderMigrated["Team/Ops/standup.md"]?.useCount == 2)
        #expect(folderMigrated["Team/Ops/Sub/retro.md"]?.useCount == 1)
        #expect(folderMigrated["Notes/journal.md"]?.useCount == 1)
    }

    @Test("buildTagSummaries aggregates case-insensitively and sorts by count descending then A–Z")
    func tagSummariesAggregation() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let store = PromptVaultStore(vaultURL: vaultDir)
        let now = Date()
        let prompts = [
            makePrompt(id: "a.md", title: "A", tags: ["swift", "review", "Swift"], updatedAt: now),
            makePrompt(id: "b.md", title: "B", tags: ["#review", "macos"], updatedAt: now),
            makePrompt(id: "c.md", title: "C", tags: ["review", "alpha"], updatedAt: now)
        ]

        let summaries = store.buildTagSummaries(prompts: prompts)
        #expect(summaries.map(\.name) == ["review", "alpha", "macos", "swift"])
        #expect(summaries.map(\.count) == [3, 1, 1, 1])
    }

    @Test("SearchEngine.filterPrompts supports tag filtering, all 4 sort modes, and usage search boost")
    func searchEngineFilteringSortingAndBoost() {
        let base = Date(timeIntervalSince1970: 1_750_000_000)

        let alpha = makePrompt(
            id: "alpha.md",
            title: "Alpha Checklist",
            tags: ["Review", "ops"],
            body: "Checklist for deploying services",
            updatedAt: base.addingTimeInterval(100)
        )
        let beta = makePrompt(
            id: "beta.md",
            title: "Beta Checklist",
            tags: ["review"],
            body: "Checklist for deploying services",
            updatedAt: base.addingTimeInterval(300)
        )
        let zeta = makePrompt(
            id: "zeta.md",
            title: "Zeta Notes",
            tags: ["writing"],
            body: "Draft crisp notes",
            updatedAt: base.addingTimeInterval(200)
        )

        let prompts = [zeta, beta, alpha]

        let usage: [String: PromptUsageRecord] = [
            "alpha.md": PromptUsageRecord(useCount: 10, lastUsedAt: base.addingTimeInterval(500)),
            "zeta.md": PromptUsageRecord(useCount: 2, lastUsedAt: base.addingTimeInterval(900))
        ]

        // 1. Tag filtering (case-insensitive, tolerates leading #)
        let reviewTagged = SearchEngine.filterPrompts(prompts, query: "", tag: "#REVIEW", sort: .alphabetical)
        #expect(reviewTagged.map(\.id) == ["alpha.md", "beta.md"])

        // 2. .recentlyUsed: zeta (900) > alpha (500) > beta (fallback updatedAt 300)
        let recentlyUsed = SearchEngine.filterPrompts(prompts, query: "", sort: .recentlyUsed, usage: usage)
        #expect(recentlyUsed.map(\.id) == ["zeta.md", "alpha.md", "beta.md"])

        // 3. .mostUsed: alpha (10) > zeta (2) > beta (0)
        let mostUsed = SearchEngine.filterPrompts(prompts, query: "", sort: .mostUsed, usage: usage)
        #expect(mostUsed.map(\.id) == ["alpha.md", "zeta.md", "beta.md"])

        // 4. .recentlyEdited: beta (300) > zeta (200) > alpha (100)
        let recentlyEdited = SearchEngine.filterPrompts(prompts, query: "", sort: .recentlyEdited, usage: usage)
        #expect(recentlyEdited.map(\.id) == ["beta.md", "zeta.md", "alpha.md"])

        // 5. .alphabetical: alpha < beta < zeta
        let alphabetical = SearchEngine.filterPrompts(prompts, query: "", sort: .alphabetical, usage: usage)
        #expect(alphabetical.map(\.id) == ["alpha.md", "beta.md", "zeta.md"])

        // 6. Usage search boost lifts heavily used equal-match alpha above newer beta
        let searched = SearchEngine.filterPrompts(prompts, query: "checklist", usage: usage)
        #expect(searched.map(\.id) == ["alpha.md", "beta.md"])

        // 7. Sort metadata sanity check
        #expect(PromptSortOrder.recentlyUsed.usesDayGroups == true)
        #expect(PromptSortOrder.recentlyEdited.usesDayGroups == true)
        #expect(PromptSortOrder.mostUsed.usesDayGroups == false)
        #expect(PromptSortOrder.alphabetical.usesDayGroups == false)
        #expect(PromptSortOrder.allCases.allSatisfy { !$0.label.isEmpty && !$0.systemImage.isEmpty })
    }

    @Test("PromptSearchQuery separates free text, finished tags, and the tag being typed")
    func promptSearchQueryParsing() {
        let plain = PromptSearchQuery("code C# review")
        #expect(plain.text == "code C# review" && plain.tags.isEmpty && plain.partialTag == nil)

        let mixed = PromptSearchQuery("#Agents fix #de")
        #expect(mixed.text == "fix" && mixed.tags == ["agents"] && mixed.partialTag == "de")
        #expect(mixed.droppingPartialTag == "#Agents fix ")
        #expect(mixed.completing(with: "Deep Work") == "#Agents fix #deep-work ")

        #expect(PromptSearchQuery("#").partialTag == "")
        #expect(PromptSearchQuery("#").droppingPartialTag == "")
        #expect(PromptSearchQuery("#ui ").tags == ["ui"])
        #expect(PromptSearchQuery("# ").isEmpty)
    }

    @Test("Searching with # filters by tag: prefix while typing, exact once finished")
    func searchByTag() {
        func prompt(_ id: String, _ tags: [String]) -> PromptItem {
            PromptItem(
                id: id, title: id, folder: "", tags: tags, body: "Text",
                fileURL: URL(fileURLWithPath: "/tmp/\(id)")
            )
        }
        let prompts = [prompt("a", ["ui"]), prompt("b", ["UI-UX", "agents"]), prompt("c", ["Deep Work"]), prompt("d", [])]
        func ids(_ query: String) -> [String] {
            SearchEngine.filterPrompts(prompts, query: query, sort: .alphabetical).map(\.id)
        }
        #expect(ids("#") == ["a", "b", "c"])
        #expect(ids("#ui") == ["a", "b"])
        #expect(ids("#ui ") == ["a"])
        #expect(ids("#deep-work ") == ["c"])
        #expect(ids("#agents #ui-ux ") == ["b"])
        #expect(ids("#ui b") == [])
        #expect(ids("#ui-ux b") == ["b"])
    }

    @Test("Profiles recognise the current skill modes, and Off includes skills Claude cannot see")
    func profileMatchingAndOffFilter() {
        func skill(_ name: String, _ mode: SkillMode, inClaude: Bool = true) -> Skill {
            Skill(
                id: name, folderName: name, name: name, description: "", markdownFileURL: URL(fileURLWithPath: "/tmp/\(name)"),
                displaySourcePath: "", hasCanonicalSource: true, mode: mode,
                agentStates: inClaude ? [.claude: .symlinked] : [:], rawMarkdown: ""
            )
        }
        let skills = [skill("a", .on), skill("b", .off), skill("c", .on, inClaude: false)]
        #expect(SkillProfile(name: "P", modes: ["a": .on]).matches(skills))
        #expect(!SkillProfile(name: "P", modes: ["a": .nameOnly]).matches(skills))
        #expect(!SkillProfile(name: "P", modes: ["a": .on, "b": .on]).matches(skills))
        #expect(!SkillProfile(name: "P", modes: [:]).matches([]))

        #expect(SearchEngine.filterSkills(skills, query: "", filter: .off).map(\.id) == ["b", "c"])
        #expect(SearchEngine.filterSkills(skills, query: "", filter: .on).map(\.id) == ["a"])
    }
}
