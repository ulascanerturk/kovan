import Foundation

/// An input of the session state machine; the source of each case sets its priority.
public enum SessionInput: Sendable, Equatable {
    /// A hook event from the agent: highest priority.
    case agent(AgentEvent)
    /// An OSC signal from the terminal: second priority.
    case terminal(TerminalSignal)
    /// An adapter's heuristic inference: lowest priority.
    case inferred(AgentEvent)
    /// The user decided on the approval card.
    case approvalResolved(ApprovalDecision)
    /// The user looked at the session.
    case viewed
    /// The root process of the PTY exited.
    case processExited(exitCode: Int32?)
}

/// The state the machine carries between inputs.
public struct SessionState: Equatable, Sendable {
    /// Current status.
    public var status: SessionStatus
    /// Whether a turn completed while the session was not visible.
    public var hasUnreadCompletion: Bool
    /// When the last hook event arrived; drives the hook-over-heuristic priority rule.
    public var lastHookEventAt: Date?
    /// When the last OSC signal that mapped to a status arrived; heuristics are ignored for 30 s after it.
    public var lastTerminalSignalAt: Date?
    /// When the running turn began; drives the "turns of at least 30 s" notification rule.
    public var turnStartedAt: Date?
    /// The approval the user has not decided on yet.
    public var pendingApproval: ApprovalRequest?

    /// Creates a state; the defaults describe a session that has just been created.
    public init(
        status: SessionStatus = .starting,
        hasUnreadCompletion: Bool = false,
        lastHookEventAt: Date? = nil,
        lastTerminalSignalAt: Date? = nil,
        turnStartedAt: Date? = nil,
        pendingApproval: ApprovalRequest? = nil
    ) {
        self.status = status
        self.hasUnreadCompletion = hasUnreadCompletion
        self.lastHookEventAt = lastHookEventAt
        self.lastTerminalSignalAt = lastTerminalSignalAt
        self.turnStartedAt = turnStartedAt
        self.pendingApproval = pendingApproval
    }

    /// The state of a session restored from storage: the process is gone, so it loads as `exited`
    /// (ADR-0013 §4). Only the unread mark survives.
    public static func restored(hasUnreadCompletion: Bool) -> SessionState {
        SessionState(status: .exited, hasUnreadCompletion: hasUnreadCompletion)
    }
}

/// Where a notification of the policy matrix is shown, chosen from ``ReduceContext``.
public enum NotificationContext: Sendable, Equatable, CaseIterable {
    /// The app is active and the session is on screen.
    case sessionVisible
    /// The app is active but the session is not on screen.
    case sessionHidden
    /// The app is not the active application.
    case appInBackground
}

/// The time and visibility facts a reduction needs; the machine reads no clock of its own.
public struct ReduceContext: Sendable, Equatable {
    /// The current time.
    public var now: Date
    /// Whether the session is on screen.
    public var isSessionVisible: Bool
    /// Whether Kovan is the active application.
    public var isAppActive: Bool
    /// Minimum turn length in seconds for a completion notification (`notify_on_completion_after_s`).
    public var completionNotificationThreshold: TimeInterval

    /// Creates a context; the threshold defaults to the 30 s of the notification policy.
    public init(
        now: Date,
        isSessionVisible: Bool,
        isAppActive: Bool,
        completionNotificationThreshold: TimeInterval = 30
    ) {
        self.now = now
        self.isSessionVisible = isSessionVisible
        self.isAppActive = isAppActive
        self.completionNotificationThreshold = completionNotificationThreshold
    }

    /// The column of the notification matrix this context selects; a background app wins over visibility.
    public var notificationContext: NotificationContext {
        if !isAppActive { return .appInBackground }
        return isSessionVisible ? .sessionVisible : .sessionHidden
    }
}
