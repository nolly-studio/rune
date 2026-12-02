import AppKit
import Foundation
import RuneCore

extension AppModel {
    /// The skill Rune installs so other AI apps can save prompts and skills back into Rune.
    var companionSkill: Skill? {
        skills.first {
            $0.folderName == RuneCompanionSkill.slug
                && $0.hasCanonicalSource
                && RuneCompanionSkill.isManaged($0.rawMarkdown)
        }
    }

    var isCompanionInstalled: Bool {
        !companionLinkedRuntimes.isEmpty
    }

    var shouldShowCompanionCard: Bool {
        !dismissedCompanionCard && (!isCompanionInstalled || companionJustInstalled)
    }

    /// Apps with a config folder on this Mac, offered first and selected by default.
    var detectedRuntimes: [AgentRuntime] {
        AgentRuntime.allCases.filter { $0.isSetUp(in: skillStore.homeDirectory) }
    }

    var companionLinkedRuntimes: [AgentRuntime] {
        guard let skill = companionSkill else { return [] }
        return AgentRuntime.allCases.filter { skill.agentStates[$0]?.isInstalled ?? false }
    }

    /// Location of the bundled `rune-cli` binary inside `Rune.app/Contents/MacOS/rune-cli`, if present.
    var bundledCLIURL: URL? {
        if let exeDir = Bundle.main.executableURL?.deletingLastPathComponent() {
            let sibling = exeDir.appendingPathComponent("rune-cli", isDirectory: false)
            if FileManager.default.isExecutableFile(atPath: sibling.path) {
                return sibling
            }
        }
        let appBinary = URL(fileURLWithPath: "/Applications/Rune.app/Contents/MacOS/rune-cli")
        if FileManager.default.isExecutableFile(atPath: appBinary.path) {
            return appBinary
        }
        return nil
    }

    /// JSON snippet users can paste into Claude Desktop, Cursor, or any MCP client to connect `rune-cli mcp`.
    var mcpServerConfigJSON: String {
        let commandPath = bundledCLIURL?.path ?? "/Applications/Rune.app/Contents/MacOS/rune-cli"
        let escapedCmd = commandPath.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let escapedVault = vaultStore.vaultURL.path.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        {
          "mcpServers": {
            "rune": {
              "command": "\(escapedCmd)",
              "args": ["mcp", "--vault", "\(escapedVault)"]
            }
          }
        }
        """
    }

    func copyMCPServerConfig() {
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(mcpServerConfigJSON, forType: .string)
        showToast("Copied MCP config for Claude Desktop, Cursor & MCP apps")
    }

    @discardableResult
    func installCompanionSkill(runtimes: [AgentRuntime]) -> Bool {
        markInternalWrite()
        do {
            try skillStore.installCompanionSkill(
                vaultURL: vaultStore.vaultURL,
                cliURL: bundledCLIURL,
                runtimes: runtimes
            )
            skills = try skillStore.loadSkills()
            companionJustInstalled = true
            let names = runtimes.map(\.displayName).formatted(.list(type: .and))
            showToast(runtimes.isEmpty ? "Installed Save to Rune" : "Installed for \(names)")
            return true
        } catch {
            errorBannerMessage = error.localizedDescription
            return false
        }
    }

    func dismissCompanionCard() {
        dismissedCompanionCard = true
        companionJustInstalled = false
    }

    func copyCompanionExample(for library: WorkspaceLibrary = .prompts) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(Self.companionExample(for: library), forType: .string)
        showToast("Copied. Paste it into a new chat")
    }

    static func companionExample(for library: WorkspaceLibrary) -> String {
        switch library {
        case .prompts: return companionExample
        case .skills: return companionSkillExample
        }
    }

    static let companionSkillExample = "Turn this review checklist into a Rune skill"
    static let companionExample = "Make a Rune prompt for writing release notes"

    /// Brings an installed skill up to this build's instructions. Runs once at launch.
    func refreshCompanionSkillIfOutdated() {
        do {
            if try skillStore.refreshCompanionSkillIfOutdated(vaultURL: vaultStore.vaultURL, cliURL: bundledCLIURL) {
                markInternalWrite()
                skills = try skillStore.loadSkills()
            } else if skillStore.isCompanionSkillInstalled {
                // Keep vault & bundled CLI path fresh across app relocations (e.g. moving Rune.app to /Applications)
                try skillStore.updateCompanionVault(vaultStore.vaultURL, cliURL: bundledCLIURL)
            }
        } catch {
            errorBannerMessage = "Could not update the Save to Rune skill: \(error.localizedDescription)"
        }
    }

    // MARK: - Vault access for other apps

    /// The folder macOS keeps private that the vault sits inside, if any. Other AI apps need the user's
    /// permission before they can open a vault there; Rune cannot grant it for them.
    var protectedVaultLocation: ProtectedVaultLocation? {
        ProtectedVaultLocation.containing(vaultStore.vaultURL, homeDirectory: skillStore.homeDirectory)
    }

    /// Where the vault could move in one step so that no app needs permission.
    var unprotectedVaultDestination: URL? {
        ProtectedVaultLocation.unprotectedDestination(for: vaultStore.vaultURL, homeDirectory: skillStore.homeDirectory)
    }

    func showVaultAccessHelp(for request: VaultAccessRequest = VaultAccessRequest()) {
        SettingsPanelController.shared.close()
        // A window shows one sheet at a time, and this one answers something the user is doing right now
        showCompanionSheet = false
        vaultAccessRequest = request
    }

    /// Opens Privacy & Security > Files & Folders, where the user allows each app.
    func openFilesAndFoldersSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_FilesAndFolders") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    /// Moves the vault out of the protected folder. Returns what went wrong, or nil when it worked.
    func moveVaultOutOfProtectedFolder() async -> String? {
        guard let destination = unprotectedVaultDestination else {
            return "This vault cannot be moved automatically. Choose a new folder in Settings."
        }
        let store = vaultStore
        // The move can outlast the usual pause when files have to come down from iCloud first
        suppressWatcherUntil = .distantFuture
        defer { markInternalWrite() }
        do {
            let moved = try await Task.detached(priority: .userInitiated) {
                try store.relocated(to: destination)
            }.value
            selectVault(url: moved.vaultURL)
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
