import Foundation
import KovanCore

/// Pausing the autopilot per tab group and the group budgets (F7-UI-02, ADR-0027 "duraklatma, durdurma ve
/// bütçe", design §15.11). Every check here only holds an action back or pauses a group; none allows anything.
extension AppModel {
    // MARK: Status

    /// Whether the autopilot is paused in a group (by the user or by its budget), on or off.
    public func isAutopilotPaused(_ group: GroupID) -> Bool {
        autopilot.pauses[group] != nil
    }

    /// What the sidebar says about a group: nil while the autopilot is off; a pause wins over a request that waits.
    public func autopilotGroupStatus(_ group: GroupID) -> AutopilotGroupStatus? {
        guard autopilot.isOn else { return nil }
        if let reason = autopilot.pauses[group] { return .paused(reason) }
        for runtime in sessions.sessions(in: group) {
            guard let held = autopilot.held[runtime.id], runtime.status == .awaitingApproval,
                runtime.state.pendingApproval?.id == held.request
            else { continue }
            return .waitingForUser(held.rule)
        }
        return nil
    }

    // MARK: Pause and resume

    /// Pauses the autopilot in a group, whether it is on or off: its events wake nothing, no action reaches its
    /// terminals, its text goes nowhere, and what the autopilot queued for its agents is dropped. Other groups go on.
    public func pauseAutopilot(in id: GroupID) {
        guard let group = workspace.group(id) else { return }
        autopilot.pauses[id] = .user
        dropWaiting(in: id)
        dropAutopilotPrompts(in: id)
        assistant.messages.append(
            .init(role: .notice, text: Strings.format("assistant.autopilot.notice.groupPaused", group.name)))
    }

    /// Lets the autopilot act in a group again: its budget starts afresh, and when the autopilot is on and has its
    /// instruction, the terminals of the group that wait right now wake it.
    public func resumeAutopilot(in id: GroupID) {
        guard let group = workspace.group(id), autopilot.pauses[id] != nil else { return }
        autopilot.pauses[id] = nil
        autopilot.groupTurns[id] = 0
        autopilot.groupStarts[id] = autopilot.now()
        assistant.messages.append(
            .init(role: .notice, text: Strings.format("assistant.autopilot.notice.groupResumed", group.name)))
        guard autopilot.isOn, autopilot.instruction != nil else { return }
        var woke = false
        for runtime in sessions.sessions(in: id) where runtime.meta.agent != .none {
            let kind: AutopilotEvent.Kind
            switch runtime.status {
            case .awaitingApproval: kind = .approvalRequested
            case .awaitingInput: kind = .awaitingInput
            default: continue
            }
            autopilot.events.removeAll { $0.session == runtime.id }
            autopilot.events.append(AutopilotEvent(session: runtime.id, kind: kind))
            woke = true
        }
        if woke { scheduleAutopilotTurn() }
    }

    /// Forgets the events and read requests that wait for sessions of a group.
    func dropWaiting(in group: GroupID) {
        autopilot.events.removeAll { sessions.sessions[$0.session]?.meta.groupID == group }
        autopilot.reads = autopilot.reads.filter { sessions.sessions[$0.key]?.meta.groupID != group }
    }

    // MARK: Budget

    /// The groups that have an event or a read waiting for the next automatic turn, in sidebar order.
    private func groupsWaiting() -> [GroupID] {
        let involved = Set(
            autopilot.events.compactMap { sessions.sessions[$0.session]?.meta.groupID }
                + autopilot.reads.keys.compactMap { sessions.sessions[$0]?.meta.groupID })
        return workspace.groups.map(\.id).filter(involved.contains)
    }

    /// Before an automatic turn: every group with something waiting is checked against its budget. A group that is
    /// over it pauses and leaves the turn.
    func pauseGroupsOverBudget() {
        for id in groupsWaiting() {
            if autopilot.pauses[id] != nil {
                dropWaiting(in: id)
                continue
            }
            let budget = workspace.group(id)?.autopilotRules.budget ?? .default
            guard let limit = budget.exhausted(turns: autopilot.groupTurns[id] ?? 0, elapsed: autopilot.elapsed(in: id))
            else { continue }
            pauseForBudget(id, limit: limit, budget: budget)
        }
    }

    /// Counts the turn that is about to start for each group it carries something of.
    func countGroupTurn() {
        for id in groupsWaiting() { autopilot.groupTurns[id, default: 0] += 1 }
    }

    /// Why an action in a group must not be applied: the group is paused, or its time is over (which pauses it).
    func pauseReason(forActionIn id: GroupID) -> AutopilotPauseReason? {
        if let reason = autopilot.pauses[id] { return reason }
        let budget = workspace.group(id)?.autopilotRules.budget ?? .default
        // Turns are counted when a turn starts; only the time passes while the answer is applied.
        guard budget.exhausted(turns: 0, elapsed: autopilot.elapsed(in: id)) == .time else { return nil }
        pauseForBudget(id, limit: .time, budget: budget)
        return autopilot.pauses[id]
    }

    private func pauseForBudget(_ id: GroupID, limit: AutopilotBudget.Limit, budget: AutopilotBudget) {
        guard let group = workspace.group(id) else { return }
        autopilot.pauses[id] = limit == .time ? .timeBudget : .turnBudget
        dropWaiting(in: id)
        dropAutopilotPrompts(in: id)
        let text =
            limit == .time
            ? Strings.format("assistant.autopilot.notice.budgetTime", group.name, budget.minutes)
            : Strings.format("assistant.autopilot.notice.budgetTurns", group.name, budget.automaticTurns)
        assistant.messages.append(.init(role: .notice, text: text))
    }
}
