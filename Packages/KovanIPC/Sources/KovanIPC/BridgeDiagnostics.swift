import os

/// Why the bridge refused a message or connection. Only counted, never logged with content.
public enum RejectionReason: String, Sendable, CaseIterable, Hashable {
    /// Not parseable, missing fields, or the connection ended mid-line.
    case malformed
    /// A line longer than the limit.
    case oversizedLine
    /// `v` is not the supported schema version.
    case unsupportedVersion
    /// `type` is not `hook_event`.
    case unsupportedType
    /// The session is not registered.
    case unknownSession
    /// The token does not match.
    case badToken
    /// The peer process is not in the session's process tree.
    case foreignPeer
    /// The client did not finish a line in time.
    case timedOut
    /// Too many open connections.
    case connectionLimit
    /// A control request whose caller the kernel could not name (design §11.5).
    case unknownPeer
}

/// A snapshot of the bridge counters.
public struct BridgeDiagnostics: Sendable, Equatable {
    /// Events delivered to the queue.
    public var accepted = 0
    /// Rejections by reason.
    public var rejected: [RejectionReason: Int] = [:]
    /// Events dropped because a session queue overflowed.
    public var droppedByOverflow = 0
    /// Of those, drops that had to take an event outside the coalescable set.
    public var droppedNonCoalescable = 0
    /// Decisions written to a waiting connection.
    public var decisionsSent = 0
    /// Decisions that were the automatic `ask` after the wait expired.
    public var decisionsTimedOut = 0
    /// Decisions that could not be delivered (connection gone).
    public var decisionsUndeliverable = 0
    /// Control requests handed to the app.
    public var controlAccepted = 0
    /// Control requests the bridge answered with `timeout` because the app did not.
    public var controlTimedOut = 0

    /// The number of rejections across all reasons.
    public var rejectedTotal: Int { rejected.values.reduce(0, +) }

    /// Creates an all-zero snapshot.
    public init() {}
}

/// Lock-protected counters shared by the server, the queues and the responders.
final class BridgeStats: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: BridgeDiagnostics())

    func snapshot() -> BridgeDiagnostics { state.withLock { $0 } }
    func accepted() { state.withLock { $0.accepted += 1 } }
    func rejected(_ reason: RejectionReason) { state.withLock { $0.rejected[reason, default: 0] += 1 } }
    func decisionUndeliverable() { state.withLock { $0.decisionsUndeliverable += 1 } }
    func controlAccepted() { state.withLock { $0.controlAccepted += 1 } }
    func controlTimedOut() { state.withLock { $0.controlTimedOut += 1 } }

    func dropped(coalescable: Bool) {
        state.withLock {
            $0.droppedByOverflow += 1
            if !coalescable { $0.droppedNonCoalescable += 1 }
        }
    }

    func decisionSent(timedOut: Bool) {
        state.withLock {
            $0.decisionsSent += 1
            if timedOut { $0.decisionsTimedOut += 1 }
        }
    }
}
