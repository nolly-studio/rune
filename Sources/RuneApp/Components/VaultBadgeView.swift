import SwiftUI
import AppKit
import RuneCore

// MARK: - Sync Status Dot

/// Quiet circular indicator for a mounted vault's current Git sync state.
struct VaultSyncDotView: View {
    let state: VaultSyncState
    var size: CGFloat = 7

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isPulsing = false

    private var errorTint: Color {
        RuneColors.adaptive(
            light: NSColor(srgbRed: 0.76, green: 0.25, blue: 0.22, alpha: 1),
            dark: NSColor(srgbRed: 0.91, green: 0.46, blue: 0.43, alpha: 1)
        )
    }

    var body: some View {
        Group {
            switch state {
            case .upToDate:
                Circle()
                    .fill(RuneColors.statusOn)
            case .syncing:
                Circle()
                    .fill(RuneColors.ink3)
                    .opacity(isPulsing ? 0.32 : 0.92)
                    .onAppear {
                        guard !reduceMotion else { return }
                        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) {
                            isPulsing = true
                        }
                    }
                    .onDisappear {
                        isPulsing = false
                    }
            case .dirtyLocal, .diverged:
                Circle()
                    .fill(RuneColors.statusLimited)
            case .missingOnDisk, .error:
                Circle()
                    .fill(errorTint)
            case .localOnly, .idle:
                Circle()
                    .strokeBorder(RuneColors.ink4, lineWidth: 1.25)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Vault Badge Pill

/// Calm, compact pill displaying a mounted vault's name alongside an optional read-only lock
/// and Git sync status dot. Reusable in library rows, PromptFocusView, QuickPickerView, and rail headers.
struct VaultBadgeView: View {
    let vaultName: String
    var accessMode: VaultAccessMode = .readOnly
    var syncState: VaultSyncState? = nil
    var showReadOnlyLock: Bool = true
    var showAccessLabel: Bool = false
    var compact: Bool = false

    init(
        vaultName: String,
        accessMode: VaultAccessMode = .readOnly,
        syncState: VaultSyncState? = nil,
        showReadOnlyLock: Bool = true,
        showAccessLabel: Bool = false,
        compact: Bool = false
    ) {
        self.vaultName = vaultName
        self.accessMode = accessMode
        self.syncState = syncState
        self.showReadOnlyLock = showReadOnlyLock
        self.showAccessLabel = showAccessLabel
        self.compact = compact
    }

    init(
        vault: MountedVault,
        syncState: VaultSyncState? = nil,
        showAccessLabel: Bool = false,
        compact: Bool = false
    ) {
        self.vaultName = vault.name
        self.accessMode = vault.accessMode
        self.syncState = syncState
        self.showReadOnlyLock = true
        self.showAccessLabel = showAccessLabel
        self.compact = compact
    }

    private var accessibilityText: String {
        var parts = [vaultName]
        if accessMode == .readOnly && showReadOnlyLock {
            parts.append("Read-only")
        }
        if let syncState {
            parts.append(syncState.displayLabel)
        }
        return parts.joined(separator: ", ")
    }

    var body: some View {
        HStack(spacing: compact ? 4 : 5) {
            if let syncState {
                VaultSyncDotView(state: syncState, size: compact ? 6 : 7)
            }

            Text(vaultName)
                .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                .foregroundStyle(RuneColors.ink2)
                .lineLimit(1)

            if accessMode == .readOnly && showReadOnlyLock {
                if showAccessLabel {
                    Text("·")
                        .font(.system(size: compact ? 11 : 12))
                        .foregroundStyle(RuneColors.ink4)
                    HStack(spacing: 3) {
                        Image(systemName: "lock")
                            .font(.system(size: compact ? 9.5 : 10, weight: .medium))
                        Text("Read-only")
                            .font(.system(size: compact ? 11 : 12))
                    }
                    .foregroundStyle(RuneColors.ink3)
                } else {
                    Image(systemName: "lock")
                        .font(.system(size: compact ? 9.5 : 10.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink3)
                        .accessibilityHidden(true)
                }
            }
        }
        .padding(.horizontal, compact ? 7 : 9)
        .frame(height: compact ? 21 : 25)
        .background(
            Capsule(style: .continuous)
                .fill(RuneColors.wash)
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(RuneColors.line, lineWidth: 1)
                )
        )
        .fixedSize()
        .help(syncState.map { "\(vaultName) · \(accessMode.displayLabel) · \($0.displayLabel)" } ?? "\(vaultName) · \(accessMode.displayLabel)")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }
}

// MARK: - Team Skills Discovery Panel

/// Reusable panel listing `SKILL.md` skills discovered under `<mountedVault>/skills/`
/// with script safety badges and one-click installation into `~/.agents/skills`.
struct TeamSkillsSectionView: View {
    @Environment(AppModel.self) private var model

    let candidates: [TeamSkillCandidate]
    var showVaultBadge: Bool = false
    var onInstall: ((TeamSkillCandidate, [AgentRuntime]) -> Void)? = nil

    @State private var pendingReviewCandidate: TeamSkillCandidate? = nil
    @State private var pendingReviewRuntimes: [AgentRuntime] = [.claude]

    init(
        candidates: [TeamSkillCandidate],
        showVaultBadge: Bool = false,
        onInstall: ((TeamSkillCandidate, [AgentRuntime]) -> Void)? = nil
    ) {
        self.candidates = candidates
        self.showVaultBadge = showVaultBadge
        self.onInstall = onInstall
    }

    var body: some View {
        if !candidates.isEmpty {
            let cardShape = RoundedRectangle(cornerRadius: 14, style: .continuous)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    RuneGroupLabel(text: "Team Skills", count: candidates.count)
                    Spacer()
                    Text("Discovered in skills/ · Install locally to enable")
                        .font(RuneType.caption)
                        .foregroundStyle(RuneColors.ink4)
                        .padding(.trailing, 4)
                        .padding(.bottom, 6)
                }

                VStack(spacing: 0) {
                    ForEach(Array(candidates.enumerated()), id: \.element.id) { index, candidate in
                        TeamSkillCandidateRow(
                            candidate: candidate,
                            showVaultBadge: showVaultBadge,
                            defaultRuntimes: defaultInstallRuntimes,
                            onRequestInstall: { runtimes in
                                requestInstall(candidate, runtimes: runtimes)
                            },
                            onRevealInFinder: {
                                model.revealInFinder(candidate.directoryURL)
                            }
                        )

                        if index < candidates.count - 1 {
                            Rectangle()
                                .fill(RuneColors.line)
                                .frame(height: 1)
                                .padding(.leading, 56)
                        }
                    }
                }
                .background(cardShape.fill(RuneColors.raised))
                .overlay(cardShape.strokeBorder(RuneColors.line, lineWidth: 1))
            }
            .sheet(item: $pendingReviewCandidate) { candidate in
                TeamSkillScriptReviewSheet(
                    candidate: candidate,
                    selectedRuntimes: pendingReviewRuntimes,
                    onRevealFolder: {
                        model.revealInFinder(candidate.directoryURL)
                    },
                    onConfirmInstall: { runtimes in
                        performInstall(candidate, runtimes: runtimes)
                        pendingReviewCandidate = nil
                    }
                )
            }
        }
    }

    private var defaultInstallRuntimes: [AgentRuntime] {
        let detected = AgentRuntime.allCases.filter {
            $0.isSetUp(in: model.skillStore.homeDirectory)
        }
        return detected.isEmpty ? [.claude] : detected
    }

    private func requestInstall(_ candidate: TeamSkillCandidate, runtimes: [AgentRuntime]) {
        if candidate.hasExecutableScripts {
            pendingReviewRuntimes = runtimes
            pendingReviewCandidate = candidate
        } else {
            performInstall(candidate, runtimes: runtimes)
        }
    }

    private func performInstall(_ candidate: TeamSkillCandidate, runtimes: [AgentRuntime]) {
        if let onInstall {
            onInstall(candidate, runtimes)
        } else {
            model.installTeamSkill(candidate, runtimes: runtimes)
        }
    }
}

private struct TeamSkillCandidateRow: View {
    let candidate: TeamSkillCandidate
    let showVaultBadge: Bool
    let defaultRuntimes: [AgentRuntime]
    let onRequestInstall: ([AgentRuntime]) -> Void
    let onRevealInFinder: () -> Void

