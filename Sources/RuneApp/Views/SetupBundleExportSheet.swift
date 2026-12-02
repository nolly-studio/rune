import SwiftUI
import AppKit
import RuneCore

/// Guided 3-section builder for exporting a Skill Profile as a portable `.runepack` v2 Setup Bundle.
struct SetupBundleExportSheet: View {
    let profile: SkillProfile

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var bundleName: String = ""
    @State private var bundleDescription: String = ""
    @State private var author: String = ""
    @State private var excludedSkillIDs: Set<String> = []
    @State private var selectedPromptIDs: Set<String> = []
    @State private var promptSearchText: String = ""
    @State private var includeMCPTemplates: Bool = true
    @State private var selectedMCPNames: Set<String> = []
    @State private var copiedCard: Bool = false
    @State private var copyFeedbackTask: Task<Void, Never>?
    @State private var shareRequest: SetupSharePickerRequest?
    @State private var hasInitialized: Bool = false

    // MARK: - Derived Collections

    private var exportableSkills: [Skill] {
        model.skills.filter { !SetupBundleBuilder.isCompanionSkill($0) }
    }

    private var hasCompanionSkillInstalled: Bool {
        model.skills.contains { SetupBundleBuilder.isCompanionSkill($0) }
    }

    private var includedSkills: [Skill] {
        exportableSkills.filter { !excludedSkillIDs.contains($0.id) }
    }

    private var includedScriptSkillCount: Int {
        includedSkills.filter(\.hasExecutableScripts).count
    }

    private var selectedPrompts: [PromptItem] {
        model.prompts.filter { selectedPromptIDs.contains($0.id) }
    }

