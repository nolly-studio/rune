import Foundation
import Testing
@testable import RuneCore

@Suite("Starter Packs & RunePack Codec Tests")
struct PackCodecTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-pack-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test("All 6 starter packs are complete with valid titles, bodies, and variable syntax")
    func starterPackCatalogIntegrity() throws {
        let packs = StarterPackCatalog.allPacks
        #expect(packs.count == 6)
        #expect(Set(packs.map(\.role)) == Set(StarterPackRole.allCases))
        #expect(StarterPackCatalog.recommendedPackIDs == Set(["writing", "everyday"]))

        let richVarRegex = try NSRegularExpression(
            pattern: #"\{\{([a-zA-Z0-9_-]+)(\.\.\.)?(?::([^}]+))?\}\}"#
        )
        let anyBraceTokenRegex = try NSRegularExpression(pattern: #"\{\{[^}]*\}\}"#)

        var seenKeys = Set<String>()
        var totalPromptCount = 0

        for pack in packs {
            #expect(!pack.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!pack.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!pack.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(!pack.systemImage.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            #expect(pack.prompts.count == 4)

            for prompt in pack.prompts {
                totalPromptCount += 1
                #expect(!prompt.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(!prompt.folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(!prompt.tags.isEmpty)
                #expect(!prompt.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                #expect(!prompt.summary.isEmpty)

                // Phrases that hurt on current models, and house style
                let lowered = prompt.body.lowercased()
                for phrase in ["step by step", "act as", "you are a", "\u{2014}", "critical:", "important:"] {
                    #expect(!lowered.contains(phrase), "\(prompt.title) contains \(phrase)")
                }

                // Ready after a field or two: everything else has a default
                let required = PromptTemplateEngine.extractVariables(from: prompt.body)
                    .filter { !$0.isDynamic && $0.defaultValue.isEmpty }
                #expect(required.count <= 2, "\(prompt.title) asks for \(required.map(\.name))")

                // Every material tag that opens also closes
                for tag in prompt.body.matches(of: /<([a-z_]+)>/).map({ String($0.output.1) }) {
                    #expect(prompt.body.contains("</\(tag)>"), "\(prompt.title): <\(tag)>")
                }

                // No duplicate (folder, title) pairs across catalog
                let key = "\(prompt.folder.lowercased())::\(prompt.title.lowercased())"
                #expect(!seenKeys.contains(key))
                seenKeys.insert(key)

                // Balanced double-brace delimiters
                let openCount = prompt.body.components(separatedBy: "{{").count - 1
                let closeCount = prompt.body.components(separatedBy: "}}").count - 1
                #expect(openCount == closeCount)
                #expect(openCount >= 1)

                // Every {{...}} token matches valid Rune variable syntax
                let nsRange = NSRange(prompt.body.startIndex..<prompt.body.endIndex, in: prompt.body)
                let allTokens = anyBraceTokenRegex.matches(in: prompt.body, range: nsRange)
                let validTokens = richVarRegex.matches(in: prompt.body, range: nsRange)
                #expect(allTokens.count == openCount)
                #expect(validTokens.count == allTokens.count)

                // PromptTemplateEngine recognizes at least one variable
                let extracted = PromptTemplateEngine.extractVariables(from: prompt.body)
                #expect(!extracted.isEmpty)
            }
        }

        #expect(totalPromptCount == 24)
    }

    @Test("StarterPackCatalog installs packs idempotently and skips case-insensitive duplicates")
    func idempotentPackInstallation() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let store = PromptVaultStore(vaultURL: vaultDir)

        // First install of 2 packs -> 8 prompts
        let firstAdded = try StarterPackCatalog.install(
            packIDs: Set(["writing", "everyday"]),
            into: store
        )
        #expect(firstAdded == 8)

        let afterFirst = try store.loadPrompts()
        #expect(afterFirst.count == 8)
        if let writingPack = StarterPackCatalog.pack(for: .writingAndEmail) {
            #expect(StarterPackCatalog.isFullyInstalled(writingPack, in: afterFirst))
            #expect(StarterPackCatalog.installedPromptCount(for: writingPack, in: afterFirst) == 4)
        }

        // Second install of same packs -> 0 prompts added
        let secondAdded = try StarterPackCatalog.install(
            packIDs: Set(["writing", "everyday"]),
            into: store
        )
        #expect(secondAdded == 0)
        #expect(try store.loadPrompts().count == 8)

        // Pre-seed a case-variant duplicate from Engineering pack -> only the other 3 should install
        _ = try store.createPrompt(
            title: "find the root cause",
            folder: "engineering",
            tags: ["custom"],
            body: "Custom body {{symptom}}"
        )
        let thirdAdded = try StarterPackCatalog.install(
            packIDs: Set(["engineering"]),
            into: store
        )
        #expect(thirdAdded == 3)
        #expect(try store.loadPrompts().count == 12)
    }

    @Test("RunePackBundle encodes and decodes prompts and skills with base64 supporting files")
    func runePackRoundTrip() throws {
        let tempRoot = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempRoot) }

        let fm = FileManager.default
        let skillDir = tempRoot.appendingPathComponent("craft-audit", isDirectory: true)
        let refsDir = skillDir.appendingPathComponent("references", isDirectory: true)
        let scriptsDir = skillDir.appendingPathComponent("scripts", isDirectory: true)
        try fm.createDirectory(at: refsDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: scriptsDir, withIntermediateDirectories: true)

        let skillMD = """
        ---
        name: craft-audit
        description: Audits macOS UI craft details.
        ---

        # Craft Audit

        Check keyboard focus rings, contrast, and spacing rhythm.
        """
        let refContent = "# Checklist\n- Tabular numerals\n- Reduced motion\n"
        let scriptContent = "#!/usr/bin/env bash\necho ok\n"

        let skillMDURL = skillDir.appendingPathComponent("SKILL.md")
        try skillMD.write(to: skillMDURL, atomically: true, encoding: .utf8)
        try refContent.write(to: refsDir.appendingPathComponent("checklist.md"), atomically: true, encoding: .utf8)
        try scriptContent.write(to: scriptsDir.appendingPathComponent("lint.sh"), atomically: true, encoding: .utf8)
        // Hidden file should be excluded from bundle
        try "hidden".write(to: skillDir.appendingPathComponent(".DS_Store"), atomically: true, encoding: .utf8)

        let skill = Skill(
            id: "craft-audit",
            folderName: "craft-audit",
            name: "craft-audit",
            description: "Audits macOS UI craft details.",
            markdownFileURL: skillMDURL,
            displaySourcePath: "~/.agents/skills/craft-audit",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: [.claude: .symlinked],
            rawMarkdown: skillMD
        )

        let prompt = PromptItem(
            id: "Writing/polish-email.md",
            title: "Polish an Email",
            folder: "Writing",
            tags: ["email", "writing"],
            isFavorite: true,
            body: "Rewrite for {{recipient}}:\n{{draft...}}",
            fileURL: tempRoot.appendingPathComponent("polish-email.md"),
            extraFrontmatter: ["source": "Team Playbook"]
        )

        let bundle = PromptPackCodec.makeBundle(
            prompts: [prompt],
            skills: [skill],
            name: "Team Starter Bundle",
            description: "Shared prompts and skills",
            author: "Jordan"
        )

        #expect(bundle.version == RunePackBundle.currentVersion)
        #expect(bundle.kind == .mixed)
        #expect(bundle.prompts.count == 1)
        #expect(bundle.skills.count == 1)
        #expect(bundle.skills[0].filesBase64["SKILL.md"] != nil)
        #expect(bundle.skills[0].filesBase64["references/checklist.md"] != nil)
        #expect(bundle.skills[0].filesBase64["scripts/lint.sh"] != nil)
        #expect(bundle.skills[0].filesBase64[".DS_Store"] == nil)

        let encoded = try PromptPackCodec.encode(bundle)
        let rawJSON = String(decoding: encoded, as: UTF8.self)
        #expect(rawJSON.contains("\"createdAt\""))
        #expect(rawJSON.contains("Z\""))

        let decoded = try PromptPackCodec.decode(encoded)
        #expect(decoded.version == bundle.version)
        #expect(decoded.kind == .mixed)
        #expect(decoded.name == "Team Starter Bundle")
        #expect(decoded.description == "Shared prompts and skills")
        #expect(decoded.author == "Jordan")
        #expect(decoded.prompts == bundle.prompts)
        #expect(decoded.skills == bundle.skills)

        let decodedFiles = try PromptPackCodec.decodeSkillFiles(from: decoded.skills[0])
        #expect(String(decoding: decodedFiles["SKILL.md"] ?? Data(), as: UTF8.self) == skillMD)
        #expect(String(decoding: decodedFiles["references/checklist.md"] ?? Data(), as: UTF8.self) == refContent)
        #expect(String(decoding: decodedFiles["scripts/lint.sh"] ?? Data(), as: UTF8.self) == scriptContent)

        // Path traversal is rejected safely
        let unsafeEntry = RunePackBundle.SkillEntry(
            slug: "bad-skill",
            name: "bad-skill",
            description: "Unsafe",
            filesBase64: ["../escape.txt": Data("nope".utf8).base64EncodedString()]
        )
        #expect(throws: PromptPackCodecError.self) {
            _ = try PromptPackCodec.decodeSkillFiles(from: unsafeEntry)
        }
    }

    @Test("formatForChatShare produces clean Markdown without YAML frontmatter")
    func chatShareFormatting() {
        let prompt = PromptItem(
            id: "Work/recap.md",
            title: "Meeting Recap",
            folder: "Work",
            tags: ["meetings", "#notes"],
            isFavorite: false,
            body: "Summarize {{notes...}} into decisions and action items.",
            fileURL: URL(fileURLWithPath: "/tmp/recap.md"),
            extraFrontmatter: ["source": "Ops Handbook"]
        )

        let formattedPrompt = PromptPackCodec.formatForChatShare(prompt: prompt)
        #expect(formattedPrompt.contains("### Meeting Recap"))
        #expect(formattedPrompt.contains("Work · #meetings #notes"))
        #expect(formattedPrompt.contains("Summarize {{notes...}} into decisions and action items."))
        #expect(formattedPrompt.contains("_Source: Ops Handbook_"))
        #expect(!formattedPrompt.contains("---"))
        #expect(!formattedPrompt.contains("title:"))

        let skill = Skill(
            id: "copy-editor",
            folderName: "copy-editor",
            name: "Copy Editor",
            description: "Tightens drafts into clear prose.",
            markdownFileURL: URL(fileURLWithPath: "/tmp/copy-editor/SKILL.md"),
            displaySourcePath: "~/.agents/skills/copy-editor",
            hasCanonicalSource: true,
            mode: .on,
            agentStates: [.claude: .symlinked],
            rawMarkdown: """
            ---
            name: Copy Editor
            description: Tightens drafts into clear prose.
            ---

            # Instructions

            Cut filler words and passive voice.
            """
        )

        let formattedSkill = PromptPackCodec.formatForChatShare(skill: skill)
        #expect(formattedSkill.contains("### Copy Editor"))
        #expect(formattedSkill.contains("_Tightens drafts into clear prose._"))
        #expect(formattedSkill.contains("# Instructions"))
        #expect(formattedSkill.contains("Cut filler words and passive voice."))
        #expect(!formattedSkill.contains("---"))
        #expect(!formattedSkill.contains("name: Copy Editor"))
    }

    @Test("exportMarkdownFiles writes structured Markdown files with collision handling")
    func markdownFileExport() throws {
        let exportDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: exportDir) }

        let prompts = [
            PromptItem(
                id: "Writing/email.md",
                title: "Polish Email",
                folder: "Writing",
                tags: ["email"],
                isFavorite: true,
                body: "Polish {{draft...}}",
                fileURL: exportDir.appendingPathComponent("a.md")
            ),
            PromptItem(
                id: "Writing/email-v2.md",
                title: "Polish Email",
                folder: "Writing",
                tags: ["email", "v2"],
                isFavorite: false,
                body: "Alternate polish {{draft...}}",
                fileURL: exportDir.appendingPathComponent("b.md")
            ),
            PromptItem(
                id: "Engineering/triage.md",
                title: "Bug Triage",
                folder: "Engineering/Debug",
                tags: ["debug"],
                isFavorite: false,
                body: "Triage {{symptom}}",
                fileURL: exportDir.appendingPathComponent("c.md")
            )
        ]

        let count = try PromptPackCodec.exportMarkdownFiles(prompts: prompts, to: exportDir)
        #expect(count == 3)

        let reloaded = try PromptVaultStore(vaultURL: exportDir).loadPrompts()
        #expect(reloaded.count == 3)
        #expect(reloaded.contains(where: { $0.folder == "Engineering/Debug" && $0.title == "Bug Triage" }))
    }

    @Test("BulkIngestParser decodes .runepack files and extracts bundled skills")
    func bulkIngestRunePackFile() throws {
        let tempDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let skillMD = """
        ---
        name: release-helper
        description: Helps write crisp changelogs.
        ---

        # Release Helper
        """
        let bundle = RunePackBundle(
            kind: .mixed,
            name: "Launch Kit",
            description: "Prompts and skill for launches",
            author: "Rune Team",
            prompts: [
                RunePackBundle.PromptEntry(
                    title: "Launch Email",
                    folder: "Marketing",
                    tags: ["launch", "email"],
                    isFavorite: true,
                    source: "Growth Team",
                    body: "Write a launch email for {{product}}."
                ),
                RunePackBundle.PromptEntry(
                    title: "Changelog Draft",
                    folder: "Engineering",
                    tags: ["release"],
                    isFavorite: false,
                    source: nil,
                    body: "Turn {{commits...}} into release notes."
                )
            ],
            skills: [
                RunePackBundle.SkillEntry(
                    slug: "release-helper",
                    name: "release-helper",
                    description: "Helps write crisp changelogs.",
                    filesBase64: [
                        "SKILL.md": Data(skillMD.utf8).base64EncodedString()
                    ]
                )
            ]
        )

        let data = try PromptPackCodec.encode(bundle)
        let packURL = tempDir.appendingPathComponent("launch-kit.\(RunePackBundle.fileExtension)")
        try data.write(to: packURL, options: .atomic)

        // parseFiles recognizes .runepack automatically
        let candidatesFromFile = BulkIngestParser.parseFiles(at: [packURL])
        #expect(candidatesFromFile.count == 2)
        #expect(candidatesFromFile[0].title == "Launch Email")
        #expect(candidatesFromFile[0].folder == "Marketing")
        #expect(candidatesFromFile[0].tags == ["launch", "email"])
        #expect(candidatesFromFile[0].source == "Growth Team")
        #expect(candidatesFromFile[0].body == "Write a launch email for {{product}}.")
        #expect(candidatesFromFile[1].title == "Changelog Draft")
        #expect(candidatesFromFile[1].folder == "Engineering")

        // parseJSON also handles raw .runepack JSON data directly
        let candidatesFromJSON = BulkIngestParser.parseJSON(data)
        #expect(candidatesFromJSON.count == 2)
        #expect(candidatesFromJSON[0].title == "Launch Email")

        // extractSkillsFromRunePack surfaces bundled skills cleanly
        let extractedSkills = BulkIngestParser.extractSkillsFromRunePack(at: packURL)
        #expect(extractedSkills.count == 1)
        #expect(extractedSkills[0].slug == "release-helper")
        #expect(extractedSkills[0].filesBase64["SKILL.md"] != nil)
    }
}
