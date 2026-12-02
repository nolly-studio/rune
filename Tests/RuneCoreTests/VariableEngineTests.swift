import Foundation
import Testing
@testable import RuneCore

@Suite("Rich Variables & State Store Tests")
struct VariableEngineTests {
    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("rune-var-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func fixedDate(year: Int = 2026, month: Int = 12, day: Int = 1, hour: Int = 14, minute: Int = 35) -> Date {
        var comps = DateComponents()
        comps.calendar = Calendar(identifier: .gregorian)
        comps.timeZone = TimeZone.current
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        return comps.date ?? Date(timeIntervalSince1970: 1_796_135_700)
    }

    // MARK: - Legacy Compatibility

    @Test("Legacy {{a}} and {{a:b}} variables remain 100% backwards-compatible")
    func legacyTextVariables() {
        let template = "Review {{view_name}} on {{platform:macOS 15+}} and revisit {{view_name}}."
        let extracted = PromptTemplateEngine.extractVariables(from: template)

        #expect(extracted.count == 2)
        #expect(extracted[0] == PromptVariable(name: "view_name", defaultValue: ""))
        #expect(extracted[0].kind == .text)
        #expect(extracted[0].displayLabel == "View name")
        #expect(extracted[0].rawPlaceholder == "{{view_name}}")
        #expect(!extracted[0].isDynamic)

        #expect(extracted[1] == PromptVariable(name: "platform", defaultValue: "macOS 15+"))
        #expect(extracted[1].kind == .text)
        #expect(extracted[1].rawPlaceholder == "{{platform:macOS 15+}}")

        let defaultOnly = PromptTemplateEngine.interpolate(template, values: ["view_name": "RailView"])
        #expect(defaultOnly == "Review RailView on macOS 15+ and revisit RailView.")

        let missing = PromptTemplateEngine.missingVariables(in: template, values: [:])
        #expect(missing.map(\.name) == ["view_name"])
    }

    // MARK: - Choice Variables

    @Test("Choice variables parse pipe-delimited options, default to first option, and never count as missing")
    func choiceVariables() {
        let template = "Write in a {{tone:Professional|Casual|Direct}} voice. Confirm {{tone}} tone for {{single:OnlyOne|}}."
        let vars = PromptTemplateEngine.extractVariables(from: template)

        #expect(vars.count == 2)
        #expect(vars[0].name == "tone")
        #expect(vars[0].kind == .choice(options: ["Professional", "Casual", "Direct"]))
        #expect(vars[0].defaultValue == "Professional")
        #expect(vars[0].rawPlaceholder == "{{tone:Professional|Casual|Direct}}")

        // Single non-empty item with trailing pipe stays legacy `.text`
        #expect(vars[1].name == "single")
        #expect(vars[1].kind == .text)
        #expect(vars[1].defaultValue == "OnlyOne|")

        // Trimmed options & skipped empty segments
        let spaced = PromptTemplateEngine.extractVariables(from: "{{style: Concise | | Detailed }}")
        #expect(spaced.count == 1)
        #expect(spaced[0].kind == .choice(options: ["Concise", "Detailed"]))
        #expect(spaced[0].defaultValue == "Concise")

        // Default interpolation uses first choice, including later bare `{{tone}}` reference
        let renderedDefault = PromptTemplateEngine.interpolate(template, values: [:])
        #expect(renderedDefault == "Write in a Professional voice. Confirm Professional tone for OnlyOne|.")

        // Explicit choice override applies everywhere
        let renderedOverride = PromptTemplateEngine.interpolate(template, values: ["tone": "Direct"])
        #expect(renderedOverride == "Write in a Direct voice. Confirm Direct tone for OnlyOne|.")

        // Choices are never missing
        #expect(PromptTemplateEngine.missingVariables(in: template, values: [:]).isEmpty)
    }

    // MARK: - Multiline Variables

