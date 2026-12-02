import SwiftUI
import RuneCore

/// Reusable review & opt-in import view for `.runepack` v2 Setup Bundles.
/// Designed to mount cleanly inside `BulkIngestSheet` or present standalone via `onOpenURL`.
struct SetupBundleImportView: View {
    let bundle: RunePackBundle
    let initialPlan: SetupBundleImportPlan?
    var installMCPHandler: ((MCPImportSelection) throws -> Void)?
    var onCancel: (() -> Void)?
    var onComplete: (() -> Void)?

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var plan: SetupBundleImportPlan?
    @State private var skillDecisions: [String: SkillImportDecision] = [:]
    @State private var promptCandidates: [IngestCandidate] = []
    @State private var profileName: String = ""
    @State private var applyProfileNow: Bool = false
    @State private var mcpItems: [MCPImportItem] = []
    @State private var isPromptsExpanded: Bool = false
    @State private var revealedEnvInputIDs: Set<String> = []
    @State private var loadedBundleFingerprint: String = ""

    init(
        bundle: RunePackBundle,
        initialPlan: SetupBundleImportPlan? = nil,
        installMCPHandler: ((MCPImportSelection) throws -> Void)? = nil,
        onCancel: (() -> Void)? = nil,
        onComplete: (() -> Void)? = nil
    ) {
        self.bundle = bundle
        self.initialPlan = initialPlan
        self.installMCPHandler = installMCPHandler
        self.onCancel = onCancel
        self.onComplete = onComplete
    }

    // MARK: - Derived State

    private var bundleFingerprint: String {
        "\(bundle.version)|\(bundle.name)|\(bundle.createdAt.timeIntervalSince1970)|\(bundle.skills.count)|\(bundle.prompts.count)|\(bundle.mcpServers.count)"
    }

    private var resolvedPlan: SetupBundleImportPlan {
        if let plan {
            return plan
        }
        if let initialPlan {
            return initialPlan
        }
        return SetupBundleBuilder.planImport(
            for: bundle,
            existingSkills: model.skills,
            existingProfiles: model.profiles
        )
    }

    private var skillsToInstallCount: Int {
        resolvedPlan.skills.filter { item in
            guard !item.isBlocked else { return false }
            let decision = decision(for: item)
            return decision == .installNew || decision == .installAlongside
        }.count
    }

    private var skillsToReuseCount: Int {
        resolvedPlan.skills.filter { item in
            guard !item.isBlocked else { return false }
            return decision(for: item) == .reuseExisting
        }.count
    }

    private var selectedPromptCount: Int {
        promptCandidates.filter(\.isIncluded).count
    }

    private var selectedMCPItems: [MCPImportItem] {
        mcpItems.filter(\.isSelected)
    }

    private var hasAnyImportAction: Bool {
        resolvedPlan.profilePreview != nil
            || skillsToInstallCount > 0
            || selectedPromptCount > 0
            || !selectedMCPItems.isEmpty
    }

    private var footerSummary: String {
        var parts: [String] = []
        if resolvedPlan.profilePreview != nil {
            parts.append(applyProfileNow ? "Save & apply profile" : "Save profile")
        }
        if skillsToInstallCount > 0 {
            parts.append("Install \(skillsToInstallCount) \(skillsToInstallCount == 1 ? "skill" : "skills")")
        }
        if skillsToReuseCount > 0 {
            parts.append("Reuse \(skillsToReuseCount)")
        }
        if selectedPromptCount > 0 {
            parts.append("\(selectedPromptCount) \(selectedPromptCount == 1 ? "prompt" : "prompts")")
        }
        if !selectedMCPItems.isEmpty {
            parts.append("\(selectedMCPItems.count) \(selectedMCPItems.count == 1 ? "MCP" : "MCPs")")
        }
        return parts.isEmpty ? "Nothing selected to import" : parts.joined(separator: " · ")
    }

    // MARK: - Body

