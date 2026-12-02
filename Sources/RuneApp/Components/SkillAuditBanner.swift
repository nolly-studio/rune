import SwiftUI
import AppKit
import RuneCore

// MARK: - Shared Audit Visual Semantics

extension SkillAuditSeverity {
    /// Quiet semantic tint matching Rune's Paper palette (crimson errors, amber warnings, neutral info).
    var tintColor: Color {
        switch self {
        case .error:
            return RuneColors.adaptive(
                light: NSColor(srgbRed: 0.76, green: 0.25, blue: 0.22, alpha: 1),
                dark: NSColor(srgbRed: 0.91, green: 0.46, blue: 0.43, alpha: 1)
            )
        case .warning:
            return RuneColors.statusLimited
        case .info:
            return RuneColors.ink3
        }
    }

    var softFillColor: Color {
        switch self {
        case .error:
            return tintColor.opacity(0.11)
        case .warning:
            return RuneColors.statusLimited.opacity(0.12)
        case .info:
            return RuneColors.wash
        }
    }
}

// MARK: - Quiet Library Banner

/// Calm pill/strip summarizing actionable skill health issues (errors, warnings, and recoverable tokens).
/// Renders nothing when there are 0 errors and 0 warnings so healthy libraries stay uncluttered.
struct SkillAuditBanner: View {
    var reportOverride: SkillAuditReport? = nil
    var onReview: (() -> Void)? = nil

    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    private var report: SkillAuditReport? {
        reportOverride ?? model.skillAuditReport
    }

    private func summaryText(for report: SkillAuditReport) -> String {
        var parts: [String] = []
        if report.errorCount > 0 {
            parts.append("\(report.errorCount) \(report.errorCount == 1 ? "error" : "errors")")
        }
        if report.warningCount > 0 {
            parts.append("\(report.warningCount) \(report.warningCount == 1 ? "warning" : "warnings")")
        }
        if report.potentialTokenSavings > 0 {
            parts.append("save ~\(report.potentialTokenSavings.formatted()) tok")
        }
        return parts.joined(separator: " · ")
    }

    private func leadingSeverity(for report: SkillAuditReport) -> SkillAuditSeverity {
        report.errorCount > 0 ? .error : .warning
    }

    var body: some View {
        if let report, report.hasActionableIssues {
            let severity = leadingSeverity(for: report)
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
            let summary = summaryText(for: report)
            let openAudit: () -> Void = {
                if let onReview {
                    onReview()
                } else {
                    model.openSkillAudit()
                }
            }

            HStack(spacing: 12) {
                HStack(spacing: 9) {
                    Circle()
                        .fill(severity.tintColor)
                        .frame(width: 7, height: 7)
                        .accessibilityHidden(true)

                    Text(summary)
                        .font(.system(size: 13.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture(perform: openAudit)

                Button("Review Audit", action: openAudit)
                    .buttonStyle(RunePillButtonStyle(height: 28, horizontalPadding: 11))
                    .help("Open skill health and trigger overlap audit")
            }
            .padding(.leading, 14)
            .padding(.trailing, 8)
            .frame(height: 44)
            .runeRaised(shape, hovered: isHovered)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
            .onHover { isHovered = $0 }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Skill health audit: \(summary)")
        }
    }
}
