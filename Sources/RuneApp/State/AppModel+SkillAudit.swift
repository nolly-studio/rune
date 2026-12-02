import Foundation
import RuneCore

extension AppModel {
    // MARK: - Skill Health Audit

    func openSkillAudit() {
        refreshSkillAudit()
        showSkillAuditSheet = true
    }

    func refreshSkillAudit() {
        skillAuditTask?.cancel()
        skillAuditReport = SkillHealthAuditor.audit(skills: skills, skillStore: skillStore)
    }

    /// Runs the static skill audit + broken-symlink scan off `@MainActor` so startup and edits stay instant.
    func refreshSkillAuditAsync() {
        skillAuditTask?.cancel()
        let currentSkills = skills
        let store = skillStore
        skillAuditTask = Task { @MainActor [weak self] in
            let report = await Task.detached(priority: .utility) {
                SkillHealthAuditor.audit(skills: currentSkills, skillStore: store)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.skillAuditReport = report
        }
    }

    func skill(forAuditID id: String) -> Skill? {
        skills.first { $0.id == id } ?? skills.first { $0.name == id }
    }

    func applyAuditFix(_ action: SkillAuditFixAction) {
        switch action {
        case .setSkillMode(let skillID, let mode):
            guard let target = skill(forAuditID: skillID) else {
                errorBannerMessage = "Could not find skill “\(skillID)” to update."
                return
            }
            setSkillMode(mode, for: target)
            refreshSkillAudit()

        case .removeBrokenSymlink(let path):
            markInternalWrite()
            do {
                let name = URL(fileURLWithPath: path).lastPathComponent
                try SkillHealthAuditor.removeBrokenSymlink(at: path, skillStore: skillStore)
                skills = try skillStore.loadSkills()
                refreshSkillAudit()
                showToast("Removed broken link “\(name)”")
            } catch {
                errorBannerMessage = error.localizedDescription
            }

        case .repairBrokenSymlink(let runtime, let folderName):
            markInternalWrite()
            do {
                try SkillHealthAuditor.repairBrokenSymlink(
                    runtime: runtime,
                    folderName: folderName,
                    skillStore: skillStore
                )
                skills = try skillStore.loadSkills()
                refreshSkillAudit()
                showToast("Repaired “\(folderName)” link in \(runtime.displayName)")
            } catch {
                errorBannerMessage = error.localizedDescription
            }

        case .pruneOrphanOverrides(let names):
            markInternalWrite()
            do {
                let pruned = try SkillHealthAuditor.pruneOrphanOverrides(names: names, in: skillStore)
                refreshSkillAudit()
                if pruned > 0 {
                    showToast(pruned == 1 ? "Pruned 1 orphan override" : "Pruned \(pruned) orphan overrides")
                } else {
                    showToast("No orphan overrides remaining")
                }
            } catch {
                errorBannerMessage = error.localizedDescription
            }

        case .openSkill(let skillID):
            let resolvedID = skill(forAuditID: skillID)?.id ?? skillID
            showSkillAuditSheet = false
            section = .skills
            openSkill(resolvedID)
        }
    }

    func fixAllSafeAuditIssues() {
        let report = skillAuditReport ?? SkillHealthAuditor.audit(skills: skills, skillStore: skillStore)
        let actions = report.safeAutomaticFixActions
        guard !actions.isEmpty else {
            showToast("No safe issues to fix")
            return
        }

        markInternalWrite()
        var repairedCount = 0
        var removedCount = 0
        var prunedCount = 0
        var errors: [String] = []

        for action in actions {
            do {
                switch action {
                case .repairBrokenSymlink(let runtime, let folderName):
                    try SkillHealthAuditor.repairBrokenSymlink(
                        runtime: runtime,
                        folderName: folderName,
                        skillStore: skillStore
                    )
                    repairedCount += 1

                case .removeBrokenSymlink(let path):
                    try SkillHealthAuditor.removeBrokenSymlink(at: path, skillStore: skillStore)
                    removedCount += 1

                case .pruneOrphanOverrides(let names):
                    prunedCount += try SkillHealthAuditor.pruneOrphanOverrides(names: names, in: skillStore)

                case .setSkillMode, .openSkill:
                    break
                }
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        if repairedCount > 0 || removedCount > 0 {
            do {
                skills = try skillStore.loadSkills()
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        refreshSkillAudit()

        if !errors.isEmpty {
            errorBannerMessage = errors.joined(separator: " ")
        }

        var parts: [String] = []
        if repairedCount > 0 {
            parts.append("repaired \(repairedCount) \(repairedCount == 1 ? "link" : "links")")
        }
        if removedCount > 0 {
            parts.append("removed \(removedCount) broken \(removedCount == 1 ? "link" : "links")")
        }
        if prunedCount > 0 {
            parts.append("pruned \(prunedCount) \(prunedCount == 1 ? "orphan" : "orphans")")
        }

        if !parts.isEmpty {
            let summary = parts.joined(separator: ", ")
            let capitalized = summary.prefix(1).uppercased() + summary.dropFirst()
            showToast(capitalized)
        } else if errors.isEmpty {
            showToast("No safe issues remaining")
        }
    }
}
