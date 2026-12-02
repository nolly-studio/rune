import SwiftUI
import RuneCore

/// The quiet left rail: a switch between Prompts and Skills, then only what belongs to that side,
/// and the vault itself. Tags live in search; everything else is in the page or behind ⌘K.
struct RailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var onOpenQuickPicker: () -> Void

    @State private var showNewFolderPopover = false
    @State private var newFolderDraft = ""
    @State private var folderModal: FolderModal?
    @State private var folderPendingDelete: VaultFolderNode?
    @State private var profilePendingDelete: SkillProfile?
    @State private var vaultPendingUnmount: MountedVault?
    @State private var dropTargetedFolder: String?
    @State private var isRootDropTargeted = false
    @State private var springLoadTask: Task<Void, Never>?

    private enum FolderModal: Identifiable {
        case newSubfolder(parent: String)
        case rename(node: VaultFolderNode)

        var id: String {
            switch self {
            case .newSubfolder(let parent): return "subfolder:\(parent)"
            case .rename(let node): return "rename:\(node.fullPath)"
            }
        }
    }

    private var visibleFolderNodes: [VaultFolderNode] {
        var nodes: [VaultFolderNode] = []
        func visit(_ list: [VaultFolderNode]) {
            for node in list {
                nodes.append(node)
                if node.hasChildren && !model.collapsedFolders.contains(node.fullPath) {
                    visit(node.children)
                }
            }
        }
        visit(model.vaultFolderTree)
        return nodes
    }

    private var hasAnyNestedFolders: Bool {
        model.vaultFolderTree.contains(where: \.hasChildren)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            RailLibrarySwitch(
                selection: model.library,
                skillsOnCount: model.skillStats.onCount,
                reduceMotion: reduceMotion
            ) { library in
                model.switchLibrary(to: library)
            }
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 12)

            // Each side keeps its own scroll view, so one never opens at the other's offset
            switch model.library {
            case .prompts:
                promptsNavigation
            case .skills:
                skillsNavigation
            }

            footer
        }
        .frame(width: RuneMetrics.railWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(RuneColors.rail)
        .onAppear {
            model.loadUsageAndFolders()
        }
        .onChange(of: model.prompts) { _, _ in
            model.refreshFolderTree()
        }
        .onChange(of: model.vaultStore.vaultURL) { _, _ in
            model.loadUsageAndFolders()
        }
        .sheet(item: $folderModal) { modal in
            switch modal {
            case .newSubfolder(let parent):
                FolderNameSheet(
                    title: "New subfolder",
                    subtitle: "Inside \(parent)",
                    placeholder: "Subfolder name",
                    confirmLabel: "Create folder",
                    initialText: ""
                ) { input in
                    model.createFolder(path: "\(parent)/\(input)")
                }
            case .rename(let node):
                FolderNameSheet(
                    title: "Rename folder",
                    subtitle: node.fullPath,
                    placeholder: "Folder name",
                    confirmLabel: "Rename",
                    initialText: node.name
                ) { input in
                    let destination: String
                    if input.contains("/") {
                        destination = input
                    } else {
                        let parent = (node.fullPath as NSString).deletingLastPathComponent
                        destination = (parent.isEmpty || parent == ".") ? input : "\(parent)/\(input)"
                    }
                    model.renameFolder(from: node.fullPath, to: destination)
                }
            }
        }
        .alert(
            "Move “\(folderPendingDelete?.name ?? "")” to Trash?",
            isPresented: Binding(
                get: { folderPendingDelete != nil },
                set: { if !$0 { folderPendingDelete = nil } }
            ),
            presenting: folderPendingDelete
        ) { node in
            Button("Cancel", role: .cancel) {
                folderPendingDelete = nil
            }
            Button("Move to Trash", role: .destructive) {
                model.deleteFolder(path: node.fullPath)
                folderPendingDelete = nil
            }
        } message: { node in
            if node.promptCount > 0 {
                Text("This moves “\(node.fullPath)” and its \(node.promptCount) \(node.promptCount == 1 ? "prompt" : "prompts") to the Trash.")
            } else {
                Text("This moves the empty folder “\(node.fullPath)” to the Trash.")
            }
        }
        .alert(
            "Delete profile “\(profilePendingDelete?.name ?? "")”?",
            isPresented: Binding(
                get: { profilePendingDelete != nil },
                set: { if !$0 { profilePendingDelete = nil } }
            ),
            presenting: profilePendingDelete
        ) { profile in
            Button("Cancel", role: .cancel) {
                profilePendingDelete = nil
            }
            Button("Delete Profile", role: .destructive) {
                model.deleteProfile(profile)
                profilePendingDelete = nil
            }
        } message: { profile in
            Text("This removes the saved profile “\(profile.name)”. Your installed skills stay untouched.")
        }
        .alert(
            "Unmount “\(vaultPendingUnmount?.name ?? "")”?",
            isPresented: Binding(
                get: { vaultPendingUnmount != nil },
                set: { if !$0 { vaultPendingUnmount = nil } }
            ),
            presenting: vaultPendingUnmount
        ) { vault in
            Button("Cancel", role: .cancel) {
                vaultPendingUnmount = nil
            }
            Button("Unmount", role: .destructive) {
                model.removeMountedVault(id: vault.id)
                vaultPendingUnmount = nil
            }
        } message: { vault in
            Text("Rune will stop showing prompts from “\(vault.name)”. Files on disk will not be deleted.")
        }
    }

    // MARK: - Prompts side

    private var promptsNavigation: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 1) {
                RailRow(
                    title: "All prompts",
                    systemImage: "doc.text",
                    isSelected: model.section == .prompts,
                    isDropTargeted: isRootDropTargeted
                ) {
                    model.go(to: .prompts)
                } trailing: {
                    RailCount(value: model.prompts.count, isSelected: model.section == .prompts)
                }
                .dropDestination(for: String.self) { items, _ in
                    handlePromptDrop(items, toFolder: "")
                } isTargeted: { targeted in
                    isRootDropTargeted = targeted
                }

                RailRow(
                    title: "Pinned",
                    systemImage: "star",
                    isSelected: model.section == .pinned
                ) {
                    model.go(to: .pinned)
                } trailing: {
                    RailCount(value: model.pinnedPrompts.count, isSelected: model.section == .pinned)
                }

                // Tags live in search; the one being viewed shows here so the rail still says where you are
                if case .tag(let tagName) = model.section {
                    RailRow(title: tagName, systemImage: "number", isSelected: true) {
                        model.go(to: .tag(tagName))
                    } trailing: {
                        EmptyView()
                    }
                }
            }
            .padding(.horizontal, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    foldersHeader
                        .padding(.top, 22)

                    if model.vaultFolderTree.isEmpty {
                        RailPlaceholderRow(title: "New folder…", systemImage: "folder.badge.plus") {
                            newFolderDraft = ""
                            showNewFolderPopover = true
                        }
                    } else if !isFoldersCollapsed {
                        VStack(spacing: 1) {
                            ForEach(visibleFolderNodes) { node in
                                folderRow(node)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 2)
                    }

                    mountedVaultsHeader
                        .padding(.top, 22)

                    if model.mountedVaults.isEmpty {
                        RailPlaceholderRow(title: "Mount folder or repo…", systemImage: "externaldrive.badge.plus") {
                            model.editingMountedVault = nil
                            model.showMountedVaultSheet = true
                        }
                    } else if !isMountedVaultsCollapsed {
                        VStack(spacing: 1) {
                            ForEach(model.mountedVaults) { vault in
                                mountedVaultRow(vault)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.top, 2)
                    }
                }
                .padding(.bottom, 10)
            }
            .hideScrollEdgeEffectOnTahoe()
        }
    }

    // MARK: - Skills side

    private var skillsNavigation: some View {
        let stats = model.skillStats

        return VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 1) {
                skillFilterRow(.all, title: "All skills", tone: nil, count: stats.totalSkills)
                skillFilterRow(.on, title: "On", tone: .on, count: stats.onCount)
                skillFilterRow(.limited, title: "Limited", tone: .limited, count: stats.limitedCount)
                // Skills Claude cannot see count as off, the same way the page groups them
                skillFilterRow(.off, title: "Off", tone: .off, count: stats.totalSkills - stats.activeCount)

                Rectangle()
                    .fill(RuneColors.hairline)
                    .frame(height: 1)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)

                RailRow(
                    title: "MCP Servers",
                    systemImage: "puzzlepiece.extension",
                    isSelected: model.section == .mcps
                ) {
                    model.go(to: .mcps)
                } trailing: {
                    RailCount(value: model.enabledMCPServerCount, isSelected: model.section == .mcps)
                }
            }
            .padding(.horizontal, 10)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    // A profile is a set of skills, so it needs some to exist
                    if !model.skills.isEmpty || !model.profiles.isEmpty {
                        profilesHeader
                            .padding(.top, 22)

                        if model.profiles.isEmpty {
                            RailPlaceholderRow(title: "Save current set…", systemImage: "square.stack.3d.up") {
                                model.showNewProfileSheet = true
                            }
                        } else if !isProfilesCollapsed {
                            VStack(spacing: 1) {
                                ForEach(model.profiles) { profile in
                                    profileRow(profile)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.top, 2)
                        }
                    }
                }
                .padding(.bottom, 10)
            }
            .hideScrollEdgeEffectOnTahoe()
        }
    }

    private func skillFilterRow(_ filter: SkillFilter, title: String, tone: SkillTone?, count: Int) -> some View {
        let isSelected = model.section == .skills && model.skillFilter == filter
        return RailRow(title: title, systemImage: "bolt", tone: tone, isSelected: isSelected) {
            model.showSkills(filter)
        } trailing: {
            RailCount(value: count, isSelected: isSelected)
        }
    }

    // MARK: - Mounted Vaults Section

    private var isMountedVaultsCollapsed: Bool {
        model.isMountedVaultsSectionCollapsed && !model.mountedVaults.isEmpty
    }

    private var isMountedVaultSectionActive: Bool {
        if case .mountedVault = model.section { return true }
        return false
    }

    private var mountedVaultsHeader: some View {
        RailSectionHeader(
            title: "Mounted Vaults",
            count: model.mountedVaults.count,
            isCollapsed: isMountedVaultsCollapsed,
            containsSelection: isMountedVaultSectionActive,
            canCollapse: !model.mountedVaults.isEmpty,
            reduceMotion: reduceMotion,
            onToggle: {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                    model.isMountedVaultsSectionCollapsed.toggle()
                }
            }
        ) {
            Button {
                model.editingMountedVault = nil
                model.showMountedVaultSheet = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 22))
            .help("Mount a team Git repository or secondary prompt folder")
            .accessibilityLabel("Mount vault")
        }
    }

    private func mountedVaultRow(_ vault: MountedVault) -> some View {
        let isSelected = model.section == .mountedVault(vault.id)
        let syncState = model.syncState(forMountedVaultID: vault.id)
        let promptCount = model.prompts(forMountedVaultID: vault.id).count

        return RailRow(
            title: vault.name,
            systemImage: vault.isGitBacked ? "tray.2" : "externaldrive",
            isSelected: isSelected
        ) {
            if vault.isEnabled {
                model.go(to: .mountedVault(vault.id))
            } else {
                model.editingMountedVault = vault
                model.showMountedVaultSheet = true
            }
        } trailing: {
            HStack(spacing: 6) {
                VaultSyncDotView(state: syncState, size: 6)
                RailCount(value: promptCount, isSelected: isSelected)
            }
        }
        .opacity(vault.isEnabled ? 1.0 : 0.55)
        .help("\(vault.name) · \(vault.path)")
        .contextMenu {
            if vault.isGitBacked {
                Button("Sync Now") {
                    Task { await model.syncMountedVault(id: vault.id) }
                }
                .disabled(syncState == .syncing)
            }
            Button("Reveal in Finder") {
                model.revealInFinder(vault.resolvedURL())
            }
            Button("Edit…") {
                model.editingMountedVault = vault
                model.showMountedVaultSheet = true
            }
            Divider()
            Button("Unmount", role: .destructive) {
                vaultPendingUnmount = vault
            }
        }
    }

    private var isProfilesCollapsed: Bool {
        model.isProfilesSectionCollapsed && !model.profiles.isEmpty
    }

    private var profilesHeader: some View {
        RailSectionHeader(
            title: "Profiles",
            count: model.profiles.count,
            isCollapsed: isProfilesCollapsed,
            containsSelection: model.activeProfileID != nil,
            canCollapse: !model.profiles.isEmpty,
            reduceMotion: reduceMotion,
            onToggle: {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                    model.isProfilesSectionCollapsed.toggle()
                }
            }
        ) {
            Button {
                model.showNewProfileSheet = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 22))
            .help("Save the skills you have on now as a profile")
            .accessibilityLabel("Save current set as profile")
        }
    }

    /// Applies rather than navigates, so the active one carries a checkmark instead of the selection fill.
    private func profileRow(_ profile: SkillProfile) -> some View {
        let isActive = model.activeProfileID == profile.id
        let onCount = profile.modes.values.filter { $0 == .on }.count
        let limitedCount = profile.modes.values.filter { $0 == .nameOnly || $0 == .userInvocableOnly }.count
        let summary = limitedCount > 0 ? "\(onCount) on, \(limitedCount) limited" : "\(onCount) on"

        return RailRow(title: profile.name, systemImage: "square.stack.3d.up", isSelected: false) {
            model.applyProfile(profile)
        } trailing: {
            if isActive {
                Image(systemName: "checkmark")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(RuneColors.ink)
                    .accessibilityLabel("Active")
            }
        }
        .help(isActive ? "Active: \(summary)" : "Switch to these skills: \(summary)")
        .contextMenu {
            Button("Apply Profile") {
                model.applyProfile(profile)
            }
            .disabled(isActive)
            Button("Export Setup Bundle…") {
                model.openSetupBundleExport(for: profile)
            }
            Divider()
            Button("Delete Profile", role: .destructive) {
                profilePendingDelete = profile
            }
        }
    }

    // MARK: - Folders Section

    private var foldersHeader: some View {
        RailSectionHeader(
            title: "Folders",
            count: model.allFolderPaths.count,
            isCollapsed: isFoldersCollapsed,
            containsSelection: isFolderSectionActive,
            canCollapse: !model.vaultFolderTree.isEmpty,
            reduceMotion: reduceMotion,
            onToggle: { setFoldersCollapsed(!isFoldersCollapsed) }
        ) {
            Button {
                newFolderDraft = ""
                showNewFolderPopover = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(RuneGhostIconButtonStyle(size: 22))
            .help("New folder")
            .accessibilityLabel("New folder")
            .popover(isPresented: $showNewFolderPopover, arrowEdge: .trailing) {
                NewFolderPopover(
                    text: $newFolderDraft,
                    onCancel: { showNewFolderPopover = false },
                    onCreate: { path in
                        model.createFolder(path: path)
                        showNewFolderPopover = false
                    }
                )
            }
        }
        // Spring-loaded: holding a dragged prompt over a collapsed header opens it.
        .dropDestination(for: String.self) { _, _ in
            false
        } isTargeted: { targeted in
            springLoadTask?.cancel()
            guard targeted, isFoldersCollapsed else { return }
            springLoadTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                setFoldersCollapsed(false)
            }
        }
    }

    /// An empty section has nothing to hide, so its "New folder…" row always shows.
    private var isFoldersCollapsed: Bool {
        model.isFoldersSectionCollapsed && !model.vaultFolderTree.isEmpty
    }

    private var isFolderSectionActive: Bool {
        if case .folder = model.section { return true }
        return false
    }

    private func setFoldersCollapsed(_ collapsed: Bool) {
        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
            model.isFoldersSectionCollapsed = collapsed
        }
    }

    private func folderRow(_ node: VaultFolderNode) -> some View {
        let isSelected = model.section == .folder(node.fullPath)
        let isCollapsed = model.collapsedFolders.contains(node.fullPath)
        let isDropTargeted = dropTargetedFolder == node.fullPath

        return FolderTreeRow(
            node: node,
            isSelected: isSelected,
            isCollapsed: isCollapsed,
            isDropTargeted: isDropTargeted,
            reserveChevronSlot: hasAnyNestedFolders || node.depth > 0,
            reduceMotion: reduceMotion,
            onSelect: {
                model.go(to: .folder(node.fullPath))
            },
            onToggleExpand: {
                model.toggleFolderCollapsed(node.fullPath)
            }
        )
        .dropDestination(for: String.self) { items, _ in
            handlePromptDrop(items, toFolder: node.fullPath)
        } isTargeted: { targeted in
            if targeted {
                dropTargetedFolder = node.fullPath
            } else if dropTargetedFolder == node.fullPath {
                dropTargetedFolder = nil
            }
        }
        .contextMenu {
            Button("New Subfolder…") {
                folderModal = .newSubfolder(parent: node.fullPath)
            }
            Button("Rename…") {
                folderModal = .rename(node: node)
            }
            Menu("Default AI Destination") {
                let exactID = model.exactFolderDefaultID(for: node.fullPath)
                let parentFolder = (node.fullPath as NSString).deletingLastPathComponent
                let inheritLabel: String = {
                    if !parentFolder.isEmpty, parentFolder != ".",
                       let parentDefault = model.folderDefaultDestination(for: parentFolder) {
                        return "Inherit from parent (\(parentDefault.shortName))"
                    }
                    let global = model.resolvedDestination(for: nil)
                    return "Inherit global (\(global.shortName))"
                }()

                DestinationDefaultPickerMenuItems(
                    currentSelectionID: exactID,
                    inheritTitle: inheritLabel,
                    onSelect: { newID in
                        model.setFolderDefaultDestination(newID, for: node.fullPath)
                    }
                )
            }
            Button("Export Folder…") {
                model.exportTarget = .folder(node.fullPath)
            }
            Button("Reveal in Finder") {
                model.revealInFinder(model.vaultStore.folderURL(for: node.fullPath))
            }
            Divider()
            Button("Move to Trash", role: .destructive) {
                folderPendingDelete = node
            }
        }
        .help("\(node.promptCount) \(node.promptCount == 1 ? "prompt" : "prompts") in \(node.fullPath)")
    }

    private func handlePromptDrop(_ items: [String], toFolder targetFolder: String) -> Bool {
        var movedAny = false
        for promptID in items {
            if model.isSelectingPrompts && model.selectedPromptIDs.contains(promptID) {
                model.batchMoveSelectedPrompts(toFolder: targetFolder)
                return true
            }
            if model.prompts.contains(where: { $0.id == promptID }) {
                model.movePrompt(promptID, toFolder: targetFolder)
                movedAny = true
            }
        }
        return movedAny
    }

    // MARK: - Footer

    private var footer: some View {
        VStack(alignment: .leading, spacing: 6) {
            CommandBarButton(hotkey: model.globalHotkey, action: onOpenQuickPicker)

            HStack(spacing: 0) {
                VaultSwitcher()

                Button {
                    model.openBulkIngest()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                        .font(.system(size: 13.5, weight: .medium))
                }
                .buttonStyle(RuneGhostIconButtonStyle(size: 30))
                .help("Import prompts (⌘I)")
                .accessibilityLabel("Import prompts")

                Button {
                    model.openSettings()
                } label: {
                    Image(systemName: "gearshape")
                        .font(.system(size: 13.5, weight: .medium))
                }
                .buttonStyle(RuneGhostIconButtonStyle(size: 30))
                .help("Settings (⌘,)")
                .accessibilityLabel("Settings")
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }
}

// MARK: - Command Bar Button

/// Opens the command bar and teaches its shortcut: the full combination, one key at a time.
private struct CommandBarButton: View {
    let hotkey: GlobalHotkeyOption
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)

        Button(action: action) {
            HStack(spacing: 0) {
                Text("Command bar")
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                    .lineLimit(1)
                Spacer(minLength: 6)
                RuneKeycaps(hotkey.keys, size: .small)
            }
            .padding(.leading, 11)
            .padding(.trailing, 8)
            .frame(height: 38)
            .runeRaised(shape, hovered: isHovered)
            .contentShape(shape)
        }
        .buttonStyle(TactilePressStyle(scale: 0.98))
        .onHover { isHovered = $0 }
        .help("Press \(RuneKeycaps.spoken(hotkey.keys)) in any app")
        .accessibilityLabel("Command bar, \(RuneKeycaps.spoken(hotkey.keys))")
    }
}