    @State private var isHovered = false

    private var scriptSummary: String {
        let count = candidate.scriptFiles.count
        return count == 1 ? "1 script" : "\(count) scripts"
    }

    private var scriptTooltip: String {
        let paths = candidate.scriptFiles.map(\.relativePath).joined(separator: ", ")
        return "This team skill includes executable scripts (\(paths)). Review them before enabling."
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: candidate.hasExecutableScripts ? "terminal" : "bolt")
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(candidate.hasExecutableScripts ? RuneColors.statusLimited : RuneColors.ink3)
                .frame(width: RuneMetrics.tile, height: RuneMetrics.tile)
                .background(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(candidate.hasExecutableScripts ? RuneColors.statusLimited.opacity(0.14) : RuneColors.wash)
                )
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(candidate.name)
                        .font(RuneType.rowTitle)
                        .foregroundStyle(RuneColors.ink)
                        .lineLimit(1)

                    if showVaultBadge {
                        VaultBadgeView(vaultName: candidate.vaultName, compact: true)
                    }

                    if candidate.hasExecutableScripts {
                        HStack(spacing: 4) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 9.5))
                            Text(scriptSummary)
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(RuneColors.statusLimited)
                        .padding(.horizontal, 7)
                        .frame(height: 20)
                        .background(
                            Capsule(style: .continuous)
                                .fill(RuneColors.statusLimited.opacity(0.13))
                        )
                        .help(scriptTooltip)
                    }
                }

                if !candidate.description.isEmpty {
                    Text(candidate.description)
                        .font(RuneType.rowMeta)
                        .foregroundStyle(RuneColors.ink3)
                        .lineLimit(2)
                }

                HStack(spacing: 8) {
                    Text("skills/\(candidate.slug)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(RuneColors.ink4)
                        .lineLimit(1)

                    if !candidate.supportingFiles.isEmpty {
                        Text("·")
                            .foregroundStyle(RuneColors.ink4)
                        let fileCount = candidate.supportingFiles.count
                        Text("\(fileCount) \(fileCount == 1 ? "file" : "files")")
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink4)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 6) {
                Button(action: onRevealInFinder) {
                    Image(systemName: "folder")
                        .font(.system(size: 12, weight: .medium))
                }
                .buttonStyle(RuneGhostIconButtonStyle(size: 28))
                .help("Reveal skill folder in Finder")
                .accessibilityLabel("Reveal \(candidate.name) in Finder")

                if candidate.alreadyInstalledLocally {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10.5, weight: .semibold))
                        Text("Installed")
                            .font(.system(size: 12.5, weight: .medium))
                    }
                    .foregroundStyle(RuneColors.statusOn)
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .background(
                        Capsule(style: .continuous)
                            .fill(RuneColors.statusOn.opacity(0.12))
                    )
                } else {
                    RuneSplitPillButton(
                        height: 30,
                        help: "Copy “\(candidate.name)” into ~/.agents/skills and link to your AI tools",
                        menuHelp: "Choose AI tools to link",
                        action: {
                            onRequestInstall(defaultRuntimes)
                        },
                        label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.down.circle")
                                    .font(.system(size: 12, weight: .medium))
                                Text("Install to My Skills")
                                    .font(.system(size: 12.5, weight: .medium))
                            }
                        },
                        menu: {
                            Button("Install & Link All Detected Tools") {
                                onRequestInstall(defaultRuntimes)
                            }
                            Divider()
                            ForEach(AgentRuntime.allCases) { runtime in
                                Button("Install for \(runtime.displayName) Only") {
                                    onRequestInstall([runtime])
                                }
                            }
                            Divider()
                            Button("Install to ~/.agents/skills Only (Unlinked)") {
                                onRequestInstall([])
                            }
                        }
                    )
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(isHovered ? RuneColors.wash.opacity(0.6) : .clear)
        .onHover { isHovered = $0 }
    }
}

