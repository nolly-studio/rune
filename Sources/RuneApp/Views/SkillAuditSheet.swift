import SwiftUI
import RuneCore

/// Modal report showing local skill health checks, trigger overlaps, and 1-click fixes.
struct SkillAuditSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var selectedFilter: AuditSeverityFilter = .all

    private enum AuditSeverityFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case errors = "Errors"
        case warnings = "Warnings"
        case info = "Info"

        var id: String { rawValue }

        var severity: SkillAuditSeverity? {
            switch self {
            case .all: return nil
            case .errors: return .error
            case .warnings: return .warning
            case .info: return .info
            }
        }
    }

    private var report: SkillAuditReport {
        model.skillAuditReport ?? SkillHealthAuditor.audit(skills: model.skills, skillStore: model.skillStore)
    }

    private var filteredFindings: [SkillAuditFinding] {
        report.findings(matchingSeverity: selectedFilter.severity)
    }

    private var groupedFindings: [(category: SkillAuditCategory, items: [SkillAuditFinding])] {
        let grouped = Dictionary(grouping: filteredFindings, by: \.category)
        return SkillAuditCategory.allCases
            .sorted { $0.sortOrder < $1.sortOrder }
            .compactMap { category in
                guard let items = grouped[category], !items.isEmpty else { return nil }
                return (category, items)
            }
    }

    private func count(for filter: AuditSeverityFilter) -> Int {
        switch filter {
        case .all: return report.findings.count
        case .errors: return report.errorCount
        case .warnings: return report.warningCount
        case .info: return report.infoCount
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
                .padding(.horizontal, 28)
                .padding(.top, 24)
                .padding(.bottom, 16)

            if let error = model.errorBannerMessage {
                InlineErrorBanner(message: error) { model.errorBannerMessage = nil }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 12)
            }

            filterBar
                .padding(.horizontal, 28)
                .padding(.bottom, 14)

            Rectangle()
                .fill(RuneColors.line)
                .frame(height: 1)

            ScrollView {
                if report.isClean {
                    cleanEmptyState
                } else if groupedFindings.isEmpty {
                    filteredEmptyState
                } else {
                    VStack(alignment: .leading, spacing: 22) {
                        ForEach(groupedFindings, id: \.category) { group in
                            categorySection(group.category, findings: group.items)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.vertical, 20)
                }
            }
            .hideScrollEdgeEffectOnTahoe()

            Rectangle()
                .fill(RuneColors.line)
                .frame(height: 1)

            footer
        }
        .frame(width: 640, height: 620)
        .background(RuneColors.paper)
        .onAppear {
            model.refreshSkillAudit()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Skill health audit")
                    .font(RuneType.display(28))
                    .tracking(-0.5)
                    .foregroundStyle(RuneColors.ink)

                Text(headerSubtitle)
                    .font(RuneType.label)
                    .monospacedDigit()
                    .foregroundStyle(RuneColors.ink2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HealthScoreRing(score: report.healthScore, label: report.healthLabel)

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 28))
            .keyboardShortcut(.cancelAction)
            .help("Close (esc)")
            .accessibilityLabel("Close")
        }
    }

    private var headerSubtitle: String {
        let skillWord = report.scannedSkillCount == 1 ? "skill" : "skills"
        var parts = ["Scanned \(report.scannedSkillCount) \(skillWord)", report.healthLabel]
        if report.potentialTokenSavings > 0 {
            parts.append("save up to ~\(report.potentialTokenSavings.formatted()) tok")
        }
        return parts.joined(separator: " · ")
    }

    // MARK: - Severity Filter Tabs

    private var filterBar: some View {
        HStack(spacing: 4) {
            ForEach(AuditSeverityFilter.allCases) { filter in
                let filterCount = count(for: filter)
                let isSelected = selectedFilter == filter

                Button {
                    if reduceMotion {
                        selectedFilter = filter
                    } else {
                        withAnimation(.easeOut(duration: 0.14)) {
                            selectedFilter = filter
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if let sev = filter.severity, sev != .info, filterCount > 0 {
                            Circle()
                                .fill(sev.tintColor)
                                .frame(width: 6, height: 6)
                                .accessibilityHidden(true)
                        }
                        Text(filter.rawValue)
                        Text("\(filterCount)")
                            .font(RuneType.caption)
                            .monospacedDigit()
                            .foregroundStyle(isSelected ? RuneColors.ink2 : RuneColors.ink4)
                    }
                }
                .buttonStyle(RuneChipButtonStyle(isSelected: isSelected, height: 30, horizontalPadding: 11))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityLabel("\(filter.rawValue), \(filterCount)")
            }

            Spacer(minLength: 8)

            Button {
                model.refreshSkillAudit()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 28))
            .help("Re-run skill health audit")
            .accessibilityLabel("Re-run audit")
        }
    }

    // MARK: - Category Groups

    private func categorySection(_ category: SkillAuditCategory, findings: [SkillAuditFinding]) -> some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)

        return VStack(alignment: .leading, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Image(systemName: category.systemImage)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink3)
                        .accessibilityHidden(true)
                    Text(category.displayName)
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(RuneColors.ink2)
                    Text("\(findings.count)")
                        .font(RuneType.caption)
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink4)
                    Spacer(minLength: 0)
                }

                Text(category.summaryDescription)
                    .font(RuneType.caption)
                    .foregroundStyle(RuneColors.ink3)
            }
            .padding(.horizontal, 2)

            VStack(spacing: 0) {
                ForEach(Array(findings.enumerated()), id: \.element.id) { index, finding in
                    if index > 0 {
                        SettingsDivider()
                    }
                    AuditFindingRow(
                        finding: finding,
                        skillNameResolver: { id in model.skill(forAuditID: id)?.name ?? id },
                        onFix: { action in model.applyAuditFix(action) }
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .clipShape(shape)
            .runeRaised(shape)
        }
    }

    // MARK: - Empty States

    private var cleanEmptyState: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 32, weight: .light))
                .foregroundStyle(RuneColors.statusOn)
                .accessibilityHidden(true)

            Text("Everything looks healthy")
                .font(RuneType.display(22))
                .tracking(-0.2)
                .foregroundStyle(RuneColors.ink)

            Text("No broken symlinks, frontmatter issues, overlapping triggers, or bloated descriptions found across \(report.scannedSkillCount) \(report.scannedSkillCount == 1 ? "skill" : "skills").")
                .font(RuneType.label)
                .foregroundStyle(RuneColors.ink3)
                .multilineTextAlignment(.center)
                .lineSpacing(2)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 88)
        .padding(.horizontal, 32)
    }

    private var filteredEmptyState: some View {
        VStack(spacing: 10) {
            Text("No \(selectedFilter.rawValue.lowercased()) findings")
                .font(RuneType.display(20))
                .tracking(-0.2)
                .foregroundStyle(RuneColors.ink)

            Text("Switch back to All to inspect the remaining \(report.findings.count) \(report.findings.count == 1 ? "finding" : "findings").")
                .font(RuneType.label)
                .foregroundStyle(RuneColors.ink3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)

            Button("Show all findings") {
                selectedFilter = .all
            }
            .buttonStyle(RunePillButtonStyle(height: 32, horizontalPadding: 14))
            .padding(.top, 6)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 84)
        .padding(.horizontal, 32)
    }

    // MARK: - Footer

    private var footer: some View {
        let safeCount = report.safeAutomaticFixCount

        return HStack(spacing: 10) {
            Text(
                safeCount > 0
                    ? "Safe fixes only repair or remove broken links and prune orphan overrides."
                    : "All local checks run offline with zero network calls."
            )
            .font(RuneType.caption)
            .foregroundStyle(RuneColors.ink3)
            .lineLimit(2)

            Spacer(minLength: 8)

            if safeCount > 0 {
                Button("Fix safe issues") {
                    model.fixAllSafeAuditIssues()
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 14))
                .help("Automatically fix \(safeCount) safe \(safeCount == 1 ? "issue" : "issues")")
            }

            Button("Done") {
                dismiss()
            }
            .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 18))
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 28)
        .frame(height: 66)
    }
}

