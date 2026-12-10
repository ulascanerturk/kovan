import KovanCore

extension SessionStore {
    /// Moves a session to a position of a group, within its own group or into another one.
    ///
    /// `index` is the position the session ends up at in the group's tab order (the list without the
    /// session itself, clamped to its bounds). Both affected groups are renumbered densely and the change
    /// is written through the repository's `reorder` / `move`. The active session stays active; because
    /// the active group is derived from it, the active group follows a session moved into another group.
    /// - Returns: false when the session is unknown.
    @discardableResult
    public func move(_ id: SessionID, to group: GroupID, at index: Int) -> Bool {
        guard let runtime = sessions[id] else { return false }
        let source = runtime.meta.groupID
        var target = sessions(in: group).filter { $0.id != id }
        let position = min(max(index, 0), target.count)
        target.insert(runtime, at: position)

        runtime.meta.groupID = group
        for (order, member) in target.enumerated() { member.meta.sortIndex = order }
        if source != group {
            for (order, member) in sessions(in: source).enumerated() { member.meta.sortIndex = order }
        }

        if let repository {
            let ids = target.map(\.id)
            if source == group {
                writer?.write { try await repository.reorder(ids, in: group) }
            } else {
                writer?.write { try await repository.move(id, to: group, at: position) }
            }
        }
        onMembershipChanged?()
        return true
    }

    /// Whether closing the session would end work in progress: an agent's CLI, or a shell that is
    /// running a command. A shell waiting at its prompt closes without a question.
    public func needsCloseConfirmation(_ id: SessionID) -> Bool {
        guard let runtime = sessions[id], let process = runtime.process, process.exit == nil else { return false }
        return runtime.meta.agent != .none || process.hasRunningChildren
    }
}
