import SwiftUI
import AppKit
import RuneCore

/// Immutable render input for a pooled SwiftUI prompt row view.
struct PromptRowRenderState: Equatable {
    let data: PromptRowData
    let isCopied: Bool
    let isSelecting: Bool
    let isSelected: Bool
    let isHovered: Bool
    let showsSourceAvatars: Bool
    let dragCount: Int
}

/// High-performance virtualized scroll container for `PromptsLibraryView`:
/// - Hosts the top header (title, search bar, chips, controls) and bottom footer in persistent
///   `NSHostingView`s so `@FocusState`, popovers, and layouts never recycle or lose state.
/// - Virtualizes all group headers and prompt rows with an O(1) view reuse pool (~18–24 views max,
///   regardless of whether the vault has 100 or 50,000 prompts) and O(log N) binary-search layout.
/// - Tracks hover with a single viewport `NSTrackingArea` that pauses during live scrolling so rows
///   flying under a stationary pointer never trigger button mount/teardown churn.
/// - Builds right-click `NSMenu`s lazily only when the user actually right-clicks a row.
struct VirtualizedPromptScrollView<Header: View, Footer: View, RowContent: View>: NSViewRepresentable {
    let entries: [PromptListEntry]
    let scrollResetToken: WorkspaceSection
    let bottomPadding: CGFloat
    let isSelectingPrompts: Bool
    let selectedPromptIDs: Set<String>
    let selectedCount: Int
    let copiedID: String?
    let showsSourceAvatars: Bool
    let header: Header
    let footer: Footer
    let makeRowView: (PromptRowRenderState) -> RowContent
    let makeContextMenu: (PromptItem) -> NSMenu

    func makeCoordinator() -> Coordinator {
        Coordinator(makeRowView: makeRowView, makeContextMenu: makeContextMenu)
    }

    func makeNSView(context: Context) -> NSScrollView {
        let scrollView = NSScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.hasHorizontalScroller = false
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.borderType = .noBorder
        scrollView.automaticallyAdjustsContentInsets = false

        let docView = VirtualizedPromptDocumentView<Header, Footer, RowContent>(
            coordinator: context.coordinator,
            header: header,
            footer: footer
        )
        docView.translatesAutoresizingMaskIntoConstraints = true
        docView.autoresizingMask = [.width]
        scrollView.documentView = docView
        scrollView.contentView.postsBoundsChangedNotifications = true

        context.coordinator.attach(scrollView: scrollView, documentView: docView)
        docView.applyState(
            entries: entries,
            scrollResetToken: scrollResetToken,
            bottomPadding: bottomPadding,
            isSelectingPrompts: isSelectingPrompts,
            selectedPromptIDs: selectedPromptIDs,
            selectedCount: selectedCount,
            copiedID: copiedID,
            showsSourceAvatars: showsSourceAvatars,
            header: header,
            footer: footer
        )
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        context.coordinator.makeRowView = makeRowView
        context.coordinator.makeContextMenu = makeContextMenu
        guard let docView = scrollView.documentView as? VirtualizedPromptDocumentView<Header, Footer, RowContent> else {
            return
        }
        docView.applyState(
            entries: entries,
            scrollResetToken: scrollResetToken,
            bottomPadding: bottomPadding,
            isSelectingPrompts: isSelectingPrompts,
            selectedPromptIDs: selectedPromptIDs,
            selectedCount: selectedCount,
            copiedID: copiedID,
            showsSourceAvatars: showsSourceAvatars,
            header: header,
            footer: footer
        )
    }

    @MainActor
    final class Coordinator: NSObject {
        var makeRowView: (PromptRowRenderState) -> RowContent
        var makeContextMenu: (PromptItem) -> NSMenu

        private weak var scrollView: NSScrollView?
        private weak var documentView: VirtualizedPromptDocumentView<Header, Footer, RowContent>?
        private nonisolated(unsafe) var observers: [NSObjectProtocol] = []

        init(
            makeRowView: @escaping (PromptRowRenderState) -> RowContent,
            makeContextMenu: @escaping (PromptItem) -> NSMenu
        ) {
            self.makeRowView = makeRowView
            self.makeContextMenu = makeContextMenu
        }

