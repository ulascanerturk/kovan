import KovanCore

/// Keyboard navigation between tabs and groups (design §15.8).
extension AppModel {
    /// Goes to the previous (`-1`) or next (`+1`) tab of the active group, wrapping around (⌘[ / ⌘]).
    public func focusAdjacentTab(_ offset: Int) {
        guard let active = sessions.activeSession else { return }
        let tabs = sessions.sessions(in: active.meta.groupID)
        guard tabs.count > 1, let index = tabs.firstIndex(where: { $0.id == active.id }) else { return }
        let next = ((index + offset) % tabs.count + tabs.count) % tabs.count
        sessions.focus(tabs[next].id)
    }

    /// Goes to the previous (`-1`) or next (`+1`) group that has tabs, wrapping around, and to the
    /// tab that was used last in it (⌥⌘↑ / ⌥⌘↓). A collapsed group is opened.
    public func focusAdjacentGroup(_ offset: Int) {
        let groups = workspace.groups.filter { !sessions.sessions(in: $0.id).isEmpty }
        guard groups.count > 1, let current = activeGroup,
            let index = groups.firstIndex(where: { $0.id == current.id })
        else { return }
        let target = groups[((index + offset) % groups.count + groups.count) % groups.count]
        let tabs = sessions.sessions(in: target.id)
        guard let tab = tabs.max(by: { $0.meta.lastActivityAt < $1.meta.lastActivityAt }) else { return }
        reveal(tab.id)
    }

    /// Goes to the next session that waits for the user — approvals first, then questions — after the
    /// active one in sidebar order, wrapping around (⌘⇧U). Returns false when nothing waits.
    @discardableResult
    public func focusNextWaiting() -> Bool {
        let ordered = orderedSessions
        let start = ordered.firstIndex { $0.id == sessions.activeSessionID }.map { $0 + 1 } ?? 0
        let rotated = Array(ordered[start...] + ordered[..<start])
        for status in [SessionStatus.awaitingApproval, .awaitingInput] {
            if let waiting = rotated.first(where: { $0.status == status && $0.id != sessions.activeSessionID }) {
                reveal(waiting.id)
                return true
            }
        }
        return false
    }

    /// Focuses a session and opens its group when that is collapsed.
    public func reveal(_ id: SessionID) {
        guard let session = sessions.sessions[id] else { return }
        if workspace.group(session.meta.groupID)?.isCollapsed == true {
            workspace.toggleCollapsed(session.meta.groupID)
        }
        sessions.focus(id)
    }
}
