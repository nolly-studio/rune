import Foundation
import Testing
@testable import RuneCore

@Suite("Rune companion skill")
struct RuneCompanionSkillTests {
    private func makeHome() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-companion-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Install writes the skill, the vault location and working links, and is repeatable")
    func install() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = SkillStore(homeDirectory: home)
        let vault = home.appendingPathComponent("My Vault")

        for _ in 0..<2 {
            try store.installCompanionSkill(vaultURL: vault, runtimes: [.claude, .gemini])
        }

        let skill = try #require(try store.loadSkills().first { $0.folderName == RuneCompanionSkill.slug })
        #expect(skill.name == RuneCompanionSkill.slug)
        #expect(skill.description == RuneCompanionSkill.summary)
        #expect(skill.agentStates[.claude] == .symlinked)
        #expect(skill.agentStates[.gemini] == .symlinked)
        #expect(skill.agentStates[.codex] == .notInstalled)
        for runtime in [AgentRuntime.claude, .gemini] {
            let reference = store.runtimeSkillsDirectory(for: runtime)
                .appendingPathComponent("\(RuneCompanionSkill.slug)/\(RuneCompanionSkill.vaultReferencePath)")
            #expect(try String(contentsOf: reference, encoding: .utf8).contains("\n\(vault.path)\n"))
        }
    }

    @Test("Changing vault updates an installed skill only")
    func vaultChange() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = SkillStore(homeDirectory: home)
        let next = home.appendingPathComponent("Next")

        try store.updateCompanionVault(next)
        #expect(!FileManager.default.fileExists(atPath: store.canonicalSkillsDirectory.path))

        try store.installCompanionSkill(vaultURL: home.appendingPathComponent("First"), runtimes: [])
        try store.updateCompanionVault(next)
        let reference = store.canonicalSkillsDirectory
            .appendingPathComponent("\(RuneCompanionSkill.slug)/\(RuneCompanionSkill.vaultReferencePath)")
        #expect(try String(contentsOf: reference, encoding: .utf8).contains(next.path))
    }

    @Test("A skill the user made with the same name is never replaced", arguments: [".agents/skills", ".claude/skills"])
    func nameConflict(folder: String) throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = SkillStore(homeDirectory: home)
        let own = home.appendingPathComponent("\(folder)/\(RuneCompanionSkill.slug)", isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let file = own.appendingPathComponent("SKILL.md")
        try "mine".write(to: file, atomically: true, encoding: .utf8)

        #expect(throws: RuneCompanionError.self) {
            try store.installCompanionSkill(vaultURL: home, runtimes: [.claude])
        }
        #expect(try String(contentsOf: file, encoding: .utf8) == "mine")
        #expect(!store.isCompanionSkillInstalled)
    }

    @Test("The prompt and skill examples it teaches load in Rune")
    func examplesParse() throws {
        let blocks = RuneCompanionSkill.renderSkill().components(separatedBy: "```markdown\n").dropFirst()
            .compactMap { $0.components(separatedBy: "\n```").first }
        #expect(blocks.count == 2)
        let prompt = FrontmatterParser.parse(try #require(blocks.first))
        #expect(prompt.fields["title"] == "Architecture Decision Review")
        #expect(prompt.lists["tags"] == ["engineering", "review"])
        #expect(prompt.fields["source"] == "Created with Claude")
        #expect(PromptTemplateEngine.extractVariables(from: prompt.body).map(\.name) == ["decision"])
        #expect(FrontmatterParser.parse(try #require(blocks.last)).fields["name"] == "release-notes")
    }

    @Test("A runtime counts as set up only when its config folder exists")
    func runtimeDetection() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent(".codex"), withIntermediateDirectories: true)
        #expect(AgentRuntime.allCases.filter { $0.isSetUp(in: home) } == [.codex])
    }

    @Test("The skill hands a blocked agent to Rune with a link Rune understands")
    func blockedVaultHandOff() throws {
        let skill = RuneCompanionSkill.renderSkill()
        #expect(skill.contains("Operation not permitted"))
        let example = try #require(skill.components(separatedBy: "for example `open \"").last?
            .components(separatedBy: "\"").first)
        let link = try #require(URL(string: example))
        let request = try #require(VaultAccessRequest(url: link))
        #expect(request.appName == "Claude Code")
    }

    @Test("An installed skill from an older build is rewritten once, and later edits are kept")
    func refreshOutdated() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = SkillStore(homeDirectory: home)
        #expect(try !store.refreshCompanionSkillIfOutdated())

        try store.installCompanionSkill(vaultURL: home, runtimes: [])
        let file = store.canonicalSkillsDirectory.appendingPathComponent("\(RuneCompanionSkill.slug)/SKILL.md")
        let current = try String(contentsOf: file, encoding: .utf8)
        #expect(RuneCompanionSkill.version == 4)
        #expect(RuneCompanionSkill.installedVersion(of: current) == 4)
        #expect(current.contains("profile list"))
        #expect(current.contains("profile apply"))
        #expect(current.contains("skills mode"))
        #expect(current.contains("skills audit"))
        #expect(current.contains("mcp list"))
        #expect(try !store.refreshCompanionSkillIfOutdated())

        // A v3 install is automatically refreshed to v4
        let v3 = current.replacingOccurrences(
            of: "<!-- rune-companion-skill-version: 4 -->",
            with: "<!-- rune-companion-skill-version: 3 -->"
        )
        #expect(RuneCompanionSkill.installedVersion(of: v3) == 3)
        try v3.write(to: file, atomically: true, encoding: .utf8)
        #expect(try store.refreshCompanionSkillIfOutdated())
        #expect(try String(contentsOf: file, encoding: .utf8) == current)

        // What a build from before versions existed left on disk
        let old = current.components(separatedBy: "\n")
            .filter { !$0.contains("rune-companion-skill-version") && !$0.contains("vault-access") }
            .joined(separator: "\n")
        #expect(RuneCompanionSkill.installedVersion(of: old) == 1)
        try old.write(to: file, atomically: true, encoding: .utf8)
        #expect(try store.refreshCompanionSkillIfOutdated())
        #expect(try String(contentsOf: file, encoding: .utf8) == current)

        let edited = current + "\nMy own note.\n"
        try edited.write(to: file, atomically: true, encoding: .utf8)
        #expect(try !store.refreshCompanionSkillIfOutdated())
        #expect(try String(contentsOf: file, encoding: .utf8) == edited)
    }

    @Test("Refreshing never touches a skill the user made with the same name")
    func refreshLeavesOwnSkill() throws {
        let home = try makeHome()
        defer { try? FileManager.default.removeItem(at: home) }
        let store = SkillStore(homeDirectory: home)
        let own = store.canonicalSkillsDirectory.appendingPathComponent(RuneCompanionSkill.slug, isDirectory: true)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        let file = own.appendingPathComponent("SKILL.md")
        try "mine".write(to: file, atomically: true, encoding: .utf8)

        #expect(try !store.refreshCompanionSkillIfOutdated())
        #expect(try String(contentsOf: file, encoding: .utf8) == "mine")
    }
}
