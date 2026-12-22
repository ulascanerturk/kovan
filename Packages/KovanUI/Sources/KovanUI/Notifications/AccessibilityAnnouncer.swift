import AppKit
import KovanCore

/// Speaks a short sentence through VoiceOver (design §15.18).
@MainActor
public protocol AccessibilityAnnouncing: AnyObject {
    /// Speaks `text`. An urgent one interrupts what is being read; another waits for its turn.
    func announce(_ text: String, isUrgent: Bool)
}

/// The announcer of the running app: silent unless VoiceOver is on.
@MainActor
public final class SystemAccessibilityAnnouncer: AccessibilityAnnouncing {
    /// Creates the announcer.
    public init() {}

    /// Posts the announcement when VoiceOver is on.
    public func announce(_ text: String, isUrgent: Bool) {
        guard NSWorkspace.shared.isVoiceOverEnabled, let app = NSApp else { return }
        let priority: NSAccessibilityPriorityLevel = isUrgent ? .high : .medium
        NSAccessibility.post(
            element: app.mainWindow ?? app, notification: .announcementRequested,
            userInfo: [.announcement: text, .priority: priority.rawValue])
    }
}

extension AppModel {
    /// A session's status or its pending request changed: VoiceOver may say so, the autopilot may act on it.
    func sessionStateChanged(_ id: SessionID, from old: SessionState, to new: SessionState) {
        announceAttention(id, from: old, to: new)
        autopilotStateChanged(id, from: old, to: new)
    }

    /// Says that a session began to wait for the user, or failed. Only while Kovan is the active app: in the
    /// background the system notification tells it. The sentence is the session's name and its state — never
    /// a command, a tool's name or an error message.
    func announceAttention(_ id: SessionID, from old: SessionState, to new: SessionState) {
        guard sessions.dependencies.isAppActive(), let session = sessions.sessions[id],
            let mark = AttentionMark(state: new, isVisible: false), mark != .unreadCompletion
        else { return }
        // A second request of the same turn waits as well, though the status did not change.
        guard old.status != new.status || old.pendingApproval?.id != new.pendingApproval?.id else { return }
        announcer.announce("\(session.meta.title), \(Strings.text(mark.labelKey))", isUrgent: mark != .failed)
    }
}
