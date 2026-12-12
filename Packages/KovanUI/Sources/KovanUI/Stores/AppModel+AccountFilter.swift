import Foundation
import KovanCore

/// The sidebar's account filter (design §15.2, FR-12): which sessions and groups are shown, the order
/// `⌘1`…`⌘9` follow, and the rules that keep a waiting or new session from being hidden.
extension AppModel {
    /// Shows only the sessions of one account, or every session (nil). Kept in the window preferences.
    public func setAccountFilter(_ id: AccountID?) {
        guard workspace.accountFilter != id else { return }
        workspace.accountFilter = id
        layout.scheduleSave()
    }

    /// Whether the filter lets a session through.
    func passesAccountFilter(_ runtime: SessionRuntime) -> Bool {
        workspace.accountFilter.map { runtime.meta.accountID == $0 } ?? true
    }

    /// The sessions shown, in sidebar order: group by group, tab by tab. `⌘1`…`⌘9` follow this order.
    public var visibleOrderedSessions: [SessionRuntime] {
        workspace.groups.flatMap { visibleSessions(in: $0.id) }
    }

    /// Whether the sidebar shows a group: always without a filter; with one, when the group has a
    /// session of the account, or no session at all (a group just made stays in sight).
    func isGroupShown(_ group: GroupID) -> Bool {
        guard workspace.accountFilter != nil else { return true }
        let all = sessions.sessions(in: group)
        return all.isEmpty || all.contains(where: passesAccountFilter)
    }

    /// The position in the order of every group for a group dropped at `index` among the groups shown;
    /// the groups the filter hides keep their places.
    func groupIndex(moving id: GroupID, toShownIndex index: Int) -> Int {
        guard workspace.accountFilter != nil else { return index }
        let others = workspace.groups.map(\.id).filter { $0 != id }
        let shown = others.filter(isGroupShown)
        guard !shown.isEmpty else { return others.count }
        if index < shown.count { return others.firstIndex(of: shown[index]) ?? others.count }
        return (others.firstIndex(of: shown[shown.count - 1]) ?? others.count - 1) + 1
    }

    /// The waiting mark of an account's chip: one of its sessions waits for an approval or an answer.
    func waitingMark(of account: AccountID) -> AttentionMark? {
        Self.waitingMark(of: sessions.sessions.values.filter { $0.meta.accountID == account })
    }

    /// The waiting mark of the "All" chip: a session the filter hides waits.
    var hiddenWaitingMark: AttentionMark? {
        guard workspace.accountFilter != nil else { return nil }
        return Self.waitingMark(of: sessions.sessions.values.filter { !passesAccountFilter($0) })
    }

    private static func waitingMark(of sessions: [SessionRuntime]) -> AttentionMark? {
        guard let mark = GroupAttention(sessions).mark, mark == .awaitingApproval || mark == .awaitingInput else {
            return nil
        }
        return mark
    }

    /// Lifts the filter when it hides a session the user is taken to (⌘⇧U, a notification).
    func liftAccountFilter(toShow id: SessionID) {
        guard let runtime = sessions.sessions[id], !passesAccountFilter(runtime) else { return }
        setAccountFilter(nil)
    }

    /// A tab was just opened: when the filter hides it, the filter goes, so that it does not vanish.
    func sessionAdded(_ id: SessionID) {
        liftAccountFilter(toShow: id)
    }

    /// Applies the stored filter after the accounts are loaded; one of a profile that is gone is dropped.
    func restoreAccountFilter(_ stored: AccountID?) {
        workspace.accountFilter = stored.flatMap { accounts.account($0) != nil ? $0 : nil }
    }
}
