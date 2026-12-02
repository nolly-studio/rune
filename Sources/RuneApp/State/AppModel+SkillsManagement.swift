import Foundation
import AppKit
import RuneCore

extension AppModel {
    // MARK: - Sheets & Entry Points

    func openSkillBuilder(promoting prompt: PromptItem? = nil) {
        pendingPromotePrompt = prompt
        showSkillBuilderSheet = true
    }

    func openSkillDirectory() {
        showSkillDirectorySheet = true
    }

    // MARK: - Skill Lifecycle

    @discardableResult
    func createSkill(
        name: String,
        slug: String,
        description: String,
        body: String,
        runtimes: [AgentRuntime],
        supportingFiles: [URL] = []
    ) -> Skill? {
        markInternalWrite()
        do {
            let created = try skillStore.createSkill(
                name: name,
                slug: slug,
                description: description,
                body: body,
                runtimes: runtimes,
                supportingFiles: supportingFiles
            )
            skills = try skillStore.loadSkills()
            onWatcherInputsChanged?()
            pendingPromotePrompt = nil
            showSkillBuilderSheet = false
            searchQuery = ""
            skillFilter = .all
            section = .skills
            focus = .skill(created.id)
            showToast("Created skill “\(created.name)”")
            return created
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    @discardableResult
    func installStagedSkill(_ staged: StagedSkillInstall, runtimes: [AgentRuntime]) -> Skill? {
        markInternalWrite()
        do {
            let installed = try SkillsRegistryService().commitInstall(
                staged,
                targetRuntimes: runtimes,
                skillStore: skillStore
            )
            skills = try skillStore.loadSkills()
            onWatcherInputsChanged?()
            skillUpdatesByName.removeValue(forKey: installed.name)
            skillUpdatesByName.removeValue(forKey: installed.folderName)
            showToast(staged.alreadyInstalled ? "Updated “\(installed.name)”" : "Installed “\(installed.name)”")
            return installed
        } catch {
            errorBannerMessage = error.localizedDescription
            return nil
        }
    }

    func uninstallSkill(_ skill: Skill) {
        suppressWatcherUntil = Date().addingTimeInterval(0.8)
        do {
            try skillStore.uninstallSkill(skill)
            skills = try skillStore.loadSkills()
            skillUpdatesByName.removeValue(forKey: skill.name)
            skillUpdatesByName.removeValue(forKey: skill.folderName)
            if focus == .skill(skill.id) {
                focus = nil
            }
            showToast("Uninstalled “\(skill.name)”")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func copySkillAsPrompt(_ skill: Skill) {
        let plainBody = skillStore.plainInstructionsBody(for: skill)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(plainBody, forType: .string)
        showToast("Copied “\(skill.name)” as prompt")
    }

    func addSupportingFile(to skill: Skill, from sourceURL: URL, subfolder: String = "references") {
        suppressWatcherUntil = Date().addingTimeInterval(0.8)
        do {
            let added = try skillStore.addSupportingFile(from: sourceURL, to: skill, subfolder: subfolder)
            skills = try skillStore.loadSkills()
            showToast("Added \(added.relativePath)")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Registry Updates

    var availableSkillUpdates: [SkillUpdateStatus] {
        skillUpdatesByName.values
            .filter(\.hasUpdate)
            .sorted { $0.skillName.localizedCaseInsensitiveCompare($1.skillName) == .orderedAscending }
    }

    var availableSkillUpdatesCount: Int {
        availableSkillUpdates.count
    }

    func updateStatus(for skill: Skill) -> SkillUpdateStatus? {
        skillUpdatesByName[skill.name] ?? skillUpdatesByName[skill.folderName]
    }

    func checkSkillUpdates() async {
        guard !isCheckingSkillUpdates else { return }
        isCheckingSkillUpdates = true
        defer { isCheckingSkillUpdates = false }

        let currentSkills = skills
        let results = await SkillsRegistryService().checkForUpdates(skills: currentSkills)

        var updatedMap: [String: SkillUpdateStatus] = [:]
        for status in results {
            updatedMap[status.skillName] = status
        }
        skillUpdatesByName = updatedMap

        let updatesAvailable = results.filter(\.hasUpdate).count
        if results.isEmpty {
            showToast("No registry skills found to check")
        } else if updatesAvailable == 0 {
            showToast("All \(results.count) installed skills are up to date")
        } else {
            showToast("\(updatesAvailable) skill \(updatesAvailable == 1 ? "update" : "updates") available")
        }
    }

    func updateSkill(_ skill: Skill) async {
        guard let lock = skill.lockEntry else { return }
        let service = SkillsRegistryService()
        do {
            let parsed = try SkillsRegistryService.parseSource(lock.source)
            let stagedList = try await service.stageInstall(
                source: parsed,
                skillId: skill.folderName,
                skillStore: skillStore
            )
            guard let staged = stagedList.first(where: { $0.slug == skill.folderName }) ?? stagedList.first else {
                errorBannerMessage = "Could not find an updated copy of “\(skill.name)” in \(lock.source)."
                return
            }
            let linkedRuntimes = AgentRuntime.allCases.filter { skill.agentStates[$0] == .symlinked }
            _ = installStagedSkill(staged, runtimes: linkedRuntimes)
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func updateAllSkills() async {
        guard !isUpdatingAllSkills else { return }
        let targets = skills.filter { updateStatus(for: $0)?.hasUpdate == true }
        guard !targets.isEmpty else { return }
        isUpdatingAllSkills = true
        defer { isUpdatingAllSkills = false }
        var updatedCount = 0
        for skill in targets {
            let before = updateStatus(for: skill)?.hasUpdate ?? false
            await updateSkill(skill)
            let after = updateStatus(for: skill)?.hasUpdate ?? false
            if before && !after {
                updatedCount += 1
            }
        }
        if updatedCount > 0 {
            showToast("Updated \(updatedCount) \(updatedCount == 1 ? "skill" : "skills")")
        }
    }
}