// MARK: - Folder Tree Row

private struct FolderTreeRow: View {
    let node: VaultFolderNode
    let isSelected: Bool
    let isCollapsed: Bool
    let isDropTargeted: Bool
    let reserveChevronSlot: Bool
    let reduceMotion: Bool
    let onSelect: () -> Void
    let onToggleExpand: () -> Void

    @State private var isHovered = false

    private var leadingIndent: CGFloat {
        CGFloat(min(node.depth, 5)) * 14
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        HStack(spacing: 6) {
            if leadingIndent > 0 {
                Spacer()
                    .frame(width: leadingIndent)
            }

            if node.hasChildren {
                Button(action: onToggleExpand) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(isSelected || isHovered ? RuneColors.ink3 : RuneColors.ink4)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isCollapsed)
                        .frame(width: 16, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCollapsed ? "Expand \(node.name)" : "Collapse \(node.name)")
            } else if reserveChevronSlot {
                Color.clear
                    .frame(width: 16, height: 1)
            }

            Button(action: onSelect) {
                HStack(spacing: 9) {
                    Image(systemName: isDropTargeted ? "folder.fill" : "folder")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(isSelected || isDropTargeted ? RuneColors.ink : RuneColors.ink3)
                        .frame(width: 17)

                    Text(node.name)
                        .font(.system(size: 14, weight: isSelected ? .medium : .regular))
                        .foregroundStyle(isSelected || isDropTargeted ? RuneColors.ink : RuneColors.ink2)
                        .lineLimit(1)
                        .truncationMode(.tail)

                    Spacer(minLength: 6)

                    // Quiet until pointed at, which also leaves long names more room
                    if isHovered || isSelected {
                        RailCount(value: node.promptCount, isSelected: isSelected)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(node.name), \(node.promptCount) \(node.promptCount == 1 ? "prompt" : "prompts")")
        }
        .padding(.leading, reserveChevronSlot ? 6 : 10)
        .padding(.trailing, 10)
        .frame(height: 32)
        .background(
            shape.fill(
                isDropTargeted
                    ? RuneColors.active
                    : (isSelected ? RuneColors.active : (isHovered ? RuneColors.wash : .clear))
            )
        )
        .overlay(
            shape.strokeBorder(
                isDropTargeted ? RuneColors.ink.opacity(0.38) : .clear,
                lineWidth: 1
            )
        )
        .contentShape(shape)
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - New Folder Popover & Folder Modal Sheet

private struct NewFolderPopover: View {
    @Binding var text: String
    let onCancel: () -> Void
    let onCreate: (String) -> Void
    @FocusState private var isFocused: Bool

    private var canCreate: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New folder")
                .font(RuneType.control)
                .foregroundStyle(RuneColors.ink)

            TextField(
                "",
                text: $text,
                prompt: Text("e.g. Writing or Work/Clients").foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(RuneType.label)
            .foregroundStyle(RuneColors.ink)
            .focused($isFocused)
            .padding(.horizontal, 11)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(RuneColors.wash))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isFocused ? RuneColors.ink.opacity(0.34) : RuneColors.line, lineWidth: 1)
            )
            .onSubmit {
                if canCreate {
                    onCreate(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
            }
            .onExitCommand(perform: onCancel)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", action: onCancel)
                    .buttonStyle(RunePillButtonStyle(height: 30, horizontalPadding: 12))
                Button("Create") {
                    onCreate(text.trimmingCharacters(in: .whitespacesAndNewlines))
                }
                .buttonStyle(RuneCTAButtonStyle(height: 30, horizontalPadding: 13))
                .disabled(!canCreate)
            }
        }
        .padding(14)
        .frame(width: 268)
        .background(RuneColors.paper)
        .onAppear {
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }
}

private struct FolderNameSheet: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    let subtitle: String
    let placeholder: String
    let confirmLabel: String
    let initialText: String
    let onCommit: (String) -> Void

    @State private var draft: String = ""
    @FocusState private var isFocused: Bool

    private var canSubmit: Bool {
        !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .font(RuneType.display(24))
                .tracking(-0.35)
                .foregroundStyle(RuneColors.ink)

            Text(subtitle)
                .font(RuneType.rowMeta)
                .foregroundStyle(RuneColors.ink3)
                .padding(.top, 6)

            TextField(
                "",
                text: $draft,
                prompt: Text(placeholder).foregroundStyle(RuneColors.ink4)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 14.5))
            .foregroundStyle(RuneColors.ink)
            .focused($isFocused)
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(RuneColors.wash))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(isFocused ? RuneColors.ink.opacity(0.34) : .clear, lineWidth: 1)
            )
            .onSubmit {
                if canSubmit { commit() }
            }
            .padding(.top, 18)

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") {
                    dismiss()
                }
                .buttonStyle(RunePillButtonStyle(height: 36, horizontalPadding: 16))
                .keyboardShortcut(.cancelAction)

                Button(confirmLabel) {
                    commit()
                }
                .buttonStyle(RuneCTAButtonStyle(height: 36, horizontalPadding: 16))
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
            }
            .padding(.top, 22)
        }
        .padding(26)
        .frame(width: 400)
        .background(RuneColors.paper)
        .onAppear {
            draft = initialText
            DispatchQueue.main.async {
                isFocused = true
            }
        }
    }

    private func commit() {
        let cleaned = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        onCommit(cleaned)
        dismiss()
    }
}