    var body: some View {
        let currentPlan = resolvedPlan

        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    bundleHeaderCard(plan: currentPlan)

                    if let error = model.errorBannerMessage {
                        InlineErrorBanner(message: error) { model.errorBannerMessage = nil }
                    }

                    if let preview = currentPlan.profilePreview {
                        profileSection(preview: preview, plan: currentPlan)
                    }

                    if !currentPlan.skills.isEmpty {
                        skillsSection(plan: currentPlan)
                    }

                    if !promptCandidates.isEmpty {
                        promptsSection
                    }

                    if !mcpItems.isEmpty {
                        mcpTemplatesSection
                    }
                }
                .padding(.horizontal, 26)
                .padding(.vertical, 22)
            }
            .hideScrollEdgeEffectOnTahoe()

            Rectangle().fill(RuneColors.line).frame(height: 1)
            footer(plan: currentPlan)
        }
        .background(RuneColors.paper)
        .onAppear {
            syncPlanIfNeeded(force: false)
        }
        .onChange(of: bundleFingerprint) { _, _ in
            syncPlanIfNeeded(force: true)
        }
    }

    // MARK: - Bundle Header Card

    private func bundleHeaderCard(plan: SetupBundleImportPlan) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "shippingbox")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                    .frame(width: 38, height: 38)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(RuneColors.washStrong)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(bundle.name)
                            .font(RuneType.display(23))
                            .tracking(-0.35)
                            .foregroundStyle(RuneColors.ink)
                            .lineLimit(1)

                        Text("Setup Bundle v\(bundle.version)")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(RuneColors.ink2)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(RuneColors.wash)
                            )
                    }

                    if let author = bundle.author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
                        Text("Shared by \(author)")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink3)
                    }

                    if !bundle.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(bundle.description)
                            .font(RuneType.rowMeta)
                            .foregroundStyle(RuneColors.ink2)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 2)
                    }
                }

                Spacer(minLength: 8)
            }

            RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
                if plan.profilePreview != nil {
                    summaryPill(icon: "slider.horizontal.3", text: "Skill Profile")
                }
                if !plan.skills.isEmpty {
                    summaryPill(icon: "bolt", text: "\(plan.skills.count) \(plan.skills.count == 1 ? "skill" : "skills")")
                }
                if !promptCandidates.isEmpty {
                    summaryPill(icon: "doc.text", text: "\(promptCandidates.count) \(promptCandidates.count == 1 ? "prompt" : "prompts")")
                }
                if !mcpItems.isEmpty {
                    summaryPill(icon: "server.rack", text: "\(mcpItems.count) MCP \(mcpItems.count == 1 ? "template" : "templates")")
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(shape.fill(RuneColors.whisperSurface))
        .overlay(shape.strokeBorder(RuneColors.hairline, lineWidth: 1))
    }

    private func summaryPill(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(RuneColors.ink3)
            Text(text)
                .font(.system(size: 11.5, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(RuneColors.ink2)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(
            Capsule(style: .continuous)
                .fill(RuneColors.raised)
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(RuneColors.hairline, lineWidth: 1)
        )
    }

    // MARK: - Profile Section

    private func profileSection(preview: ProfileImportPreview, plan: SetupBundleImportPlan) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let onCount = preview.modes.values.filter { $0 == .on }.count
        let limitedCount = preview.modes.values.filter { $0 == .nameOnly || $0 == .userInvocableOnly }.count
        let loadBand = ContextLoadBand.forTotalTokens(plan.estimatedProfileTokens)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Profile")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)

                Spacer()

                HStack(spacing: 5) {
                    ContextLoadMeter(band: loadBand, compact: true)
                    Text("~\(plan.estimatedProfileTokens) tok")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink3)
                }
            }

            VStack(alignment: .leading, spacing: 12) {
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text("Profile name")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(RuneColors.ink3)

                        if preview.hasNameConflict {
                            Text("Renamed to avoid conflict with “\(preview.originalName)”")
                                .font(.system(size: 11))
                                .foregroundStyle(RuneColors.statusLimited)
                        }
                    }

                    TextField("", text: $profileName, prompt: Text(preview.suggestedName).foregroundStyle(RuneColors.ink4))
                        .textFieldStyle(.plain)
                        .font(.system(size: 13.5, weight: .medium))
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

                HStack(spacing: 8) {
                    Text("\(onCount) On")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.statusOn)
                    Text("·")
                        .foregroundStyle(RuneColors.ink4)
                    Text("\(limitedCount) Limited")
                        .font(.system(size: 11.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.statusLimited)
                    Text("·")
                        .foregroundStyle(RuneColors.ink4)
                    Text("Unlisted: \(preview.defaultUnlistedMode.label)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(RuneColors.ink3)
                }

                Rectangle().fill(RuneColors.hairline).frame(height: 1)

                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                        applyProfileNow.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Apply profile immediately after import")
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(RuneColors.ink)
                            Text("Updates your Claude Code skill modes right away (with one-click Undo).")
                                .font(.system(size: 11.5))
                                .foregroundStyle(RuneColors.ink3)
                        }
                        Spacer(minLength: 8)
                        RuneMiniSwitch(isOn: applyProfileNow)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(14)
            .clipShape(shape)
            .runeRaised(shape)
        }
    }

    // MARK: - Skills Section

    private func skillsSection(plan: SetupBundleImportPlan) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Bundled Skills")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)

                Text("\(plan.skills.count)")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)

                Spacer()

                if plan.conflictSkillCount > 0 {
                    Text("\(plan.conflictSkillCount) \(plan.conflictSkillCount == 1 ? "conflict" : "conflicts") · safe default")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(RuneColors.statusLimited)
                }
            }

            if plan.hasScriptWarnings {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(RuneColors.statusLimited)
                    Text("This bundle contains \(plan.totalScriptFilesCount) executable \(plan.totalScriptFilesCount == 1 ? "script" : "scripts"). Inspect scripts before enabling those skills.")
                        .font(.system(size: 12))
                        .foregroundStyle(RuneColors.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(RuneColors.statusLimited.opacity(0.11))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(RuneColors.statusLimited.opacity(0.26), lineWidth: 1)
                )
            }

            VStack(spacing: 0) {
                ForEach(Array(plan.skills.enumerated()), id: \.element.id) { index, item in
                    if index > 0 {
                        Rectangle().fill(RuneColors.hairline).frame(height: 1).padding(.leading, 14)
                    }
                    skillImportRow(item)
                }
            }
            .clipShape(shape)
            .runeRaised(shape)
        }
    }

    private func skillImportRow(_ item: SkillImportItem) -> some View {
        let currentDecision = decision(for: item)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(item.entry.name.isEmpty ? item.sanitizedSlug : item.entry.name)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(RuneColors.ink)
                            .lineLimit(1)

                        skillStatusBadge(for: item)

                        if let mode = item.profileMode {
                            Text(mode.label)
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(RuneColors.ink2)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(RuneColors.wash))
                        }
                    }

                    if let safetyError = item.safetyError {
                        Text(safetyError)
                            .font(.system(size: 11.5))
                            .foregroundStyle(RuneColors.statusLimited)
                            .fixedSize(horizontal: false, vertical: true)
                    } else if !item.entry.description.isEmpty {
                        Text(item.entry.description)
                            .font(.system(size: 12))
                            .foregroundStyle(RuneColors.ink3)
                            .lineLimit(2)
                    }

                    if item.hasScripts {
                        HStack(spacing: 5) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 10))
                            Text("Scripts: \(item.scriptFiles.joined(separator: ", "))")
                                .font(.system(size: 11, design: .monospaced))
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        .foregroundStyle(RuneColors.statusLimited)
                        .padding(.top, 1)
                    }
                }

                Spacer(minLength: 10)

                if item.isBlocked {
                    Text("Blocked")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink3)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule().fill(RuneColors.wash))
                } else {
                    Menu {
                        ForEach(item.availableDecisions) { option in
                            Button {
                                skillDecisions[item.id] = option
                            } label: {
                                if currentDecision == option {
                                    Label(option.displayLabel, systemImage: "checkmark")
                                } else {
                                    Text(option.displayLabel)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Text(currentDecision.displayLabel)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(currentDecision == .skip ? RuneColors.ink3 : RuneColors.ink)
                            Image(systemName: "chevron.down")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(RuneColors.ink3)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .runeRaised(Capsule(style: .continuous))
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .opacity(currentDecision == .skip ? 0.6 : 1)
    }

    @ViewBuilder
    private func skillStatusBadge(for item: SkillImportItem) -> some View {
        if item.isBlocked {
            badgePill(text: "Unsafe", tint: RuneColors.statusLimited)
        } else {
            switch item.status {
            case .newInstall:
                badgePill(text: "New", tint: RuneColors.statusOn)
            case .alreadyInstalledIdentical:
                badgePill(text: "Identical", tint: RuneColors.ink3)
            case .alreadyInstalledConflict:
                badgePill(text: "Conflict", tint: RuneColors.statusLimited)
            }
        }
    }

    private func badgePill(text: String, tint: Color) -> some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(tint.opacity(0.13))
            )
    }

    // MARK: - Companion Prompts Section

    private var promptsSection: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Companion Prompts")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)

                Text("\(selectedPromptCount) of \(promptCandidates.count) selected")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)

                Spacer()

                Button(selectedPromptCount == promptCandidates.count ? "Deselect all" : "Select all") {
                    let selectAll = selectedPromptCount < promptCandidates.count
                    for idx in promptCandidates.indices {
                        promptCandidates[idx].isIncluded = selectAll
                    }
                }
                .buttonStyle(RuneQuietButtonStyle(horizontalPadding: 9, verticalPadding: 4, fontSize: 11.5))
            }

            VStack(spacing: 0) {
                Button {
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.16)) {
                        isPromptsExpanded.toggle()
                    }
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "doc.text")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RuneColors.ink2)
                        Text("\(selectedPromptCount) companion \(selectedPromptCount == 1 ? "prompt" : "prompts") will be added to your vault")
                            .font(.system(size: 13, weight: .medium))
                            .monospacedDigit()
                            .foregroundStyle(RuneColors.ink)
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(RuneColors.ink3)
                            .rotationEffect(.degrees(isPromptsExpanded ? 90 : 0))
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if isPromptsExpanded {
                    Rectangle().fill(RuneColors.hairline).frame(height: 1)

                    VStack(spacing: 0) {
                        ForEach(Array(promptCandidates.enumerated()), id: \.element.id) { index, candidate in
                            if index > 0 {
                                Rectangle().fill(RuneColors.hairline).frame(height: 1).padding(.leading, 40)
                            }
                            Button {
                                promptCandidates[index].isIncluded.toggle()
                            } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: candidate.isIncluded ? "checkmark.square.fill" : "square")
                                        .font(.system(size: 13.5, weight: .medium))
                                        .foregroundStyle(candidate.isIncluded ? RuneColors.ink : RuneColors.ink4)
                                        .frame(width: 16)

                                    VStack(alignment: .leading, spacing: 1.5) {
                                        Text(candidate.title)
                                            .font(.system(size: 12.5, weight: .medium))
                                            .foregroundStyle(RuneColors.ink)
                                            .lineLimit(1)

                                        if !candidate.folder.isEmpty {
                                            Text(candidate.folder)
                                                .font(.system(size: 11))
                                                .foregroundStyle(RuneColors.ink3)
                                                .lineLimit(1)
                                        }
                                    }

                                    Spacer()

                                    if candidate.variableCount > 0 {
                                        Text("\(candidate.variableCount)v")
                                            .font(.system(size: 11, design: .monospaced))
                                            .monospacedDigit()
                                            .foregroundStyle(RuneColors.ink3)
                                    }
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8.5)
                                .opacity(candidate.isIncluded ? 1 : 0.52)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .clipShape(shape)
            .runeRaised(shape)
        }
    }

    // MARK: - Opt-In MCP Templates Section

    private var mcpTemplatesSection: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("MCP Server Templates")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)

                Text("\(selectedMCPItems.count) of \(mcpItems.count) opted in")
                    .font(.system(size: 12))
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink3)

                Spacer()
            }

            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "lock.shield")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(RuneColors.statusOn)
                    .padding(.top, 1)

                Text("Unchecked by default for security. Opt in only to MCP servers you trust; any credentials entered below are written directly to your local AI tool configs and never saved into your Rune vault.")
                    .font(.system(size: 12))
                    .foregroundStyle(RuneColors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(RuneColors.whisperSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(RuneColors.hairline, lineWidth: 1)
            )

            VStack(spacing: 0) {
                ForEach(Array(mcpItems.indices), id: \.self) { index in
                    if index > 0 {
                        Rectangle().fill(RuneColors.hairline).frame(height: 1)
                    }
                    mcpImportRow(index: index)
                }
            }
            .clipShape(shape)
            .runeRaised(shape)
        }
    }

    private func mcpImportRow(index: Int) -> some View {
        let item = mcpItems[index]

        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.14)) {
                    mcpItems[index].isSelected.toggle()
                }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: item.isSelected ? "checkmark.square.fill" : "square")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(item.isSelected ? RuneColors.ink : RuneColors.ink4)
                        .frame(width: 18)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.entry.name)
                                .font(.system(size: 13.5, weight: .semibold))
                                .foregroundStyle(RuneColors.ink)

                            Text(item.entry.transport.displayLabel)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(RuneColors.ink2)
                                .padding(.horizontal, 6.5)
                                .padding(.vertical, 2)
                                .background(Capsule().fill(RuneColors.wash))

                            if !item.requiredEnvKeys.isEmpty {
                                Text("\(item.requiredEnvKeys.count) env \(item.requiredEnvKeys.count == 1 ? "var" : "vars")")
                                    .font(.system(size: 11))
                                    .monospacedDigit()
                                    .foregroundStyle(RuneColors.ink3)
                            }
                        }

                        if let detail = mcpCommandSummary(for: item.entry) {
                            Text(detail)
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(RuneColors.ink3)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }

                    Spacer(minLength: 8)

                    Text(item.isSelected ? "Will install" : "Opt in")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(item.isSelected ? RuneColors.statusOn : RuneColors.ink3)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if item.isSelected {
                VStack(alignment: .leading, spacing: 10) {
                    // Target harnesses picker
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Install into")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(RuneColors.ink3)

                        RuneFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
                            ForEach(MCPHarness.allCases) { harness in
                                let isChosen = mcpItems[index].targetHarnesses.contains(harness)
                                Button {
                                    toggleHarness(harness, at: index)
                                } label: {
                                    Text(harness.displayName)
                                        .font(.system(size: 11.5, weight: isChosen ? .medium : .regular))
                                }
                                .buttonStyle(RuneChipButtonStyle(isSelected: isChosen, height: 26, horizontalPadding: 9))
                            }
                        }
                    }

                    // Local env value inputs for `${VAR}` placeholders
                    if !item.requiredEnvKeys.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Local environment variables (stored only in harness config)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(RuneColors.ink3)

                            ForEach(item.requiredEnvKeys, id: \.self) { envKey in
                                envInputRow(serverIndex: index, envKey: envKey)
                            }
                        }
                    }
                }
                .padding(.leading, 28)
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func envInputRow(serverIndex: Int, envKey: String) -> some View {
        let fieldID = "\(mcpItems[serverIndex].id)::\(envKey)"
        let isSecret = SecretScrubber.isSecretKey(envKey)
        let isRevealed = revealedEnvInputIDs.contains(fieldID)
        let placeholder = mcpItems[serverIndex].entry.envPlaceholders[envKey] ?? SecretScrubber.placeholder(forKey: envKey)
        let valueBinding = Binding<String>(
            get: { mcpItems[serverIndex].envValues[envKey] ?? "" },
            set: { mcpItems[serverIndex].envValues[envKey] = $0 }
        )

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(envKey)
                    .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(RuneColors.ink)

                if isSecret {
                    Text("Secret")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(RuneColors.statusLimited)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(Capsule().fill(RuneColors.statusLimited.opacity(0.12)))
                }

                Spacer()

                Text(placeholder)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(RuneColors.ink4)
            }

            HStack(spacing: 6) {
                Group {
                    if isSecret && !isRevealed {
                        SecureField("", text: valueBinding, prompt: Text("Enter local value for \(envKey)").foregroundStyle(RuneColors.ink4))
                    } else {
                        TextField("", text: valueBinding, prompt: Text("Enter local value for \(envKey)").foregroundStyle(RuneColors.ink4))
                    }
                }
                .textFieldStyle(.plain)
                .font(.system(size: 12.5, design: .monospaced))
                .foregroundStyle(RuneColors.ink)

                if isSecret {
                    Button {
                        if isRevealed {
                            revealedEnvInputIDs.remove(fieldID)
                        } else {
                            revealedEnvInputIDs.insert(fieldID)
                        }
                    } label: {
                        Image(systemName: isRevealed ? "eye.slash" : "eye")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(RuneColors.ink3)
                    }
                    .buttonStyle(.plain)
                    .help(isRevealed ? "Hide value" : "Reveal value")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6.5)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(RuneColors.whisperSurface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(RuneColors.hairline, lineWidth: 1)
            )
        }
    }

    // MARK: - Footer

    private func footer(plan: SetupBundleImportPlan) -> some View {
        HStack(spacing: 10) {
            Text(footerSummary)
                .font(RuneType.caption)
                .monospacedDigit()
                .foregroundStyle(RuneColors.ink3)
                .lineLimit(1)

            Spacer(minLength: 8)

            Button("Cancel") {
                if let onCancel {
                    onCancel()
                } else {
                    dismiss()
                }
            }
            .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 15))
            .keyboardShortcut(.cancelAction)

            Button("Import Setup") {
                commitImport(plan: plan)
            }
            .buttonStyle(RuneCTAButtonStyle(height: 34, horizontalPadding: 16))
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(!hasAnyImportAction)
        }
        .padding(.horizontal, 26)
        .frame(height: 60)
    }

    // MARK: - Helpers & Actions

    private func syncPlanIfNeeded(force: Bool) {
        guard force || loadedBundleFingerprint != bundleFingerprint else { return }
        loadedBundleFingerprint = bundleFingerprint
        let computed: SetupBundleImportPlan
        if !force, let initialPlan, initialPlan.bundle == bundle {
            computed = initialPlan
        } else {
            computed = SetupBundleBuilder.planImport(
                for: bundle,
                existingSkills: model.skills,
                existingProfiles: model.profiles
            )
        }
        plan = computed
        skillDecisions = computed.defaultSkillDecisions
        promptCandidates = computed.promptCandidates
        profileName = computed.profilePreview?.suggestedName ?? bundle.name
        applyProfileNow = computed.profilePreview?.applyImmediately ?? false
        mcpItems = computed.mcpItems
        revealedEnvInputIDs = []
    }

    private func decision(for item: SkillImportItem) -> SkillImportDecision {
        if item.isBlocked { return .skip }
        return skillDecisions[item.id] ?? item.defaultDecision
    }

    private func toggleHarness(_ harness: MCPHarness, at index: Int) {
        guard mcpItems.indices.contains(index) else { return }
        if let existingIdx = mcpItems[index].targetHarnesses.firstIndex(of: harness) {
            if mcpItems[index].targetHarnesses.count > 1 {
                mcpItems[index].targetHarnesses.remove(at: existingIdx)
            }
        } else {
            mcpItems[index].targetHarnesses.append(harness)
            mcpItems[index].targetHarnesses.sort { lhs, rhs in
                (MCPHarness.allCases.firstIndex(of: lhs) ?? 0) < (MCPHarness.allCases.firstIndex(of: rhs) ?? 0)
            }
        }
    }

    private func mcpCommandSummary(for entry: RunePackBundle.MCPServerEntry) -> String? {
        if let command = entry.command?.trimmingCharacters(in: .whitespacesAndNewlines), !command.isEmpty {
            return ([command] + entry.args).joined(separator: " ")
        }
        if let url = entry.url?.trimmingCharacters(in: .whitespacesAndNewlines), !url.isEmpty {
            return url
        }
        return nil
    }

    private func commitImport(plan: SetupBundleImportPlan) {
        let selections = selectedMCPItems.map { $0.toSelection() }
        let ok = model.commitSetupBundleImport(
            plan: plan,
            skillDecisions: skillDecisions,
            promptCandidates: promptCandidates,
            mcpSelections: selections,
            profileName: profileName,
            applyProfileNow: applyProfileNow,
            installMCPHandler: installMCPHandler
        )
        if ok {
            if let onComplete {
                onComplete()
            } else {
                dismiss()
            }
        }
    }
}
