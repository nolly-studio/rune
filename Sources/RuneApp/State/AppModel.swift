import Foundation
import SwiftUI
import AppKit
import RuneCore

/// The two halves of the app. The rail shows one at a time.
enum WorkspaceLibrary: String, CaseIterable, Identifiable {
    case prompts = "Prompts"
    case skills = "Skills"

    var id: String { rawValue }
}

enum WorkspaceSection: Hashable {
    case skills
    case mcps
    case prompts
    case pinned
    case folder(String)
    case tag(String)
    case mountedVault(String)
}

extension WorkspaceSection {
    /// Stable string form so the window reopens where it was left.
    var storageKey: String {
        switch self {
        case .skills: return "skills"
        case .mcps: return "mcps"
        case .prompts: return "prompts"
        case .pinned: return "pinned"
        case .folder(let name): return "folder:" + name
        case .tag(let name): return "tag:" + name
        case .mountedVault(let id): return "mountedVault:" + id
        }
    }

    init?(storageKey: String) {
        switch storageKey {
        case "skills": self = .skills
        case "mcps": self = .mcps
        case "prompts": self = .prompts
        case "pinned": self = .pinned
        default:
            if storageKey.hasPrefix("folder:") {
                self = .folder(String(storageKey.dropFirst("folder:".count)))
            } else if storageKey.hasPrefix("tag:") {
                self = .tag(String(storageKey.dropFirst("tag:".count)))
            } else if storageKey.hasPrefix("mountedVault:") {
                self = .mountedVault(String(storageKey.dropFirst("mountedVault:".count)))
            } else {
                return nil
            }
        }
    }
}

/// The one thing open as a full-focus page. `nil` means the library is showing.
enum FocusTarget: Hashable {
    case prompt(String)
    case skill(String)
    case mcpServer(String)

    var storageKey: String {
        switch self {
        case .prompt(let id): return "prompt:" + id
        case .skill(let id): return "skill:" + id
        case .mcpServer(let id): return "mcpServer:" + id
        }
    }

    init?(storageKey: String) {
        if storageKey.hasPrefix("prompt:") {
            self = .prompt(String(storageKey.dropFirst("prompt:".count)))
        } else if storageKey.hasPrefix("skill:") {
            self = .skill(String(storageKey.dropFirst("skill:".count)))
        } else if storageKey.hasPrefix("mcpServer:") {
            self = .mcpServer(String(storageKey.dropFirst("mcpServer:".count)))
        } else {
            return nil
        }
    }
}

enum GlobalHotkeyOption: String, CaseIterable, Identifiable, Sendable {
    case cmdShiftSpace = "cmdShiftSpace"
    case cmdOptionShiftSpace = "cmdOptionShiftSpace"
    case cmdShiftR = "cmdShiftR"
    case optionSpace = "optionSpace"
    case controlSpace = "controlSpace"

    var id: String { rawValue }

    /// Every key to hold, in the order it is drawn.
    var keys: [String] {
        switch self {
        case .cmdShiftSpace: return ["⌘", "⇧", "Space"]
        case .cmdOptionShiftSpace: return ["⌘", "⌥", "⇧", "Space"]
        case .cmdShiftR: return ["⌘", "⇧", "R"]
        case .optionSpace: return ["⌥", "Space"]
        case .controlSpace: return ["⌃", "Space"]
        }
    }

    var displayLabel: String { keys.joined() }

    var description: String {
        self == .cmdShiftSpace ? "\(displayLabel) (Recommended)" : displayLabel
    }
}

enum AppearanceOption: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return "Match System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum SettingsTab: String, CaseIterable, Hashable, Identifiable, Sendable {
    case general
    case destinations
    case vaultAndSkills

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: return "General"
        case .destinations: return "Destinations"
        case .vaultAndSkills: return "Vault & Skills"
        }
    }

    var systemImage: String {
        switch self {
        case .general: return "gearshape"
        case .destinations: return "paperplane"
        case .vaultAndSkills: return "folder"
        }
    }
}

/// One follow-up a toast can offer, such as Undo.
struct ToastAction {
    let title: String
    let perform: @MainActor () -> Void
}

@MainActor
@Observable
final class AppModel {
    private static let vaultPathKey = "rune.vaultPath.v1"
    private static let hasCompletedOnboardingKey = "rune.onboarded.v1"
    private static let globalHotkeyKey = "rune.globalHotkey.v1"
    private static let sectionKey = "rune.section.v1"
    private static let focusKey = "rune.focus.v1"
    private static let railVisibleKey = "rune.railVisible.v1"
    private static let foldersCollapsedKey = "rune.foldersCollapsed.v1"
    private static let mountedVaultsCollapsedKey = "rune.mountedVaultsCollapsed.v1"
    private static let profilesCollapsedKey = "rune.profilesCollapsed.v1"
    private static let showsSourceAvatarsKey = "rune.showsSourceAvatars.v1"
    private static let appearanceKey = "rune.appearance.v1"
    private static let defaultDeliveryModeKey = "rune.defaultDeliveryMode.v1"
    private static let preferredAITargetKey = "rune.preferredAITarget.v1"
    private static let preferredDestinationIDKey = "rune.preferredDestinationID.v2"
    private static let preferDesktopWhenInstalledKey = "rune.preferDesktopWhenInstalled.v1"
    private static let captureHotkeyKey = "rune.captureHotkey.v1"
    private static let dismissedDirectPasteHintKey = "rune.dismissedDirectPasteHint.v1"
    private static let dismissedCompanionCardKey = "rune.dismissedCompanionCard.v1"
    private static let promptSortOrderKey = "rune.promptSortOrder.v1"

    // Stores
    let skillStore: SkillStore
    let mcpStore: MCPConfigStore
    private(set) var vaultStore: PromptVaultStore