/// Focused confirmation sheet presented before installing a team skill that contains executable scripts.
private struct TeamSkillScriptReviewSheet: View {
    @Environment(\.dismiss) private var dismiss

    let candidate: TeamSkillCandidate
    @State private var selectedRuntimes: Set<AgentRuntime>
    let onRevealFolder: () -> Void
    let onConfirmInstall: ([AgentRuntime]) -> Void

    init(
        candidate: TeamSkillCandidate,
        selectedRuntimes: [AgentRuntime],
        onRevealFolder: @escaping () -> Void,
        onConfirmInstall: @escaping ([AgentRuntime]) -> Void
    ) {
        self.candidate = candidate
        self._selectedRuntimes = State(initialValue: Set(selectedRuntimes))
        self.onRevealFolder = onRevealFolder
        self.onConfirmInstall = onConfirmInstall
    }

    private var orderedRuntimes: [AgentRuntime] {
        AgentRuntime.allCases.filter { selectedRuntimes.contains($0) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Review Team Skill Scripts")
                        .font(RuneType.display(22))
                        .tracking(-0.3)
                        .foregroundStyle(RuneColors.ink)
                    Text("“\(candidate.name)” from \(candidate.vaultName) includes executable scripts. Review them before installing into your local skills.")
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
                .accessibilityLabel("Close")
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 14)

            Rectangle().fill(RuneColors.line).frame(height: 1)

            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Scripts detected")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(RuneColors.ink)
                        Spacer()
                        Button("Inspect in Finder", action: onRevealFolder)
                            .buttonStyle(.plain)
                            .font(RuneType.caption)
                            .foregroundStyle(RuneColors.ink2)
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(candidate.scriptFiles) { file in
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(RuneColors.statusLimited)
                                Text(file.relativePath)
                                    .font(RuneType.mono)
                                    .foregroundStyle(RuneColors.ink)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                Text(ByteCountFormatter.string(fromByteCount: Int64(file.byteCount), countStyle: .file))
                                    .font(RuneType.caption)
                                    .foregroundStyle(RuneColors.ink4)
                            }
                            .padding(.vertical, 3)
                        }
                    }
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(RuneColors.statusLimited.opacity(0.08))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(RuneColors.statusLimited.opacity(0.24), lineWidth: 1)
                            )
                    )
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Link into AI tools")
                        .font(.system(size: 13, weight: .medium))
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
                                HStack(spacing: 5) {
                                    RuntimeIconView(runtime: runtime, size: 13, isActive: isSelected)
                                    Text(runtime.displayName)
                                }
                            }
                            .buttonStyle(RuneChipButtonStyle(isSelected: isSelected, height: 30, horizontalPadding: 10))
                        }
                    }
                }
            }
            .padding(22)

            Rectangle().fill(RuneColors.line).frame(height: 1)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(RunePillButtonStyle(height: 34, horizontalPadding: 15))
                .keyboardShortcut(.cancelAction)

                Button("Install to My Skills") {
                    onConfirmInstall(orderedRuntimes)
                }
                .buttonStyle(RuneCTAButtonStyle(height: 34, horizontalPadding: 16))
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(RuneColors.rail.opacity(0.6))
        }
        .frame(width: 460)
        .background(RuneColors.paper)
    }
}