        fileprivate func attach(
            scrollView: NSScrollView,
            documentView: VirtualizedPromptDocumentView<Header, Footer, RowContent>
        ) {
            self.scrollView = scrollView
            self.documentView = documentView

            let center = NotificationCenter.default
            observers.append(
                center.addObserver(
                    forName: NSView.boundsDidChangeNotification,
                    object: scrollView.contentView,
                    queue: .main
                ) { [weak documentView] _ in
                    MainActor.assumeIsolated {
                        documentView?.handleViewportChanged()
                    }
                }
            )
            observers.append(
                center.addObserver(
                    forName: NSView.frameDidChangeNotification,
                    object: scrollView.contentView,
                    queue: .main
                ) { [weak documentView] _ in
                    MainActor.assumeIsolated {
                        documentView?.handleClipFrameChanged()
                    }
                }
            )
            observers.append(
                center.addObserver(
                    forName: NSScrollView.willStartLiveScrollNotification,
                    object: scrollView,
                    queue: .main
                ) { [weak documentView] _ in
                    MainActor.assumeIsolated {
                        documentView?.setLiveScrolling(true)
                    }
                }
            )
            observers.append(
                center.addObserver(
                    forName: NSScrollView.didEndLiveScrollNotification,
                    object: scrollView,
                    queue: .main
                ) { [weak documentView] _ in
                    MainActor.assumeIsolated {
                        documentView?.setLiveScrolling(false)
                    }
                }
            )
        }

        deinit {
            let center = NotificationCenter.default
            for obs in observers {
                center.removeObserver(obs)
            }
        }
    }
}

// MARK: - Pooled Group Header Wrapper

private struct VirtualizedGroupHeaderView: View {
    let label: String
    let count: Int?
    let isFirst: Bool

    var body: some View {
        RuneGroupLabel(text: label, count: count)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, isFirst ? 0 : 24)
    }
}

// MARK: - Height-Reporting Persistent Wrapper

private struct HeightMeasuredHost<Content: View>: View {
    let content: Content
    let onHeightChange: (CGFloat) -> Void

    var body: some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { newHeight in
                onHeightChange(newHeight)
            }
    }
}

// MARK: - Context-Menu Forwarding Hosting View

/// Ensures right-clicks anywhere inside a pooled row forward directly to the document view's lazy `NSMenu` builder.
@MainActor
private final class ContextMenuForwardingHostingView<Content: View>: NSHostingView<Content> {
    var onContextMenu: ((NSEvent) -> NSMenu?)?

    override func menu(for event: NSEvent) -> NSMenu? {
        if let custom = onContextMenu?(event) {
            return custom
        }
        return super.menu(for: event)
    }
}

// MARK: - Virtualized Document NSView

@MainActor
private final class VirtualizedPromptDocumentView<Header: View, Footer: View, RowContent: View>: NSView {
    private unowned let coordinator: VirtualizedPromptScrollView<Header, Footer, RowContent>.Coordinator

    private let headerHost: NSHostingView<HeightMeasuredHost<Header>>
    private let footerHost: NSHostingView<HeightMeasuredHost<Footer>>

    private var entries: [PromptListEntry] = []
    private var entryOffsets: [CGFloat] = [0]
    private var entriesTotalHeight: CGFloat = 0

    private var lastScrollResetToken: WorkspaceSection?
    private var bottomPadding: CGFloat = 64
    private var isSelectingPrompts: Bool = false
    private var selectedPromptIDs: Set<String> = []
    private var selectedCount: Int = 0
    private var copiedID: String?
    private var showsSourceAvatars: Bool = false

    private var headerHeight: CGFloat = 0
    private var footerHeight: CGFloat = 0
    private var lastLayoutWidth: CGFloat = 0

    // Single viewport hover tracker (paused during live scrolling)
    private var hoveredIndex: Int?
    private var isLiveScrolling: Bool = false
    private var trackingAreaRef: NSTrackingArea?

    // O(1) cell recycling pools
    private struct ActiveRow {
        let host: ContextMenuForwardingHostingView<RowContent>
        var state: PromptRowRenderState
    }

    private struct ActiveHeader {
        let host: NSHostingView<VirtualizedGroupHeaderView>
        var label: String
        var count: Int?
        var isFirst: Bool
    }

    private var activeRows: [Int: ActiveRow] = [:]
    private var freeRowPool: [ContextMenuForwardingHostingView<RowContent>] = []
    private var activeHeaders: [Int: ActiveHeader] = [:]
    private var freeHeaderPool: [NSHostingView<VirtualizedGroupHeaderView>] = []