    // Core data
    var skills: [Skill] = [] { didSet { skillsRevision &+= 1 } }
    var prompts: [PromptItem] = [] { didSet { promptsRevision &+= 1 } }
    var profiles: [SkillProfile] = [] { didSet { profilesRevision &+= 1 } }

    // Fine-grained revision counters powering memoized derived collections without breaking @Observable tracking
    private(set) var skillsRevision: Int = 0
    private(set) var promptsRevision: Int = 0
    private(set) var profilesRevision: Int = 0
    private(set) var mcpRevision: Int = 0
    private(set) var mountedVaultsRevision: Int = 0
    private(set) var mountedPromptsRevision: Int = 0
    private(set) var vaultSyncRevision: Int = 0
    private(set) var usageRevision: Int = 0
    private(set) var folderTreeRevision: Int = 0
    private(set) var destinationsRevision: Int = 0
    private(set) var harnessesRevision: Int = 0
    private(set) var dayRolloverRevision: Int = 0
    @ObservationIgnored let derivedCache = AppModelDerivedCache()
    @ObservationIgnored private var dayRolloverObserver: NSObjectProtocol?
    @ObservationIgnored var lastHarnessRefreshAt: Date = .distantPast
    @ObservationIgnored var hasLoadedUsageAndFolders: Bool = false
    @ObservationIgnored var cachedDiskFolders: Set<String> = []
    @ObservationIgnored var externalReloadTask: Task<Void, Never>?
    @ObservationIgnored var skillAuditTask: Task<Void, Never>?

    // Navigation & Search
    var section: WorkspaceSection {
        didSet {
            UserDefaults.standard.set(section.storageKey, forKey: Self.sectionKey)
            if section != .skills && section != .mcps {
                lastPromptsSection = section
            }
        }
    }

    /// Where the Prompts side was left, so switching back returns there.
    private var lastPromptsSection: WorkspaceSection = .prompts

    /// Full-focus page currently open over the library, if any.
    var focus: FocusTarget? {
        didSet {
            UserDefaults.standard.set(focus?.storageKey, forKey: Self.focusKey)
        }
    }

    var searchQuery: String = ""
    var skillFilter: SkillFilter = .all
    /// Breaks the tie when two saved profiles describe the same set of skills.
    var lastAppliedProfileID: String?

    /// Set by a quick copy that still needs input: the focus page puts the cursor in this variable.
    var pendingVariableFocus: String?

    // Prompt variable scratch values keyed by prompt ID
    var variableInputs: [String: [String: String]] = [:]

    // Rich Variables & Presets (Wave 2 — Lane 3)
    var variablePresets: [VariablePreset] = []
    var recentValuesByVarName: [String: [String]] = [:]
    var activePresetIDByPromptID: [String: String] = [:]

    // Skills Management & Registry
    var showSkillBuilderSheet: Bool = false
    var pendingPromotePrompt: PromptItem? = nil
    var showSkillDirectorySheet: Bool = false
    var skillUpdatesByName: [String: SkillUpdateStatus] = [:]
    var isCheckingSkillUpdates: Bool = false
    var isUpdatingAllSkills: Bool = false

    // Runtime callbacks wired by RuneAppCoordinator so hotkey/watcher updates work even when the main window is closed
    @ObservationIgnored var onGlobalHotkeyChanged: ((GlobalHotkeyOption) -> Void)?
    @ObservationIgnored var onCaptureHotkeyChanged: ((CaptureHotkeyOption) -> Void)?
    @ObservationIgnored var onWatcherInputsChanged: (() -> Void)?
    var globalHotkeyWarning: String? = nil
    var captureHotkeyWarning: String? = nil

    // Quick Access, Direct Paste & Capture (Wave 2 — Lane 1)
    var defaultDeliveryMode: PromptDeliveryMode {
        didSet {
            UserDefaults.standard.set(defaultDeliveryMode.rawValue, forKey: Self.defaultDeliveryModeKey)
        }
    }

    var preferredAITarget: AITargetApp {
        didSet {
            UserDefaults.standard.set(preferredAITarget.rawValue, forKey: Self.preferredAITargetKey)
        }
    }

    // Desktop AI Harnesses & Custom Destinations
    var preferredDestinationID: String {
        didSet {
            UserDefaults.standard.set(preferredDestinationID, forKey: Self.preferredDestinationIDKey)
        }
    }

    var preferDesktopWhenInstalled: Bool {
        didSet {
            UserDefaults.standard.set(preferDesktopWhenInstalled, forKey: Self.preferDesktopWhenInstalledKey)
        }
    }

    var destinationPayload: DestinationStorePayload = DestinationStorePayload() { didSet { destinationsRevision &+= 1 } }
    var installedHarnessesByBundleID: [String: InstalledAppInfo] = [:] { didSet { harnessesRevision &+= 1 } }
    var selectedSettingsTab: SettingsTab = .general

    var captureHotkey: CaptureHotkeyOption {
        didSet {
            UserDefaults.standard.set(captureHotkey.rawValue, forKey: Self.captureHotkeyKey)
            onCaptureHotkeyChanged?(captureHotkey)
        }
    }

    var pendingCaptureDraft: CaptureDraft? = nil
    var launchAtLoginEnabled: Bool = false

    var dismissedDirectPasteHint: Bool {
        didSet {
            UserDefaults.standard.set(dismissedDirectPasteHint, forKey: Self.dismissedDirectPasteHintKey)
        }
    }

