import Foundation
import KovanCore
import Observation

/// Executes the side effects of session transitions that reach outside the window: the Dock badge,
/// the approval sound and macOS notifications. It is the one consumer of ``SessionStore/onSideEffects``.
///
/// The policy — which transition notifies in which situation — is decided by the state machine's
/// notification matrix (sdd §12.3); this class only carries the effects out. The marks on rows, tabs and
/// group headers are not kept here: they are derived from the sessions' state (``AttentionMark``), so
/// they have the same source as the status bar.
@MainActor
public final class NotificationService {
    private let sessions: SessionStore
    private let workspace: WorkspaceStore
    private let notifier: any SystemNotifying
    private let approvalSoundEnabled: @MainActor () -> Bool
    /// Sessions that contribute to the Dock badge: approvals raised while the app was in the background.
    private var raised: Set<SessionID> = []

    /// Creates the service and becomes the consumer of the store's side effects.
    /// - Parameters:
    ///   - sessions: the store whose effects are executed and where a clicked notification focuses.
    ///   - workspace: where a collapsed group is expanded for a clicked notification.
    ///   - notifier: the operating-system port.
    ///   - approvalSoundEnabled: the user's "approval sound" setting, read when an effect asks for it.
    public init(
        sessions: SessionStore,
        workspace: WorkspaceStore,
        notifier: any SystemNotifying,
        approvalSoundEnabled: @escaping @MainActor () -> Bool = { false }
    ) {
        self.sessions = sessions
        self.workspace = workspace
        self.notifier = notifier
        self.approvalSoundEnabled = approvalSoundEnabled
        sessions.onSideEffects = { [weak self] id, effects in self?.handle(effects, for: id) }
        notifier.onActivate = { [weak self] id in self?.reveal(id) }
        watchSessions()
    }

    /// The number shown on the Dock icon: approvals raised while the app was in the background that
    /// the user has not looked at yet.
    public var dockBadgeCount: Int { raised.count }

    /// Carries out the effects of one transition of `id`.
    func handle(_ effects: [SideEffect], for id: SessionID) {
        for effect in effects {
            switch effect {
            case .setDockBadge(let isRaised):
                if isRaised { raised.insert(id) } else { raised.remove(id) }
            case .playApprovalSound:
                if approvalSoundEnabled() { notifier.playAttentionSound() }
            case .postSystemNotification(let kind):
                if let notification = makeNotification(kind, for: id) { notifier.post(notification) }
            case .showInlineFailure(let message):
                sessions.sessions[id]?.failureMessage = message
            case .clearSidebarBadge:
                sessions.sessions[id]?.failureMessage = nil
            case .showApprovalCard, .dismissApprovalCard, .setSidebarBadge, .setUnreadMark:
                // Drawn from the session's state by the views.
                break
            }
        }
        notifier.setDockBadge(dockBadgeCount)
    }

    /// The app became the active application: the user is back, so the Dock badge goes.
    public func appDidBecomeActive() {
        guard !raised.isEmpty else { return }
        raised.removeAll()
        notifier.setDockBadge(0)
    }

    /// Brings a session into view, for a click on its notification: its group opens if collapsed.
    public func reveal(_ id: SessionID) {
        guard let session = sessions.sessions[id] else { return }
        let group = session.meta.groupID
        if workspace.group(group)?.isCollapsed == true { workspace.toggleCollapsed(group) }
        sessions.focus(id)
    }

    // MARK: Private

    private func makeNotification(_ kind: SystemNotificationKind, for id: SessionID) -> SystemNotification? {
        guard let session = sessions.sessions[id] else { return nil }
        let title = session.meta.title
        let headline: String
        var body = title
        switch kind {
        case .approvalRequested:
            headline = Strings.text("notification.approval.title")
            if let tool = session.state.pendingApproval?.toolName {
                body = Strings.format("notification.approval.body", title, tool)
            }
        case .inputRequested: headline = Strings.text("notification.input.title")
        case .completed: headline = Strings.text("notification.completed.title")
        case .failed: headline = Strings.text("notification.failed.title")
        // Raised by `kovan notify` through the app model, never by a transition.
        case .script: return nil
        }
        return SystemNotification(sessionID: id, kind: kind, title: headline, body: body)
    }

    /// A closed session no longer counts towards the Dock badge.
    private func watchSessions() {
        withObservationTracking {
            _ = sessions.sessions.count
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.dropClosedSessions()
                self?.watchSessions()
            }
        }
    }

    private func dropClosedSessions() {
        let closed = raised.filter { sessions.sessions[$0] == nil }
        guard !closed.isEmpty else { return }
        raised.subtract(closed)
        notifier.setDockBadge(dockBadgeCount)
    }
}