// MARK: - Health Score Ring

private struct HealthScoreRing: View {
    let score: Int
    let label: String

    private var ringTint: Color {
        if score >= 85 { return RuneColors.statusOn }
        if score >= 60 { return RuneColors.statusLimited }
        return SkillAuditSeverity.error.tintColor
    }

    var body: some View {
        let fraction = Double(max(0, min(100, score))) / 100.0

        ZStack {
            Circle()
                .stroke(RuneColors.line, lineWidth: 3.5)

            Circle()
                .trim(from: 0, to: fraction)
                .stroke(ringTint, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                .rotationEffect(.degrees(-90))

            Text("\(score)")
                .font(.system(size: 14, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(RuneColors.ink)
        }
        .frame(width: 46, height: 46)
        .help("Health score: \(score)/100 (\(label))")
        .accessibilityElement()
        .accessibilityLabel("Health score \(score) out of 100, \(label)")
    }
}

// MARK: - Finding Row

private struct AuditFindingRow: View {
    let finding: SkillAuditFinding
    let skillNameResolver: (String) -> String
    let onFix: (SkillAuditFixAction) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: finding.severity.systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(finding.severity.tintColor)
                    .accessibilityLabel(finding.severity.label)

                Text(finding.title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 8)

                if let savings = finding.estimatedTokenSavings, savings > 0 {
                    Text("Save ~\(savings.formatted()) tok")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.statusOn)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(RuneColors.statusOn.opacity(0.12))
                        )
                        .fixedSize()
                }
            }