    // Companion skill (create prompts and skills from other AI apps)
    var showCompanionSheet: Bool = false
    /// Set when another AI app reports that macOS will not let it into the vault. Shows the fix.
    var vaultAccessRequest: VaultAccessRequest? = nil
    /// Keeps the onboarding card up to confirm an install made in this session.
    var companionJustInstalled: Bool = false
    var dismissedCompanionCard: Bool {
        didSet {
            UserDefaults.standard.set(dismissedCompanionCard, forKey: Self.dismissedCompanionCardKey)
        }
    }

    // Packs & Share (Wave 2 — Lane 4)
    var showStarterPacksSheet: Bool = false
    var exportTarget: ExportTarget? = nil

    // v1.1 MCP Servers, Skill Audit, Mounted Vaults & Setup Bundles
    var mcpServers: [MCPServerRecord] = [] { didSet { mcpRevision &+= 1 } }
    var selectedMCPHarnessFilter: MCPHarness? = nil
    var showAddMCPSheet: Bool = false
    var skillAuditReport: SkillAuditReport? = nil
    var showSkillAuditSheet: Bool = false
    var mountedVaults: [MountedVault] = [] { didSet { mountedVaultsRevision &+= 1 } }
    var mountedPromptsByVaultID: [String: [PromptItem]] = [:] { didSet { mountedPromptsRevision &+= 1 } }
    var mountedTeamSkills: [TeamSkillCandidate] = []
    var vaultSyncStateByID: [String: VaultSyncState] = [:] { didSet { vaultSyncRevision &+= 1 } }
    var showMountedVaultSheet: Bool = false
    var editingMountedVault: MountedVault? = nil
    var pendingSetupBundleProfile: SkillProfile? = nil

    // Library Organization & Sync (Wave 2 — Lane 5)
    var promptSortOrder: PromptSortOrder {
        didSet {
            UserDefaults.standard.set(promptSortOrder.rawValue, forKey: Self.promptSortOrderKey)
        }
    }

    var usageRecords: [String: PromptUsageRecord] = [:] { didSet { usageRevision &+= 1 } }
    var vaultFolderTree: [VaultFolderNode] = [] { didSet { folderTreeRevision &+= 1 } }
    var selectedPromptIDs: Set<String> = []
    var isSelectingPrompts: Bool = false
    var collapsedFolders: Set<String> = []
    var isDirectoryWatcherActive: Bool = false
    var suppressWatcherUntil: Date = .distantPast

    // UI Overlays & Sheets
    var showBulkIngestSheet: Bool = false
    var pendingIngestURLs: [URL] = []
    var showOnboardingSheet: Bool = false
    var showNewProfileSheet: Bool = false
    var focusOmnibarTick: Int = 0
    /// True until the library's search field has taken focus for the latest ⌘K.
    var pendingSearchFocus: Bool = false
    var toastMessage: String?
    var toastAction: ToastAction?
    var errorBannerMessage: String?

    // Settings
    var globalHotkey: GlobalHotkeyOption {
        didSet {
            UserDefaults.standard.set(globalHotkey.rawValue, forKey: Self.globalHotkeyKey)
            onGlobalHotkeyChanged?(globalHotkey)
        }
    }

    var isRailVisible: Bool {
        didSet {
            UserDefaults.standard.set(isRailVisible, forKey: Self.railVisibleKey)
        }
    }

    var showsSourceAvatars: Bool {
        didSet {
            UserDefaults.standard.set(showsSourceAvatars, forKey: Self.showsSourceAvatarsKey)
            if !showsSourceAvatars {
                SourceAvatarStore.shared.clearMemoryCache()
            }
        }
    }

    /// Whole-section disclosure in the rail, remembered between launches.
    var isFoldersSectionCollapsed: Bool {
        didSet {
            UserDefaults.standard.set(isFoldersSectionCollapsed, forKey: Self.foldersCollapsedKey)
        }
    }

    var isMountedVaultsSectionCollapsed: Bool {
        didSet {
            UserDefaults.standard.set(isMountedVaultsSectionCollapsed, forKey: Self.mountedVaultsCollapsedKey)
        }
    }

    var isProfilesSectionCollapsed: Bool {
        didSet {
            UserDefaults.standard.set(isProfilesSectionCollapsed, forKey: Self.profilesCollapsedKey)
        }
    }

    var appearance: AppearanceOption {
        didSet {
            UserDefaults.standard.set(appearance.rawValue, forKey: Self.appearanceKey)
            applyAppearance()
        }
    }

    private var toastTask: Task<Void, Never>?

