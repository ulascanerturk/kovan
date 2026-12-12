import Foundation

/// Which attention badge the sidebar row shows.
public enum SidebarBadge: Sendable, Equatable {
    /// An approval waits (honey-yellow).
    case awaitingApproval
    /// A reply is awaited (honey-yellow).
    case awaitingInput
    /// The last turn failed (red-coral).
    case failed
}

/// The kind of macOS notification to post.
public enum SystemNotificationKind: Sendable, Equatable {
    /// An approval waits.
    case approvalRequested
    /// A reply is awaited.
    case inputRequested
    /// A long turn completed.
    case completed
    /// A turn failed.
    case failed
    /// A process of the session asked for it with `kovan notify` (design §11.5); never raised by `reduce`.
    case script
}

/// What the store must do as a result of a transition: the cells of the notification policy matrix.
///
/// `reduce` only describes the effects; the store applies them. Effects that "clear" are idempotent,
/// so the store may receive them for a state it never raised.
public enum SideEffect: Sendable, Equatable {
    /// Show the approval card (session visible).
    case showApprovalCard(ApprovalRequest)
    /// Remove the approval card.
    case dismissApprovalCard
    /// Raise the sidebar badge (session not visible).
    case setSidebarBadge(SidebarBadge)
    /// Remove the sidebar badge.
    case clearSidebarBadge
    /// Play the approval sound; the store applies the user's setting.
    case playApprovalSound
    /// Post a macOS notification (app in background).
    case postSystemNotification(SystemNotificationKind)
    /// Raise or lower this session's contribution to the Dock badge (approvals while in background).
    case setDockBadge(raised: Bool)
    /// Set or clear the "unread" dot (`hasUnreadCompletion`).
    case setUnreadMark(Bool)
    /// Show the failure inline in the terminal view (session visible).
    case showInlineFailure(message: String?)
}
