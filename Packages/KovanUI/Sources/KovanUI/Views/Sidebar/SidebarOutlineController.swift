import AppKit
import KovanCore
import Observation
import SwiftUI

/// A node of the outline. Equality is the item's, so a rebuilt tree still matches the old rows.
final class SidebarNode: NSObject {
    let item: SidebarItem

    init(_ item: SidebarItem) { self.item = item }

    override func isEqual(_ object: Any?) -> Bool { (object as? SidebarNode)?.item == item }

    override var hash: Int { item.hashValue }
}

/// What the outline shows, read from the stores in one pass.
struct SidebarState: Equatable {
    var layout: SidebarLayout
    var collapsed: Set<GroupID>
    var active: SessionID?
}

/// The pasteboard type of a dragged sidebar row.
private let sidebarPasteboardType = NSPasteboard.PasteboardType("app.kovan.sidebar-item")

/// Owns the sidebar's `NSOutlineView`: data source, delegate and the link to the stores.
///
/// The controller reads the stores under observation tracking and reloads the outline only when the
/// shown structure changed; everything inside a row is SwiftUI and updates itself. Drops are turned
/// into store intents by `SidebarDropResolver`.
@MainActor
final class SidebarOutlineController: NSObject, NSOutlineViewDataSource, NSOutlineViewDelegate {
    let model: AppModel
    let ui = SidebarUIState()
    let scrollView = NSScrollView()
    let outline = SidebarOutlineNSView()

    private var state = SidebarState(layout: SidebarLayout(groups: [], sessions: [:], visible: [:]), collapsed: [])
    private var groupNodes: [GroupID: SidebarNode] = [:]
    private var sessionNodes: [SessionID: SidebarNode] = [:]
    /// True while the controller itself changes the outline, so delegate callbacks stay quiet.
    private var isSyncing = false
    /// The row the selection rests on; the arrow keys move it without focusing sessions.
    private var selectedItem: SidebarItem?
    private var started = false

    init(model: AppModel) {
        self.model = model
        super.init()
        configure()
    }

    // MARK: Setup

    private func configure() {
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("sidebar"))
        column.resizingMask = .autoresizingMask
        outline.addTableColumn(column)
        outline.outlineTableColumn = column
        outline.headerView = nil
        outline.indentationPerLevel = 0
        outline.intercellSpacing = .zero
        outline.backgroundColor = .clear
        outline.selectionHighlightStyle = .none
        outline.allowsMultipleSelection = false
        outline.allowsEmptySelection = true
        outline.style = .plain
        outline.floatsGroupRows = false
        outline.autoresizesOutlineColumn = false
        outline.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        outline.registerForDraggedTypes([sidebarPasteboardType])
        outline.setDraggingSourceOperationMask(.move, forLocal: true)
        outline.dataSource = self
        outline.delegate = self
        outline.setAccessibilityLabel(Strings.text("sidebar.groups.title"))

        outline.onClick = { [weak self] row, count in self?.clicked(row: row, count: count) }
        outline.onMenu = { [weak self] row in self?.menu(forRow: row) }
        outline.onReturn = { [weak self] in self?.activateSelection() }
        outline.onDelete = { [weak self] in self?.deleteSelection() }

