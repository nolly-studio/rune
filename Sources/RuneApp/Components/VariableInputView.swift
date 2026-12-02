import SwiftUI
import AppKit
import RuneCore

enum VariableInputStyle: Equatable, Sendable {
    /// Bottom floating bar in `PromptFocusView` (Snow/Paper 12.5pt+ floor).
    case bar
    /// Compact HUD layout in `QuickPickerView` (never opens child popovers that steal NSPanel focus).
    case compact
}

/// Unified Snow/Paper fill-in variable editor shared by `PromptFocusView` (`.bar`)
/// and `QuickPickerView` (`.compact`).
struct VariableInputView: View {
    let variables: [PromptVariable]
    @Binding var values: [String: String]
    var style: VariableInputStyle = .bar
    var renderContext: PromptRenderContext = PromptRenderContext()
    var recentValuesByVarName: [String: [String]] = [:]
    var focusedVariable: FocusState<String?>.Binding? = nil
    /// A multi-line field that should open ready to type in.
    var initiallyEditing: String? = nil
    var onSubmit: (() -> Void)? = nil
    var onRefreshContext: (() -> Void)? = nil

    @FocusState private var localFocus: String?
    @State private var inlineDynamicOverrideName: String? = nil

    private var interactiveVariables: [PromptVariable] {
        variables.filter { !$0.isDynamic }
    }

    private var dynamicVariables: [PromptVariable] {
        variables.filter(\.isDynamic)
    }