    init() {
        self.skillStore = SkillStore()
        self.mcpStore = MCPConfigStore()
        let savedHotkey = UserDefaults.standard.string(forKey: Self.globalHotkeyKey)
        self.globalHotkey = savedHotkey.flatMap(GlobalHotkeyOption.init(rawValue:)) ?? .cmdShiftSpace
        let savedSection = UserDefaults.standard.string(forKey: Self.sectionKey)
        self.section = savedSection.flatMap(WorkspaceSection.init(storageKey:)) ?? .prompts
        let savedFocus = UserDefaults.standard.string(forKey: Self.focusKey)
        self.focus = savedFocus.flatMap(FocusTarget.init(storageKey:))
        let savedAppearance = UserDefaults.standard.string(forKey: Self.appearanceKey)
        self.appearance = savedAppearance.flatMap(AppearanceOption.init(rawValue:)) ?? .system
        if UserDefaults.standard.object(forKey: Self.railVisibleKey) != nil {
            self.isRailVisible = UserDefaults.standard.bool(forKey: Self.railVisibleKey)
        } else {
            self.isRailVisible = true
        }
        // Opt-in by default so nothing leaves this Mac without explicit user consent
        self.showsSourceAvatars = UserDefaults.standard.object(forKey: Self.showsSourceAvatarsKey) as? Bool ?? false
        self.isFoldersSectionCollapsed = UserDefaults.standard.bool(forKey: Self.foldersCollapsedKey)
        self.isMountedVaultsSectionCollapsed = UserDefaults.standard.bool(forKey: Self.mountedVaultsCollapsedKey)
        self.isProfilesSectionCollapsed = UserDefaults.standard.bool(forKey: Self.profilesCollapsedKey)
        let savedDeliveryMode = UserDefaults.standard.string(forKey: Self.defaultDeliveryModeKey)
        self.defaultDeliveryMode = savedDeliveryMode.flatMap(PromptDeliveryMode.init(rawValue:)) ?? .pasteIntoActiveApp
        let savedAITarget = UserDefaults.standard.string(forKey: Self.preferredAITargetKey)
        self.preferredAITarget = savedAITarget.flatMap(AITargetApp.init(rawValue:)) ?? .claude
        if let savedDest = UserDefaults.standard.string(forKey: Self.preferredDestinationIDKey),
           !savedDest.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.preferredDestinationID = savedDest
        } else {
            self.preferredDestinationID = AIDestinationIDHelpers.migrateLegacyTargetID(savedAITarget)
        }
        if UserDefaults.standard.object(forKey: Self.preferDesktopWhenInstalledKey) != nil {
            self.preferDesktopWhenInstalled = UserDefaults.standard.bool(forKey: Self.preferDesktopWhenInstalledKey)
        } else {
            self.preferDesktopWhenInstalled = true
        }
        let savedCaptureHotkey = UserDefaults.standard.string(forKey: Self.captureHotkeyKey)
        self.captureHotkey = savedCaptureHotkey.flatMap(CaptureHotkeyOption.init(rawValue:)) ?? .optionShiftSpace
        self.dismissedDirectPasteHint = UserDefaults.standard.bool(forKey: Self.dismissedDirectPasteHintKey)
        self.dismissedCompanionCard = UserDefaults.standard.bool(forKey: Self.dismissedCompanionCardKey)
        let savedSortOrder = UserDefaults.standard.string(forKey: Self.promptSortOrderKey)
        self.promptSortOrder = savedSortOrder.flatMap(PromptSortOrder.init(rawValue:)) ?? .recentlyUsed

        let savedPath = UserDefaults.standard.string(forKey: Self.vaultPathKey)
        let initialURL: URL
        if let savedPath, !savedPath.isEmpty {
            initialURL = URL(fileURLWithPath: savedPath, isDirectory: true)
        } else {
            initialURL = PromptVaultStore.defaultVaultURL()
        }

        self.vaultStore = PromptVaultStore(vaultURL: initialURL)

        let onboarded = UserDefaults.standard.bool(forKey: Self.hasCompletedOnboardingKey)
        if !onboarded {
            self.showOnboardingSheet = true
        }

