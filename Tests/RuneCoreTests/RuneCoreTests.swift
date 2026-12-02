import Foundation
import Testing
@testable import RuneCore

@Suite("RuneCore Tests")
struct RuneCoreTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("Frontmatter parser handles folded blocks, tags, and round-trip extra keys")
    func frontmatterRoundTrip() {
        let raw = """
        ---
        name: apple-design
        description: >-
          Apple's approach to interface craft
          and fluid motion.
        tags: [swiftui, macos]
        customKey: keep-me
        ---

        # Heading

        Body text here.
        """
        let parsed = FrontmatterParser.parse(raw)
        #expect(parsed.fields["name"] == "apple-design")
        #expect(parsed.fields["description"] == "Apple's approach to interface craft and fluid motion.")
        #expect(parsed.lists["tags"] == ["swiftui", "macos"])
        #expect(parsed.body.contains("# Heading"))

        let serialized = FrontmatterParser.serialize(
            title: "My: Prompt",
            tags: ["swift", "#macos"],
            isFavorite: true,
            extraFields: ["customKey": "keep-me"],
            body: "Hello {{world}}"
        )
        let reparsed = FrontmatterParser.parse(serialized)
        #expect(reparsed.fields["title"] == "My: Prompt")
        #expect(reparsed.lists["tags"] == ["swift", "macos"])
        #expect(reparsed.fields["favorite"] == "true")
        #expect(reparsed.fields["customKey"] == "keep-me")
        #expect(reparsed.body.trimmingCharacters(in: .whitespacesAndNewlines) == "Hello {{world}}")
    }

    @Test("Template variable extraction and interpolation")
    func templateVariables() {
        let body = "Audit {{view_name}} on {{platform:macOS 15+}} and re-check {{view_name}}."
        let vars = PromptTemplateEngine.extractVariables(from: body)
        #expect(vars.count == 2)
        #expect(vars[0] == PromptVariable(name: "view_name", defaultValue: ""))
        #expect(vars[1] == PromptVariable(name: "platform", defaultValue: "macOS 15+"))

        let filled = PromptTemplateEngine.interpolate(body, values: ["view_name": "MainSplitView"])
        #expect(filled == "Audit MainSplitView on macOS 15+ and re-check MainSplitView.")

        let overridden = PromptTemplateEngine.interpolate(body, values: ["view_name": "Sidebar", "platform": "iOS 18"])
        #expect(overridden == "Audit Sidebar on iOS 18 and re-check Sidebar.")
    }

    @Test("Missing variables are the ones with no default and nothing typed")
    func missingVariables() {
        let body = "Audit {{view_name}} on {{platform:macOS 15+}} for {{audience}}. Repeat {{view_name}}."

        let none = PromptTemplateEngine.missingVariables(in: body, values: [:])
        #expect(none.map(\.name) == ["view_name", "audience"])

        let whitespaceOnly = PromptTemplateEngine.missingVariables(in: body, values: ["view_name": "   "])
        #expect(whitespaceOnly.map(\.name) == ["view_name", "audience"])

        let partial = PromptTemplateEngine.missingVariables(in: body, values: ["view_name": "RailView"])
        #expect(partial.map(\.name) == ["audience"])

        let complete = PromptTemplateEngine.missingVariables(
            in: body,
            values: ["view_name": "RailView", "audience": "designers"]
        )
        #expect(complete.isEmpty)
        #expect(PromptTemplateEngine.missingVariables(in: "No placeholders here.", values: [:]).isEmpty)
    }

    @Test("SkillStore preserves unrelated settings keys, creates one-time backup, and cleans up 'on' overrides")
    func skillStoreSettingsSafety() throws {
        let home = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: home) }

        let fm = FileManager.default
        let canonicalSkill = home.appendingPathComponent(".agents/skills/demo-skill", isDirectory: true)
        let claudeSkills = home.appendingPathComponent(".claude/skills", isDirectory: true)
        try fm.createDirectory(at: canonicalSkill, withIntermediateDirectories: true)
        try fm.createDirectory(at: claudeSkills, withIntermediateDirectories: true)

        let skillMD = """
        ---
        name: demo-skill
        description: Helpful demo skill for testing.
        ---
        # Demo
        """
        try skillMD.write(to: canonicalSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        try fm.createSymbolicLink(
            atPath: claudeSkills.appendingPathComponent("demo-skill").path,
            withDestinationPath: "../../.agents/skills/demo-skill"
        )

        let settingsURL = home.appendingPathComponent(".claude/settings.json")
        let initialJSON = """
        {
          "theme": "dark",
          "enabledPlugins": ["foo"],
          "skillOverrides": {
            "other-skill": "off"
          }
        }
        """
        try initialJSON.write(to: settingsURL, atomically: true, encoding: .utf8)

        let store = SkillStore(homeDirectory: home)
        try store.setClaudeModes(["demo-skill": .userInvocableOnly])

        // Backup created once
        #expect(store.hasBackupFile)
        let backupText = try String(contentsOf: store.claudeSettingsBackupURL, encoding: .utf8)
        #expect(backupText.contains("\"theme\": \"dark\""))

        // Unrelated keys preserved + new override written
        let afterData = try Data(contentsOf: settingsURL)
        let afterObj = try JSONSerialization.jsonObject(with: afterData) as? [String: Any]
        #expect(afterObj?["theme"] as? String == "dark")
        #expect((afterObj?["enabledPlugins"] as? [String]) == ["foo"])
        let overrides = afterObj?["skillOverrides"] as? [String: String]
        #expect(overrides?["demo-skill"] == "user-invocable-only")
        #expect(overrides?["other-skill"] == "off")

        // Setting both back to .on drops skillOverrides cleanly
        try store.setClaudeModes(["demo-skill": .on, "other-skill": .on])
        let cleanData = try Data(contentsOf: settingsURL)
        let cleanObj = try JSONSerialization.jsonObject(with: cleanData) as? [String: Any]
        #expect(cleanObj?["skillOverrides"] == nil)
        #expect(cleanObj?["theme"] as? String == "dark")

        // Verify loadSkills detects the skill and its states
        let loaded = try store.loadSkills()
        #expect(loaded.count == 1)
        #expect(loaded[0].name == "demo-skill")
        #expect(loaded[0].mode == .on)
        #expect(loaded[0].agentStates[.claude] == .symlinked)
        #expect(loaded[0].agentStates[.codex] == .notInstalled)

        // Enable in Codex & Gemini -> creates symlinks
        try store.setAgentEnabled(.codex, enabled: true, for: loaded[0])
        try store.setAgentEnabled(.gemini, enabled: true, for: loaded[0])
        let reloaded = try store.loadSkills()
        #expect(reloaded[0].agentStates[.codex] == .symlinked)
        #expect(reloaded[0].agentStates[.gemini] == .symlinked)

        // Disable symlink in Codex -> removes symlink cleanly
        try store.setAgentEnabled(.codex, enabled: false, for: reloaded[0])
        let afterUnlink = try store.loadSkills()
        #expect(afterUnlink[0].agentStates[.codex] == .notInstalled)

        // Protect local (non-symlink) folder in Cursor from silent deletion
        let localCursorSkill = home.appendingPathComponent(".cursor/skills/demo-skill", isDirectory: true)
        try fm.createDirectory(at: localCursorSkill, withIntermediateDirectories: true)
        try skillMD.write(to: localCursorSkill.appendingPathComponent("SKILL.md"), atomically: true, encoding: .utf8)
        let withLocal = try store.loadSkills()
        #expect(withLocal[0].agentStates[.cursor] == .localFolder)

        #expect(throws: SkillStoreError.self) {
            try store.setAgentEnabled(.cursor, enabled: false, for: withLocal[0])
        }
        #expect(fm.fileExists(atPath: localCursorSkill.path))
    }

    @Test("PromptVaultStore CRUD, folder move, and profile persistence")
    func promptVaultCRUD() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let store = PromptVaultStore(vaultURL: vaultDir)
        try store.ensureVaultReady(seedIfEmpty: false)

        let created = try store.createPrompt(
            title: "Code Audit",
            folder: "Engineering",
            tags: ["review", "swift"],
            isFavorite: true,
            body: "Review {{file}}"
        )
        #expect(created.id == "Engineering/code-audit.md")

        var loaded = try store.loadPrompts()
        #expect(loaded.count == 1)
        #expect(loaded[0].title == "Code Audit")
        #expect(loaded[0].isFavorite == true)

        // Move folder + edit body
        var edited = loaded[0]
        edited.folder = "Design"
        edited.body = "Review {{component}}"
        let saved = try store.savePrompt(edited)
        #expect(saved.folder == "Design")
        #expect(saved.id == "Design/code-audit.md")

        loaded = try store.loadPrompts()
        #expect(loaded.count == 1)
        #expect(loaded[0].folder == "Design")
        #expect(loaded[0].body.contains("{{component}}"))

        // Profiles round-trip
        let profile = SkillProfile(name: "Minimal", modes: ["apple-design": .on, "ai-sdk": .off])
        try store.saveProfiles([profile])
        let loadedProfiles = store.loadProfiles()
        #expect(loadedProfiles.count == 1)
        #expect(loadedProfiles[0].name == "Minimal")
        #expect(loadedProfiles[0].modes["apple-design"] == .on)

        // Delete
        try store.deletePrompt(loaded[0])
        #expect(try store.loadPrompts().isEmpty)
    }

    @Test("BulkIngestParser parses messy sectioned dumps, fenced Claude JSON, and quoted CSV")
    func bulkIngestParsing() {
        // 1. Real-world messy dump like #Prompts v2.5 (no-space #Headings, numbered section folders, Source: lines, TOC intro)
        let messyDump = """
        #Prompts v2.5
        A copy-paste library of prompts.
        Sections: 1. Mindset & Framing · 2. CI in Two Minutes
        #1. Mindset & Framing
        #Think Bigger (your prompts should feel a little delusional)
        Make this 100x faster
        Delete half the codebase without breaking anything
        Source: [@poteto](https://x.com/poteto/status/123)
        #Align First
        Restate in your own words what you think my goals are.
        Source: [@poteto](https://x.com/poteto/status/456)
        #2. CI in Two Minutes
        Make this repo's CI run under 2 minutes without hiding failures.
        """
        let autoMessy = BulkIngestParser.parse(messyDump, mode: .auto)
        #expect(autoMessy.detectedFormat == "Sectioned Markdown")
        // TOC entry is pre-unchecked; 3 real prompts are included
        let included = autoMessy.candidates.filter(\.isIncluded)
        #expect(included.count == 3)
        #expect(included[0].title == "Think Bigger (your prompts should feel a little delusional)")
        #expect(included[0].folder == "Mindset & Framing")
        #expect(included[0].source.contains("@poteto"))
        #expect(!included[0].body.contains("Source:"))
        #expect(included[2].title == "CI in Two Minutes")
        #expect(included[2].folder == "CI in Two Minutes")

        // 2. Fenced JSON inside Claude conversational chatter
        let claudeReply = """
        Sure! Here are your prompts formatted cleanly for Rune:

        ```json
        {
          "prompts": [
            {
              "title": "SQL Plan",
              "folder": "Data",
              "tags": ["sql", "perf"],
              "source": "@dbexpert",
              "body": "Explain {{query}}"
            }
          ]
        }
        ```

        Paste that right into Rune!
        """
        let autoJSON = BulkIngestParser.parse(claudeReply, mode: .auto)
        #expect(autoJSON.detectedFormat == "Rune JSON")
        #expect(autoJSON.candidates.count == 1)
        #expect(autoJSON.candidates[0].folder == "Data")
        #expect(autoJSON.candidates[0].source == "@dbexpert")
        #expect(autoJSON.candidates[0].variableCount == 1)

        // 3. Quoted CSV
        let csv = """
        title,prompt,category,tags
        "Release Notes","Write notes for ""v1.0"", concise",Writing,"copy, launch"
        """
        let fromCSV = BulkIngestParser.parse(csv, mode: .auto)
        #expect(fromCSV.detectedFormat == "CSV")
        #expect(fromCSV.candidates.count == 1)
        #expect(fromCSV.candidates[0].title == "Release Notes")
        #expect(fromCSV.candidates[0].body == #"Write notes for "v1.0", concise"#)
        #expect(fromCSV.candidates[0].folder == "Writing")
        #expect(fromCSV.candidates[0].tags == ["copy", "launch"])
    }
}