// MARK: - Shared Rail Primitives

/// A collapsible section title. The whole row toggles; an accessory sits beside the chevron.
/// While collapsed over the current selection the title darkens, so "where am I" is never lost.
private struct RailSectionHeader<Accessory: View>: View {
    let title: String
    let count: Int
    let isCollapsed: Bool
    let containsSelection: Bool
    var canCollapse: Bool = true
    let reduceMotion: Bool
    let onToggle: () -> Void
    @ViewBuilder var accessory: () -> Accessory

    private let chevronWidth: CGFloat = 18

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: 6) {
                Text(title)
                    .font(RuneType.caption)
                    .foregroundStyle(isCollapsed && containsSelection ? RuneColors.ink : RuneColors.ink3)

                if count > 0 {
                    Text("\(count)")
                        .font(RuneType.caption)
                        .monospacedDigit()
                        .foregroundStyle(RuneColors.ink4)
                }

                Spacer(minLength: 4)

                if canCollapse {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(RuneColors.ink4)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: isCollapsed)
                        .frame(width: chevronWidth, height: 18)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .allowsHitTesting(canCollapse)
        .accessibilityLabel("\(isCollapsed ? "Expand" : "Collapse") \(title)")
        .accessibilityHidden(!canCollapse)
        .overlay(alignment: .trailing) {
            accessory()
                .padding(.trailing, canCollapse ? 20 + chevronWidth + 4 : 18)
        }
    }
}