            if finding.category == .triggerOverlap && finding.affectedSkillIDs.count >= 2 {
                overlapPairStrip
            }

            Text(finding.detail)
                .font(RuneType.rowMeta)
                .lineSpacing(2.5)
                .foregroundStyle(RuneColors.ink2)
                .fixedSize(horizontal: false, vertical: true)

            if !finding.sharedTerms.isEmpty {
                sharedTermsRow
            }

            if !finding.suggestedFixes.isEmpty {
                actionsRow
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var overlapPairStrip: some View {
        let firstID = finding.affectedSkillIDs[0]
        let secondID = finding.affectedSkillIDs[1]

        return HStack(spacing: 8) {
            skillPill(id: firstID)

            Image(systemName: "arrow.left.arrow.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(RuneColors.ink4)
                .accessibilityHidden(true)

            skillPill(id: secondID)

            Spacer(minLength: 0)
        }
    }

    private func skillPill(id: String) -> some View {
        let name = skillNameResolver(id)
        return Button {
            onFix(.openSkill(skillID: id))
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "bolt")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(RuneColors.statusLimited)
                Text(name)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(height: 26)
            .background(
                Capsule(style: .continuous)
                    .fill(RuneColors.wash)
                    .overlay(Capsule(style: .continuous).strokeBorder(RuneColors.line, lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
        .help("Open “\(name)”")
    }

    private var sharedTermsRow: some View {
        RuneFlowLayout(horizontalSpacing: 5, verticalSpacing: 5) {
            Text("Shared:")
                .font(RuneType.caption)
                .foregroundStyle(RuneColors.ink4)
                .padding(.trailing, 2)
                .frame(height: 22)

            ForEach(finding.sharedTerms, id: \.self) { term in
                Text(term)
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(RuneColors.ink2)
                    .padding(.horizontal, 8)
                    .frame(height: 22)
                    .background(
                        Capsule(style: .continuous)
                            .fill(RuneColors.wash)
                            .overlay(Capsule(style: .continuous).strokeBorder(RuneColors.line, lineWidth: 0.75))
                    )
            }
        }
    }

    private var actionsRow: some View {
        RuneFlowLayout(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(finding.suggestedFixes.enumerated()), id: \.offset) { index, fix in
                let label = actionLabel(for: fix)
                if index == 0 && !isOpenAction(fix) {
                    Button(label) {
                        onFix(fix)
                    }
                    .buttonStyle(RunePillButtonStyle(height: 28, horizontalPadding: 11))
                } else {
                    Button(label) {
                        onFix(fix)
                    }
                    .buttonStyle(RuneChipButtonStyle(isSelected: false, height: 28, horizontalPadding: 10))
                }
            }
        }
        .padding(.top, 2)
    }

    private func isOpenAction(_ action: SkillAuditFixAction) -> Bool {
        if case .openSkill = action { return true }
        return false
    }

    private func actionLabel(for action: SkillAuditFixAction) -> String {
        switch action {
        case .setSkillMode(let skillID, let mode):
            if finding.affectedSkillIDs.count > 1 {
                return "Set \(skillNameResolver(skillID)) to \(mode.label)"
            }
            return "Switch to \(mode.label)"
        case .removeBrokenSymlink:
            return "Remove broken link"
        case .repairBrokenSymlink(let runtime, _):
            return "Repair in \(runtime.displayName)"
        case .pruneOrphanOverrides(let names):
            return names.count == 1 ? "Prune 1 orphan" : "Prune \(names.count) orphans"
        case .openSkill(let skillID):
            if finding.affectedSkillIDs.count > 1 {
                return "Open \(skillNameResolver(skillID))"
            }
            return "Open skill"
        }
    }
}