    @Test("Multiline variables support {{notes...}} and {{notes...:hint}} and preserve multi-line values")
    func multilineVariables() {
        let template = """
        Summarize these notes:
        {{meeting_notes...}}

        Extra context:
        {{extra_context...:No extra context}}
        """

        let vars = PromptTemplateEngine.extractVariables(from: template)
        #expect(vars.count == 2)

        #expect(vars[0].name == "meeting_notes")
        #expect(vars[0].kind == .multiline)
        #expect(vars[0].defaultValue == "")
        #expect(vars[0].displayLabel == "Meeting notes")
        #expect(vars[0].rawPlaceholder == "{{meeting_notes...}}")

        #expect(vars[1].name == "extra_context")
        #expect(vars[1].kind == .multiline)
        #expect(vars[1].defaultValue == "No extra context")
        #expect(vars[1].rawPlaceholder == "{{extra_context...:No extra context}}")

        // Missing check flags empty multiline without default, skips one with default
        #expect(PromptTemplateEngine.missingVariables(in: template, values: [:]).map(\.name) == ["meeting_notes"])
        #expect(PromptTemplateEngine.missingVariables(in: template, values: ["meeting_notes": "  \n  "]).map(\.name) == ["meeting_notes"])

        let notes = "- Ship v0.2\n  - Verify rich variables\n- Publish release notes"
        #expect(PromptTemplateEngine.missingVariables(in: template, values: ["meeting_notes": notes]).isEmpty)

        let rendered = PromptTemplateEngine.interpolate(template, values: ["meeting_notes": notes])
        #expect(rendered.contains("- Ship v0.2\n  - Verify rich variables\n- Publish release notes"))
        #expect(rendered.contains("No extra context"))
    }

    // MARK: - Dynamic Auto-Vars