    private static var overscan: CGFloat { 260 }
    private static var maxPoolSize: Int { 36 }
    private static var topPadding: CGFloat { 16 }
    private static var horizontalPadding: CGFloat { 24 }
    private static var rowHorizontalOutset: CGFloat { 12 }

    override var isFlipped: Bool { true }

    init(
        coordinator: VirtualizedPromptScrollView<Header, Footer, RowContent>.Coordinator,
        header: Header,
        footer: Footer
    ) {
        self.coordinator = coordinator
        self.headerHost = NSHostingView(rootView: HeightMeasuredHost(content: header, onHeightChange: { _ in }))
        self.footerHost = NSHostingView(rootView: HeightMeasuredHost(content: footer, onHeightChange: { _ in }))
        super.init(frame: .zero)

        headerHost.sizingOptions = []
        footerHost.sizingOptions = []
        addSubview(headerHost)
        addSubview(footerHost)

        // Wire real height callbacks now that `self` is initialized
        headerHost.rootView = HeightMeasuredHost(content: header) { [weak self] newHeight in
            self?.updateHeaderHeight(newHeight)
        }
        footerHost.rootView = HeightMeasuredHost(content: footer) { [weak self] newHeight in
            self?.updateFooterHeight(newHeight)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    // MARK: - State Updates

    func applyState(
        entries newEntries: [PromptListEntry],
        scrollResetToken: WorkspaceSection,
        bottomPadding newBottomPadding: CGFloat,
        isSelectingPrompts newSelecting: Bool,
        selectedPromptIDs newSelectedIDs: Set<String>,
        selectedCount newSelectedCount: Int,
        copiedID newCopiedID: String?,
        showsSourceAvatars newShowsAvatars: Bool,
        header: Header,
        footer: Footer
    ) {
        let sectionChanged = lastScrollResetToken != nil && lastScrollResetToken != scrollResetToken
        lastScrollResetToken = scrollResetToken

        headerHost.rootView = HeightMeasuredHost(content: header) { [weak self] newHeight in
            self?.updateHeaderHeight(newHeight)
        }
        footerHost.rootView = HeightMeasuredHost(content: footer) { [weak self] newHeight in
            self?.updateFooterHeight(newHeight)
        }

        let entriesChanged = (newEntries != entries)
        if entriesChanged {
            entries = newEntries
            rebuildOffsets()
            // Clear stale hover index if entries shifted
            hoveredIndex = nil
        }

        let stateFlagsChanged =
            isSelectingPrompts != newSelecting ||
            selectedPromptIDs != newSelectedIDs ||
            selectedCount != newSelectedCount ||
            copiedID != newCopiedID ||
            showsSourceAvatars != newShowsAvatars

        bottomPadding = newBottomPadding
        isSelectingPrompts = newSelecting
        selectedPromptIDs = newSelectedIDs
        selectedCount = newSelectedCount
        copiedID = newCopiedID
        showsSourceAvatars = newShowsAvatars

        if headerHeight == 0 {
            let rowWidth = currentColumnWidth() + Self.rowHorizontalOutset * 2
            if rowWidth > 0 {
                headerHost.frame = NSRect(x: 0, y: 0, width: rowWidth, height: 1)
                headerHeight = ceil(headerHost.fittingSize.height)
            }
        }

        recomputeDocumentFrame()

        if sectionChanged, let clipView = enclosingScrollView?.contentView {
            clipView.scroll(to: .zero)
            enclosingScrollView?.reflectScrolledClipView(clipView)
        }

        updateVisibleCells(forceRefreshContent: entriesChanged || stateFlagsChanged)
    }

    private func updateHeaderHeight(_ newHeight: CGFloat) {
        let rounded = ceil(newHeight)
        guard abs(rounded - headerHeight) > 0.5 else { return }
        headerHeight = rounded
        recomputeDocumentFrame()
        updateVisibleCells(forceRefreshContent: false)
    }

    private func updateFooterHeight(_ newHeight: CGFloat) {
        let rounded = ceil(newHeight)
        guard abs(rounded - footerHeight) > 0.5 else { return }
        footerHeight = rounded
        recomputeDocumentFrame()
        updateVisibleCells(forceRefreshContent: false)
    }

    private func rebuildOffsets() {
        var offsets: [CGFloat] = []
        offsets.reserveCapacity(entries.count + 1)
        var y: CGFloat = 0
        offsets.append(0)
        for entry in entries {
            y += entry.height
            offsets.append(y)
        }
        entryOffsets = offsets
        entriesTotalHeight = y
    }

    // MARK: - Geometry & Layout

    private var entriesStartY: CGFloat {
        Self.topPadding + headerHeight
    }

    private func currentViewportWidth() -> CGFloat {
        enclosingScrollView?.contentView.bounds.width ?? bounds.width
    }

    private func currentColumnWidth() -> CGFloat {
        let available = max(0, currentViewportWidth() - Self.horizontalPadding * 2)
        return min(RuneMetrics.columnWidth - 48, available)
    }

    private func currentColumnX(columnWidth: CGFloat) -> CGFloat {
        floor((currentViewportWidth() - columnWidth) / 2)
    }

    func handleClipFrameChanged() {
        let width = currentViewportWidth()
        if abs(width - lastLayoutWidth) > 0.5 {
            lastLayoutWidth = width
            recomputeDocumentFrame()
        }
        updateVisibleCells(forceRefreshContent: false)
    }

    func handleViewportChanged() {
        updateVisibleCells(forceRefreshContent: false)
    }

    private func recomputeDocumentFrame() {
        let viewportWidth = currentViewportWidth()
        guard viewportWidth > 0 else { return }
        lastLayoutWidth = viewportWidth

        let colWidth = currentColumnWidth()
        let colX = currentColumnX(columnWidth: colWidth)
        let rowX = colX - Self.rowHorizontalOutset
        let rowWidth = colWidth + Self.rowHorizontalOutset * 2
        let clipHeight = enclosingScrollView?.contentView.bounds.height ?? 0

        if headerHeight == 0 && rowWidth > 0 {
            headerHost.frame = NSRect(x: rowX, y: Self.topPadding, width: rowWidth, height: 1)
            headerHeight = ceil(headerHost.fittingSize.height)
        }

        let headerFrame = NSRect(x: rowX, y: Self.topPadding, width: rowWidth, height: headerHeight)
        if headerHost.frame != headerFrame {
            headerHost.frame = headerFrame
        }

        let footerY = entriesStartY + entriesTotalHeight
        let footerFrame = NSRect(x: rowX, y: footerY, width: rowWidth, height: footerHeight)
        if footerHost.frame != footerFrame {
            footerHost.frame = footerFrame
        }

        let totalHeight = max(clipHeight, footerY + footerHeight + bottomPadding)
        let targetSize = NSSize(width: viewportWidth, height: totalHeight)
        if abs(frame.width - targetSize.width) > 0.5 || abs(frame.height - targetSize.height) > 0.5 {
            setFrameSize(targetSize)
        }
    }

    override func layout() {
        super.layout()
        recomputeDocumentFrame()
        updateVisibleCells(forceRefreshContent: false)
    }

    // MARK: - O(log N) Visible Range & O(1) Cell Recycling

    private func visibleEntryRange() -> Range<Int> {
        guard !entries.isEmpty else { return 0..<0 }
        let visRect = enclosingScrollView?.documentVisibleRect ?? bounds
        let relMinY = visRect.minY - entriesStartY - Self.overscan
        let relMaxY = visRect.maxY - entriesStartY + Self.overscan

        if relMaxY <= 0 || relMinY >= entriesTotalHeight {
            return 0..<0
        }

        let first = lowerBoundEntry(forY: max(0, relMinY))
        let last = upperBoundEntry(forY: min(entriesTotalHeight, relMaxY))
        guard first < last else { return 0..<0 }
        return first..<last
    }

    /// First index `i` whose bottom (`entryOffsets[i + 1]`) > `y`.
    private func lowerBoundEntry(forY y: CGFloat) -> Int {
        var lo = 0
        var hi = entries.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if entryOffsets[mid + 1] <= y {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    /// First index `i` whose top (`entryOffsets[i]`) >= `y`.
    private func upperBoundEntry(forY y: CGFloat) -> Int {
        var lo = 0
        var hi = entries.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if entryOffsets[mid] < y {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    private func entryIndex(atPointY y: CGFloat) -> Int? {
        let relY = y - entriesStartY
        guard relY >= 0, relY < entriesTotalHeight, !entries.isEmpty else { return nil }
        let idx = lowerBoundEntry(forY: relY)
        guard idx < entries.count else { return nil }
        return idx
    }

    private func makeRowRenderState(at index: Int, data: PromptRowData) -> PromptRowRenderState {
        let isSelected = selectedPromptIDs.contains(data.id)
        let isSelectableRow = isSelectingPrompts && !data.isFromMountedVault && !data.isReadOnly
        let dragCount = (isSelectingPrompts && isSelected && selectedCount > 1) ? selectedCount : 1
        return PromptRowRenderState(
            data: data,
            isCopied: copiedID == data.id,
            isSelecting: isSelectableRow,
            isSelected: isSelected,
            isHovered: !isLiveScrolling && hoveredIndex == index,
            showsSourceAvatars: showsSourceAvatars,
            dragCount: dragCount
        )
    }

    private func updateVisibleCells(forceRefreshContent: Bool) {
        let range = visibleEntryRange()
        let colWidth = currentColumnWidth()
        let colX = currentColumnX(columnWidth: colWidth)
        let rowX = colX - Self.rowHorizontalOutset
        let rowWidth = colWidth + Self.rowHorizontalOutset * 2
        let baseY = entriesStartY

        // 1. Recycle rows outside the visible range (or whose entry kind changed at that index)
        for (idx, active) in activeRows {
            let keep: Bool
            if range.contains(idx), case .row = entries[idx] {
                keep = true
            } else {
                keep = false
            }
            if !keep {
                activeRows.removeValue(forKey: idx)
                recycleRowHost(active.host)
            }
        }

        // 2. Recycle group headers outside the visible range
        for (idx, active) in activeHeaders {
            let keep: Bool
            if range.contains(idx), case .groupHeader = entries[idx] {
                keep = true
            } else {
                keep = false
            }
            if !keep {
                activeHeaders.removeValue(forKey: idx)
                recycleHeaderHost(active.host)
            }
        }

        // 3. Place or update visible entries
        for idx in range {
            let entry = entries[idx]
            let frame = NSRect(x: rowX, y: baseY + entryOffsets[idx], width: rowWidth, height: entry.height)

            switch entry {
            case .groupHeader(_, let label, let count, let isFirst):
                if var existing = activeHeaders[idx] {
                    if existing.host.frame != frame {
                        existing.host.frame = frame
                    }
                    if forceRefreshContent || existing.label != label || existing.count != count || existing.isFirst != isFirst {
                        existing.host.rootView = VirtualizedGroupHeaderView(label: label, count: count, isFirst: isFirst)
                        existing.label = label
                        existing.count = count
                        existing.isFirst = isFirst
                        activeHeaders[idx] = existing
                    }
                } else {
                    let view = VirtualizedGroupHeaderView(label: label, count: count, isFirst: isFirst)
                    let host = dequeueHeaderHost(initialView: view)
                    host.frame = frame
                    host.isHidden = false
                    activeHeaders[idx] = ActiveHeader(host: host, label: label, count: count, isFirst: isFirst)
                }

            case .row(let data):
                let nextState = makeRowRenderState(at: idx, data: data)
                if var existing = activeRows[idx] {
                    if existing.host.frame != frame {
                        existing.host.frame = frame
                    }
                    if existing.state != nextState {
                        existing.host.rootView = coordinator.makeRowView(nextState)
                        existing.state = nextState
                        activeRows[idx] = existing
                    }
                } else {
                    let host = dequeueRowHost(initialView: coordinator.makeRowView(nextState))
                    host.frame = frame
                    host.isHidden = false
                    activeRows[idx] = ActiveRow(host: host, state: nextState)
                }
            }
        }
    }

    private func dequeueRowHost(initialView: RowContent) -> ContextMenuForwardingHostingView<RowContent> {
        if let recycled = freeRowPool.popLast() {
            recycled.rootView = initialView
            return recycled
        }
        let host = ContextMenuForwardingHostingView(rootView: initialView)
        host.sizingOptions = []
        host.onContextMenu = { [weak self] event in
            self?.menu(for: event)
        }
        addSubview(host)
        return host
    }

    private func recycleRowHost(_ host: ContextMenuForwardingHostingView<RowContent>) {
        if freeRowPool.count < Self.maxPoolSize {
            host.isHidden = true
            freeRowPool.append(host)
        } else {
            host.removeFromSuperview()
        }
    }

    private func dequeueHeaderHost(initialView: VirtualizedGroupHeaderView) -> NSHostingView<VirtualizedGroupHeaderView> {
        if let recycled = freeHeaderPool.popLast() {
            recycled.rootView = initialView
            return recycled
        }
        let host = NSHostingView(rootView: initialView)
        host.sizingOptions = []
        addSubview(host)
        return host
    }

    private func recycleHeaderHost(_ host: NSHostingView<VirtualizedGroupHeaderView>) {
        if freeHeaderPool.count < 12 {
            host.isHidden = true
            freeHeaderPool.append(host)
        } else {
            host.removeFromSuperview()
        }
    }

    // MARK: - Single Viewport Hover Tracking (Paused During Live Scroll)

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingAreaRef {
            removeTrackingArea(existing)
        }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingAreaRef = area
    }

    func setLiveScrolling(_ scrolling: Bool) {
        guard isLiveScrolling != scrolling else { return }
        isLiveScrolling = scrolling
        if scrolling {
            setHoveredIndex(nil)
        } else {
            refreshHoverFromCurrentMouseLocation()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        guard !isLiveScrolling else { return }
        let local = convert(event.locationInWindow, from: nil)
        updateHover(at: local)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        setHoveredIndex(nil)
    }

    private func refreshHoverFromCurrentMouseLocation() {
        guard let window, window.isKeyWindow else {
            setHoveredIndex(nil)
            return
        }
        let winPt = window.mouseLocationOutsideOfEventStream
        let local = convert(winPt, from: nil)
        guard visibleRect.contains(local) else {
            setHoveredIndex(nil)
            return
        }
        updateHover(at: local)
    }

    private func updateHover(at point: NSPoint) {
        let colWidth = currentColumnWidth()
        let colX = currentColumnX(columnWidth: colWidth)
        let rowMinX = colX - Self.rowHorizontalOutset
        let rowMaxX = rowMinX + colWidth + Self.rowHorizontalOutset * 2

        guard point.x >= rowMinX, point.x <= rowMaxX,
              let idx = entryIndex(atPointY: point.y),
              case .row = entries[idx] else {
            setHoveredIndex(nil)
            return
        }
        setHoveredIndex(idx)
    }

    private func setHoveredIndex(_ next: Int?) {
        guard hoveredIndex != next else { return }
        let previous = hoveredIndex
        hoveredIndex = next

        if let prev = previous {
            refreshActiveRow(at: prev)
        }
        if let curr = next {
            refreshActiveRow(at: curr)
        }
    }

    private func refreshActiveRow(at index: Int) {
        guard index < entries.count,
              case .row(let data) = entries[index],
              var active = activeRows[index] else {
            return
        }
        let nextState = makeRowRenderState(at: index, data: data)
        if active.state != nextState {
            active.host.rootView = coordinator.makeRowView(nextState)
            active.state = nextState
            activeRows[index] = active
        }
    }

    // MARK: - 100% Lazy Right-Click Context Menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let local = convert(event.locationInWindow, from: nil)
        let colWidth = currentColumnWidth()
        let colX = currentColumnX(columnWidth: colWidth)
        let rowMinX = colX - Self.rowHorizontalOutset
        let rowMaxX = rowMinX + colWidth + Self.rowHorizontalOutset * 2

        guard local.x >= rowMinX, local.x <= rowMaxX,
              let idx = entryIndex(atPointY: local.y),
              case .row(let data) = entries[idx] else {
            return super.menu(for: event)
        }
        return coordinator.makeContextMenu(data.prompt)
    }
}

// MARK: - Lazy AppKit Menu Action Bridge

/// Tiny retained closure target for lazily constructed `NSMenuItem`s.
@MainActor
final class ClosureMenuTarget: NSObject {
    private let action: @MainActor () -> Void

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @objc func invoke(_ sender: Any?) {
        action()
    }
}

extension NSMenu {
    @MainActor
    @discardableResult
    func addActionItem(
        title: String,
        systemImage: String? = nil,
        isEnabled: Bool = true,
        isChecked: Bool = false,
        action: @escaping @MainActor () -> Void
    ) -> NSMenuItem {
        let target = ClosureMenuTarget(action)
        let item = NSMenuItem(title: title, action: #selector(ClosureMenuTarget.invoke(_:)), keyEquivalent: "")
        item.target = target
        item.representedObject = target // Keeps ClosureMenuTarget alive exactly for the lifetime of this menu item
        item.isEnabled = isEnabled
        item.state = isChecked ? .on : .off
        if let systemImage, let img = NSImage(systemSymbolName: systemImage, accessibilityDescription: nil) {
            img.isTemplate = true
            item.image = img
        }
        addItem(item)
        return item
    }
}