    private var filteredPrompts: [PromptItem] {
        let query = promptSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return model.prompts }
        let lowered = query.lowercased()
        return model.prompts.filter { prompt in
            prompt.title.lowercased().contains(lowered)
                || prompt.folder.lowercased().contains(lowered)
                || prompt.tags.contains { $0.lowercased().contains(lowered) }
        }
    }

    private var promptFolders: [String] {
        var seen = Set<String>()
        var folders: [String] = []
        var hasRootPrompts = false
        for prompt in model.prompts {
            if prompt.folder.isEmpty {
                hasRootPrompts = true
            } else if seen.insert(prompt.folder).inserted {
                folders.append(prompt.folder)
            }
        }
        folders.sort { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
        if hasRootPrompts {
            folders.insert("", at: 0)
        }
        return folders
    }

    private var selectedMCPServers: [MCPServerRecord] {
        guard includeMCPTemplates else { return [] }
        return model.mcpServers.filter { selectedMCPNames.contains($0.name) }
    }

    private var tokenEstimate: SetupBundleTokenEstimate {
        SetupBundleBuilder.estimatedStartupTokens(
            profile: profile,
            skills: exportableSkills,
            excludedSkillIDs: excludedSkillIDs,
            mcpServers: selectedMCPServers,
            includeMCPTemplates: includeMCPTemplates
        )
    }

    private var currentBundle: RunePackBundle {
        let effectiveName = bundleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? profile.name
            : bundleName
        return SetupBundleBuilder.buildBundle(
            options: SetupBundleExportOptions(
                name: effectiveName,
                description: bundleDescription,
                author: author,
                profile: profile,
                skills: exportableSkills,
                prompts: selectedPrompts,
                mcpServers: selectedMCPServers,
                includeMCPTemplates: includeMCPTemplates,
                excludedSkillIDs: excludedSkillIDs
            )
        )
    }

    private var suggestedStem: String {
        let raw = bundleName.trimmingCharacters(in: .whitespacesAndNewlines)
        return PromptPackCodec.sanitizedFilenameStem(
            from: raw.isEmpty ? profile.name : raw,
            fallback: "setup-bundle"
        )
    }

    private var footerSummaryText: String {
        var parts: [String] = []
        parts.append("\(includedSkills.count) \(includedSkills.count == 1 ? "skill" : "skills")")
        if !selectedPrompts.isEmpty {
            parts.append("\(selectedPrompts.count) \(selectedPrompts.count == 1 ? "prompt" : "prompts")")
        }
        if !selectedMCPServers.isEmpty {
            parts.append("\(selectedMCPServers.count) \(selectedMCPServers.count == 1 ? "MCP" : "MCPs")")
        }
        return parts.joined(separator: " · ") + " · .runepack v2"
    }

    // MARK: - Body

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(RuneColors.line).frame(height: 1)

            if let error = model.errorBannerMessage {
                InlineErrorBanner(message: error) { model.errorBannerMessage = nil }
                    .padding(.horizontal, 28)
                    .padding(.top, 12)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    sectionOneProfileAndSkills
                    sectionTwoCompanionPrompts
                    sectionThreeMCPTemplates
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
            }
            .hideScrollEdgeEffectOnTahoe()

            Rectangle().fill(RuneColors.line).frame(height: 1)
            footer
        }
        .frame(width: 680, height: 650)
        .background(RuneColors.paper)
        .onAppear {
            initializeIfNeeded()
        }
        .onDisappear {
            copyFeedbackTask?.cancel()
            model.pendingSetupBundleProfile = nil
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Export Setup Bundle")
                    .font(RuneType.display(26))
                    .tracking(-0.4)
                    .foregroundStyle(RuneColors.ink)

                Text("Package “\(profile.name)” as a portable .runepack teammates can review and import locally.")
                    .font(RuneType.rowMeta)
                    .foregroundStyle(RuneColors.ink3)
            }

            Spacer(minLength: 8)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 28))
            .keyboardShortcut(.cancelAction)
            .help("Close (esc)")
            .accessibilityLabel("Close Export Setup Bundle")
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 16)
    }

    // MARK: - Section 1: Metadata + Profile & Skills

    private var sectionOneProfileAndSkills: some View {
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                sectionHeading(step: "1", title: "Bundle Details & Skills")

                Spacer(minLength: 8)

                // Live estimated startup token budget pill
                HStack(spacing: 6) {
                    ContextLoadMeter(band: tokenEstimate.loadBand, compact: true)
                    Text(tokenBudgetLabel)
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    Capsule(style: .continuous)
                        .fill(RuneColors.whisperSurface)
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(RuneColors.hairline, lineWidth: 1)
                )
                .help("Estimated Claude startup context overhead for the selected skills and MCP servers")
            }

            VStack(spacing: 0) {
                // Metadata fields
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 12) {
                        labeledInput(title: "Bundle name", placeholder: profile.name, text: $bundleName)
                        labeledInput(title: "Author", placeholder: "Optional (e.g. Jordan or Team)", text: $author)
                    }

                    labeledInput(
                        title: "Description",
                        placeholder: "What this setup is tuned for (shown in README card & import preview)",
                        text: $bundleDescription
                    )
                }
                .padding(16)

                Rectangle().fill(RuneColors.line).frame(height: 1)

                // Skills toolbar
                HStack(spacing: 8) {
                    Text("Profile Skills")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(RuneColors.ink)

                    Text("\(includedSkills.count) of \(exportableSkills.count)")
                        .font(.system(size: 12))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink3)

                    if includedScriptSkillCount > 0 {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                            Text("\(includedScriptSkillCount) with scripts")
                                .font(.system(size: 11.5, weight: .medium))
                                .monospacedDigit()
                        }
                        .foregroundStyle(RuneColors.statusLimited)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            Capsule(style: .continuous)
                                .fill(RuneColors.statusLimited.opacity(0.12))
                        )
                    }

                    Spacer(minLength: 8)

                    Button("Profile active") {
                        selectProfileActiveSkills()
                    }
                    .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 4, fontSize: 11.5))

                    Button("All") {
                        excludedSkillIDs = []
                    }
                    .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 4, fontSize: 11.5))

                    Button("None") {
                        excludedSkillIDs = Set(exportableSkills.map(\.id))
                    }
                    .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 4, fontSize: 11.5))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(RuneColors.whisperSurface.opacity(0.55))

                if exportableSkills.isEmpty {
                    Text("No exportable skills found on this Mac. The profile’s mode settings will still be saved.")
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    VStack(spacing: 0) {
                        ForEach(Array(exportableSkills.enumerated()), id: \.element.id) { index, skill in
                            if index > 0 {
                                Rectangle().fill(RuneColors.hairline).frame(height: 1).padding(.leading, 44)
                            }
                            skillExportRow(skill)
                        }
                    }
                }

                if hasCompanionSkillInstalled {
                    Rectangle().fill(RuneColors.hairline).frame(height: 1)
                    HStack(spacing: 6) {
                        Image(systemName: "checkmark.shield")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(RuneColors.ink3)
                        Text("Rune’s built-in `\(RuneCompanionSkill.slug)` companion skill is automatically excluded from exported bundles.")
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.ink3)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RuneColors.whisperSurface.opacity(0.4))
                }
            }
            .clipShape(cardShape)
            .runeRaised(cardShape)
        }
    }

    private func skillExportRow(_ skill: Skill) -> some View {
        let isIncluded = !excludedSkillIDs.contains(skill.id)
        let profileMode = profile.mode(forSkillNamed: skill.name)
        let modeTone: SkillTone = {
            switch profileMode {
            case .on: return .on
            case .nameOnly, .userInvocableOnly: return .limited
            case .off: return .off
            }
        }()
        let estimatedTokens: Int = {
            switch profileMode {
            case .on:
                return skill.descriptionCharCount == 0 ? 0 : max(1, Int((Double(skill.descriptionCharCount) / 4.0).rounded()))
            case .nameOnly:
                return max(1, Int((Double(skill.name.count + 4) / 4.0).rounded()))
            case .userInvocableOnly, .off:
                return 0
            }
        }()

        return Button {
            toggleSkillInclusion(skill.id)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isIncluded ? "checkmark.square.fill" : "square")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(isIncluded ? RuneColors.ink : RuneColors.ink4)
                    .frame(width: 18)

                RuneStatusDot(tone: modeTone, size: 7)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(skill.name)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(RuneColors.ink)
                            .lineLimit(1)

                        if skill.hasExecutableScripts {
                            HStack(spacing: 3) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 9.5))
                                Text("Scripts")
                                    .font(.system(size: 10.5, weight: .medium))
                            }
                            .foregroundStyle(RuneColors.statusLimited)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(RuneColors.statusLimited.opacity(0.13))
                            )
                            .help(
                                skill.supportingFiles
                                    .filter(\.isExecutableOrScript)
                                    .map(\.relativePath)
                                    .joined(separator: ", ")
                            )
                        }
                    }

                    if !skill.description.isEmpty {
                        Text(skill.description)
                            .font(.system(size: 12))
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 8)

                Text(profileMode.label)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink2)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(
                        Capsule(style: .continuous)
                            .fill(RuneColors.wash)
                    )

                if estimatedTokens > 0 {
                    Text("~\(estimatedTokens) tok")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink3)
                        .frame(minWidth: 54, alignment: .trailing)
                } else {
                    Text("0 tok")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink4)
                        .frame(minWidth: 54, alignment: .trailing)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .opacity(isIncluded ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(isIncluded ? "Included" : "Excluded"): \(skill.name), mode \(profileMode.label)")
    }

    // MARK: - Section 2: Companion Prompts

    private var sectionTwoCompanionPrompts: some View {
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                sectionHeading(step: "2", title: "Companion Prompts")

                Text(selectedPrompts.isEmpty ? "Optional" : "\(selectedPrompts.count) selected")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)

                Spacer(minLength: 8)

                if !model.prompts.isEmpty {
                    if !selectedPromptIDs.isEmpty {
                        Button("Clear") {
                            selectedPromptIDs = []
                        }
                        .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 4, fontSize: 11.5))
                    }

                    Button("Select all") {
                        selectedPromptIDs = Set(model.prompts.map(\.id))
                    }
                    .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 4, fontSize: 11.5))
                }
            }

            VStack(spacing: 0) {
                if model.prompts.isEmpty {
                    Text("No prompts in your vault yet. You can still export your profile and skills.")
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    // Folder quick-toggle chips
                    if !promptFolders.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Toggle by folder")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(RuneColors.ink3)

                            RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                                ForEach(promptFolders, id: \.self) { folder in
                                    folderChip(folder)
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RuneColors.whisperSurface.opacity(0.45))

                        Rectangle().fill(RuneColors.hairline).frame(height: 1)
                    }

                    if model.prompts.count > 6 {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .font(.system(size: 12))
                                .foregroundStyle(RuneColors.ink4)
                            TextField("Filter prompts by title, folder, or tag…", text: $promptSearchText)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .foregroundStyle(RuneColors.ink)
                            if !promptSearchText.isEmpty {
                                Button {
                                    promptSearchText = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.system(size: 12))
                                        .foregroundStyle(RuneColors.ink4)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)

                        Rectangle().fill(RuneColors.hairline).frame(height: 1)
                    }

                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(filteredPrompts.enumerated()), id: \.element.id) { index, prompt in
                                if index > 0 {
                                    Rectangle().fill(RuneColors.hairline).frame(height: 1).padding(.leading, 44)
                                }
                                promptExportRow(prompt)
                            }
                        }
                    }
                    .frame(maxHeight: 176)
                }
            }
            .clipShape(cardShape)
            .runeRaised(cardShape)
        }
    }

    private func folderChip(_ folder: String) -> some View {
        let folderPrompts = model.prompts.filter { $0.folder == folder }
        let selectedInFolder = folderPrompts.filter { selectedPromptIDs.contains($0.id) }.count
        let allSelected = !folderPrompts.isEmpty && selectedInFolder == folderPrompts.count
        let partiallySelected = selectedInFolder > 0 && selectedInFolder < folderPrompts.count
        let displayName = folder.isEmpty ? "Vault root" : folder

        return Button {
            let ids = Set(folderPrompts.map(\.id))
            if allSelected {
                selectedPromptIDs.subtract(ids)
            } else {
                selectedPromptIDs.formUnion(ids)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: allSelected ? "checkmark.circle.fill" : (partiallySelected ? "minus.circle.fill" : "folder"))
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(allSelected || partiallySelected ? RuneColors.ink : RuneColors.ink3)
                Text(displayName)
                    .font(.system(size: 12, weight: allSelected ? .medium : .regular))
                Text("\(folderPrompts.count)")
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)
            }
        }
        .buttonStyle(RuneChipButtonStyle(isSelected: allSelected, height: 28, horizontalPadding: 10))
    }

    private func promptExportRow(_ prompt: PromptItem) -> some View {
        let isSelected = selectedPromptIDs.contains(prompt.id)

        return Button {
            if isSelected {
                selectedPromptIDs.remove(prompt.id)
            } else {
                selectedPromptIDs.insert(prompt.id)
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink4)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(prompt.title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        Text(prompt.folder.isEmpty ? "Vault root" : prompt.folder)
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)

                        if !prompt.tags.isEmpty {
                            Text(prompt.tags.prefix(3).map { "#\($0)" }.joined(separator: " "))
                                .font(.system(size: 11))
                                .foregroundStyle(RuneColors.ink4)
                                .lineLimit(1)
                        }
                    }
                }

                Spacer(minLength: 8)

                if !prompt.variables.isEmpty {
                    Text("\(prompt.variables.count) \(prompt.variables.count == 1 ? "var" : "vars")")
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink3)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Section 3: MCP Templates & Secret Scrubbing Guarantee

    private var sectionThreeMCPTemplates: some View {
        let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 10) {
                sectionHeading(step: "3", title: "MCP Server Templates")

                Spacer(minLength: 8)

                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        includeMCPTemplates.toggle()
                    }
                } label: {
                    HStack(spacing: 8) {
                        Text(includeMCPTemplates ? "Included" : "Off")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(RuneColors.ink2)
                        RuneMiniSwitch(isOn: includeMCPTemplates)
                    }
                }
                .buttonStyle(.plain)
                .disabled(model.mcpServers.isEmpty)
                .accessibilityLabel("Include MCP server templates")
            }

            VStack(spacing: 0) {
                // Prominent secret-scrubbing guarantee bar
                HStack(alignment: .top, spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 11.5, weight: .semibold))
                        Text("All env secrets scrubbed to `${VAR}`")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(RuneColors.statusOn)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(RuneColors.statusOn.opacity(0.13))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(RuneColors.statusOn.opacity(0.28), lineWidth: 1)
                    )

                    Text("Raw API tokens and passwords never leave your Mac. Teammates opt in and enter their own keys on import.")
                        .font(.system(size: 12))
                        .foregroundStyle(RuneColors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RuneColors.whisperSurface.opacity(0.6))

                if model.mcpServers.isEmpty {
                    Rectangle().fill(RuneColors.hairline).frame(height: 1)
                    Text("No MCP servers detected across your local AI tools.")
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if includeMCPTemplates {
                    Rectangle().fill(RuneColors.hairline).frame(height: 1)
                    VStack(spacing: 0) {
                        ForEach(Array(model.mcpServers.enumerated()), id: \.element.id) { index, server in
                            if index > 0 {
                                Rectangle().fill(RuneColors.hairline).frame(height: 1).padding(.leading, 44)
                            }
                            mcpServerExportRow(server)
                        }
                    }
                }
            }
            .clipShape(cardShape)
            .runeRaised(cardShape)
        }
    }

    private func mcpServerExportRow(_ server: MCPServerRecord) -> some View {
        let isSelected = selectedMCPNames.contains(server.name)

        return Button {
            if isSelected {
                selectedMCPNames.remove(server.name)
            } else {
                selectedMCPNames.insert(server.name)
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink4)
                        .frame(width: 18)

                    Text(server.name)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink)

                    Text(server.transport.displayLabel)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(RuneColors.ink2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(RuneColors.wash)
                        )

                    Spacer(minLength: 8)

                    if !server.enabledHarnesses.isEmpty {
                        Text(server.enabledHarnesses.map(\.shortName).joined(separator: ", "))
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(1)
                    }

                    Text("~\(server.estimatedTokens) tok")
                        .font(.system(size: 11.5))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink3)
                }

                if !server.envKeys.isEmpty {
                    RuneFlowLayout(horizontalSpacing: 5, verticalSpacing: 4) {
                        ForEach(server.envKeys.sorted(), id: \.self) { key in
                            Text("\(key) → \(SecretScrubber.placeholder(forKey: key))")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(RuneColors.statusOn)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(RuneColors.statusOn.opacity(0.09))
                                )
                        }
                    }
                    .padding(.leading, 28)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .opacity(isSelected ? 1 : 0.55)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 10) {
            Text(footerSummaryText)
                .font(RuneType.caption)
                .monospacedDigit()
                .foregroundStyle(RuneColors.ink3)
                .lineLimit(1)

            Spacer(minLength: 8)

            Button {
                triggerSharePicker()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 11.5, weight: .medium))
                    Text("Share…")
                }
            }
            .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 13))
            .background(SetupSharePickerAnchor(request: shareRequest))
            .help("Share .runepack via AirDrop, Messages, Mail, or other macOS apps")

            Button {
                triggerCopyCard()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: copiedCard ? "checkmark" : "doc.on.clipboard")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(copiedCard ? RuneColors.statusOn : RuneColors.ink)
                    Text(copiedCard ? "Copied Card" : "Copy Markdown Card")
                }
            }
            .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 13))
            .help("Copy a README / Slack / X-ready Markdown summary card")

            Button("Save .runepack…") {
                _ = model.saveSetupBundle(currentBundle, suggestedStem: suggestedStem)
            }
            .buttonStyle(RuneCTAButtonStyle(height: 34, horizontalPadding: 16))
            .keyboardShortcut(.return, modifiers: .command)
        }
        .padding(.horizontal, 28)
        .frame(height: 62)
    }

    // MARK: - Helpers & Actions

    private var tokenBudgetLabel: String {
        if tokenEstimate.mcpTokens > 0 {
            return "~\(tokenEstimate.totalTokens) tok (\(tokenEstimate.skillTokens) skills + \(tokenEstimate.mcpTokens) MCP)"
        }
        return "~\(tokenEstimate.totalTokens) tok startup"
    }

    private func sectionHeading(step: String, title: String) -> some View {
        HStack(spacing: 7) {
            Text(step)
                .font(.system(size: 10.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(RuneColors.ink2)
                .frame(width: 20, height: 20)
                .background(Circle().fill(RuneColors.washStrong))

            Text(title)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(RuneColors.ink)
        }
    }

    private func labeledInput(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(RuneColors.ink3)

            TextField("", text: text, prompt: Text(placeholder).foregroundStyle(RuneColors.ink4))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(RuneColors.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(RuneColors.whisperSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(RuneColors.hairline, lineWidth: 1)
                )
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func initializeIfNeeded() {
        guard !hasInitialized else { return }
        hasInitialized = true
        bundleName = profile.name
        bundleDescription = ""
        selectProfileActiveSkills()

        if model.mcpServers.isEmpty {
            includeMCPTemplates = false
            selectedMCPNames = []
        } else {
            includeMCPTemplates = true
            let profileReferenced = Set(profile.mcpStates?.keys.map { $0 } ?? [])
            let defaultEnabled = Set(
                model.mcpServers
                    .filter { $0.isEnabledAnywhere || profileReferenced.contains($0.name) }
                    .map(\.name)
            )
            selectedMCPNames = defaultEnabled.isEmpty
                ? Set(model.mcpServers.map(\.name))
                : defaultEnabled
        }
    }

    private func selectProfileActiveSkills() {
        let activeIDs = Set(
            exportableSkills
                .filter { profile.mode(forSkillNamed: $0.name) != .off }
                .map(\.id)
        )
        if activeIDs.isEmpty {
            let explicitKeys = Set(profile.modes.keys.map { $0.lowercased() })
            let matchedIDs = Set(
                exportableSkills
                    .filter { explicitKeys.contains($0.name.lowercased()) || explicitKeys.contains($0.folderName.lowercased()) }
                    .map(\.id)
            )
            excludedSkillIDs = Set(exportableSkills.map(\.id)).subtracting(matchedIDs)
        } else {
            excludedSkillIDs = Set(exportableSkills.map(\.id)).subtracting(activeIDs)
        }
    }

    private func toggleSkillInclusion(_ skillID: String) {
        if excludedSkillIDs.contains(skillID) {
            excludedSkillIDs.remove(skillID)
        } else {
            excludedSkillIDs.insert(skillID)
        }
    }

    private func triggerCopyCard() {
        model.copySetupSummaryCard(currentBundle)
        copyFeedbackTask?.cancel()
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
            copiedCard = true
        }
        copyFeedbackTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.8))
            guard !Task.isCancelled else { return }
            withAnimation(reduceMotion ? nil : .easeOut(duration: 0.18)) {
                copiedCard = false
            }
        }
    }

    private func triggerSharePicker() {
        do {
            let fileURL = try model.makeTemporarySetupShareURL(currentBundle, suggestedStem: suggestedStem)
            shareRequest = SetupSharePickerRequest(url: fileURL)
        } catch {
            model.errorBannerMessage = error.localizedDescription
        }
    }
}

// MARK: - macOS Share Sheet Anchor

private struct SetupSharePickerRequest: Equatable, Sendable {
    let id: UUID
    let url: URL

    init(id: UUID = UUID(), url: URL) {
        self.id = id
        self.url = url
    }
}

private struct SetupSharePickerAnchor: NSViewRepresentable {
    let request: SetupSharePickerRequest?

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        let view = NSView(frame: .zero)
        view.translatesAutoresizingMaskIntoConstraints = false
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let current = request, context.coordinator.lastHandledID != current.id else {
            return
        }
        context.coordinator.lastHandledID = current.id
        let shareURL = current.url

        Task { @MainActor in
            guard nsView.window != nil else { return }
            let picker = NSSharingServicePicker(items: [shareURL])
            picker.show(relativeTo: nsView.bounds, of: nsView, preferredEdge: .minY)
        }
    }

    @MainActor
    final class Coordinator {
        var lastHandledID: UUID?
    }
}