    private var interactiveRows: [VariableLayoutRow] {
        buildRows(from: interactiveVariables)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: style == .bar ? 8 : 8) {
            if !interactiveRows.isEmpty {
                VStack(alignment: .leading, spacing: style == .bar ? 8 : 8) {
                    ForEach(interactiveRows) { row in
                        switch row {
                        case .single(let variable):
                            variableControl(for: variable)
                        case .group(let items):
                            HStack(alignment: .top, spacing: style == .bar ? 8 : 10) {
                                ForEach(items) { variable in
                                    variableControl(for: variable)
                                        .frame(maxWidth: .infinity)
                                }
                            }
                        }
                    }
                }
            }

            if !dynamicVariables.isEmpty {
                dynamicStrip
            }
        }
    }

    // MARK: - Row Layout

    private enum VariableLayoutRow: Identifiable {
        case single(PromptVariable)
        case group([PromptVariable])

        var id: String {
            switch self {
            case .single(let v):
                return "single:\(v.id)"
            case .group(let items):
                return "group:" + items.map(\.id).joined(separator: ",")
            }
        }
    }

    private func buildRows(from items: [PromptVariable]) -> [VariableLayoutRow] {
        guard !items.isEmpty else { return [] }

        // Preserve the clean 3-up single row in `.bar` when there are exactly 3 simple text variables.
        if style == .bar,
           items.count == 3,
           items.allSatisfy({ if case .text = $0.kind { return true } else { return false } }) {
            return [.group(items)]
        }

        let maxPerRow = 2
        var rows: [VariableLayoutRow] = []
        var buffer: [PromptVariable] = []

        func flushBuffer() {
            guard !buffer.isEmpty else { return }
            if buffer.count == 1 {
                rows.append(.single(buffer[0]))
            } else {
                rows.append(.group(buffer))
            }
            buffer.removeAll()
        }

        for variable in items {
            if prefersFullRow(variable) {
                flushBuffer()
                rows.append(.single(variable))
            } else {
                buffer.append(variable)
                if buffer.count >= maxPerRow {
                    flushBuffer()
                }
            }
        }
        flushBuffer()
        return rows
    }

    private func prefersFullRow(_ variable: PromptVariable) -> Bool {
        switch variable.kind {
        case .multiline:
            return true
        case .choice(let options):
            // 3–4 short pill options breathe better across the full width; 2 short options or a dropdown can share a row.
            let isPillStrip = Self.shouldRenderChoiceAsPills(options)
            if isPillStrip {
                let totalChars = options.reduce(0) { $0 + $1.count }
                return options.count >= 3 || totalChars > 22
            }
            return false
        case .text, .dynamic:
            return false
        }
    }

    static func shouldRenderChoiceAsPills(_ options: [String]) -> Bool {
        options.count <= 4
            && options.allSatisfy { $0.count <= 18 }
            && options.reduce(0) { $0 + $1.count } <= 48
    }

    // MARK: - Control Dispatch

    @ViewBuilder
    private func variableControl(for variable: PromptVariable) -> some View {
        switch variable.kind {
        case .text:
            TextVariableField(
                variable: variable,
                value: binding(for: variable.name),
                recents: recentValuesByVarName[variable.name] ?? [],
                style: style,
                externalFocus: focusedVariable,
                localFocus: $localFocus,
                onSubmit: onSubmit
            )

        case .choice(let options):
            ChoiceVariableField(
                variable: variable,
                options: options,
                value: binding(for: variable.name),
                style: style
            )

        case .multiline:
            MultilineVariableField(
                variable: variable,
                value: binding(for: variable.name),
                style: style,
                startsExpanded: initiallyEditing == variable.name
            )

        case .dynamic(let token):
            DynamicVariableChip(
                variable: variable,
                token: token,
                value: binding(for: variable.name),
                renderContext: renderContext,
                style: style,
                isInlineOverrideActive: inlineDynamicOverrideName == variable.name,
                onToggleInlineOverride: {
                    withAnimation(.easeOut(duration: 0.14)) {
                        inlineDynamicOverrideName = (inlineDynamicOverrideName == variable.name) ? nil : variable.name
                    }
                },
                onRefreshContext: onRefreshContext
            )
        }
    }

    // MARK: - Dynamic Auto-Vars Strip

    private var dynamicStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(dynamicVariables) { variable in
                    if case .dynamic(let token) = variable.kind {
                        DynamicVariableChip(
                            variable: variable,
                            token: token,
                            value: binding(for: variable.name),
                            renderContext: renderContext,
                            style: style,
                            isInlineOverrideActive: inlineDynamicOverrideName == variable.name,
                            onToggleInlineOverride: {
                                withAnimation(.easeOut(duration: 0.14)) {
                                    inlineDynamicOverrideName = (inlineDynamicOverrideName == variable.name) ? nil : variable.name
                                }
                            },
                            onRefreshContext: onRefreshContext
                        )
                    }
                }
            }

            if style == .compact,
               let activeName = inlineDynamicOverrideName,
               let variable = dynamicVariables.first(where: { $0.name == activeName }),
               case .dynamic(let token) = variable.kind {
                compactDynamicOverrideBar(variable: variable, token: token)
            }
        }
    }

    private func compactDynamicOverrideBar(variable: PromptVariable, token: DynamicVariableToken) -> some View {
        let overrideBinding = binding(for: variable.name)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)

        return HStack(spacing: 8) {
            Text("Override \(token.displayLabel):")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(RuneColors.ink3)
                .fixedSize()

            TextField(
                "",
                text: overrideBinding,
                prompt: Text("Leave empty to use auto \(token.displayLabel.lowercased())")
                    .foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 12.5))
            .foregroundStyle(RuneColors.ink)
            .onSubmit { onSubmit?() }

            if !overrideBinding.wrappedValue.isEmpty {
                Button("Reset") {
                    overrideBinding.wrappedValue = ""
                }
                .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 7, verticalPadding: 3, fontSize: 11))
            }

            Button {
                withAnimation(.easeOut(duration: 0.12)) {
                    inlineDynamicOverrideName = nil
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .semibold))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 20))
            .help("Close override")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            shape
                .fill(RuneColors.cardSurface)
                .overlay(shape.strokeBorder(RuneColors.hairline, lineWidth: 0.75))
        )
    }

    private func binding(for name: String) -> Binding<String> {
        Binding(
            get: { values[name] ?? "" },
            set: { newValue in
                if newValue.isEmpty {
                    values.removeValue(forKey: name)
                } else {
                    values[name] = newValue
                }
            }
        )
    }
}

// MARK: - 1. Single-Line Text Variable

private struct TextVariableField: View {
    let variable: PromptVariable
    @Binding var value: String
    let recents: [String]
    let style: VariableInputStyle
    let externalFocus: FocusState<String?>.Binding?
    var localFocus: FocusState<String?>.Binding
    let onSubmit: (() -> Void)?

    @State private var isHovered = false

    private var isFocused: Bool {
        if let externalFocus {
            return externalFocus.wrappedValue == variable.name
        }
        return localFocus.wrappedValue == variable.name
    }

