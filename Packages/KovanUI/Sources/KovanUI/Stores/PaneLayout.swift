import KovanCore

/// The panes of a tab group (design §15.4): a tree whose leaves are tabs of the group, shown at the
/// same time. Tabs outside the tree stay in the strip and are not on screen. A group with one tab on
/// screen has no layout.
struct PaneLayout: Equatable {
    /// The tree; every tab occurs once, and at most one of them is an editor — the window has one
    /// editor surface (ADR-0021).
    var root: PaneNode<TabRef>
    /// The tab of the pane with the focus.
    var focused: TabRef
    /// Whether the focused pane fills the content area and the others are off screen. In memory only.
    var isZoomed = false

    /// The most panes a group shows at once.
    static let maxPanes = 6

    /// The tabs of the panes in reading order.
    var tabs: [TabRef] { root.leaves }

    /// Whether a tab has a pane.
    func contains(_ tab: TabRef) -> Bool { root.contains(tab) }

    /// The tabs that are drawn: all of them, or the focused one while it is zoomed.
    var onScreen: [TabRef] { isZoomed ? [focused] : tabs }

    /// The sessions among the tabs that are drawn.
    var sessionsOnScreen: Set<SessionID> {
        Set(onScreen.compactMap { if case .session(let id) = $0 { id } else { nil } })
    }

    /// The pane that holds an editor, if any.
    var editorTab: TabRef? { tabs.first(where: \.isEditor) }

    /// The pane nearest to a tab's among those that pass: the closest before it, else the closest after.
    func nearestPane(to tab: TabRef, where passes: (TabRef) -> Bool) -> TabRef? {
        let all = tabs
        guard let index = all.firstIndex(of: tab) else { return nil }
        return all[..<index].last(where: passes) ?? all[(index + 1)...].first(where: passes)
    }

    /// The pane that takes the focus when a tab's pane goes away.
    func neighbour(of tab: TabRef) -> TabRef? {
        nearestPane(to: tab) { $0 != tab }
    }
}

/// A shell that is being opened for a new pane: it goes beside `target` when it comes to the front.
struct PendingPane {
    var group: GroupID
    var target: TabRef
    var axis: SplitAxis
    /// The tabs the group had when the split was asked for; the new one is none of them.
    var known: Set<TabRef>
}

extension TabRef {
    /// Whether the tab is an editor.
    var isEditor: Bool {
        if case .editor = self { true } else { false }
    }

    /// The stored form of the tab's pane; nil for an editor and for a browser, which live in memory only
    /// (design §15.9, §15.12).
    var stored: StoredPane? {
        switch self {
        case .session(let id): StoredPane(session: id)
        case .editor, .browser, .device: nil
        case .changes(let id): StoredPane(changesOf: id)
        }
    }
}