        scrollView.documentView = outline
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.scrollerStyle = .overlay
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: 0, left: 0, bottom: 8, right: 0)

        ui.onFinishRename = { [weak self] item, text in self?.finishRename(item, text) }
        ui.onAction = { [weak self] item, action in self?.perform(action, on: item) }
    }

    /// Reads the stores and keeps the outline up to date from now on.
    func start() {
        guard !started else { return }
        started = true
        refresh()
    }

    private func refresh() {
        let next = withObservationTracking {
            readState()
        } onChange: { [weak self] in
            // Called before the change lands; the hop to the main actor runs after it.
            Task { @MainActor in self?.refresh() }
        }
        apply(next)
    }

    private func readState() -> SidebarState {
        let filter = model.workspace.accountFilter
        var all: [GroupID: [SessionRuntime]] = [:]
        for runtime in model.sessions.sessions.values { all[runtime.meta.groupID, default: []].append(runtime) }
        var layout = SidebarLayout(groups: [], sessions: [:], visible: [:])
        var collapsed: Set<GroupID> = []
        for group in model.workspace.groups where model.isGroupShown(group.id) {
            let ordered = (all[group.id] ?? []).sorted {
                ($0.meta.sortIndex, $0.meta.createdAt) < ($1.meta.sortIndex, $1.meta.createdAt)
            }
            layout.groups.append(group.id)
            layout.sessions[group.id] = ordered.map(\.id)
            layout.visible[group.id] = ordered.filter { filter == nil || $0.meta.accountID == filter }.map(\.id)
            if group.isCollapsed { collapsed.insert(group.id) }
        }
        return SidebarState(layout: layout, collapsed: collapsed, active: model.sessions.activeSessionID)
    }

    // MARK: Applying the state

    private func apply(_ next: SidebarState) {
        let previous = state
        let structureChanged = next.layout != previous.layout || groupNodes.isEmpty && !next.layout.groups.isEmpty
        state = next
        isSyncing = true
        defer { isSyncing = false }
        if structureChanged { applyStructure(from: previous.layout, to: next.layout) }
        syncExpansion(animated: !structureChanged)
        syncSelection(activeChanged: next.active != previous.active || structureChanged && selectedItem == nil)
    }

    /// Brings the outline's rows in line with a new layout, touching as few rows as possible: a tab
    /// that opens or closes costs one row, not a rebuild of every row's view (which made opening a
    /// tab slower the more tabs were open).
    private func applyStructure(from old: SidebarLayout, to new: SidebarLayout) {
        // Nodes keep their identity for as long as their item is shown.
        for id in new.groups where groupNodes[id] == nil { groupNodes[id] = SidebarNode(.group(id)) }
        let shown = Set(new.visible.values.joined())
        for id in shown where sessionNodes[id] == nil { sessionNodes[id] = SidebarNode(.session(id)) }

        if old.groups != new.groups || outline.numberOfRows == 0 {
            // Groups appeared, went away or moved: rare, and simplest to show from scratch.
            groupNodes = groupNodes.filter { new.groups.contains($0.key) }
            sessionNodes = sessionNodes.filter { shown.contains($0.key) }
            outline.reloadData()
            return
        }
        outline.beginUpdates()
        for group in new.groups {
            guard let parent = groupNodes[group] else { continue }
            let before = old.visible[group] ?? []
            let after = new.visible[group] ?? []
            guard before != after else { continue }
            let kept = Set(before).intersection(after)
            if before.filter(kept.contains) == after.filter(kept.contains) {
                // Only rows that left and rows that came: remove the first, insert the second.
                let removed = IndexSet(before.indices.filter { !kept.contains(before[$0]) })
                let inserted = IndexSet(after.indices.filter { !kept.contains(after[$0]) })
                if !removed.isEmpty { outline.removeItems(at: removed, inParent: parent, withAnimation: []) }
                if !inserted.isEmpty { outline.insertItems(at: inserted, inParent: parent, withAnimation: []) }
            } else {
                // The rows that stay changed their order: show this group's rows again.
                outline.reloadItem(parent, reloadChildren: true)
            }
        }
        outline.endUpdates()
        sessionNodes = sessionNodes.filter { shown.contains($0.key) }
    }

    private func syncExpansion(animated: Bool) {
        for id in state.layout.groups {
            guard let node = groupNodes[id] else { continue }
            let wantsExpanded = !state.collapsed.contains(id)
            guard outline.isItemExpanded(node) != wantsExpanded else { continue }
            let moves = animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            let target = moves ? outline.animator() : outline
            if wantsExpanded { target.expandItem(node) } else { target.collapseItem(node) }
        }
    }

    private func syncSelection(activeChanged: Bool) {
        var wanted: SidebarItem?
        if !activeChanged, let selectedItem { wanted = selectedItem }
        if wanted == nil, let active = state.active { wanted = .session(active) }
        guard let wanted, let node = node(for: wanted) else {
            outline.deselectAll(nil)
            selectedItem = nil
            ui.selectedGroup = nil
            return
        }
        let row = outline.row(forItem: node)
        guard row >= 0 else { return }
        if outline.selectedRow != row { outline.selectRowIndexes([row], byExtendingSelection: false) }
        selectedItem = wanted
        if case .group(let id) = wanted { ui.selectedGroup = id } else { ui.selectedGroup = nil }
    }

    private func node(for item: SidebarItem) -> SidebarNode? {
        switch item {
        case .group(let id): groupNodes[id]
        case .session(let id): sessionNodes[id]
        }
    }

    // MARK: NSOutlineViewDataSource

    func outlineView(_ outlineView: NSOutlineView, numberOfChildrenOfItem item: Any?) -> Int {
        guard let node = item as? SidebarNode else { return state.layout.groups.count }
        guard case .group(let id) = node.item else { return 0 }
        return state.layout.visible[id]?.count ?? 0
    }

    func outlineView(_ outlineView: NSOutlineView, child index: Int, ofItem item: Any?) -> Any {
        guard let node = item as? SidebarNode else {
            let id = state.layout.groups[index]
            return groupNodes[id] ?? SidebarNode(.group(id))
        }
        guard case .group(let id) = node.item, let session = state.layout.visible[id]?[index] else { return node }
        return sessionNodes[session] ?? SidebarNode(.session(session))
    }

    func outlineView(_ outlineView: NSOutlineView, isItemExpandable item: Any) -> Bool {
        guard let node = item as? SidebarNode, case .group = node.item else { return false }
        return true
    }

    // MARK: NSOutlineViewDelegate

    func outlineView(_ outlineView: NSOutlineView, viewFor tableColumn: NSTableColumn?, item: Any) -> NSView? {
        guard let node = item as? SidebarNode else { return nil }
        let content: AnyView
        switch node.item {
        case .group(let id):
            content = AnyView(
                SidebarGroupRow(groupID: id, isFirst: id == state.layout.groups.first)
                    .environment(model).environment(ui))
        case .session(let id):
            content = AnyView(SidebarSessionRow(sessionID: id).environment(model).environment(ui))
        }
        let host = SidebarHostingView(rootView: content)
        let item = node.item
        host.acceptsHits = { [weak ui] in ui?.renaming == item }
        host.safeAreaRegions = []
        return host
    }

    func outlineView(_ outlineView: NSOutlineView, rowViewForItem item: Any) -> NSTableRowView? {
        SidebarRowView()
    }

    func outlineView(_ outlineView: NSOutlineView, heightOfRowByItem item: Any) -> CGFloat {
        guard let node = item as? SidebarNode else { return SidebarMetrics.rowHeight }
        switch node.item {
        case .session: return SidebarMetrics.rowHeight + SidebarMetrics.rowGap
        case .group(let id):
            return SidebarMetrics.groupHeight + (id == state.layout.groups.first ? 0 : SidebarMetrics.groupGap)
        }
    }

    // Expanding and collapsing goes through the store (the arrow keys end up here); the outline follows
    // the store's state in `syncExpansion`.
    func outlineView(_ outlineView: NSOutlineView, shouldExpandItem item: Any) -> Bool {
        toggleIfUserDriven(item)
    }

    func outlineView(_ outlineView: NSOutlineView, shouldCollapseItem item: Any) -> Bool {
        toggleIfUserDriven(item)
    }

    private func toggleIfUserDriven(_ item: Any) -> Bool {
        if isSyncing { return true }
        if let node = item as? SidebarNode, case .group(let id) = node.item { model.workspace.toggleCollapsed(id) }
        return false
    }

    func outlineViewSelectionDidChange(_ notification: Notification) {
        guard !isSyncing else { return }
        guard outline.selectedRow >= 0, let node = outline.item(atRow: outline.selectedRow) as? SidebarNode else {
            selectedItem = nil
            ui.selectedGroup = nil
            return
        }
        selectedItem = node.item
        switch node.item {
        case .group(let id):
            ui.selectedGroup = id
        case .session(let id):
            ui.selectedGroup = nil
            // A click focuses the session; the arrow keys only move the selection until ⏎.
            if outline.isMouseSelecting { model.sessions.focus(id) }
        }
    }

    // MARK: Clicks, ⏎ and ⌫

    private func clicked(row: Int, count: Int) {
        guard let node = outline.item(atRow: row) as? SidebarNode else { return }
        switch node.item {
        case .group(let id):
            if count == 1 {
                model.workspace.toggleCollapsed(id)
            } else if count == 2 {
                // The first click already toggled; undo it and edit the name.
                model.workspace.toggleCollapsed(id)
                beginRename(node.item)
            }
            // A click on a header never leaves it highlighted: the selection returns to the session.
            selectedItem = nil
            syncSelection(activeChanged: true)
        case .session(let id):
            // Focus here as well as from the selection change: a click must switch sessions even when
            // the outline reports no selection change for it. The highlighted session is focused again
            // while an editor is in front, so the click brings the terminal back.
            if model.sessions.activeSessionID != id || model.isTerminalBehind {
                model.sessions.focus(id)
            }
            if count == 2 {
                beginRename(node.item)
                return
            }
        }
        // A click is not a wish to drive the sidebar from the keyboard: what is typed next belongs to
        // the terminal (and ⌫ must not close a tab by surprise).
        if count == 1, let view = model.sessions.activeSession?.surface.view {
            outline.window?.makeFirstResponder(view)
        }
    }

    private func activateSelection() {
        if let selectedItem { activate(selectedItem) }
    }

    private func activate(_ item: SidebarItem) {
        switch item {
        case .group(let id):
            model.workspace.toggleCollapsed(id)
        case .session(let id):
            model.sessions.focus(id)
            if let view = model.sessions.sessions[id]?.surface.view { outline.window?.makeFirstResponder(view) }
        }
    }

    private func deleteSelection() {
        if let selectedItem { close(selectedItem) }
    }

    private func close(_ item: SidebarItem) {
        switch item {
        case .session(let id): confirmClose(id)
        case .group(let id): confirmRemoveGroup(id)
        }
    }

    /// Runs what VoiceOver asked of a row (design §15.18).
    private func perform(_ action: SidebarRowAction, on item: SidebarItem) {
        switch action {
        case .activate: activate(item)
        case .rename: beginRename(item)
        case .close: close(item)
        case .showMenu:
            let row = node(for: item).map { outline.row(forItem: $0) } ?? -1
            guard row >= 0, let menu = menu(forRow: row) else { return }
            let frame = outline.rect(ofRow: row)
            menu.popUp(positioning: nil, at: NSPoint(x: frame.minX + 24, y: frame.maxY), in: outline)
        }
    }

    // MARK: Rename

    func beginRename(_ item: SidebarItem) {
        ui.renaming = item
    }

    private func finishRename(_ item: SidebarItem, _ text: String?) {
        guard ui.renaming == item else { return }
        ui.renaming = nil
        if let text {
            switch item {
            case .group(let id): model.workspace.rename(id, to: text)
            case .session(let id): model.sessions.rename(id, to: text)
            }
        }
        // Editing is over: typing goes back to the terminal the user was working in.
        if let view = model.sessions.activeSession?.surface.view { outline.window?.makeFirstResponder(view) }
    }

    // MARK: Drag and drop

    func outlineView(_ outlineView: NSOutlineView, pasteboardWriterForItem item: Any) -> NSPasteboardWriting? {
        guard let node = item as? SidebarNode, ui.renaming == nil else { return nil }
        let pasteboardItem = NSPasteboardItem()
        pasteboardItem.setString(node.item.pasteboardString, forType: sidebarPasteboardType)
        return pasteboardItem
    }

    func outlineView(
        _ outlineView: NSOutlineView, draggingSession session: NSDraggingSession, willBeginAt screenPoint: NSPoint,
        forItems draggedItems: [Any]
    ) {
        outline.didDrag = true
    }

    func outlineView(
        _ outlineView: NSOutlineView, validateDrop info: NSDraggingInfo, proposedItem item: Any?,
        proposedChildIndex index: Int
    ) -> NSDragOperation {
        guard let dragged = draggedItem(info) else { return [] }
        var parent: GroupID?
        var childIndex = index
        if let node = item as? SidebarNode {
            switch node.item {
            case .group(let id): parent = id
            case .session(let id):
                // Over a session row: treat it as the gap before that row.
                guard let group = model.sessions.sessions[id]?.meta.groupID,
                    let position = state.layout.visible[group]?.firstIndex(of: id)
                else { return [] }
                parent = group
                childIndex = position
            }
        }
        guard
            let target = SidebarDropResolver.resolve(
                dragged: dragged, parent: parent, childIndex: childIndex, layout: state.layout)
        else { return [] }
        let overSession = (item as? SidebarNode).map { if case .session = $0.item { true } else { false } } ?? false
        if overSession || target.parent != parent || target.childIndex != childIndex {
            outline.setDropItem(target.parent.flatMap { groupNodes[$0] }, dropChildIndex: target.childIndex)
        }
        return .move
    }

    func outlineView(
        _ outlineView: NSOutlineView, acceptDrop info: NSDraggingInfo, item: Any?, childIndex index: Int
    ) -> Bool {
        guard let dragged = draggedItem(info) else { return false }
        let parent = (item as? SidebarNode).flatMap { node -> GroupID? in
            if case .group(let id) = node.item { id } else { nil }
        }
        guard
            let target = SidebarDropResolver.resolve(
                dragged: dragged, parent: parent, childIndex: index, layout: state.layout)
        else { return false }
        model.apply(target.intent)
        return true
    }

    private func draggedItem(_ info: NSDraggingInfo) -> SidebarItem? {
        info.draggingPasteboard.string(forType: sidebarPasteboardType).flatMap(SidebarItem.init(pasteboardString:))
    }
}