    var body: some View {
        let cornerRadius: CGFloat = style == .bar ? 12 : 8
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: style == .bar ? 3.5 : 3) {
            HStack(spacing: 4) {
                Text(variable.displayLabel)
                    .font(.system(size: style == .bar ? 12.5 : 11, weight: style == .bar ? .regular : .medium))
                    .foregroundStyle(RuneColors.ink3)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if !value.isEmpty && (isHovered || isFocused) {
                    Button {
                        value = ""
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(RuneColors.ink4)
                            .frame(width: 16, height: 16)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(variable.defaultValue.isEmpty ? "Clear" : "Reset to “\(variable.defaultValue)”")
                }

                if !recents.isEmpty {
                    Menu {
                        Section("Recent values") {
                            ForEach(recents, id: \.self) { recent in
                                Button {
                                    value = recent
                                } label: {
                                    if value == recent {
                                        Label(truncatedMenuTitle(recent), systemImage: "checkmark")
                                    } else {
                                        Text(truncatedMenuTitle(recent))
                                    }
                                }
                            }
                        }
                        if !variable.defaultValue.isEmpty && !value.isEmpty {
                            Divider()
                            Button("Use default (“\(variable.defaultValue)”)") {
                                value = ""
                            }
                        }
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "clock.arrow.circlepath")
                                .font(.system(size: 9.5, weight: .medium))
                            Image(systemName: "chevron.down")
                                .font(.system(size: 7.5, weight: .semibold))
                        }
                        .foregroundStyle(RuneColors.ink4)
                        .padding(.horizontal, 4)
                        .frame(height: 16)
                        .contentShape(Rectangle())
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("Choose a recent value for \(variable.displayLabel)")
                }
            }

            TextField(
                "",
                text: $value,
                prompt: Text(variable.defaultValue.isEmpty ? "Required" : variable.defaultValue)
                    .foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(.system(size: style == .bar ? 14.5 : 13))
            .foregroundStyle(RuneColors.ink)
            .modifier(OptionalFocusBinding(external: externalFocus, fallback: localFocus, value: variable.name))
            .onSubmit { onSubmit?() }
        }
        .padding(.horizontal, style == .bar ? 12 : 10)
        .padding(.vertical, style == .bar ? 7 : 6)
        .frame(minHeight: style == .bar ? 48 : 44, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            shape.fill(
                style == .bar
                    ? (isFocused ? RuneColors.washStrong : RuneColors.wash)
                    : RuneColors.cardSurface
            )
        )
        .overlay(
            shape.strokeBorder(
                isFocused
                    ? RuneColors.ink.opacity(0.34)
                    : (style == .compact ? RuneColors.hairline : .clear),
                lineWidth: isFocused ? 1 : 0.75
            )
        )
        .contentShape(shape)
        .onTapGesture {
            if let externalFocus {
                externalFocus.wrappedValue = variable.name
            } else {
                localFocus.wrappedValue = variable.name
            }
        }
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isFocused)
        .help(variable.defaultValue.isEmpty ? "Return submits the filled prompt" : "Leave empty to use “\(variable.defaultValue)”")
    }

    private func truncatedMenuTitle(_ raw: String) -> String {
        let singleLine = raw.replacingOccurrences(of: "\n", with: " ")
        if singleLine.count <= 44 { return singleLine }
        return String(singleLine.prefix(43)) + "…"
    }
}

private struct OptionalFocusBinding: ViewModifier {
    let external: FocusState<String?>.Binding?
    let fallback: FocusState<String?>.Binding
    let value: String

    func body(content: Content) -> some View {
        if let external {
            content.focused(external, equals: value)
        } else {
            content.focused(fallback, equals: value)
        }
    }
}

// MARK: - 2. Choice Variable (Pill Strip or Dropdown Menu)

private struct ChoiceVariableField: View {
    let variable: PromptVariable
    let options: [String]
    @Binding var value: String
    let style: VariableInputStyle

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var selectedOption: String {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? variable.defaultValue : trimmed
    }

    private var usePills: Bool {
        VariableInputView.shouldRenderChoiceAsPills(options)
    }

