import Foundation
import KovanCore

/// How the content area is divided between the two tabs of a split.
public enum SplitAxis: String, Sendable, Equatable {
    /// Side by side, a vertical divider between them (⌘D).
    case sideBySide
    /// One above the other, a horizontal divider between them (⌘⇧D).
    case stacked
}

/// Two tabs of a group shown at the same time (design §15.4, F3-UI-12): terminal and terminal,
/// or a terminal and an editor — never two editors, the window has one editor surface (ADR-0021).
struct TabSplit: Equatable {
    /// The left or upper pane.
    var first: TabRef
    /// The right or lower pane.
    var second: TabRef
    /// How the panes are arranged.
    var axis: SplitAxis
    /// The share of the first pane, between ``ratioRange`` bounds.
    var ratio = 0.5
    /// Whether the second pane has the focus.
    var focusesSecond = false

    /// The pane sizes a divider drag may reach.
    static let ratioRange = 0.2...0.8

    /// Whether a tab is one of the two.
    func contains(_ tab: TabRef) -> Bool { first == tab || second == tab }

    /// The tab of the pane with the focus.
    var focused: TabRef { focusesSecond ? second : first }

    /// The sessions among the two tabs.
    var sessionIDs: Set<SessionID> {
        Set([first, second].compactMap { if case .session(let id) = $0 { id } else { nil } })
    }

    /// The pane that holds an editor: 0 for the first, 1 for the second, nil when both are terminals.
    var editorSide: Int? {
        if case .editor = first { return 0 }
        if case .editor = second { return 1 }
        return nil
    }

    /// Whether two tabs may share a split: different tabs, not both editors.
    static func canPair(_ one: TabRef, _ other: TabRef) -> Bool {
        guard one != other else { return false }
        if case .editor = one, case .editor = other { return false }
        return true
    }
}

extension AppModel {
    // MARK: Reading

    /// The split on screen: the one of the front tab's group, when the front tab is one of its panes.
    var visibleSplit: TabSplit? {
        guard let front = frontTab, let group = groupID(of: front), let split = splits[group],
            split.contains(front), isValid(split, in: group)
        else { return nil }
        return split
    }

    /// The axis of the split on screen, if any.
    public var visibleSplitAxis: SplitAxis? { visibleSplit?.axis }

    /// Whether ⌘D / ⌘⇧D can do something: a tab is in front.
    public var canSplit: Bool { frontTab != nil }

    /// The group a tab belongs to, or nil when the tab is gone.
    func groupID(of tab: TabRef) -> GroupID? {
        switch tab {
        case .session(let id): sessions.sessions[id]?.meta.groupID
        case .editor(let id): editors.documents[id]?.groupID
        }
    }

    /// Whether both tabs of a split still exist in its group.
    private func isValid(_ split: TabSplit, in group: GroupID) -> Bool {
        groupID(of: split.first) == group && groupID(of: split.second) == group
    }

    /// Whether a tab can be opened beside the tab in front.
    func canOpenBeside(_ tab: TabRef) -> Bool {
        guard let front = frontTab, groupID(of: front) == groupID(of: tab) else { return false }
        return TabSplit.canPair(front, tab)
    }

    // MARK: Intents

    /// ⌘D / ⌘⇧D and the title bar button: splits the active group's content area between the tab in front
    /// and the tab next to it, changes the axis of the split on screen, or — the same axis again — ends
    /// it. With no tab to pair, a new shell opens beside the tab in front.
    public func toggleSplit(_ axis: SplitAxis) {
        guard let front = frontTab, let group = groupID(of: front) else { return }
        if var split = visibleSplit {
            if split.axis == axis {
                closeSplit()
            } else {
                split.axis = axis
                splits[group] = split
            }
            return
        }
        if let partner = splitPartner(for: front, in: group) {
            splits[group] = TabSplit(first: front, second: partner, axis: axis)
            syncSplit()
            return
        }
        let directory =
            sessions.activeSession?.meta.workingDirectory
            ?? workspace.group(group)?.rootDirectory
            ?? FileManager.default.homeDirectoryForCurrentUser
        Task {
            do {
                let opened = try await sessions.openShell(in: group, cwd: directory)
                guard groupID(of: front) == group else { return }
                splits[group] = TabSplit(first: front, second: .session(opened), axis: axis, focusesSecond: true)
                syncSplit()
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    /// Opens a tab of the group beside the tab in front and gives it the focus (the tab's context menu).
    func openBeside(_ tab: TabRef) {
        guard let front = frontTab, let group = groupID(of: front), canOpenBeside(tab) else { return }
        let axis = visibleSplit?.axis ?? .sideBySide
        splits[group] = TabSplit(first: front, second: tab, axis: axis, ratio: visibleSplit?.ratio ?? 0.5)
        focus(tab)
        syncSplit()
    }

    /// Ends the split on screen; the tab in front fills the content area again.
    public func closeSplit() {
        guard let front = frontTab, let group = groupID(of: front), splits[group] != nil else { return }
        splits[group] = nil
        syncSplit()
    }

    /// Moves the divider of the split on screen.
    func setSplitRatio(_ ratio: Double) {
        guard let split = visibleSplit, let group = groupID(of: split.first) else { return }
        let clamped = min(max(ratio, TabSplit.ratioRange.lowerBound), TabSplit.ratioRange.upperBound)
        guard abs(clamped - split.ratio) > 0.0005 else { return }
        splits[group]?.ratio = clamped
    }

    // MARK: Keeping the split in step

    /// Brings the splits in line with the tab in front; called whenever it changes and after a tab
    /// closed or moved. A split whose tab is gone ends. A tab of the group outside the split takes the
    /// place of the focused pane — an editor takes the editor's pane when there is one, so two editors
    /// never meet. The sessions on screen beside the front tab are handed to the session store, so they
    /// keep drawing.
    func syncSplit() {
        for (group, split) in splits where !isValid(split, in: group) {
            splits[group] = nil
        }
        if let front = frontTab, let group = groupID(of: front), var split = splits[group] {
            if split.first == front {
                split.focusesSecond = false
            } else if split.second == front {
                split.focusesSecond = true
            } else if case .editor = front, let editorSide = split.editorSide {
                // One editor surface: a chosen editor takes the editor's pane.
                if editorSide == 0 { split.first = front } else { split.second = front }
                split.focusesSecond = editorSide == 1
            } else {
                if split.focusesSecond { split.second = front } else { split.first = front }
            }
            if splits[group] != split { splits[group] = split }
        }
        sessions.setShownBeside(visibleSplit?.sessionIDs ?? [])
    }

    /// The tab to pair with the tab in front: the next one in the strip, else the one before it;
    /// never a second editor.
    private func splitPartner(for front: TabRef, in group: GroupID) -> TabRef? {
        let all = tabs(in: group)
        guard let index = all.firstIndex(of: front) else { return nil }
        let ordered = Array(all[(index + 1)...]) + Array(all[..<index].reversed())
        return ordered.first { TabSplit.canPair(front, $0) }
    }
}