/// Prompts or Skills. Everything below the switch belongs to the side that is lit.
private struct RailLibrarySwitch: View {
    let selection: WorkspaceLibrary
    let skillsOnCount: Int
    let reduceMotion: Bool
    let onSelect: (WorkspaceLibrary) -> Void

    @Namespace private var thumb

    var body: some View {
        HStack(spacing: 0) {
            ForEach(WorkspaceLibrary.allCases) { library in
                segment(library)
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(RuneColors.washStrong))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: selection)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library")
    }

    private func segment(_ library: WorkspaceLibrary) -> some View {
        let isSelected = selection == library
        let showsDot = library == .skills && skillsOnCount > 0
        let shape = RoundedRectangle(cornerRadius: 7.5, style: .continuous)

        return Button {
            onSelect(library)
        } label: {
            HStack(spacing: 6) {
                Text(library.rawValue)
                    .font(.system(size: 13.5, weight: .medium))
                    .foregroundStyle(isSelected ? RuneColors.ink : RuneColors.ink3)
                if showsDot {
                    RuneStatusDot(tone: .on, size: 6)
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: 30)
            .background {
                if isSelected {
                    shape
                        .fill(RuneColors.segmentedThumb)
                        .overlay(shape.strokeBorder(RuneColors.line, lineWidth: 1))
                        .shadow(color: .black.opacity(0.06), radius: 1, x: 0, y: 1)
                        .matchedGeometryEffect(id: "thumb", in: thumb)
                }
            }
            .contentShape(shape)
        }
        .buttonStyle(.plain)
        .help(library == .skills ? "\(skillsOnCount) \(skillsOnCount == 1 ? "skill" : "skills") on" : "Your saved prompts")
        .accessibilityLabel(showsDot ? "Skills, \(skillsOnCount) on" : library.rawValue)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The one thing to do in a section that has nothing in it yet.
private struct RailPlaceholderRow: View {
    let title: String
    let systemImage: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 12.5, weight: .medium))
                Text(title)
                    .font(RuneType.rowMeta)
                Spacer(minLength: 0)
            }
            .foregroundStyle(RuneColors.ink4)
            .padding(.horizontal, 10)
            .frame(height: 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
    }
}

