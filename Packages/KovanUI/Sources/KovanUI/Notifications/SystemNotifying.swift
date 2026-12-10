import Foundation
import KovanCore

/// A macOS notification the app asks the system to show.
///
/// Carries only what the session already displays: its title and, for an approval, the tool's name.
/// Prompt texts and tool inputs never reach a notification.
public struct SystemNotification: Sendable, Equatable {
    /// The session a click on the notification leads to.
    public var sessionID: SessionID
    /// The transition that raised it.
    public var kind: SystemNotificationKind
    /// Headline.
    public var title: String
    /// One line of detail.
    public var body: String

    /// Creates a notification.
    public init(sessionID: SessionID, kind: SystemNotificationKind, title: String, body: String) {
        self.sessionID = sessionID
        self.kind = kind
        self.title = title
        self.body = body
    }
}

/// What the notification service needs from the operating system. `App/` provides the concrete
/// implementation (ADR-0009); tests use a recorder.
@MainActor
public protocol SystemNotifying: AnyObject {
    /// Shows a notification, asking for permission first if that has not happened yet.
    func post(_ notification: SystemNotification)
    /// Sets the number on the Dock icon; 0 removes it.
    func setDockBadge(_ count: Int)
    /// Plays the short sound that goes with an approval request.
    func playAttentionSound()
    /// Called when the user clicks a notification, with the session it was raised for.
    var onActivate: (@MainActor (SessionID) -> Void)? { get set }
}