    @Test("Dynamic tokens resolve from PromptRenderContext and allow explicit manual overrides")
    func dynamicTokens() {
        let date = fixedDate(year: 2026, month: 12, day: 1, hour: 14, minute: 35)
        let locale = Locale(identifier: "en_US")
        let context = PromptRenderContext(
            clipboardText: "Quarterly metrics look strong.",
            selectionText: "highlighted excerpt",
            now: date,
            locale: locale
        )

        let template = """
        Date: {{today}} ({{today:iso}})
        Time: {{now}}
        Clipboard: {{clipboard}}
        Selection: {{selection}}
        """

        let vars = PromptTemplateEngine.extractVariables(from: template)
        #expect(vars.count == 4)
        #expect(vars[0].kind == .dynamic(.today))
        #expect(vars[0].isDynamic)
        #expect(vars[1].kind == .dynamic(.now))
        #expect(vars[2].kind == .dynamic(.clipboard))
        #expect(vars[3].kind == .dynamic(.selection))

        // Check `today:iso` format hint is captured in defaultValue
        let isoVars = PromptTemplateEngine.extractVariables(from: "{{today:iso}}")
        #expect(isoVars.count == 1)
        #expect(isoVars[0].kind == .dynamic(.today))
        #expect(isoVars[0].defaultValue == "iso")

        // Case-insensitive token recognition
        let upperVars = PromptTemplateEngine.extractVariables(from: "{{TODAY:iso}}")
        #expect(upperVars.count == 1)
        #expect(upperVars[0].kind == .dynamic(.today))
        #expect(upperVars[0].defaultValue == "iso")

        // Interpolation with live context
        let rendered = PromptTemplateEngine.interpolate(template, values: [:], context: context)
        let expectedReadableDate = date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(locale))
        let expectedShortTime = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(locale))

        #expect(rendered.contains("Date: \(expectedReadableDate) (2026-12-01)"))
        #expect(rendered.contains("Time: \(expectedShortTime)"))
        #expect(rendered.contains("Clipboard: Quarterly metrics look strong."))
        #expect(rendered.contains("Selection: highlighted excerpt"))

        // Explicit overrides take precedence over context
        let overridden = PromptTemplateEngine.interpolate(
            template,
            values: [
                "today": "Custom Date",
                "now": "09:00",
                "clipboard": "Manual clip",
                "selection": "Manual selection",
            ],
            context: context
        )
        #expect(overridden.contains("Date: Custom Date (Custom Date)"))
        #expect(overridden.contains("Time: 09:00"))
        #expect(overridden.contains("Clipboard: Manual clip"))
        #expect(overridden.contains("Selection: Manual selection"))

        // PromptItem.rendered(with:context:) and legacy PromptItem.rendered(with:)
        let prompt = PromptItem(
            id: "Work/daily.md",
            title: "Daily",
            folder: "Work",
            body: "Today is {{today:iso}}: {{clipboard}}",
            fileURL: URL(fileURLWithPath: "/tmp/daily.md")
        )
        #expect(prompt.rendered(with: [:], context: context) == "Today is 2026-12-01: Quarterly metrics look strong.")
        #expect(prompt.rendered(with: ["today": "2026-01-01", "clipboard": "Ready"]) == "Today is 2026-01-01: Ready")
    }

    @Test("missingVariables skips today/now and flags clipboard/selection only when both context and override are empty")
    func missingVariablesWithDynamicContext() {
        let template = "{{today}} {{now}} {{clipboard}} {{selection}} {{tone:A|B}} {{topic}}"
        let emptyContext = PromptRenderContext(clipboardText: "", selectionText: "", now: fixedDate())
        let populatedContext = PromptRenderContext(clipboardText: "Clip", selectionText: "Sel", now: fixedDate())

        let missingEmpty = PromptTemplateEngine.missingVariables(in: template, values: [:], context: emptyContext)
        #expect(missingEmpty.map(\.name) == ["clipboard", "selection", "topic"])

        let missingWithContext = PromptTemplateEngine.missingVariables(in: template, values: [:], context: populatedContext)
        #expect(missingWithContext.map(\.name) == ["topic"])

        let missingWithManualOverride = PromptTemplateEngine.missingVariables(
            in: template,
            values: ["clipboard": "Typed clip", "selection": "Typed sel", "topic": "Launch"],
            context: emptyContext
        )
        #expect(missingWithManualOverride.isEmpty)

        // Empty clipboard leaves placeholder intact rather than erasing silently
        let renderedEmptyClip = PromptTemplateEngine.interpolate("Clip: {{clipboard}}", values: [:], context: emptyContext)
        #expect(renderedEmptyClip == "Clip: {{clipboard}}")
    }

    // MARK: - Visual Builder Formatting

    @Test("formatPlaceholder generates valid syntax that round-trips through extractVariables")
    func formatPlaceholderRoundTrip() {
        let shortTag = PromptTemplateEngine.formatPlaceholder(name: "Client Name", kind: .text, defaultValue: "Acme Corp")
        #expect(shortTag == "{{client_name:Acme Corp}}")
        let shortParsed = PromptTemplateEngine.extractVariables(from: shortTag)
        #expect(shortParsed.count == 1)
        #expect(shortParsed[0].name == "client_name")
        #expect(shortParsed[0].kind == .text)
        #expect(shortParsed[0].defaultValue == "Acme Corp")

        let multilineTag = PromptTemplateEngine.formatPlaceholder(name: "notes", kind: .multiline, defaultValue: "")
        #expect(multilineTag == "{{notes...}}")
        let multilineParsed = PromptTemplateEngine.extractVariables(from: multilineTag)
        #expect(multilineParsed.count == 1)
        #expect(multilineParsed[0].kind == .multiline)
        #expect(multilineParsed[0].defaultValue == "")

        let multilineDefaultTag = PromptTemplateEngine.formatPlaceholder(
            name: "transcript",
            kind: .multiline,
            defaultValue: "Paste call notes"
        )
        #expect(multilineDefaultTag == "{{transcript...:Paste call notes}}")
        #expect(PromptTemplateEngine.extractVariables(from: multilineDefaultTag).first?.kind == .multiline)

        let choiceTag = PromptTemplateEngine.formatPlaceholder(
            name: "tone",
            kind: .choice(options: ["Professional", "Casual", "Direct"]),
            defaultValue: "Professional"
        )
        #expect(choiceTag == "{{tone:Professional|Casual|Direct}}")
        let choiceParsed = PromptTemplateEngine.extractVariables(from: choiceTag)
        #expect(choiceParsed.first?.kind == .choice(options: ["Professional", "Casual", "Direct"]))
        #expect(choiceParsed.first?.defaultValue == "Professional")

        let todayISOTag = PromptTemplateEngine.formatPlaceholder(name: "ignored", kind: .dynamic(.today), defaultValue: "iso")
        #expect(todayISOTag == "{{today:iso}}")
        let todayISOParsed = PromptTemplateEngine.extractVariables(from: todayISOTag)
        #expect(todayISOParsed.first?.kind == .dynamic(.today))
        #expect(todayISOParsed.first?.defaultValue == "iso")

        let clipTag = PromptTemplateEngine.formatPlaceholder(name: "anything", kind: .dynamic(.clipboard), defaultValue: "")
        #expect(clipTag == "{{clipboard}}")
        #expect(PromptTemplateEngine.extractVariables(from: clipTag).first?.kind == .dynamic(.clipboard))
    }

    // MARK: - VariableStateStore Persistence, Recents, Presets & Migrations

    @Test("VariableStateStore persists values, caps deduplicated recents at 5, manages presets, and migrates IDs/folders")
    func variableStateStoreLifecycle() throws {
        let vaultDir = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: vaultDir) }

        let vaultStore = PromptVaultStore(vaultURL: vaultDir)
        let stateStore = VariableStateStore(vaultStore: vaultStore)

        // Initial load when file does not exist yet
        let empty = stateStore.load()
        #expect(empty.version == 1)
        #expect(empty.lastValuesByPromptID.isEmpty)
        #expect(empty.recentValuesByVarName.isEmpty)
        #expect(empty.presets.isEmpty)

        // Record used values & verify recents deduplication + max 5 cap
        for idx in 1...6 {
            try stateStore.recordUsedValues(
                ["topic": "Topic \(idx)", "tone": "Direct"],
                for: "Work/email.md"
            )
        }
        // Re-using an older value promotes it to index 0 without duplicating
        try stateStore.recordUsedValues(["topic": "Topic 3", "tone": "Casual"], for: "Work/email.md")

        let afterRecents = stateStore.load()
        #expect(FileManager.default.fileExists(atPath: vaultStore.variableStateFileURL.path))
        #expect(afterRecents.lastValuesByPromptID["Work/email.md"] == ["topic": "Topic 3", "tone": "Casual"])
        #expect(afterRecents.recentValuesByVarName["topic"] == ["Topic 3", "Topic 6", "Topic 5", "Topic 4", "Topic 2"])
        #expect(afterRecents.recentValuesByVarName["topic"]?.count == 5)
        #expect(afterRecents.recentValuesByVarName["tone"] == ["Casual", "Direct"])

        // Presets CRUD: scoped vs global ordering
        let globalPreset = VariablePreset(
            id: "global-1",
            name: "Global Direct",
            values: ["tone": "Direct"],
            scopePromptID: nil,
            updatedAt: fixedDate(year: 2026, month: 12, day: 2)
        )
        let scopedPreset = VariablePreset(
            id: "scoped-1",
            name: "Exec Email",
            values: ["tone": "Professional", "topic": "Q4 Plan"],
            scopePromptID: "Work/email.md",
            updatedAt: fixedDate(year: 2026, month: 12, day: 1)
        )
        let otherScoped = VariablePreset(
            id: "scoped-other",
            name: "Other Prompt Preset",
            values: ["topic": "Other"],
            scopePromptID: "Workshop/notes.md",
            updatedAt: fixedDate(year: 2026, month: 12, day: 3)
        )

        try stateStore.savePreset(globalPreset)
        try stateStore.savePreset(scopedPreset)
        try stateStore.savePreset(otherScoped)
        try stateStore.recordUsedValues(["topic": "Unrelated"], for: "Workshop/notes.md")

        let loadedForMatch = stateStore.load()
        let matching = VariableStateStore.presets(matching: "Work/email.md", in: loadedForMatch)
        #expect(matching.map(\.id) == ["scoped-1", "global-1"])

        // Migrate single prompt ID (updates lastValuesByPromptID and scoped preset)
        try stateStore.migratePromptID(from: "Work/email.md", to: "Work/client-email.md")
        let afterPromptMigrate = stateStore.load()
        #expect(afterPromptMigrate.lastValuesByPromptID["Work/email.md"] == nil)
        #expect(afterPromptMigrate.lastValuesByPromptID["Work/client-email.md"] == ["topic": "Topic 3", "tone": "Casual"])
        #expect(afterPromptMigrate.presets.first(where: { $0.id == "scoped-1" })?.scopePromptID == "Work/client-email.md")
        #expect(afterPromptMigrate.presets.first(where: { $0.id == "global-1" })?.scopePromptID == nil)

        // Migrate folder prefix: "Work" -> "Archive/Work" must NOT affect "Workshop/notes.md"!
        try stateStore.migrateFolderPrefix(from: "Work", to: "Archive/Work")
        let afterFolderMigrate = stateStore.load()
        #expect(afterFolderMigrate.lastValuesByPromptID["Work/client-email.md"] == nil)
        #expect(afterFolderMigrate.lastValuesByPromptID["Archive/Work/client-email.md"] == ["topic": "Topic 3", "tone": "Casual"])
        #expect(afterFolderMigrate.lastValuesByPromptID["Workshop/notes.md"] == ["topic": "Unrelated"])
        #expect(afterFolderMigrate.presets.first(where: { $0.id == "scoped-1" })?.scopePromptID == "Archive/Work/client-email.md")
        #expect(afterFolderMigrate.presets.first(where: { $0.id == "scoped-other" })?.scopePromptID == "Workshop/notes.md")

        // Delete preset & clear prompt values
        try stateStore.deletePreset(id: "scoped-1")
        try stateStore.clearLastValues(for: "Archive/Work/client-email.md")
        let finalPayload = stateStore.load()
        #expect(finalPayload.presets.first(where: { $0.id == "scoped-1" }) == nil)
        #expect(finalPayload.lastValuesByPromptID["Archive/Work/client-email.md"] == nil)
    }
}