        if section != .skills && section != .mcps {
            lastPromptsSection = section
        }
        // Never eagerly create a default vault folder before first-run onboarding finishes
        reloadAll(seedIfEmpty: false, createVaultIfMissing: onboarded)
        scheduleAutoSyncForMountedVaults()
        dayRolloverObserver = NotificationCenter.default.addObserver(
            forName: .NSCalendarDayChanged,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.dayRolloverRevision &+= 1
            }
        }
    }

    // MARK: - Derived Collections

    var skillStats: SkillStats {
        let rev = skillsRevision
        if let cached = derivedCache.skillStats, cached.rev == rev {
            return cached.value
        }
        let stats = SkillStats.compute(from: skills)
        derivedCache.skillStats = (rev, stats)
        return stats
    }

    var combinedStartupTokens: Int {
        skillStats.estimatedTokens + mcpStats.estimatedClaudeTokens
    }

    var combinedLoadBand: ContextLoadBand {
        ContextLoadBand.forTotalTokens(combinedStartupTokens)
    }

    /// Combined primary + enabled mounted vault prompts for global search & Quick Picker.
    var allPrompts: [PromptItem] {
        let pRev = promptsRevision
        let mvRev = mountedVaultsRevision
        let mpRev = mountedPromptsRevision
        if let cached = derivedCache.allPrompts,
           cached.promptsRev == pRev,
           cached.mountedVaultsRev == mvRev,
           cached.mountedPromptsRev == mpRev {
            return cached.value
        }
        let combined = prompts + allMountedPrompts
        derivedCache.allPrompts = (pRev, mvRev, mpRev, combined)
        return combined
    }

    var filteredSkills: [Skill] {
        let key = AppModelDerivedCache.FilteredSkillsKey(
            skillsRev: skillsRevision,
            query: searchQuery,
            filter: skillFilter
        )
        if let cached = derivedCache.filteredSkills, cached.key == key {
            return cached.value
        }
        let result = SearchEngine.filterSkills(skills, query: searchQuery, filter: skillFilter)
        derivedCache.filteredSkills = (key, result)
        return result
    }

    var filteredPrompts: [PromptItem] {
        sortedFilteredPrompts
    }

    var vaultFolders: [String] {
        let topLevel = Set(prompts.compactMap { prompt -> String? in
            let first = prompt.folder.split(separator: "/").first.map(String.init) ?? ""
            return first.isEmpty ? nil : first
        })
        return topLevel.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }

    var promptByID: [String: PromptItem] {
        let pRev = promptsRevision
        let mpRev = mountedPromptsRevision
        if let cached = derivedCache.promptByID,
           cached.promptsRev == pRev,
           cached.mountedPromptsRev == mpRev {
            return cached.value
        }
        var map: [String: PromptItem] = [:]
        map.reserveCapacity(prompts.count)
        for p in prompts { map[p.id] = p }
        for vaultPrompts in mountedPromptsByVaultID.values {
            for p in vaultPrompts { map[p.id] = p }
        }
        derivedCache.promptByID = (pRev, mpRev, map)
        return map
    }

    var focusedPrompt: PromptItem? {
        guard case .prompt(let id) = focus else { return nil }
        return promptByID[id]
    }

    var focusedSkill: Skill? {
        guard case .skill(let id) = focus else { return nil }
        return skills.first(where: { $0.id == id })
    }

    var focusedMCPServer: MCPServerRecord? {
        guard case .mcpServer(let id) = focus else { return nil }
        return mcpServers.first(where: { $0.id == id })
    }

    var pinnedPrompts: [PromptItem] {
        let rev = promptsRevision
        if let cached = derivedCache.pinnedPrompts, cached.rev == rev {
            return cached.value
        }
        let pinned = prompts.filter(\.isFavorite)
        derivedCache.pinnedPrompts = (rev, pinned)
        return pinned
    }

    /// Name of the place a focus page returns to.
    var sectionTitle: String {
        switch section {
        case .skills: return "Skills"
        case .mcps: return "MCP Servers"
        case .prompts: return "Prompts"
        case .pinned: return "Pinned"
        case .folder(let name): return name
        case .tag(let name): return "#\(name)"
        case .mountedVault(let vaultID):
            return mountedVaultByID[vaultID]?.name ?? "Mounted Vault"
        }
    }

    var vaultDisplayName: String {
        let path = vaultStore.vaultURL.path
        if path.contains("com~apple~CloudDocs") {
            return "iCloud · \(vaultStore.vaultURL.lastPathComponent)"
        }
        return vaultStore.vaultURL.lastPathComponent
    }

    var isShowingSkills: Bool {
        section == .skills
    }

    var library: WorkspaceLibrary {
        (section == .skills || section == .mcps) ? .skills : .prompts
    }

    /// The profile the current skill modes (and MCP states, when saved) amount to, so it stays right after a relaunch or an outside edit.
    var activeProfile: SkillProfile? {
        let key = AppModelDerivedCache.ActiveProfileKey(
            profilesRev: profilesRevision,
            skillsRev: skillsRevision,
            mcpRev: mcpRevision,
            lastAppliedProfileID: lastAppliedProfileID
        )
        if let cached = derivedCache.activeProfile, cached.key == key {
            return cached.value
        }
        let matching = profiles.filter { $0.matches(skills: skills, mcpServers: mcpServers) }
        let resolved = matching.first { $0.id == lastAppliedProfileID } ?? matching.first
        derivedCache.activeProfile = (key, resolved)
        return resolved
    }

    var activeProfileID: String? {
        activeProfile?.id
    }

    func promptCount(inFolder folder: String) -> Int {
        prompts.filter { prompt in
            prompt.folder == folder || prompt.folder.hasPrefix(folder + "/")
        }.count
    }

    // MARK: - Vault & Reloading

    func reloadAll(seedIfEmpty: Bool = false, createVaultIfMissing: Bool = true) {
        var errors: [String] = []
        var vaultExists = false

        do {
            if createVaultIfMissing && !showOnboardingSheet {
                try vaultStore.ensureVaultReady(seedIfEmpty: seedIfEmpty)
            }
            vaultExists = FileManager.default.fileExists(atPath: vaultStore.vaultURL.path)
            if vaultExists {
                prompts = try vaultStore.loadPrompts()
                profiles = vaultStore.loadProfiles()
            } else {
                prompts = []
                profiles = []
            }
        } catch {
            vaultExists = FileManager.default.fileExists(atPath: vaultStore.vaultURL.path)
            errors.append(error.localizedDescription)
        }

        do {
            skills = try skillStore.loadSkills()
        } catch {
            errors.append(error.localizedDescription)
        }

        do {
            mcpServers = try mcpStore.loadServers()
        } catch {
            errors.append(error.localizedDescription)
        }

        if vaultExists {
            loadMountedVaults()
        } else {
            mountedVaults = []
            mountedPromptsByVaultID = [:]
            mountedTeamSkills = []
            vaultSyncStateByID = [:]
        }

        refreshSkillAuditAsync()

        errorBannerMessage = errors.isEmpty ? nil : errors.joined(separator: " ")

        loadUsageAndFolders()
        loadVariableState()
        destinationPayload = DestinationStore(vaultStore: vaultStore).load()
        refreshInstalledHarnessesIfStale(maxAge: 0)
        refreshLoginItemStatus()

        // A focus target or folder that no longer exists on disk falls back to the library
        if focus != nil, focusedPrompt == nil, focusedSkill == nil, focusedMCPServer == nil {
            focus = nil
        }
        if !isReachable(section) {
            section = .prompts
        }
    }

    func scheduleAutoSyncForMountedVaults() {
        guard mountedVaults.contains(where: { $0.isEnabled && $0.autoSyncOnLaunch && $0.isGitBacked }) else {
            return
        }
        Task { [weak self] in
            await self?.syncAllAutoSyncVaults()
        }
    }

    // MARK: - Navigation

    func go(to newSection: WorkspaceSection) {
        focus = nil
        searchQuery = ""
        if newSection != section {
            skillFilter = .all
        }
        section = newSection
    }

    /// Flips between Prompts and Skills, returning each side to where it was left.
    func switchLibrary(to target: WorkspaceLibrary) {
        guard target != library else { return }
        focus = nil
        searchQuery = ""
        clearPromptSelection()
        switch target {
        case .skills:
            section = .skills
        case .prompts:
            section = isReachable(lastPromptsSection) ? lastPromptsSection : .prompts
        }
    }

    func showSkills(_ filter: SkillFilter) {
        go(to: .skills)
        skillFilter = filter
    }

    private func isReachable(_ section: WorkspaceSection) -> Bool {
        switch section {
        case .folder(let name):
            return allFolderPaths.contains(name)
        case .tag(let name):
            return allTagSummaries.contains { $0.name.caseInsensitiveCompare(name) == .orderedSame }
        case .mountedVault(let vaultID):
            return mountedVaults.contains { $0.id == vaultID && $0.isEnabled }
        case .skills, .mcps, .prompts, .pinned:
            return true
        }
    }

    func openPrompt(_ id: String) {
        focus = .prompt(id)
    }

    func openSkill(_ id: String) {
        focus = .skill(id)
    }

    func closeFocus() {
        focus = nil
    }

    func selectVault(url: URL, seedStarterIfEmpty: Bool = false) {
        UserDefaults.standard.set(url.path, forKey: Self.vaultPathKey)
        UserDefaults.standard.set(true, forKey: Self.hasCompletedOnboardingKey)
        vaultStore = PromptVaultStore(vaultURL: url)
        hasLoadedUsageAndFolders = false
        cachedDiskFolders = []
        variableInputs = [:]
        activePresetIDByPromptID = [:]
        selectedPromptIDs = []
        isSelectingPrompts = false
        collapsedFolders = []
        showOnboardingSheet = false
        focus = nil
        section = .prompts
        reloadAll(seedIfEmpty: seedStarterIfEmpty, createVaultIfMissing: true)
        scheduleAutoSyncForMountedVaults()
        onWatcherInputsChanged?()
        do {
            try skillStore.updateCompanionVault(url, cliURL: bundledCLIURL)
        } catch {
            errorBannerMessage = "Could not point the Save to Rune skill at this vault: \(error.localizedDescription)"
        }
        showToast("Vault ready at \(vaultDisplayName)")
    }

    func chooseVaultFolderWithPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Use Vault Folder"
        panel.message = "Choose a folder for your Rune Markdown prompt vault (iCloud Drive, local folder, or an existing Obsidian vault)."

        if panel.runModal() == .OK, let url = panel.url {
            selectVault(url: url)
        }
    }

    func openBulkIngest(staging urls: [URL] = []) {
        if showBulkIngestSheet && !urls.isEmpty {
            let existing = Set(pendingIngestURLs)
            pendingIngestURLs.append(contentsOf: urls.filter { !existing.contains($0) })
        } else {
            pendingIngestURLs = urls
        }
        showBulkIngestSheet = true
    }

    // MARK: - Skill Actions

    func setSkillMode(_ mode: SkillMode, for skill: Skill) {
        markInternalWrite()
        do {
            try skillStore.setClaudeModes([skill.name: mode])
            if let idx = skills.firstIndex(where: { $0.id == skill.id }) {
                skills[idx].mode = mode
            }
            refreshSkillAuditAsync()
            showToast("\(skill.name) → \(mode.label)")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func setBulkVisibleSkillModes(_ mode: SkillMode) {
        let targets = filteredSkills.filter(\.isInClaude)
        guard !targets.isEmpty else { return }
        let changes = Dictionary(uniqueKeysWithValues: targets.map { ($0.name, mode) })
        markInternalWrite()
        do {
            try skillStore.setClaudeModes(changes)
            let ids = Set(targets.map(\.id))
            for idx in skills.indices where ids.contains(skills[idx].id) {
                skills[idx].mode = mode
            }
            refreshSkillAuditAsync()
            showToast("Set \(targets.count) skills to \(mode.label)")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func toggleAgent(_ runtime: AgentRuntime, for skill: Skill) {
        let currentlyEnabled = skill.agentStates[runtime]?.isInstalled ?? false
        markInternalWrite()
        do {
            try skillStore.setAgentEnabled(runtime, enabled: !currentlyEnabled, for: skill)
            skills = try skillStore.loadSkills()
            refreshSkillAuditAsync()
            showToast("\(skill.name) \(currentlyEnabled ? "unlinked from" : "linked to") \(runtime.displayName)")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    @discardableResult
    func saveSkillMarkdown(_ markdown: String, for skill: Skill) -> Bool {
        markInternalWrite()
        do {
            let parsedNew = FrontmatterParser.parse(markdown)
            let newName = (parsedNew.fields["name"]?.trimmingCharacters(in: .whitespacesAndNewlines))
                .flatMap { $0.isEmpty ? nil : $0 } ?? skill.folderName

            try skillStore.saveSkillMarkdown(markdown, for: skill)

            // If frontmatter `name:` changed in Raw mode, migrate any Claude override key cleanly
            if newName != skill.name && skill.isInClaude && skill.mode != .on {
                try skillStore.setClaudeModes([skill.name: .on, newName: skill.mode])
            }

            skills = try skillStore.loadSkills()
            refreshSkillAuditAsync()
            // A rename in Raw mode changes the skill's identity; keep the page on the renamed skill
            if focus == .skill(skill.id), !skills.contains(where: { $0.id == skill.id }),
               let renamed = skills.first(where: { $0.name == newName }) {
                focus = .skill(renamed.id)
            }
            showToast("Saved \(newName)/SKILL.md")
            return true
        } catch {
            errorBannerMessage = error.localizedDescription
            return false
        }
    }

    // MARK: - Skill Profiles

    func saveCurrentAsProfile(name: String, includeMCP: Bool = true) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var modes: [String: SkillMode] = [:]
        for skill in skills where skill.isInClaude && skill.mode != .off {
            modes[skill.name] = skill.mode
        }
        let mcpSnapshot: [String: [String: Bool]]? = {
            guard includeMCP, !mcpServers.isEmpty else { return nil }
            let snapshot = currentMCPStatesSnapshot()
            return snapshot.isEmpty ? nil : snapshot
        }()
        let profile = SkillProfile(
            name: trimmed,
            modes: modes,
            defaultUnlistedMode: .off,
            mcpStates: mcpSnapshot
        )
        let previousProfiles = profiles
        let previousAppliedID = lastAppliedProfileID
        profiles.append(profile)
        lastAppliedProfileID = profile.id
        markInternalWrite()
        do {
            try vaultStore.saveProfiles(profiles)
            showToast("Saved profile “\(trimmed)”")
        } catch {
            profiles = previousProfiles
            lastAppliedProfileID = previousAppliedID
            errorBannerMessage = error.localizedDescription
        }
    }

    func applyProfile(_ profile: SkillProfile) {
        guard profile.id != activeProfileID else { return }
        var changes: [String: SkillMode] = [:]
        var previousSkillModes: [String: SkillMode] = [:]
        for skill in skills where skill.isInClaude {
            changes[skill.name] = profile.mode(forSkillNamed: skill.name)
            previousSkillModes[skill.name] = skill.mode
        }
        let previousProfileID = activeProfileID
        guard writeSkillModes(changes) else { return }

        var previousMCPStates: [String: [String: Bool]]?
        var mcpWarnings: [String] = []
        var mcpAppliedCount = 0

        if let targetMCPStates = profile.mcpStates, !targetMCPStates.isEmpty {
            markInternalWrite()
            do {
                let mcpResult = try mcpStore.applyMCPStates(targetMCPStates)
                mcpServers = try mcpStore.loadServers()
                previousMCPStates = mcpResult.previousStates
                mcpAppliedCount = mcpResult.appliedChanges.count
                mcpWarnings = mcpResult.warnings
            } catch {
                mcpWarnings = [error.localizedDescription]
            }
        }

        refreshSkillAuditAsync()
        lastAppliedProfileID = profile.id

        if !mcpWarnings.isEmpty {
            errorBannerMessage = mcpWarnings.joined(separator: " ")
        }

        let toastText: String = {
            if mcpAppliedCount > 0 {
                return "Applied “\(profile.name)” · \(mcpAppliedCount) MCP \(mcpAppliedCount == 1 ? "change" : "changes")"
            }
            return "Applied “\(profile.name)”"
        }()

        showToast(
            toastText,
            action: ToastAction(title: "Undo") { [weak self] in
                guard let self else { return }
                let skillsRestored = self.writeSkillModes(previousSkillModes)
                if let previousMCPStates, !previousMCPStates.isEmpty {
                    self.markInternalWrite()
                    do {
                        _ = try self.mcpStore.applyMCPStates(previousMCPStates)
                        self.mcpServers = try self.mcpStore.loadServers()
                    } catch {
                        self.errorBannerMessage = error.localizedDescription
                    }
                }
                self.refreshSkillAuditAsync()
                guard skillsRestored else { return }
                self.lastAppliedProfileID = previousProfileID
                self.showToast(
                    previousMCPStates != nil
                        ? "Restored your previous skills and MCP servers"
                        : "Restored your previous skills"
                )
            }
        )
    }

    private func writeSkillModes(_ modes: [String: SkillMode]) -> Bool {
        markInternalWrite()
        do {
            try skillStore.setClaudeModes(modes)
            for idx in skills.indices where skills[idx].isInClaude {
                if let mode = modes[skills[idx].name] {
                    skills[idx].mode = mode
                }
            }
            return true
        } catch {
            errorBannerMessage = error.localizedDescription
            return false
        }
    }

    func deleteProfile(_ profile: SkillProfile) {
        let previousProfiles = profiles
        let previousAppliedID = lastAppliedProfileID
        profiles.removeAll { $0.id == profile.id }
        if lastAppliedProfileID == profile.id { lastAppliedProfileID = nil }
        markInternalWrite()
        do {
            try vaultStore.saveProfiles(profiles)
            showToast(
                "Deleted profile “\(profile.name)”",
                action: ToastAction(title: "Undo") { [weak self] in
                    guard let self else { return }
                    self.markInternalWrite()
                    self.profiles = previousProfiles
                    self.lastAppliedProfileID = previousAppliedID
                    do {
                        try self.vaultStore.saveProfiles(self.profiles)
                        self.showToast("Restored profile “\(profile.name)”")
                    } catch {
                        self.errorBannerMessage = error.localizedDescription
                    }
                }
            )
        } catch {
            profiles = previousProfiles
            lastAppliedProfileID = previousAppliedID
            errorBannerMessage = error.localizedDescription
        }
    }

    // MARK: - Prompt Actions

    func createNewPrompt(inFolder folder: String? = nil) {
        let targetFolder: String
        if let folder {
            targetFolder = folder
        } else if case .folder(let current) = section {
            targetFolder = current
        } else {
            targetFolder = ""
        }

        markInternalWrite()
        do {
            let created = try vaultStore.createPrompt(
                title: "Untitled Prompt",
                folder: targetFolder,
                tags: [],
                isFavorite: false,
                body: ""
            )
            upsertPromptInMemory(created)
            refreshFolderTreeInMemory()
            searchQuery = ""
            section = targetFolder.isEmpty ? .prompts : .folder(targetFolder)
            focus = .prompt(created.id)
            showToast("Created new prompt")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func savePrompt(_ prompt: PromptItem, silent: Bool = false) {
        if prompt.isFromMountedVault {
            guard !prompt.isReadOnly else { return }
            _ = saveMountedPrompt(prompt, silent: silent)
            return
        }
        markInternalWrite()
        do {
            let saved = try vaultStore.savePrompt(prompt)
            upsertPromptInMemory(saved, replacingOldID: prompt.id)
            // Retitling or moving a prompt changes its vault path; migrate metadata and keep focus intact
            if saved.id != prompt.id {
                let usageStore = UsageTrackerStore(vaultStore: vaultStore)
                let migratedUsage = usageStore.migrateID(from: prompt.id, to: saved.id, in: usageRecords)
                if migratedUsage != usageRecords {
                    usageRecords = migratedUsage
                    try? usageStore.save(migratedUsage)
                }
                migrateVariableState(from: prompt.id, to: saved.id)
                if selectedPromptIDs.remove(prompt.id) != nil {
                    selectedPromptIDs.insert(saved.id)
                }
                if focus == .prompt(prompt.id) {
                    focus = .prompt(saved.id)
                }
            }
            refreshFolderTreeInMemory()
            if !silent {
                showToast("Saved “\(saved.title)”")
            }
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func deletePrompt(_ prompt: PromptItem) {
        guard !prompt.isReadOnly, !prompt.isFromMountedVault else { return }
        markInternalWrite()
        do {
            try vaultStore.deletePrompt(prompt)
            removePromptInMemory(id: prompt.id)
            refreshFolderTreeInMemory()
            selectedPromptIDs.remove(prompt.id)
            if focus == .prompt(prompt.id) {
                focus = nil
            }
            showToast("Moved “\(prompt.title)” to Trash")
        } catch {
            errorBannerMessage = error.localizedDescription
        }
    }

    func toggleFavorite(_ prompt: PromptItem) {
        guard !prompt.isReadOnly else { return }
        var copy = prompt
        copy.isFavorite.toggle()
        savePrompt(copy, silent: true)
        showToast(copy.isFavorite ? "Pinned “\(copy.title)”" : "Unpinned “\(copy.title)”")
    }

    func copyPrompt(_ prompt: PromptItem, values: [String: String]? = nil) {
        let resolvedValues = values ?? variableInputs[prompt.id] ?? [:]
        let text = renderPrompt(prompt, values: resolvedValues)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(text, forType: .string)
        recordUsedVariableValues(for: prompt.id, values: resolvedValues)
        recordPromptUsage(prompt.id)
        showToast("Copied “\(prompt.title)”")
    }

    /// Variables with no default and nothing typed yet. Copying now would leave `{{name}}` in the text.
    func missingVariables(for prompt: PromptItem) -> [PromptVariable] {
        missingVariables(for: prompt, context: currentRenderContext())
    }

    /// One click from a row or chip: copies when nothing is required, otherwise opens the prompt
    /// with the cursor in the first empty variable. Returns true when it copied.
    @discardableResult
    func quickCopy(_ prompt: PromptItem) -> Bool {
        if let firstMissing = missingVariables(for: prompt).first {
            pendingVariableFocus = firstMissing.name
            focus = .prompt(prompt.id)
            return false
        }
        copyPrompt(prompt)
        return true
    }

    @discardableResult
    func ingestPrompts(_ candidates: [IngestCandidate], defaultFolder: String, sharedTags: [String]) -> Bool {
        let included = candidates.filter(\.isIncluded)
        guard !included.isEmpty else { return false }

        markInternalWrite()
        var createdItems: [PromptItem] = []
        createdItems.reserveCapacity(included.count)
        do {
            for item in included {
                let folder = item.folder.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? defaultFolder
                    : item.folder
                var seenTags = Set<String>()
                var mergedTags: [String] = []
                for rawTag in item.tags + sharedTags {
                    let clean = rawTag.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                    guard !clean.isEmpty, seenTags.insert(clean.lowercased()).inserted else { continue }
                    mergedTags.append(clean)
                }
                var extra: [String: String] = [:]
                let trimmedSource = item.source.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedSource.isEmpty {
                    extra["source"] = trimmedSource
                }
                let trimmedTarget = item.target.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedTarget.isEmpty {
                    extra["target"] = trimmedTarget
                }
                let created = try vaultStore.createPrompt(
                    title: item.title,
                    folder: folder,
                    tags: mergedTags,
                    isFavorite: false,
                    extraFrontmatter: extra,
                    body: item.body
                )
                createdItems.append(created)
            }
            for created in createdItems {
                upsertPromptInMemory(created)
            }
            refreshFolderTreeInMemory()
            focus = nil
            searchQuery = ""
            section = .prompts
            showBulkIngestSheet = false
            let importedCount = createdItems.count
            showToast("Imported \(importedCount) prompt\(importedCount == 1 ? "" : "s") to vault")
            return true
        } catch {
            // Reload any partially written prompts so in-memory state stays aligned with disk
            if let reloaded = try? vaultStore.loadPrompts() {
                prompts = reloaded
                refreshFolderTree()
            }
            errorBannerMessage = error.localizedDescription
            return false
        }
    }

    func bindingForVariable(promptID: String, variable: PromptVariable) -> Binding<String> {
        Binding(
            get: { [weak self] in
                self?.variableInputs[promptID]?[variable.name] ?? variable.defaultValue
            },
            set: { [weak self] newValue in
                guard let self else { return }
                var map = self.variableInputs[promptID] ?? [:]
                map[variable.name] = newValue
                self.variableInputs[promptID] = map
            }
        )
    }

    // MARK: - Helpers

    /// Applies the Appearance setting to every window. Safe to call before the app has finished launching.
    func applyAppearance() {
        NSApplication.shared.appearance = appearance.nsAppearance
    }

    func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func triggerOmnibarFocus() {
        focus = nil
        pendingSearchFocus = true
        focusOmnibarTick += 1
    }

    func showToast(_ message: String, action: ToastAction? = nil) {
        toastTask?.cancel()
        withAnimation(.easeOut(duration: 0.16)) {
            toastMessage = message
            toastAction = action
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(action == nil ? 1.8 : 6))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.2)) {
                self?.toastMessage = nil
                self?.toastAction = nil
            }
        }
    }
}