    var body: some View {
        let cornerRadius: CGFloat = style == .bar ? 12 : 8
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: style == .bar ? 5 : 4) {
            HStack(spacing: 4) {
                Text(variable.displayLabel)
                    .font(.system(size: style == .bar ? 12.5 : 11, weight: style == .bar ? .regular : .medium))
                    .foregroundStyle(RuneColors.ink3)
                    .lineLimit(1)

                if !usePills {
                    Spacer(minLength: 4)
                    Text("\(options.count) choices")
                        .font(.system(size: style == .bar ? 12 : 10.5))
                        .foregroundStyle(RuneColors.ink4)
                        .monospacedDigit()
                }
            }

            if usePills {
                pillStrip
            } else {
                dropdownMenu
            }
        }
        .padding(.horizontal, style == .bar ? 12 : 10)
        .padding(.vertical, style == .bar ? 7 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            shape.fill(style == .bar ? RuneColors.wash : RuneColors.cardSurface)
        )
        .overlay(
            shape.strokeBorder(style == .compact ? RuneColors.hairline : .clear, lineWidth: 0.75)
        )
    }

    private var pillStrip: some View {
        let trackRadius: CGFloat = style == .bar ? 8.5 : 7
        let thumbRadius: CGFloat = style == .bar ? 6.5 : 5.5

        return HStack(spacing: 2) {
            ForEach(options, id: \.self) { option in
                let isSelected = option == selectedOption
                ChoicePillOptionButton(
                    title: option,
                    isSelected: isSelected,
                    fontSize: style == .bar ? 12.5 : 12,
                    height: style == .bar ? 26 : 24,
                    cornerRadius: thumbRadius
                ) {
                    if reduceMotion {
                        value = option
                    } else {
                        withAnimation(.easeOut(duration: 0.13)) {
                            value = option
                        }
                    }
                }
            }
        }
        .padding(2.5)
        .background(
            RoundedRectangle(cornerRadius: trackRadius, style: .continuous)
                .fill(RuneColors.washStrong)
        )
    }

    private var dropdownMenu: some View {
        let menuShape = RoundedRectangle(cornerRadius: style == .bar ? 8 : 6.5, style: .continuous)

        return Menu {
            ForEach(options, id: \.self) { option in
                Button {
                    value = option
                } label: {
                    if option == selectedOption {
                        Label(option, systemImage: "checkmark")
                    } else {
                        Text(option)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(selectedOption)
                    .font(.system(size: style == .bar ? 13.5 : 12.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink3)
            }
            .padding(.horizontal, 9)
            .frame(height: style == .bar ? 28 : 26)
            .frame(maxWidth: .infinity)
            .background(
                menuShape
                    .fill(RuneColors.raised)
                    .overlay(menuShape.strokeBorder(RuneColors.line, lineWidth: 0.75))
            )
            .contentShape(menuShape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
    }
}

private struct ChoicePillOptionButton: View {
    let title: String
    let isSelected: Bool
    let fontSize: CGFloat
    let height: CGFloat
    let cornerRadius: CGFloat
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        Button(action: action) {
            Text(title)
                .font(.system(size: fontSize, weight: isSelected ? .medium : .regular))
                .foregroundStyle(isSelected ? RuneColors.ink : (isHovered ? RuneColors.ink2 : RuneColors.ink3))
                .lineLimit(1)
                .minimumScaleFactor(0.88)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .background {
                    if isSelected {
                        shape
                            .fill(RuneColors.segmentedThumb)
                            .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 0.75))
                            .shadow(color: .black.opacity(0.06), radius: 1.5, x: 0, y: 0.5)
                    } else if isHovered {
                        shape.fill(RuneColors.wash)
                    }
                }
                .contentShape(shape)
        }
        .buttonStyle(TactilePressStyle(scale: 0.98))
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - 3. Multi-Line Text Variable (2-Line Preview + Expandable Editor + 1-Click Paste)

private struct MultilineVariableField: View {
    let variable: PromptVariable
    @Binding var value: String
    let style: VariableInputStyle
    var startsExpanded: Bool = false

    @FocusState private var isEditorFocused: Bool
    @State private var isHovered = false
    @State private var isExpandedInline = false
    @State private var showEditorPopover = false
    @State private var pastedFlash = false

    private var hasText: Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// In the bar the tools stay out of the way until the field is in use.
    private var showsActions: Bool {
        style == .compact || isHovered || isExpandedInline || showEditorPopover || pastedFlash
    }

    private var lineCount: Int {
        guard hasText else { return 0 }
        return value.components(separatedBy: .newlines).count
    }

    private var placeholderText: String {
        variable.defaultValue.isEmpty
            ? "Write or paste multiple lines…"
            : variable.defaultValue
    }

    var body: some View {
        let cornerRadius: CGFloat = style == .bar ? 12 : 8
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)

        VStack(alignment: .leading, spacing: style == .bar ? 3.5 : 6) {
            // Header row: display label + count + 1-click Paste Clipboard + Expand
            HStack(spacing: 6) {
                HStack(spacing: 5) {
                    if style == .compact {
                        Image(systemName: "text.alignleft")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(RuneColors.ink4)
                    }
                    Text(variable.displayLabel)
                        .font(.system(size: style == .bar ? 12.5 : 11, weight: style == .bar ? .regular : .medium))
                        .foregroundStyle(RuneColors.ink3)
                        .lineLimit(1)
                }

                if hasText {
                    Text(lineCount > 1 ? "\(lineCount) lines" : "\(value.count) ch")
                        .font(.system(size: style == .bar ? 12 : 10.5))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink4)
                }

                Spacer(minLength: 4)

                HStack(spacing: 6) {
                    // 1-click Paste Clipboard button
                    Button {
                        pasteFromClipboard()
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: pastedFlash ? "checkmark" : "doc.on.clipboard")
                                .font(.system(size: 10, weight: .medium))
                            Text(pastedFlash ? "Pasted" : "Paste")
                                .font(.system(size: style == .bar ? 12 : 11, weight: .medium))
                        }
                        .foregroundStyle(pastedFlash ? RuneColors.statusOn : RuneColors.ink3)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .background(
                            Capsule(style: .continuous)
                                .fill(pastedFlash ? RuneColors.statusOn.opacity(0.12) : RuneColors.washStrong)
                        )
                    }
                    .buttonStyle(TactilePressStyle(scale: 0.96))
                    .help("Paste clipboard into \(variable.displayLabel)")

                    if hasText {
                        Button {
                            value = ""
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(RuneColors.ink4)
                                .frame(width: 20, height: 20)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help("Clear \(variable.displayLabel)")
                    }

                    if style == .bar {
                        Button {
                            showEditorPopover = true
                        } label: {
                            Image(systemName: "arrow.up.left.and.arrow.down.right")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(RuneColors.ink3)
                                .frame(width: 22, height: 22)
                                .background(Circle().fill(RuneColors.washStrong))
                        }
                        .buttonStyle(TactilePressStyle(scale: 0.95))
                        .help("Open spacious editor")
                        .popover(isPresented: $showEditorPopover, arrowEdge: .top) {
                            spaciousEditorPopover
                        }
                    }

                    if style == .compact {
                        Button {
                            withAnimation(.easeOut(duration: 0.16)) {
                                isExpandedInline.toggle()
                            }
                        } label: {
                            Image(systemName: isExpandedInline ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(RuneColors.ink3)
                                .frame(width: 22, height: 22)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .help(isExpandedInline ? "Collapse field" : "Expand field")
                    }
                }
                .opacity(showsActions ? 1 : 0)
            }
            .frame(height: style == .bar ? 18 : nil)

            if isExpandedInline {
                ZStack(alignment: .topLeading) {
                    if value.isEmpty {
                        Text(placeholderText)
                            .font(.system(size: style == .bar ? 13.5 : 12.5))
                            .foregroundStyle(RuneColors.ink4)
                            .padding(.horizontal, 5)
                            .padding(.vertical, style == .bar ? 0 : 2)
                            .allowsHitTesting(false)
                    }
                    TextEditor(text: $value)
                        .font(.system(size: style == .bar ? 13.5 : 12.5))
                        .foregroundStyle(RuneColors.ink)
                        .scrollContentBackground(.hidden)
                        .focused($isEditorFocused)
                        .frame(height: style == .bar ? 72 : 84)
                }
                // The field itself is the surface in the bar; a text view insets its text by 5
                .padding(.horizontal, style == .bar ? -5 : 6)
                .padding(.vertical, style == .bar ? 0 : 6)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(style == .bar ? .clear : RuneColors.raised)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(style == .bar ? .clear : RuneColors.lineStrong, lineWidth: 0.75)
                        )
                )
            } else {
                Button {
                    withAnimation(.easeOut(duration: 0.16)) {
                        isExpandedInline = true
                    }
                    if style == .bar { focusEditor() }
                } label: {
                    Text(hasText ? value : placeholderText)
                        .font(.system(size: style == .bar ? 13.5 : 12.5))
                        .foregroundStyle(hasText ? RuneColors.ink : RuneColors.ink4)
                        .lineLimit(style == .bar ? 1 : 2)
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, style == .bar ? 0 : 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, style == .bar ? 12 : 10)
        .padding(.vertical, 7)
        .frame(minHeight: style == .bar ? 48 : nil, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            shape.fill(style == .bar ? RuneColors.wash : RuneColors.cardSurface)
        )
        .overlay(
            shape.strokeBorder(
                isExpandedInline
                    ? RuneColors.ink.opacity(0.28)
                    : (style == .compact ? RuneColors.hairline : .clear),
                lineWidth: isExpandedInline ? 1 : 0.75
            )
        )
        .onHover { isHovered = $0 }
        .onAppear {
            guard startsExpanded, style == .bar else { return }
            isExpandedInline = true
            focusEditor()
        }
        .onChange(of: isEditorFocused) { _, focused in
            // Clicking away folds the field back to one line, unless the cursor is still interacting with inline action buttons or opening the popover.
            guard !focused, style == .bar, !showEditorPopover, !isHovered else { return }
            withAnimation(.easeOut(duration: 0.16)) { isExpandedInline = false }
        }
    }

    private func focusEditor() {
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(80))
            isEditorFocused = true
        }
    }

    private var spaciousEditorPopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(variable.displayLabel)
                    .font(RuneType.rowTitle)
                    .foregroundStyle(RuneColors.ink)

                Spacer()

                Button {
                    pasteFromClipboard()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: pastedFlash ? "checkmark" : "doc.on.clipboard")
                            .font(.system(size: 11, weight: .medium))
                        Text(pastedFlash ? "Pasted" : "Paste Clipboard")
                    }
                }
                .buttonStyle(RuneTonalButtonStyle(horizontalPadding: 10, verticalPadding: 5, fontSize: 12))

                if hasText {
                    Button("Clear") {
                        value = ""
                    }
                    .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 5, fontSize: 12))
                }
            }

            ZStack(alignment: .topLeading) {
                if value.isEmpty {
                    Text(placeholderText)
                        .font(.system(size: 13.5))
                        .foregroundStyle(RuneColors.ink4)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .allowsHitTesting(false)
                }
                TextEditor(text: $value)
                    .font(.system(size: 13.5))
                    .foregroundStyle(RuneColors.ink)
                    .scrollContentBackground(.hidden)
                    .frame(minHeight: 180, maxHeight: 240)
            }
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(RuneColors.whisperSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(RuneColors.line, lineWidth: 1)
                    )
            )

            HStack {
                Text(hasText ? "\(lineCount) \(lineCount == 1 ? "line" : "lines") · \(value.count.formatted()) chars" : "Multi-line variable")
                    .font(RuneType.caption)
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)

                Spacer()

                Button("Done") {
                    showEditorPopover = false
                }
                .buttonStyle(RuneCTAButtonStyle(height: 28, horizontalPadding: 14, fontSize: 12.5))
            }
        }
        .padding(14)
        .frame(width: 420)
        .background(RuneColors.paper)
    }

    private func pasteFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else { return }
        value = text
        withAnimation(.easeOut(duration: 0.14)) {
            pastedFlash = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.1))
            withAnimation(.easeOut(duration: 0.16)) {
                pastedFlash = false
            }
        }
    }
}

