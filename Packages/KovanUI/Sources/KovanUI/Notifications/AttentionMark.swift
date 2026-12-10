import KovanCore
import SwiftUI

/// What a session wants the user to notice, as shown on its sidebar row, its tab and — the strongest
/// mark of the group wins — on the header of a collapsed group.
///
/// Derived from the session's state machine state, so the sidebar, the tab strip and the group header
/// can never disagree. Declared in ascending priority: approval beats input beats failure beats an
/// unread completion.
public enum AttentionMark: Int, Comparable, Sendable {
    /// A turn completed while the session was out of sight.
    case unreadCompletion
    /// The last turn failed.
    case failed
    /// The agent waits for a reply.
    case awaitingInput
    /// A tool call waits for approval.
    case awaitingApproval

    /// The mark of a session in `state`; nil when nothing needs attention or the user is looking at it.
    public init?(state: SessionState, isVisible: Bool) {
        guard !isVisible else { return nil }
        switch state.status {
        case .awaitingApproval: self = .awaitingApproval
        case .awaitingInput: self = .awaitingInput
        case .failed: self = .failed
        default:
            guard state.hasUnreadCompletion else { return nil }
            self = .unreadCompletion
        }
    }

    /// The mark of a session.
    @MainActor
    public init?(_ session: SessionRuntime) {
        self.init(state: session.state, isVisible: session.isVisible)
    }

    /// Orders marks by how urgently they need the user.
    public static func < (lhs: AttentionMark, rhs: AttentionMark) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// The status shape of the mark: hexagon, diamond or ring, so it reads without its colour.
    var shape: StatusShape {
        switch self {
        case .awaitingApproval, .awaitingInput: .waiting
        case .failed: .failed
        case .unreadCompletion: .done
        }
    }

    /// The colour of the mark's shape.
    var color: Color { shape.color }

    /// String Catalog key of the mark's description (VoiceOver, tooltips).
    var labelKey: String {
        switch self {
        case .awaitingApproval: "attention.approval"
        case .awaitingInput: "attention.input"
        case .failed: "attention.failed"
        case .unreadCompletion: "attention.unread"
        }
    }
}

/// The strongest mark among the sessions of a group, and how many of them wait for approval.
///
/// Unlike a row's mark it ignores visibility: a group header keeps telling that something inside
/// waits, whether the group is collapsed or the session is the one on screen.
struct GroupAttention: Equatable {
    /// The strongest mark, if any session has one.
    var mark: AttentionMark?
    /// Sessions that wait for an approval.
    var approvalCount = 0

    /// Summarises the sessions of one group.
    @MainActor
    init(_ sessions: [SessionRuntime]) {
        for session in sessions {
            guard let found = AttentionMark(state: session.state, isVisible: false) else { continue }
            mark = max(mark ?? found, found)
            if found == .awaitingApproval { approvalCount += 1 }
        }
    }
}
