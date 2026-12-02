import SwiftUI
import AppKit
import RuneCore

/// Guided, plain-English creator for authoring a new canonical skill or promoting an existing prompt into a skill.
struct SkillBuilderSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    private enum Field: Hashable {
        case name
        case slug
        case description
    }

    @FocusState private var focusedField: Field?

    @State private var name: String = ""
    @State private var customSlug: String = ""
    @State private var isEditingSlug: Bool = false
    @State private var description: String = ""
    @State private var instructionsBody: String = ""
    @State private var selectedRuntimes: Set<AgentRuntime> = [.claude]
    @State private var attachedFiles: [URL] = []
    @State private var editorController = MarkdownEditorController()

    private var promotingPrompt: PromptItem? {
        model.pendingPromotePrompt
    }

    private var effectiveSlug: String {
        if isEditingSlug {
            let trimmed = customSlug.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return SkillStore.slugifySkillName(trimmed)
            }
        }
        return SkillStore.slugifySkillName(name)
    }

    private var descriptionTokens: Int {
        let trimmed = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        return max(1, Int((Double(trimmed.count) / 4.0).rounded()))
    }

    private var descriptionBand: ContextLoadBand {
        ContextLoadBand.forSkillTokens(descriptionTokens)
    }

    private var canCreate: Bool {
        let hasName = !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let hasContent = !instructionsBody.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return hasName && hasContent
    }

    private var orderedSelectedRuntimes: [AgentRuntime] {
        AgentRuntime.allCases.filter { selectedRuntimes.contains($0) }
    }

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
                VStack(alignment: .leading, spacing: 22) {
                    nameSection
                    descriptionSection
                    instructionsSection
                    runtimesSection
                    referenceFilesSection
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 22)
            }
            .hideScrollEdgeEffectOnTahoe()

            Rectangle().fill(RuneColors.line).frame(height: 1)
            footer
        }
        .frame(width: 680, height: 640)
        .background(RuneColors.paper)
        .onAppear {
            prefillFromPromptIfNeeded()
        }
        .onDisappear {
            model.pendingPromotePrompt = nil
        }
    }

    // MARK: - Header & Footer

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(promotingPrompt != nil ? "Turn Prompt into Skill" : "Create a Skill")
                    .font(RuneType.display(26))
                    .tracking(-0.4)
                    .foregroundStyle(RuneColors.ink)

                if let prompt = promotingPrompt {
                    Text("Turning “\(prompt.title)” into a reusable skill your AI tools can load automatically.")
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                } else {
                    Text("Give your AI tools clear, repeatable instructions for a specific task or style.")
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                }
            }

            Spacer(minLength: 8)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11.5, weight: .semibold))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 28))
            .help("Close")
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 16)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Text("Saved to ~/.agents/skills/\(effectiveSlug)")
                .font(RuneType.caption)
                .foregroundStyle(RuneColors.ink3)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: 8)

            Button("Cancel") {
                dismiss()
            }
            .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
            .keyboardShortcut(.cancelAction)

            Button(promotingPrompt != nil ? "Create Skill from Prompt" : "Create Skill") {
                submit()
            }
            .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 18))
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!canCreate)
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 16)
        .background(RuneColors.rail.opacity(0.6))
    }

    // MARK: - Form Sections

    private var nameSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Skill Name")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                Spacer()

                HStack(spacing: 6) {
                    Text("Folder & slash name:")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                    Text(effectiveSlug)
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundStyle(RuneColors.ink2)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(RuneColors.wash)
                        )
                    Button(isEditingSlug ? "Auto" : "Edit") {
                        if isEditingSlug {
                            isEditingSlug = false
                            customSlug = ""
                        } else {
                            customSlug = effectiveSlug
                            isEditingSlug = true
                            focusedField = .slug
                        }
                    }
                    .buttonStyle(.plain)
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                }
            }

            TextField(
                "",
                text: $name,
                prompt: Text("e.g. Brand Voice Reviewer or Weekly Status Writer").foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 14.5))
            .foregroundStyle(RuneColors.ink)
            .focused($focusedField, equals: .name)
            .padding(.horizontal, 12)
            .frame(height: 40)
            .background(fieldBackground(isFocused: focusedField == .name))

            if isEditingSlug {
                HStack(spacing: 8) {
                    Text("Custom slug:")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                    TextField(
                        "",
                        text: $customSlug,
                        prompt: Text("brand-voice-reviewer").foregroundStyle(RuneColors.ink4)
                    )
                    .textFieldStyle(.plain)
                    .font(RuneType.mono)
                    .foregroundStyle(RuneColors.ink)
                    .focused($focusedField, equals: .slug)
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .background(fieldBackground(isFocused: focusedField == .slug))
                }
            }
        }
    }

    private var descriptionSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("When should AI use this?")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                Spacer()

                HStack(spacing: 6) {
                    ContextLoadMeter(band: descriptionBand, compact: true)
                    Text(
                        descriptionTokens > 0
                            ? "\(descriptionBand.label) · ~\(descriptionTokens) tok"
                            : "Zero overhead"
                    )
                    .font(RuneType.caption)
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)
                }
                .help(descriptionBand.explanation)
            }

            TextField(
                "",
                text: $description,
                prompt: Text("Describe in 1–2 plain sentences when your AI tool should apply this skill…").foregroundStyle(RuneColors.ink4),
                axis: .vertical
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .lineSpacing(4)
            .foregroundStyle(RuneColors.ink)
            .lineLimit(2...5)
            .focused($focusedField, equals: .description)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(fieldBackground(isFocused: focusedField == .description))

            Text("This short summary is loaded at the start of every chat so Claude knows when to activate the skill. Keeping it concise keeps chat load light.")
                .font(RuneType.caption)
                .foregroundStyle(RuneColors.ink3)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var instructionsSection: some View {
        let wordCount = instructionsBody.split { $0.isWhitespace || $0.isNewline }.count

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Instructions")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                Spacer()
                Text(wordCount == 0 ? "Markdown supported" : "\(wordCount.formatted()) \(wordCount == 1 ? "word" : "words")")
                    .font(RuneType.caption)
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)
            }

            StyledMarkdownEditor(
                text: $instructionsBody,
                placeholder: "Write the rules, steps, checklists, or examples your AI tool should follow…",
                isMonospace: false,
                maxContentWidth: nil,
                minHorizontalPadding: 12,
                topPadding: 10,
                bottomOverscroll: 24,
                autoFocus: false,
                controller: editorController
            )
            .frame(minHeight: 170, maxHeight: 220)
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(RuneColors.whisperSurface)
            )
            .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(RuneColors.line, lineWidth: 1)
            )
        }
    }

    private var runtimesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Enable in AI Tools")
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(RuneColors.ink)

            HStack(spacing: 8) {
                ForEach(AgentRuntime.allCases) { runtime in
                    let isSelected = selectedRuntimes.contains(runtime)
                    Button {
                        if isSelected {
                            selectedRuntimes.remove(runtime)
                        } else {
                            selectedRuntimes.insert(runtime)
                        }
                    } label: {
                        HStack(spacing: 7) {
                            RuntimeIconView(runtime: runtime, size: 14, isActive: isSelected)
                            Text(runtime.displayName)
                                .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                                .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                            Image(systemName: isSelected ? "checkmark" : "plus")
                                .font(.system(size: 9.5, weight: .bold))
                                .foregroundStyle(isSelected ? RuneColors.statusOn : RuneColors.ink4)
                        }
                        .padding(.horizontal, 11)
                        .frame(height: 32)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isSelected ? RuneColors.raised : RuneColors.wash)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(isSelected ? RuneColors.lineStrong : RuneColors.line, lineWidth: 1)
                                )
                        )
                        .contentShape(Capsule(style: .continuous))
                    }
                    .buttonStyle(TactilePressStyle(scale: 0.97))
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            Text("Rune links one shared copy into every tool you check, so edits stay in sync everywhere.")
                .font(RuneType.caption)
                .foregroundStyle(RuneColors.ink3)
        }
    }

    private var referenceFilesSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Reference Files (Optional)")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                    Text("Attach style guides, examples, or checklists to copy into references/.")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }

                Spacer(minLength: 8)

                Button {
                    pickReferenceFiles()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "paperclip")
                            .font(.system(size: 11, weight: .medium))
                        Text("Add Files…")
                    }
                }
                .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 11))
            }

            if !attachedFiles.isEmpty {
                RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(attachedFiles, id: \.self) { url in
                        HStack(spacing: 6) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 10.5))
                                .foregroundStyle(RuneColors.ink3)
                            Text(url.lastPathComponent)
                                .font(RuneType.caption)
                                .foregroundStyle(RuneColors.ink)
                                .lineLimit(1)
                            Button {
                                attachedFiles.removeAll { $0 == url }
                            } label: {
                                Image(systemName: "xmark")
                                    .font(.system(size: 8.5, weight: .bold))
                                    .foregroundStyle(RuneColors.ink3)
                            }
                            .buttonStyle(.plain)
                            .help("Remove file")
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(RuneColors.wash)
                                .overlay(
                                    Capsule(style: .continuous)
                                        .strokeBorder(RuneColors.line, lineWidth: 1)
                                )
                        )
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    // MARK: - Helpers

    private func fieldBackground(isFocused: Bool) -> some View {
        RoundedRectangle(cornerRadius: 11, style: .continuous)
            .fill(RuneColors.whisperSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isFocused ? RuneColors.ink.opacity(0.32) : RuneColors.line, lineWidth: 1)
            )
    }

    private func prefillFromPromptIfNeeded() {
        if let prompt = promotingPrompt {
            name = prompt.title
            description = "Use when working on \(prompt.title.lowercased())."
            instructionsBody = prompt.body
            DispatchQueue.main.async {
                focusedField = .description
            }
        } else {
            DispatchQueue.main.async {
                focusedField = .name
            }
        }
    }

    private func pickReferenceFiles() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Attach Reference"
        panel.message = "Choose guides, templates, or examples to bundle in this skill’s references/ folder."
        if panel.runModal() == .OK {
            for url in panel.urls where !attachedFiles.contains(url) {
                attachedFiles.append(url)
            }
        }
    }

    private func submit() {
        guard canCreate else { return }
        _ = model.createSkill(
            name: name.trimmingCharacters(in: .whitespacesAndNewlines),
            slug: effectiveSlug,
            description: description.trimmingCharacters(in: .whitespacesAndNewlines),
            body: instructionsBody,
            runtimes: orderedSelectedRuntimes,
            supportingFiles: attachedFiles
        )
    }
}