// MARK: - 4. Dynamic Auto-Fill Pill

private struct DynamicVariableChip: View {
    let variable: PromptVariable
    let token: DynamicVariableToken
    @Binding var value: String
    let renderContext: PromptRenderContext
    let style: VariableInputStyle
    let isInlineOverrideActive: Bool
    let onToggleInlineOverride: () -> Void
    let onRefreshContext: (() -> Void)?

    @State private var isHovered = false
    @State private var showOverridePopover = false

    private var hasManualOverride: Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var autoResolvedText: String {
        PromptTemplateEngine.resolveDynamicValue(
            for: token,
            formatHint: variable.defaultValue,
            context: renderContext
        )
    }

    private var isResolved: Bool {
        hasManualOverride || !autoResolvedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var summarySnippet: String {
        if hasManualOverride {
            let single = value.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "\n", with: " ")
            if single.count <= 26 { return single }
            return "\(single.count.formatted()) chars"
        }

        let trimmed = autoResolvedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Empty" }

        switch token {
        case .today, .now:
            return trimmed
        case .clipboard, .selection:
            let single = trimmed.replacingOccurrences(of: "\n", with: " ")
            if single.count <= 22 && !trimmed.contains("\n") {
                return single
            }
            return "\(trimmed.count.formatted()) chars"
        }
    }

