import SwiftUI
import RuneCore

/// No-syntax visual popover for inserting rich fill-in variables into a prompt.
/// Translates plain-English choices (Short text, Long text, Choices, Auto-fill) into canonical `{{...}}` Markdown tags.
struct VariableBuilderPopover: View {
    let selectedText: String
    let onInsert: (String) -> Void
    var onCancel: (() -> Void)? = nil

    private enum BuilderMode: String, CaseIterable, Identifiable {
        case shortText = "Short text"
        case longText = "Long text"
        case choices = "Choices"
        case autoFill = "Auto-fill"

        var id: String { rawValue }
    }

    private struct ChoiceDraft: Identifiable {
        let id = UUID()
        var text: String
    }

    @State private var mode: BuilderMode
    @State private var nameDraft: String
    @State private var defaultValueDraft: String
    @State private var choiceDrafts: [ChoiceDraft]
    @State private var selectedDynamicToken: DynamicVariableToken
    @State private var useISODateFormat: Bool = false
    @FocusState private var isNameFieldFocused: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        selectedText: String = "",
        onInsert: @escaping (String) -> Void,
        onCancel: (() -> Void)? = nil
    ) {
        self.selectedText = selectedText
        self.onInsert = onInsert
        self.onCancel = onCancel

        let trimmed = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)

        if let dynamic = DynamicVariableToken(rawValue: trimmed.lowercased()), !trimmed.isEmpty {
            _mode = State(initialValue: .autoFill)
            _nameDraft = State(initialValue: "")
            _defaultValueDraft = State(initialValue: "")
            _choiceDrafts = State(initialValue: [ChoiceDraft(text: ""), ChoiceDraft(text: ""), ChoiceDraft(text: "")])
            _selectedDynamicToken = State(initialValue: dynamic)
        } else if trimmed.contains("\n") {
            _mode = State(initialValue: .longText)
            _nameDraft = State(initialValue: "notes")
            _defaultValueDraft = State(initialValue: trimmed)
            _choiceDrafts = State(initialValue: [ChoiceDraft(text: ""), ChoiceDraft(text: ""), ChoiceDraft(text: "")])
            _selectedDynamicToken = State(initialValue: .clipboard)
        } else if trimmed.contains("|") {
            let parsedOptions = trimmed
                .split(separator: "|", omittingEmptySubsequences: false)
                .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if parsedOptions.count >= 2 {
                _mode = State(initialValue: .choices)
                _nameDraft = State(initialValue: "choice")
                _defaultValueDraft = State(initialValue: "")
                _choiceDrafts = State(initialValue: parsedOptions.map { ChoiceDraft(text: $0) })
                _selectedDynamicToken = State(initialValue: .clipboard)
            } else {
                _mode = State(initialValue: .shortText)
                _nameDraft = State(initialValue: PromptTemplateEngine.sanitizeVariableName(trimmed, fallback: "value"))
                _defaultValueDraft = State(initialValue: trimmed)
                _choiceDrafts = State(initialValue: [ChoiceDraft(text: ""), ChoiceDraft(text: ""), ChoiceDraft(text: "")])
                _selectedDynamicToken = State(initialValue: .clipboard)
            }
        } else if !trimmed.isEmpty {
            let isIdentifierOnly = trimmed.range(of: #"^[a-z][a-z0-9_-]*$"#, options: .regularExpression) != nil
            _mode = State(initialValue: .shortText)
            if isIdentifierOnly {
                _nameDraft = State(initialValue: trimmed)
                _defaultValueDraft = State(initialValue: "")
            } else {
                _nameDraft = State(initialValue: PromptTemplateEngine.sanitizeVariableName(trimmed, fallback: "value"))
                _defaultValueDraft = State(initialValue: trimmed)
            }
            _choiceDrafts = State(initialValue: [ChoiceDraft(text: ""), ChoiceDraft(text: ""), ChoiceDraft(text: "")])
            _selectedDynamicToken = State(initialValue: .clipboard)
        } else {
            _mode = State(initialValue: .shortText)
            _nameDraft = State(initialValue: "")
            _defaultValueDraft = State(initialValue: "")
            _choiceDrafts = State(initialValue: [ChoiceDraft(text: ""), ChoiceDraft(text: ""), ChoiceDraft(text: "")])
            _selectedDynamicToken = State(initialValue: .clipboard)
        }
    }

    private var nonEmptyChoices: [String] {
        choiceDrafts
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private var cleanedNameInput: String {
        nameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var canInsert: Bool {
        switch mode {
        case .autoFill:
            return true
        case .shortText, .longText:
            return !cleanedNameInput.isEmpty
        case .choices:
            return !cleanedNameInput.isEmpty && nonEmptyChoices.count >= 2
        }
    }

    private var previewPlaceholder: String {
        switch mode {
        case .shortText:
            let fallback = cleanedNameInput.isEmpty ? "variable" : cleanedNameInput
            return PromptTemplateEngine.formatPlaceholder(
                name: fallback,
                kind: .text,
                defaultValue: defaultValueDraft
            )

        case .longText:
            let fallback = cleanedNameInput.isEmpty ? "notes" : cleanedNameInput
            return PromptTemplateEngine.formatPlaceholder(
                name: fallback,
                kind: .multiline,
                defaultValue: defaultValueDraft
            )

        case .choices:
            let fallback = cleanedNameInput.isEmpty ? "tone" : cleanedNameInput
            let previewOptions = nonEmptyChoices.count >= 2
                ? nonEmptyChoices
                : ["Professional", "Casual", "Direct"]
            return PromptTemplateEngine.formatPlaceholder(
                name: fallback,
                kind: .choice(options: previewOptions),
                defaultValue: previewOptions[0]
            )

        case .autoFill:
            let hint = (selectedDynamicToken == .today && useISODateFormat) ? "iso" : ""
            return PromptTemplateEngine.formatPlaceholder(
                name: selectedDynamicToken.rawValue,
                kind: .dynamic(selectedDynamicToken),
                defaultValue: hint
            )
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            modePicker
            formSection
            previewSection
            footer
        }
        .padding(16)
        .frame(width: 364)
        .background(RuneColors.paper)
        .onAppear {
            if mode != .autoFill {
                DispatchQueue.main.async {
                    isNameFieldFocused = true
                }
            }
        }
    }

    // MARK: - Header & Mode Picker

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text("Insert Fill-in Variable")
                .font(RuneType.rowTitle)
                .foregroundStyle(RuneColors.ink)

            let trimmedSelection = selectedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedSelection.isEmpty {
                let single = trimmedSelection.replacingOccurrences(of: "\n", with: " ")
                let snippet = single.count > 34 ? String(single.prefix(33)) + "…" : single
                Text("Replacing “\(snippet)” with a reusable blank")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                    .lineLimit(1)
            } else {
                Text("Add a field you fill in before copying or pasting.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
            }
        }
    }

    private var modePicker: some View {
        HStack(spacing: 2) {
            ForEach(BuilderMode.allCases) { item in
                let isSelected = mode == item
                Button {
                    if reduceMotion {
                        mode = item
                    } else {
                        withAnimation(.easeOut(duration: 0.13)) {
                            mode = item
                        }
                    }
                    if item != .autoFill {
                        DispatchQueue.main.async {
                            isNameFieldFocused = true
                        }
                    }
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 12, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                        .frame(height: 27)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                    .fill(RuneColors.segmentedThumb)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 6.5, style: .continuous)
                                            .strokeBorder(RuneColors.line, lineWidth: 0.75)
                                    )
                                    .shadow(color: .black.opacity(0.06), radius: 1.5, x: 0, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(RuneColors.segmentedTrack)
        )
    }

    // MARK: - Form Body

    @ViewBuilder
    private var formSection: some View {
        switch mode {
        case .shortText:
            VStack(alignment: .leading, spacing: 10) {
                labeledInput(
                    label: "Label",
                    placeholder: "e.g. client_name, topic",
                    text: $nameDraft,
                    focusNameField: true
                )
                labeledInput(
                    label: "Default value (optional)",
                    placeholder: "Leave empty to require input",
                    text: $defaultValueDraft,
                    focusNameField: false
                )
            }

        case .longText:
            VStack(alignment: .leading, spacing: 10) {
                labeledInput(
                    label: "Label",
                    placeholder: "e.g. notes, transcript",
                    text: $nameDraft,
                    focusNameField: true
                )
                labeledInput(
                    label: "Default or hint text (optional)",
                    placeholder: "e.g. Paste meeting notes",
                    text: $defaultValueDraft,
                    focusNameField: false
                )
                Text("Opens an expandable multi-line box with 1-click clipboard paste.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
            }

        case .choices:
            VStack(alignment: .leading, spacing: 10) {
                labeledInput(
                    label: "Label",
                    placeholder: "e.g. tone, audience",
                    text: $nameDraft,
                    focusNameField: true
                )

                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Options")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                        Spacer()
                        Text("First choice is default")
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.ink4)
                    }

                    VStack(spacing: 6) {
                        ForEach(Array(choiceDrafts.enumerated()), id: \.element.id) { index, item in
                            HStack(spacing: 6) {
                                TextField(
                                    "",
                                    text: choiceBinding(for: item.id),
                                    prompt: Text(choicePlaceholder(at: index)).foregroundStyle(RuneColors.ink4)
                                )
                                .textFieldStyle(.plain)
                                .font(.system(size: 13))
                                .foregroundStyle(RuneColors.ink)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .fill(RuneColors.wash)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                .strokeBorder(RuneColors.line, lineWidth: 0.75)
                                        )
                                )
                                .onSubmit {
                                    if canInsert { commitInsert() }
                                }

                                if choiceDrafts.count > 2 {
                                    Button {
                                        choiceDrafts.removeAll { $0.id == item.id }
                                    } label: {
                                        Image(systemName: "minus.circle")
                                            .font(.system(size: 13))
                                            .foregroundStyle(RuneColors.ink4)
                                    }
                                    .buttonStyle(.plain)
                                    .help("Remove option")
                                }
                            }
                        }
                    }

                    HStack {
                        Button {
                            choiceDrafts.append(ChoiceDraft(text: ""))
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: "plus")
                                    .font(.system(size: 10, weight: .semibold))
                                Text("Add choice")
                            }
                        }
                        .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 4.5, fontSize: 12))
                        .disabled(choiceDrafts.count >= 10)

                        Spacer()

                        if nonEmptyChoices.count < 2 {
                            Text("Add at least 2 options")
                                .font(.system(size: 11.5))
                                .foregroundStyle(RuneColors.statusLimited)
                        }
                    }
                }
            }

        case .autoFill:
            VStack(alignment: .leading, spacing: 10) {
                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)],
                    spacing: 8
                ) {
                    ForEach(DynamicVariableToken.allCases, id: \.self) { token in
                        dynamicTokenCard(token)
                    }
                }

                if selectedDynamicToken == .today {
                    HStack(spacing: 8) {
                        Text("Date format")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                        Spacer()
                        HStack(spacing: 2) {
                            dateFormatPill(title: "Readable", selected: !useISODateFormat) {
                                useISODateFormat = false
                            }
                            dateFormatPill(title: "ISO (YYYY-MM-DD)", selected: useISODateFormat) {
                                useISODateFormat = true
                            }
                        }
                        .padding(2)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(RuneColors.segmentedTrack)
                        )
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private func labeledInput(
        label: String,
        placeholder: String,
        text: Binding<String>,
        focusNameField: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(RuneType.caption)
                .foregroundStyle(RuneColors.ink3)

            TextField(
                "",
                text: text,
                prompt: Text(placeholder).foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 13.5))
            .foregroundStyle(RuneColors.ink)
            .modifier(ConditionalFocusModifier(isFocused: $isNameFieldFocused, enabled: focusNameField))
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(RuneColors.wash)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(RuneColors.line, lineWidth: 0.75)
                    )
            )
            .onSubmit {
                if canInsert { commitInsert() }
            }
        }
    }

    private func dynamicTokenCard(_ token: DynamicVariableToken) -> some View {
        let isSelected = selectedDynamicToken == token
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        return Button {
            selectedDynamicToken = token
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: dynamicIcon(for: token))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                    Text(token.displayLabel)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                }
                Text(dynamicSubtitle(for: token))
                    .font(.system(size: 11.5))
                    .foregroundStyle(RuneColors.ink3)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(
                shape
                    .fill(isSelected ? RuneColors.raised : RuneColors.wash)
                    .overlay(
                        shape.strokeBorder(
                            isSelected ? RuneColors.ink.opacity(0.35) : RuneColors.line,
                            lineWidth: isSelected ? 1 : 0.75
                        )
                    )
                    .shadow(color: isSelected ? .black.opacity(0.05) : .clear, radius: 2, x: 0, y: 1)
            )
            .contentShape(shape)
        }
        .buttonStyle(TactilePressStyle(scale: 0.98))
    }

    private func dateFormatPill(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 11.5, weight: selected ? .medium : .regular))
                .foregroundStyle(selected ? RuneColors.ink : RuneColors.ink3)
                .padding(.horizontal, 8)
                .frame(height: 22)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                            .fill(RuneColors.segmentedThumb)
                            .overlay(
                                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                                    .strokeBorder(RuneColors.line, lineWidth: 0.75)
                            )
                    }
                }
        }
        .buttonStyle(.plain)
    }

    // MARK: - Live Preview & Footer

    private var previewSection: some View {
        HStack(spacing: 8) {
            Text("Inserts")
                .font(RuneType.caption)
                .foregroundStyle(RuneColors.ink3)

            Text(previewPlaceholder)
                .font(.system(size: 12.5, weight: .medium, design: .monospaced))
                .foregroundStyle(canInsert ? RuneColors.ink : RuneColors.ink4)
                .lineLimit(1)
                .truncationMode(.middle)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(RuneColors.whisperSurface)
                )

            Spacer(minLength: 0)
        }
        .padding(.top, 2)
    }

    private var footer: some View {
        HStack {
            Spacer()
            if let onCancel {
                Button("Cancel", action: onCancel)
                    .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 12, verticalPadding: 6, fontSize: 12.5))
            }

            Button("Insert") {
                commitInsert()
            }
            .buttonStyle(RuneCTAButtonStyle(height: 30, horizontalPadding: 15, fontSize: 12.5))
            .disabled(!canInsert)
            .keyboardShortcut(.return, modifiers: .command)
        }
    }

    // MARK: - Helpers

    private func commitInsert() {
        guard canInsert else { return }
        onInsert(previewPlaceholder)
    }

    private func choiceBinding(for id: UUID) -> Binding<String> {
        Binding(
            get: {
                choiceDrafts.first(where: { $0.id == id })?.text ?? ""
            },
            set: { newValue in
                if let idx = choiceDrafts.firstIndex(where: { $0.id == id }) {
                    choiceDrafts[idx].text = newValue
                }
            }
        )
    }

    private func choicePlaceholder(at index: Int) -> String {
        switch index {
        case 0: return "Professional"
        case 1: return "Casual"
        case 2: return "Direct"
        default: return "Choice \(index + 1)"
        }
    }

    private func dynamicIcon(for token: DynamicVariableToken) -> String {
        switch token {
        case .clipboard: return "doc.on.clipboard"
        case .today: return "calendar"
        case .now: return "clock"
        case .selection: return "text.cursor"
        }
    }

    private func dynamicSubtitle(for token: DynamicVariableToken) -> String {
        switch token {
        case .clipboard: return "Copied text"
        case .today: return "Today’s date"
        case .now: return "Current time"
        case .selection: return "Highlighted text"
        }
    }
}

private struct ConditionalFocusModifier: ViewModifier {
    var isFocused: FocusState<Bool>.Binding
    let enabled: Bool

    func body(content: Content) -> some View {
        if enabled {
            content.focused(isFocused)
        } else {
            content
        }
    }
}
