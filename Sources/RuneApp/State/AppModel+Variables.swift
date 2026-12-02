import Foundation
import SwiftUI
import AppKit
import RuneCore

@MainActor
extension AppModel {
    private var variableStateStore: VariableStateStore {
        VariableStateStore(vaultStore: vaultStore)
    }

    // MARK: - Persistence

    /// Loads persisted variable values, per-variable recents, and presets from `<Vault>/.rune/variable-state.json`.
    func loadVariableState(replacingInputs: Bool = false) {
        let payload = variableStateStore.load()
        if replacingInputs {
            variableInputs = payload.lastValuesByPromptID
            activePresetIDByPromptID = [:]
        } else {
            for (promptID, savedValues) in payload.lastValuesByPromptID {
                if variableInputs[promptID] == nil || variableInputs[promptID]?.isEmpty == true {
                    variableInputs[promptID] = savedValues
                }
            }
            let validPresetIDs = Set(payload.presets.map(\.id))
            activePresetIDByPromptID = activePresetIDByPromptID.filter { validPresetIDs.contains($0.value) }
        }
        recentValuesByVarName = payload.recentValuesByVarName
        variablePresets = payload.presets
    }

    /// Writes the current variable values, recents, and presets atomically to `<Vault>/.rune/variable-state.json`.
    func persistVariableState() {
        var cleanedByPrompt: [String: [String: String]] = [:]
        for (promptID, values) in variableInputs {
            let nonEmpty = values.filter { !$0.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            if !nonEmpty.isEmpty {
                cleanedByPrompt[promptID] = nonEmpty
            }
        }

        let payload = VariableStatePayload(
            version: 1,
            lastValuesByPromptID: cleanedByPrompt,
            recentValuesByVarName: recentValuesByVarName,
            presets: variablePresets
        )
        do {
            try variableStateStore.save(payload)
        } catch {
            // Keep background metadata writes non-intrusive; surface only if vault isn't writable.
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Rendering & Context

    /// Builds a fresh render context using the live macOS pasteboard and optional selection text.
    func currentRenderContext(selection: String = "") -> PromptRenderContext {
        let clipboard = NSPasteboard.general.string(forType: .string) ?? ""
        return PromptRenderContext(
            clipboardText: clipboard,
            selectionText: selection,
            now: Date(),
            locale: .current
        )
    }

    /// Renders `prompt` with typed values (or stored `variableInputs`) and live dynamic context.
    func renderPrompt(
        _ prompt: PromptItem,
        values: [String: String]? = nil,
        selection: String = ""
    ) -> String {
        let resolvedValues = values ?? variableInputs[prompt.id] ?? [:]
        let context = currentRenderContext(selection: selection)
        return prompt.rendered(with: resolvedValues, context: context)
    }

    /// Context-aware missing variable check (skips choices, today/now, and populated clipboard/selection).
    func missingVariables(for prompt: PromptItem, context: PromptRenderContext) -> [PromptVariable] {
        PromptTemplateEngine.missingVariables(
            in: prompt.body,
            values: variableInputs[prompt.id] ?? [:],
            context: context
        )
    }

    // MARK: - Recorded Inputs & Recents

    /// Records used variable values for a prompt, updates deduplicated recents (max 5 per var), and persists to disk.
    func recordUsedVariableValues(for promptID: String, values: [String: String]) {
        var payload = VariableStatePayload(
            version: 1,
            lastValuesByPromptID: variableInputs,
            recentValuesByVarName: recentValuesByVarName,
            presets: variablePresets
        )
        VariableStateStore.recordUsedValues(values, for: promptID, in: &payload)
        variableInputs = payload.lastValuesByPromptID
        recentValuesByVarName = payload.recentValuesByVarName
        persistVariableState()
    }

    /// Convenience alias for Wave 3 call sites persisting the active prompt's current inputs on copy/deliver.
    func persistVariableInputs(for promptID: String, values: [String: String]? = nil) {
        recordUsedVariableValues(for: promptID, values: values ?? variableInputs[promptID] ?? [:])
    }

    func recentValues(for variableName: String) -> [String] {
        recentValuesByVarName[variableName] ?? []
    }

    func clearVariableInputs(for promptID: String) {
        variableInputs.removeValue(forKey: promptID)
        activePresetIDByPromptID.removeValue(forKey: promptID)
        persistVariableState()
    }

    /// Binding to the raw typed map for `promptID`, clearing any active preset badge when values are edited manually.
    func variableInputsBinding(for promptID: String) -> Binding<[String: String]> {
        Binding(
            get: { [weak self] in
                self?.variableInputs[promptID] ?? [:]
            },
            set: { [weak self] newValues in
                guard let self else { return }
                self.variableInputs[promptID] = newValues
                if let activeID = self.activePresetIDByPromptID[promptID],
                   let activePreset = self.variablePresets.first(where: { $0.id == activeID }) {
                    let matchesPreset = activePreset.values.allSatisfy { key, presetVal in
                        (newValues[key] ?? "") == presetVal
                    }
                    if !matchesPreset {
                        self.activePresetIDByPromptID.removeValue(forKey: promptID)
                    }
                }
            }
        )
    }

    // MARK: - Variable Presets

    /// Presets usable for `prompt`: prompt-scoped presets first, then global presets (overlapping keys prioritized).
    func presets(matching prompt: PromptItem) -> [VariablePreset] {
        let promptVarNames = Set(prompt.variables.map(\.name))

        let scoped = variablePresets
            .filter { $0.scopePromptID == prompt.id }
            .sorted { $0.updatedAt > $1.updatedAt }

        let global = variablePresets
            .filter { $0.scopePromptID == nil }
            .sorted { lhs, rhs in
                let lhsOverlap = !promptVarNames.isDisjoint(with: lhs.values.keys)
                let rhsOverlap = !promptVarNames.isDisjoint(with: rhs.values.keys)
                if lhsOverlap != rhsOverlap { return lhsOverlap && !rhsOverlap }
                return lhs.updatedAt > rhs.updatedAt
            }

        return scoped + global
    }

    func saveVariablePreset(
        name: String,
        for prompt: PromptItem,
        scopeToPrompt: Bool,
        values: [String: String]? = nil
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedName.isEmpty else { return }

        let sourceMap = values ?? variableInputs[prompt.id] ?? [:]
        var captured: [String: String] = [:]

        for variable in prompt.variables {
            if let typed = sourceMap[variable.name],
               !typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                captured[variable.name] = typed
            } else if case .choice = variable.kind, !variable.defaultValue.isEmpty {
                captured[variable.name] = variable.defaultValue
            }
        }
        for (key, value) in sourceMap where captured[key] == nil {
            if !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                captured[key] = value
            }
        }

        guard !captured.isEmpty else {
            showToast("Fill at least one variable before saving a preset")
            return
        }

        let targetScope = scopeToPrompt ? prompt.id : nil
        let now = Date()

        let savedPreset: VariablePreset
        if let existingIdx = variablePresets.firstIndex(where: {
            $0.scopePromptID == targetScope &&
            $0.name.localizedCaseInsensitiveCompare(trimmedName) == .orderedSame
        }) {
            var updated = variablePresets[existingIdx]
            updated.name = trimmedName
            updated.values = captured
            updated.updatedAt = now
            variablePresets[existingIdx] = updated
            savedPreset = updated
        } else {
            let created = VariablePreset(
                name: trimmedName,
                values: captured,
                scopePromptID: targetScope,
                updatedAt: now
            )
            variablePresets.insert(created, at: 0)
            savedPreset = created
        }

        activePresetIDByPromptID[prompt.id] = savedPreset.id
        persistVariableState()
        showToast("Saved preset “\(trimmedName)”")
    }

    func applyVariablePreset(_ preset: VariablePreset, to promptID: String) {
        if preset.scopePromptID == promptID {
            variableInputs[promptID] = preset.values
        } else {
            var merged = variableInputs[promptID] ?? [:]
            for (key, value) in preset.values {
                merged[key] = value
            }
            variableInputs[promptID] = merged
        }
        activePresetIDByPromptID[promptID] = preset.id
        persistVariableState()
        showToast("Applied preset “\(preset.name)”")
    }

    func deleteVariablePreset(_ preset: VariablePreset) {
        variablePresets.removeAll { $0.id == preset.id }
        activePresetIDByPromptID = activePresetIDByPromptID.filter { $0.value != preset.id }
        persistVariableState()
        showToast("Deleted preset “\(preset.name)”")
    }

    // MARK: - ID & Folder Migrations

    func migrateVariableState(from oldPromptID: String, to newPromptID: String) {
        guard oldPromptID != newPromptID else { return }
        var payload = VariableStatePayload(
            version: 1,
            lastValuesByPromptID: variableInputs,
            recentValuesByVarName: recentValuesByVarName,
            presets: variablePresets
        )
        let changed = VariableStateStore.migratePromptID(from: oldPromptID, to: newPromptID, in: &payload)
        if let active = activePresetIDByPromptID.removeValue(forKey: oldPromptID) {
            activePresetIDByPromptID[newPromptID] = active
        }
        if changed {
            variableInputs = payload.lastValuesByPromptID
            variablePresets = payload.presets
            persistVariableState()
        }
    }

    func migrateVariableStateForFolder(from oldFolder: String, to newFolder: String) {
        var payload = VariableStatePayload(
            version: 1,
            lastValuesByPromptID: variableInputs,
            recentValuesByVarName: recentValuesByVarName,
            presets: variablePresets
        )
        if VariableStateStore.migrateFolderPrefix(from: oldFolder, to: newFolder, in: &payload) {
            variableInputs = payload.lastValuesByPromptID
            variablePresets = payload.presets
            persistVariableState()
        }
    }
}