    private var iconName: String {
        switch token {
        case .clipboard: return "doc.on.clipboard"
        case .today: return "calendar"
        case .now: return "clock"
        case .selection: return "text.cursor"
        }
    }

    var body: some View {
        let shape = Capsule(style: .continuous)

        Button {
            if style == .bar {
                showOverridePopover = true
            } else {
                onToggleInlineOverride()
            }
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(isResolved ? RuneColors.statusOn : RuneColors.statusLimited)
                    .frame(width: 6, height: 6)

                Image(systemName: iconName)
                    .font(.system(size: style == .bar ? 10.5 : 9.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink3)

                Text("\(token.displayLabel) · \(summarySnippet)")
                    .font(.system(size: style == .bar ? 12.5 : 11.5, weight: hasManualOverride ? .medium : .regular))
                    .foregroundStyle(isResolved ? RuneColors.ink2 : RuneColors.statusLimited)
                    .lineLimit(1)

                if hasManualOverride {
                    Image(systemName: "pencil")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(RuneColors.ink4)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: style == .bar ? 28 : 25)
            .background(
                shape.fill(
                    isInlineOverrideActive || isHovered
                        ? RuneColors.washStrong
                        : (style == .bar ? RuneColors.wash : RuneColors.cardSurface)
                )
            )
            .overlay(
                shape.strokeBorder(
                    isInlineOverrideActive ? RuneColors.ink.opacity(0.32) : RuneColors.line,
                    lineWidth: isInlineOverrideActive ? 1 : 0.75
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(TactilePressStyle(scale: 0.97))
        .onHover { isHovered = $0 }
        .help("Auto-filled \(token.displayLabel.lowercased()). Click to inspect or override.")
        .popover(isPresented: $showOverridePopover, arrowEdge: .top) {
            dynamicOverridePopover
        }
    }

    private var dynamicOverridePopover: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: iconName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(RuneColors.ink3)
                Text(token.displayLabel)
                    .font(RuneType.rowTitle)
                    .foregroundStyle(RuneColors.ink)
                Spacer()
                if let onRefreshContext {
                    Button {
                        onRefreshContext()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(RuneGhostIconButtonStyle(size: 24))
                    .help("Refresh auto value")
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Auto-filled value")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)

                Text(autoResolvedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Currently empty" : autoResolvedText)
                    .font(.system(size: 12.5))
                    .foregroundStyle(autoResolvedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? RuneColors.ink4 : RuneColors.ink2)
                    .lineLimit(4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(9)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(RuneColors.whisperSurface)
                    )
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Manual override (optional)")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)

                TextField(
                    "",
                    text: $value,
                    prompt: Text("Leave empty to use auto value").foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(RuneColors.ink)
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
            }

            HStack {
                if hasManualOverride {
                    Button("Reset to auto") {
                        value = ""
                    }
                    .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 5, fontSize: 12))
                }
                Spacer()
                Button("Done") {
                    showOverridePopover = false
                }
                .buttonStyle(RuneCTAButtonStyle(height: 28, horizontalPadding: 14, fontSize: 12.5))
            }
        }
        .padding(14)
        .frame(width: 320)
        .background(RuneColors.paper)
    }
}

// MARK: - 5. Variable Preset Picker Pill

/// Quiet Snow/Paper preset selector pill: apply saved presets, save current values as a preset, or clear inputs.
struct VariablePresetPicker: View {
    @Environment(AppModel.self) private var model
    let prompt: PromptItem
    var style: VariableInputStyle = .bar
    /// Optional external values binding (used by `QuickPickerView` while editing a local draft map).
    var externalValues: Binding<[String: String]>? = nil

    @State private var showSavePopover = false
    @State private var presetNameDraft = ""
    @State private var scopeToPrompt = true
    @FocusState private var isPresetNameFocused: Bool

    private var matchingPresets: [VariablePreset] {
        model.presets(matching: prompt)
    }

    private var activePreset: VariablePreset? {
        guard let activeID = model.activePresetIDByPromptID[prompt.id] else { return nil }
        return matchingPresets.first(where: { $0.id == activeID })
    }

    private var currentValues: [String: String] {
        externalValues?.wrappedValue ?? model.variableInputs[prompt.id] ?? [:]
    }

    private var hasAnyFilledInput: Bool {
        currentValues.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    private var canSavePreset: Bool {
        if hasAnyFilledInput { return true }
        return prompt.variables.contains {
            if case .choice = $0.kind { return true }
            return false
        }
    }

    var body: some View {
        let pillShape = Capsule(style: .continuous)

        Menu {
            if !matchingPresets.isEmpty {
                let scoped = matchingPresets.filter { $0.scopePromptID == prompt.id }
                let global = matchingPresets.filter { $0.scopePromptID == nil }

                if !scoped.isEmpty {
                    Section("For This Prompt") {
                        ForEach(scoped) { preset in
                            presetMenuButton(preset)
                        }
                    }
                }
                if !global.isEmpty {
                    Section("Global Presets") {
                        ForEach(global) { preset in
                            presetMenuButton(preset)
                        }
                    }
                }

                Menu("Delete Preset") {
                    ForEach(matchingPresets) { preset in
                        Button(role: .destructive) {
                            model.deleteVariablePreset(preset)
                        } label: {
                            Text(preset.name)
                        }
                    }
                }

                Divider()
            }

            if style == .bar {
                Button("Save Current Values as Preset…") {
                    presetNameDraft = ""
                    scopeToPrompt = true
                    showSavePopover = true
                }
                .disabled(!canSavePreset)
            }

            Button("Clear Inputs") {
                model.clearVariableInputs(for: prompt.id)
                externalValues?.wrappedValue = [:]
            }
            .disabled(!hasAnyFilledInput)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: style == .bar ? 11 : 10, weight: .medium))
                    .foregroundStyle(activePreset != nil ? RuneColors.ink : RuneColors.ink3)

                Text(activePreset?.name ?? "Presets")
                    .font(.system(size: style == .bar ? 12.5 : 11.5, weight: activePreset != nil ? .medium : .regular))
                    .foregroundStyle(activePreset != nil ? RuneColors.ink : RuneColors.ink2)
                    .lineLimit(1)

                Image(systemName: "chevron.down")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink4)
            }
            .padding(.horizontal, 10)
            .frame(height: style == .bar ? 30 : 25)
            .background(
                pillShape
                    .fill(activePreset != nil ? RuneColors.washStrong : RuneColors.wash)
                    .overlay(pillShape.strokeBorder(RuneColors.line, lineWidth: 0.75))
            )
            .contentShape(pillShape)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Apply or save a variable preset")
        .popover(isPresented: $showSavePopover, arrowEdge: .top) {
            savePresetPopover
        }
    }

    private func presetMenuButton(_ preset: VariablePreset) -> some View {
        Button {
            model.applyVariablePreset(preset, to: prompt.id)
            if let externalValues {
                externalValues.wrappedValue = model.variableInputs[prompt.id] ?? [:]
            }
        } label: {
            if activePreset?.id == preset.id {
                Label(preset.name, systemImage: "checkmark")
            } else {
                Text(preset.name)
            }
        }
    }

    private var savePresetPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Save Variable Preset")
                .font(RuneType.rowTitle)
                .foregroundStyle(RuneColors.ink)

            VStack(alignment: .leading, spacing: 4) {
                Text("Preset name")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)

                TextField(
                    "",
                    text: $presetNameDraft,
                    prompt: Text("e.g. Executive update, Client reply").foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .foregroundStyle(RuneColors.ink)
                .focused($isPresetNameFocused)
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
                .onSubmit { commitSavePreset() }
            }

            Button {
                withAnimation(.easeOut(duration: 0.14)) {
                    scopeToPrompt.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Only for this prompt")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RuneColors.ink)
                        Text(scopeToPrompt ? "Appears only on “\(prompt.title)”" : "Available across all prompts with matching fields")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    RuneMiniSwitch(isOn: scopeToPrompt)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            HStack {
                Spacer()
                Button("Cancel") {
                    showSavePopover = false
                }
                .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 11, verticalPadding: 6, fontSize: 12.5))

                Button("Save Preset") {
                    commitSavePreset()
                }
                .buttonStyle(RuneCTAButtonStyle(height: 30, horizontalPadding: 14, fontSize: 12.5))
                .disabled(presetNameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .frame(width: 310)
        .background(RuneColors.paper)
        .onAppear {
            DispatchQueue.main.async {
                isPresetNameFocused = true
            }
        }
    }

    private func commitSavePreset() {
        let trimmed = presetNameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        model.saveVariablePreset(
            name: trimmed,
            for: prompt,
            scopeToPrompt: scopeToPrompt,
            values: currentValues
        )
        showSavePopover = false
    }
}
