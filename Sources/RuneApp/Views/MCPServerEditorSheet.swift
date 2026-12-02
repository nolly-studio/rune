import SwiftUI
import RuneCore

/// Modal sheet to create or edit a local stdio or remote HTTP/SSE MCP server across AI harnesses,
/// including a 1-click "Add Rune MCP Server" preset.
struct MCPServerEditorSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let editingServerName: String?
    let presetRuneMCP: Bool

    init(editingServerName: String? = nil, presetRuneMCP: Bool = false) {
        self.editingServerName = editingServerName
        self.presetRuneMCP = presetRuneMCP
    }

    private enum TransportTab: String, CaseIterable, Identifiable {
        case stdio = "Local Command (stdio)"
        case remote = "Remote URL (HTTP / SSE)"
        var id: String { rawValue }
    }

    private struct KeyValueDraft: Identifiable, Equatable {
        let id = UUID()
        var key: String
        var value: String
        var isRevealed: Bool = false
    }

    @State private var serverName: String = ""
    @State private var transportTab: TransportTab = .stdio
    @State private var remoteKind: MCPTransportKind = .http
    @State private var command: String = ""
    @State private var argsText: String = ""
    @State private var cwd: String = ""
    @State private var urlString: String = ""
    @State private var envDrafts: [KeyValueDraft] = []
    @State private var headerDrafts: [KeyValueDraft] = []
    @State private var selectedHarnesses: Set<MCPHarness> = []
    @State private var initialEnabledHarnesses: Set<MCPHarness> = []

    private var isEditing: Bool {
        editingServerName != nil
    }

    private var sheetTitle: String {
        isEditing ? "Edit MCP Server" : "Add MCP Server"
    }

    private var parsedArgs: [String] {
        Self.splitShellArguments(argsText)
    }

    private var isValidRemoteURL: Bool {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host, !host.isEmpty else {
            return false
        }
        return true
    }

    private var canSave: Bool {
        let cleanName = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty, !selectedHarnesses.isEmpty else { return false }

        switch transportTab {
        case .stdio:
            return !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .remote:
            return isValidRemoteURL
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Rectangle().fill(RuneColors.line).frame(height: 1)

            if let error = model.errorBannerMessage {
                InlineErrorBanner(message: error) { model.errorBannerMessage = nil }
                    .padding(.horizontal, 24)
                    .padding(.top, 12)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if !isEditing {
                        runePresetCard
                    }

                    serverNameField

                    transportPicker

                    if transportTab == .stdio {
                        stdioFields
                    } else {
                        remoteFields
                    }

                    envVariablesEditor

                    if transportTab == .remote {
                        headersEditor
                    }

                    harnessSelector
                }
                .padding(24)
            }
            .hideScrollEdgeEffectOnTahoe()

            Rectangle().fill(RuneColors.line).frame(height: 1)
            footer
        }
        .frame(width: 540, height: 610)
        .background(RuneColors.paper)
        .onAppear {
            loadInitialState()
        }
    }

    // MARK: - Header & Footer

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text(sheetTitle)
                    .font(RuneType.display(24))
                    .tracking(-0.35)
                    .foregroundStyle(RuneColors.ink)

                Text(
                    isEditing
                        ? "Update this server’s command, endpoint, environment variables, or target AI apps."
                        : "Configure a local stdio or remote HTTP/SSE MCP server and install it into your AI apps."
                )
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink3)
                .fixedSize(horizontal: false, vertical: true)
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
        .padding(.horizontal, 24)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Text(
                selectedHarnesses.isEmpty
                    ? "Select at least one AI app"
                    : "Writes safely with one-time .bak-rune backups"
            )
            .font(RuneType.caption)
            .foregroundStyle(selectedHarnesses.isEmpty ? RuneColors.statusLimited : RuneColors.ink4)

            Spacer()

            Button("Cancel") {
                dismiss()
            }
            .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 15))
            .keyboardShortcut(.cancelAction)

            Button(isEditing ? "Save Changes" : "Add Server") {
                commit()
            }
            .buttonStyle(RuneCTAButtonStyle(height: 34, horizontalPadding: 16))
            .keyboardShortcut(.defaultAction)
            .disabled(!canSave)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 14)
        .background(RuneColors.rail.opacity(0.6))
    }

    // MARK: - 1-Click Rune MCP Preset

    private var runePresetCard: some View {
        HStack(spacing: 12) {
            RuneMarkIcon(size: 16)
                .foregroundStyle(RuneColors.ink)
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(RuneColors.raised)
                        .overlay(
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(RuneColors.line, lineWidth: 1)
                        )
                )

            VStack(alignment: .leading, spacing: 2) {
                Text("Add Rune MCP Server")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)
                Text("Gives Claude, Cursor, Codex, and Gemini direct access to your prompts, skills, and profiles.")
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 8)

            Button("Fill Preset") {
                applyRunePreset()
            }
            .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 12))
            .help("Pre-fill Rune’s bundled rune-cli mcp server configuration")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(RuneColors.whisperSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(RuneColors.line, lineWidth: 1)
                )
        )
    }

    // MARK: - Form Fields

    private var serverNameField: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Server Name")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(RuneColors.ink)

            TextField(
                "",
                text: $serverName,
                prompt: Text("e.g. github, postgres, playwright, rune").foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(RuneType.mono)
            .foregroundStyle(RuneColors.ink)
            .padding(.horizontal, 12)
            .frame(height: 38)
            .background(fieldWell)
        }
    }

    private var transportPicker: some View {
        HStack(spacing: 2) {
            ForEach(TransportTab.allCases) { tab in
                let isSelected = transportTab == tab
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        transportTab = tab
                    }
                } label: {
                    Text(tab.rawValue)
                        .font(.system(size: 13, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                        .frame(maxWidth: .infinity)
                        .frame(height: 30)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(RuneColors.segmentedThumb)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                                            .strokeBorder(RuneColors.line, lineWidth: 0.75)
                                    )
                                    .shadow(color: .black.opacity(0.05), radius: 1.5, x: 0, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: 9.5, style: .continuous)
                .fill(RuneColors.segmentedTrack)
        )
    }

    private var stdioFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Command")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                TextField(
                    "",
                    text: $command,
                    prompt: Text("e.g. npx, uvx, or /Applications/Rune.app/Contents/MacOS/rune-cli").foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(RuneType.mono)
                .foregroundStyle(RuneColors.ink)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(fieldWell)
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Arguments")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                TextField(
                    "",
                    text: $argsText,
                    prompt: Text(#"-y @modelcontextprotocol/server-github (quote paths with spaces)"#).foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(RuneType.mono)
                .foregroundStyle(RuneColors.ink)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(fieldWell)

                if !parsedArgs.isEmpty {
                    RuneFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                        ForEach(Array(parsedArgs.enumerated()), id: \.offset) { _, arg in
                            Text(arg)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(RuneColors.ink3)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2.5)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(RuneColors.wash)
                                )
                        }
                    }
                    .padding(.top, 2)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("Working Directory (Optional)")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                TextField(
                    "",
                    text: $cwd,
                    prompt: Text("Leave empty to use default working directory").foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(RuneType.mono)
                .foregroundStyle(RuneColors.ink)
                .padding(.horizontal, 12)
                .frame(height: 36)
                .background(fieldWell)
            }
        }
    }

    private var remoteFields: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 5) {
                Text("Endpoint URL")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                TextField(
                    "",
                    text: $urlString,
                    prompt: Text("https://mcp.example.com/mcp").foregroundStyle(RuneColors.ink4)
                )
                .textFieldStyle(.plain)
                .font(RuneType.mono)
                .foregroundStyle(RuneColors.ink)
                .padding(.horizontal, 12)
                .frame(height: 38)
                .background(fieldWell)

                if !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !isValidRemoteURL {
                    Text("Enter a valid http:// or https:// endpoint URL.")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.statusLimited)
                }
            }

            HStack(spacing: 12) {
                Text("Transport protocol")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(RuneColors.ink)

                Spacer()

                Picker("Protocol", selection: $remoteKind) {
                    Text("Streamable HTTP").tag(MCPTransportKind.http)
                    Text("SSE").tag(MCPTransportKind.sse)
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 220)
            }
        }
    }

    // MARK: - Environment Variables & Headers

    private var envVariablesEditor: some View {
        keyValueListEditor(
            title: "Environment Variables",
            subtitle: "Stored only in your local harness configs — never uploaded or exported.",
            addButtonLabel: "Add Variable",
            keyPlaceholder: "GITHUB_TOKEN",
            valuePlaceholder: "Value",
            drafts: $envDrafts
        )
    }

    private var headersEditor: some View {
        keyValueListEditor(
            title: "HTTP Headers",
            subtitle: "Optional headers such as Authorization.",
            addButtonLabel: "Add Header",
            keyPlaceholder: "Authorization",
            valuePlaceholder: "Bearer …",
            drafts: $headerDrafts
        )
    }

    private func keyValueListEditor(
        title: String,
        subtitle: String,
        addButtonLabel: String,
        keyPlaceholder: String,
        valuePlaceholder: String,
        drafts: Binding<[KeyValueDraft]>
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(RuneColors.ink)
                    Text(subtitle)
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink3)
                }
                Spacer(minLength: 8)
                Button {
                    drafts.wrappedValue.append(KeyValueDraft(key: "", value: ""))
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .semibold))
                        Text(addButtonLabel)
                    }
                }
                .buttonStyle(RuneChipButtonStyle(height: 28, horizontalPadding: 10))
            }

            if !drafts.wrappedValue.isEmpty {
                VStack(spacing: 8) {
                    ForEach(drafts) { $entry in
                        let isSecret = SecretScrubber.isSecretKey(entry.key)
                        HStack(spacing: 8) {
                            TextField("", text: $entry.key, prompt: Text(keyPlaceholder).foregroundStyle(RuneColors.ink4))
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5, design: .monospaced))
                                .foregroundStyle(RuneColors.ink)
                                .padding(.horizontal, 10)
                                .frame(width: 170, height: 34)
                                .background(fieldWell)

                            Group {
                                if isSecret && !entry.isRevealed {
                                    SecureField("", text: $entry.value, prompt: Text(valuePlaceholder).foregroundStyle(RuneColors.ink4))
                                } else {
                                    TextField("", text: $entry.value, prompt: Text(valuePlaceholder).foregroundStyle(RuneColors.ink4))
                                }
                            }
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, design: .monospaced))
                            .foregroundStyle(RuneColors.ink)
                            .padding(.horizontal, 10)
                            .frame(maxWidth: .infinity)
                            .frame(height: 34)
                            .background(fieldWell)

                            if isSecret {
                                Button {
                                    entry.isRevealed.toggle()
                                } label: {
                                    Image(systemName: entry.isRevealed ? "eye.slash" : "eye")
                                        .font(.system(size: 11))
                                }
                                .buttonStyle(RuneGhostIconButtonStyle(size: 26))
                                .help(entry.isRevealed ? "Mask value" : "Show value")
                            }

                            Button {
                                drafts.wrappedValue.removeAll { $0.id == entry.id }
                            } label: {
                                Image(systemName: "minus.circle")
                                    .font(.system(size: 12.5))
                            }
                            .buttonStyle(RuneGhostIconButtonStyle(size: 26))
                            .help("Remove row")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Target Harness Checkboxes

    private var harnessSelector: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Install into AI Apps")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(RuneColors.ink)

            VStack(spacing: 0) {
                ForEach(Array(MCPHarness.allCases.enumerated()), id: \.element) { index, harness in
                    let isSelected = selectedHarnesses.contains(harness)
                    Button {
                        if isSelected {
                            selectedHarnesses.remove(harness)
                        } else {
                            selectedHarnesses.insert(harness)
                        }
                    } label: {
                        HStack(spacing: 11) {
                            Image(systemName: isSelected ? "checkmark.square.fill" : "square")
                                .font(.system(size: 15))
                                .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink4)

                            MCPHarnessIconView(harness: harness, size: 15, isActive: isSelected)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(harness.displayName)
                                    .font(.system(size: 13.5, weight: isSelected ? .medium : .regular))
                                    .foregroundStyle(RuneColors.ink)
                                Text(harness.displayConfigPath)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(RuneColors.ink4)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    if index + 1 < MCPHarness.allCases.count {
                        Rectangle().fill(RuneColors.line).frame(height: 1)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(RuneColors.whisperSurface)
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .strokeBorder(RuneColors.line, lineWidth: 1)
                    )
            )
        }
    }

    private var fieldWell: some View {
        RoundedRectangle(cornerRadius: 9, style: .continuous)
            .fill(RuneColors.whisperSurface)
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(RuneColors.line, lineWidth: 1)
            )
    }

    // MARK: - State Loading & Save

    private func loadInitialState() {
        if let editingName = editingServerName {
            serverName = editingName
            if let def = model.readRawMCPDefinition(name: editingName) {
                populate(from: def)
            }
            if let record = model.mcpServers.first(where: { $0.name == editingName }) {
                let enabled = Set(record.enabledHarnesses)
                initialEnabledHarnesses = enabled
                selectedHarnesses = enabled.isEmpty ? Set(record.configuredHarnesses) : enabled
            }
            if selectedHarnesses.isEmpty {
                selectedHarnesses = defaultSelectedHarnesses()
            }
        } else if presetRuneMCP {
            applyRunePreset()
        } else {
            selectedHarnesses = defaultSelectedHarnesses()
        }
    }

    private func defaultSelectedHarnesses() -> Set<MCPHarness> {
        let detected = model.detectedMCPHarnesses
        return Set(detected.isEmpty ? [.claudeCode, .claudeDesktop] : detected)
    }

    private func applyRunePreset() {
        let preset = model.runeMCPServerPresetDefinition()
        populate(from: preset)
        if selectedHarnesses.isEmpty {
            selectedHarnesses = defaultSelectedHarnesses()
        }
    }

    private func populate(from def: MCPServerDefinition) {
        serverName = def.name
        switch def.transport {
        case .stdio, .unknown:
            transportTab = .stdio
            command = def.command ?? ""
            argsText = Self.joinShellArguments(def.args)
            cwd = def.cwd ?? ""
            urlString = ""
        case .http, .sse:
            transportTab = .remote
            remoteKind = def.transport
            urlString = def.url ?? ""
            command = ""
            argsText = ""
            cwd = ""
        }
        envDrafts = def.env.keys.sorted().map { key in
            KeyValueDraft(key: key, value: def.env[key] ?? "")
        }
        headerDrafts = def.headers.keys.sorted().map { key in
            KeyValueDraft(key: key, value: def.headers[key] ?? "")
        }
    }

    private func commit() {
        guard canSave else { return }

        var env: [String: String] = [:]
        for item in envDrafts {
            let k = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !k.isEmpty else { continue }
            env[k] = item.value
        }

        var headers: [String: String] = [:]
        if transportTab == .remote {
            for item in headerDrafts {
                let k = item.key.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !k.isEmpty else { continue }
                headers[k] = item.value
            }
        }

        let cleanName = serverName.trimmingCharacters(in: .whitespacesAndNewlines)
        let definition: MCPServerDefinition
        switch transportTab {
        case .stdio:
            let trimmedCwd = cwd.trimmingCharacters(in: .whitespacesAndNewlines)
            definition = MCPServerDefinition(
                name: cleanName,
                transport: .stdio,
                command: command.trimmingCharacters(in: .whitespacesAndNewlines),
                args: parsedArgs,
                url: nil,
                env: env,
                headers: [:],
                cwd: trimmedCwd.isEmpty ? nil : trimmedCwd
            )
        case .remote:
            definition = MCPServerDefinition(
                name: cleanName,
                transport: remoteKind,
                command: nil,
                args: [],
                url: urlString.trimmingCharacters(in: .whitespacesAndNewlines),
                env: env,
                headers: headers,
                cwd: nil
            )
        }

        let saved = model.saveMCPServerDefinition(
            definition,
            into: selectedHarnesses,
            previousName: editingServerName,
            previousEnabledHarnesses: initialEnabledHarnesses
        )
        if saved {
            dismiss()
        }
    }

    // MARK: - Quote-Aware Argument Helpers

    static func splitShellArguments(_ input: String) -> [String] {
        var args: [String] = []
        var current = ""
        var inDoubleQuotes = false
        var inSingleQuotes = false
        var escaped = false
        var hasToken = false

        for ch in input {
            if escaped {
                current.append(ch)
                escaped = false
                hasToken = true
            } else if inSingleQuotes {
                if ch == "'" {
                    inSingleQuotes = false
                } else {
                    current.append(ch)
                }
                hasToken = true
            } else if inDoubleQuotes {
                if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inDoubleQuotes = false
                } else {
                    current.append(ch)
                }
                hasToken = true
            } else {
                if ch == "\\" {
                    escaped = true
                    hasToken = true
                } else if ch == "\"" {
                    inDoubleQuotes = true
                    hasToken = true
                } else if ch == "'" {
                    inSingleQuotes = true
                    hasToken = true
                } else if ch.isWhitespace {
                    if hasToken {
                        args.append(current)
                        current = ""
                        hasToken = false
                    }
                } else {
                    current.append(ch)
                    hasToken = true
                }
            }
        }
        if hasToken {
            args.append(current)
        }
        return args
    }

    static func joinShellArguments(_ args: [String]) -> String {
        args.map { arg in
            if arg.isEmpty || arg.contains(where: { $0.isWhitespace || $0 == "\"" || $0 == "'" || $0 == "\\" }) {
                let escaped = arg
                    .replacingOccurrences(of: "\\", with: "\\\\")
                    .replacingOccurrences(of: "\"", with: "\\\"")
                return "\"\(escaped)\""
            }
            return arg
        }.joined(separator: " ")
    }
}
