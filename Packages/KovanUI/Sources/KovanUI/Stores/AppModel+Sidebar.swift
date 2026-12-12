import KovanCore

extension AppModel {
    /// Number of tabs of a group that would lose work in progress, for close confirmations: sessions
    /// with work in progress and editors with unsaved changes.
    public func busySessionCount(in group: GroupID) -> Int {
        sessions.sessions(in: group).count { sessions.needsCloseConfirmation($0.id) }
            + editors.documents(in: group).count(where: \.isDirty)
    }

    /// Closes every session and editor of a group (unsaved changes are dropped), then removes the group.
    ///
    /// The active session moves to a session of another group when it was inside the removed one.
    public func removeGroup(_ id: GroupID) async {
        // The active session goes last so that focus does not hop through the siblings that follow it.
        // Closing waits for each process; a tab opened in the group meanwhile is closed in the next round.
        while !sessions.sessions(in: id).isEmpty {
            let active = sessions.activeSessionID
            for session in sessions.sessions(in: id).sorted(by: { $0.id != active && $1.id == active }) {
                await sessions.close(session.id)
            }
        }
        editors.closeAll(in: id)
        workspace.removeGroup(id)
    }
}

extension AppModel {
    /// Starts an ended session again in its tab; a failure is shown like any other launch error.
    public func restartSession(_ id: SessionID, resume: Bool) {
        Task {
            do {
                try await sessions.restart(id, resume: resume)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }
}

extension AppModel {
    /// Applies what a drop in the sidebar asked for.
    func apply(_ intent: SidebarDropIntent) {
        switch intent {
        case .moveGroup(let id, let index):
            // The drop was placed among the groups shown; the hidden ones keep their places.
            workspace.moveGroup(id, to: groupIndex(moving: id, toShownIndex: index))
        case .moveSession(let id, let group, let index):
            sessions.move(id, to: group, at: index)
        }
    }
}
