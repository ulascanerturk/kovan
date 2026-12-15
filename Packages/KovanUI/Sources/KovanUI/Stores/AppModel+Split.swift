import Foundation
import KovanCore

/// The panes of the content area (design §15.4): each group's tree of tabs shown at the same time.
extension AppModel {
    // MARK: Reading

    /// The layout on screen: the one of the front tab's group, when the front tab is one of its panes.
    var visibleLayout: PaneLayout? {
        guard let front = frontTab, let group = groupID(of: front), let layout = paneLayouts[group],
            layout.contains(front)
        else { return nil }
        return layout
    }

    /// Whether the content area shows more than one tab — or would, were the focused pane not zoomed.
    public var isSplit: Bool { visibleLayout != nil }

    /// Whether the focused pane fills the content area (⌘⇧⏎).
    public var isPaneZoomed: Bool { visibleLayout?.isZoomed == true }

    /// Whether ⌘D / ⌘⇧D can add a pane: a tab is in front and the group has room for one more.
    public var canSplit: Bool {
        guard frontTab != nil else { return false }
        return (visibleLayout?.root.count ?? 1) < PaneLayout.maxPanes
    }

    /// Whether a tab is drawn in the content area as a pane of the layout on screen.
    func isOnScreen(_ tab: TabRef) -> Bool {
        visibleLayout?.onScreen.contains(tab) == true
    }

    /// The group a tab belongs to, or nil when the tab is gone.
    func groupID(of tab: TabRef) -> GroupID? {
        switch tab {
        case .session(let id): sessions.sessions[id]?.meta.groupID
        case .editor(let id): editors.documents[id]?.groupID
        // A changes tab lives where its session does.
        case .changes(let id): changes.panes[id] != nil ? sessions.sessions[id]?.meta.groupID : nil
        // So does a browser tab.
        case .browser(let id): browser.pages[id] != nil ? sessions.sessions[id]?.meta.groupID : nil
        // And a device tab.
        case .device(let id): devices.screens.screens[id] != nil ? sessions.sessions[id]?.meta.groupID : nil
        }
    }

    /// Whether a tab can get a pane beside the tab in front: another tab of the same group that has no
    /// pane yet, while there is room — and never a second editor.
    func canOpenBeside(_ tab: TabRef) -> Bool {
        guard canSplit, let front = frontTab, tab != front, let group = groupID(of: front),
            groupID(of: tab) == group
        else { return false }
        let panes = visibleLayout?.tabs ?? [front]
        if panes.contains(tab) { return false }
        return !(tab.isEditor && panes.contains(where: \.isEditor))
    }

    // MARK: Intents

    /// ⌘D / ⌘⇧D and the title bar button: splits the focused pane. The new pane shows the next tab of
    /// the group that is not on screen; with none to show, a new shell opens in it and takes the focus.
    public func splitPane(_ axis: SplitAxis) {
        guard canSplit, let front = frontTab, let group = groupID(of: front) else { return }
        let panes = visibleLayout?.tabs ?? [front]
        if let partner = splitPartner(for: front, in: group, beside: panes) {
            addPane(partner, beside: front, axis: axis, in: group)
            syncPanes()
            return
        }
        // The shell comes to the front while it starts; `syncPanes` puts it beside the pane it was
        // opened from instead of in its place.
        pendingPane = PendingPane(group: group, target: front, axis: axis, known: Set(tabs(in: group)))
        let directory =
            sessions.activeSession?.meta.workingDirectory
            ?? workspace.group(group)?.rootDirectory
            ?? FileManager.default.homeDirectoryForCurrentUser
        Task {
            do {
                try await sessions.openShell(in: group, cwd: directory)
            } catch {
                lastError = error.localizedDescription
            }
            if pendingPane?.target == front { pendingPane = nil }
        }
    }

    /// Gives a tab of the group a pane beside the tab in front and the focus (the tab's context menu).
    func openBeside(_ tab: TabRef) {
        guard canOpenBeside(tab), let front = frontTab, let group = groupID(of: front) else { return }
        addPane(tab, beside: front, axis: .sideBySide, in: group, focusingNew: true)
        focus(tab)
        syncPanes()
    }

    /// ⌥⌘W: takes the focused pane out of the layout. Its tab stays in the strip.
    public func closePane() {
        if let front = frontTab { closePane(front) }
    }

    /// Takes a tab's pane out of its group's layout; the pane beside it fills the space and, when the
    /// tab was in front, takes the focus. The tab stays open.
    func closePane(_ tab: TabRef) {
        guard let group = groupID(of: tab), var layout = paneLayouts[group], layout.contains(tab) else { return }
        let successor = layout.neighbour(of: tab)
        if let root = layout.root.removing(tab), root.count >= 2 {
            layout.root = root
            if layout.focused == tab, let successor { layout.focused = successor }
            layout.isZoomed = false
            paneLayouts[group] = layout
        } else {
            paneLayouts[group] = nil
        }
        if frontTab == tab, let successor { focus(successor) }
        syncPanes()
    }

    /// ⌘⇧⏎: the focused pane fills the content area, or the panes come back.
    public func togglePaneZoom() {
        guard let layout = visibleLayout, let group = groupID(of: layout.focused) else { return }
        paneLayouts[group]?.isZoomed.toggle()
        syncPanes()
    }

    /// Zooms the pane of a tab (the tab's context menu), or brings the panes back when one is zoomed.
    func togglePaneZoom(_ tab: TabRef) {
        if !isPaneZoomed, frontTab != tab { focus(tab) }
        togglePaneZoom()
    }