private struct RailCount: View {
    let value: Int
    let isSelected: Bool

    var body: some View {
        // A column of zeros says nothing an empty page does not
        Text("\(value)")
            .font(RuneType.caption)
            .monospacedDigit()
            .foregroundStyle(isSelected ? RuneColors.ink3 : RuneColors.ink4)
            .opacity(value > 0 ? 1 : 0)
            .accessibilityHidden(value == 0)
    }
}

private struct RailRow<Trailing: View>: View {
    let title: String
    let systemImage: String
    /// Draws a status dot in place of the symbol.
    var tone: SkillTone?
    let isSelected: Bool
    var isDropTargeted: Bool = false
    let action: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)

        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    if let tone {
                        RuneStatusDot(tone: tone)
                    } else {
                        Image(systemName: systemImage)
                            .font(.system(size: 13.5, weight: .medium))
                            .foregroundStyle(isSelected || isDropTargeted ? RuneColors.ink : RuneColors.ink3)
                    }
                }
                .frame(width: 18)

                Text(title)
                    .font(.system(size: 14, weight: isSelected ? .medium : .regular))
                    .foregroundStyle(isSelected || isDropTargeted ? RuneColors.ink : RuneColors.ink2)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 6)

                trailing()
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(
                shape.fill(
                    isDropTargeted
                        ? RuneColors.active
                        : (isSelected ? RuneColors.active : (isHovered ? RuneColors.wash : .clear))
                )
            )
            .overlay(
                shape.strokeBorder(
                    isDropTargeted ? RuneColors.ink.opacity(0.38) : .clear,
                    lineWidth: 1
                )
            )
            .contentShape(shape)
        }
        .buttonStyle(TactilePressStyle(scale: 0.99))
        .onHover { isHovered = $0 }
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// Vault name with the folder-level actions behind it.
private struct VaultSwitcher: View {
    @Environment(AppModel.self) private var model
    @State private var isHovered = false

    var body: some View {
        Menu {
            Button("Reveal in Finder") {
                model.revealInFinder(model.vaultStore.vaultURL)
            }
            Button("Import Prompts…") {
                model.openBulkIngest()
            }
            Button("Reload from Disk") {
                model.reloadAll()
                model.loadUsageAndFolders()
                model.showToast("Reloaded from disk")
            }
            Divider()
            Button("Change Vault Folder…") {
                model.chooseVaultFolderWithPanel()
            }
        } label: {
            HStack(spacing: 10) {
                RuneMarkIcon(size: 14)
                    .foregroundStyle(RuneColors.ctaInk)
                    .frame(width: 24, height: 24)
                    .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(RuneColors.cta))

                Text(model.vaultDisplayName)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(RuneColors.ink)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(RuneColors.ink4)
            }
            .padding(.horizontal, 8)
            .frame(height: 40)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isHovered ? RuneColors.wash : .clear)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { isHovered = $0 }
        .help("Vault: \((model.vaultStore.vaultURL.path as NSString).abbreviatingWithTildeInPath)")
        .accessibilityLabel("Switch vault, currently \(model.vaultDisplayName)")
    }
}