    /// ⌥⌘← / ⌥⌘→: the focus goes to the previous (`-1`) or next (`+1`) pane in reading order, wrapping
    /// around.
    public func focusAdjacentPane(_ offset: Int) {
        guard let layout = visibleLayout else { return }
        let tabs = layout.tabs
        guard let index = tabs.firstIndex(of: layout.focused) else { return }
        focus(tabs[((index + offset) % tabs.count + tabs.count) % tabs.count])
    }

    /// Moves the divider of one split of the layout on screen.
    /// - Parameter path: the way from the root of the tree to the split.
    func setPaneRatio(_ ratio: Double, at path: [PaneSide]) {
        guard let layout = visibleLayout, let group = groupID(of: layout.focused) else { return }
        let root = layout.root.settingRatio(ratio, at: path)
        guard root != layout.root else { return }
        paneLayouts[group]?.root = root
    }

    // MARK: Keeping the panes in step

    /// Brings the layouts in line with the tabs that exist and the tab in front; called whenever the
    /// front tab changes and after a tab closed or moved.
    ///
    /// A pane whose tab is gone goes away. A tab of the group without a pane takes the place of the
    /// focused pane — an editor takes the editor's pane when there is one, so two editors never meet.
    /// The sessions that are drawn are handed to the session store, so they keep drawing.
    func syncPanes() {
        prunePaneLayouts()
        if let front = frontTab, let group = groupID(of: front) {
            placePendingPane(front, in: group)
            if var layout = paneLayouts[group] {
                if !layout.contains(front) {
                    var target = layout.focused
                    // One editor surface: a chosen editor takes the editor's pane.
                    if front.isEditor, let editor = layout.editorTab { target = editor }
                    layout.root = layout.root.replacing(target, with: front)
                }
                if layout.contains(front) { layout.focused = front }
                if paneLayouts[group] != layout { paneLayouts[group] = layout }
            }
        }
        let onScreen = visibleLayout?.sessionsOnScreen ?? []
        sessions.setShownBeside(onScreen)
        refreshVisibleChanges()
        // With an editor, a changes tab or a browser tab in front, the active terminal is on screen only
        // as a pane beside it.
        if isTerminalBehind, let active = sessions.activeSession {
            if onScreen.contains(active.id) {
                if !active.isVisible { sessions.show(active) }
            } else {
                sessions.conceal()
            }
        }
    }

    /// A tab closed or changed its group: the panes follow, and a focus nobody took is forgotten.
    func panesChanged() {
        // A changes tab and a browser tab go with their session.
        changes.closeOrphans { sessions.sessions[$0] != nil }
        browser.closeOrphans { sessions.sessions[$0] != nil }
        devices.screens.closeOrphans { sessions.sessions[$0] != nil }
        syncPanes()
        paneFocusAfterClose.removeAll()
    }

    /// After the tab in front closed: gives the focus to the pane that was beside it, so that no tab
    /// from outside the layout comes in. The stores ask before they choose a tab of their own.
    /// - Returns: false when the closed tab had no pane; the store then chooses as it always did.
    func takeFocusAfterClose(in group: GroupID) -> Bool {
        prunePaneLayouts()
        guard let target = paneFocusAfterClose.removeValue(forKey: group), groupID(of: target) == group
        else { return false }
        focus(target)
        return true
    }

    /// Removes the panes of tabs that closed or left their group; a layout with one pane left ends.
    /// When the focused pane went away, the nearest pane that stays is remembered as the one to focus.
    private func prunePaneLayouts() {
        for (group, layout) in paneLayouts {
            let stays: (TabRef) -> Bool = { self.groupID(of: $0) == group }
            guard let kept = layout.root.compactMapLeaves({ stays($0) ? $0 : nil }) else {
                paneLayouts[group] = nil
                continue
            }
            guard kept != layout.root else { continue }
            let successor = stays(layout.focused) ? nil : layout.nearestPane(to: layout.focused, where: stays)
            if let successor { paneFocusAfterClose[group] = successor }
            guard kept.count >= 2 else {
                paneLayouts[group] = nil
                continue
            }
            var pruned = layout
            pruned.root = kept
            pruned.isZoomed = false
            if let successor { pruned.focused = successor }
            paneLayouts[group] = pruned
        }
    }

    /// Puts the shell that was opened for a split beside the pane it was opened from.
    private func placePendingPane(_ front: TabRef, in group: GroupID) {
        guard let pending = pendingPane, pending.group == group, !pending.known.contains(front) else { return }
        pendingPane = nil
        guard groupID(of: pending.target) == group else { return }
        addPane(front, beside: pending.target, axis: pending.axis, in: group, focusingNew: true)
    }

    /// Splits the pane of `target` and puts `tab` in the new half; a group without a layout gets one.
    func addPane(
        _ tab: TabRef, beside target: TabRef, axis: SplitAxis, in group: GroupID, focusingNew: Bool = false
    ) {
        var layout = paneLayouts[group] ?? PaneLayout(root: .leaf(target), focused: target)
        guard layout.contains(target), !layout.contains(tab), layout.root.count < PaneLayout.maxPanes else { return }
        layout.root = layout.root.splitting(target, axis: axis, adding: tab)
        if focusingNew { layout.focused = tab }
        layout.isZoomed = false
        paneLayouts[group] = layout
    }

    /// The tab to show in a new pane: the next one in the strip that has no pane, else the nearest
    /// before; never a second editor.
    private func splitPartner(for front: TabRef, in group: GroupID, beside panes: [TabRef]) -> TabRef? {
        let all = tabs(in: group)
        guard let index = all.firstIndex(of: front) else { return nil }
        let hasEditor = panes.contains(where: \.isEditor)
        let ordered = Array(all[(index + 1)...]) + Array(all[..<index].reversed())
        return ordered.first { !panes.contains($0) && !($0.isEditor && hasEditor) }
    }
}
