import Dispatch
import Foundation
import KovanCore
import os

/// Answers one control request, once, on the connection that asked.
///
/// When the app does not answer within the configured wait the responder sends `timeout` by itself.
/// Using it after it was used, after the wait expired or after the client left does nothing.
public final class ControlResponder: Sendable {
    private let resolved = OSAllocatedUnfairLock(initialState: false)
    private let connection: BridgeConnection
    private let stats: BridgeStats

    init(connection: BridgeConnection, stats: BridgeStats, timeout: DispatchTimeInterval) {
        self.connection = connection
        self.stats = stats
        connection.queue.asyncAfter(deadline: .now() + timeout) { [self] in
            if resolve(.failed(.timeout, message: "Kovan did not answer in time")) { stats.controlTimedOut() }
        }
    }

    /// Whether the responder can still deliver an answer.
    public var isPending: Bool { !resolved.withLock { $0 } && connection.isOpen }

    /// Sends the outcome to the waiting CLI.
    ///
    /// - Returns: `true` when this call claimed the responder and the connection was still open.
    @discardableResult
    public func respond(_ outcome: ControlOutcome) -> Bool {
        resolve(outcome)
    }

    private func resolve(_ outcome: ControlOutcome) -> Bool {
        let claimed = resolved.withLock { flag -> Bool in
            defer { flag = true }
            return !flag
        }
        guard claimed, connection.isOpen else { return false }
        let line = Array(ControlResult.encodedLine(outcome))
        let connection = connection
        connection.queue.async { _ = connection.writeAndClose(line) }
        return true
    }
}

/// A verified control request delivered by the bridge.
public struct ControlEvent: Sendable {
    /// The session the caller runs in; every command acts for it.
    public let session: SessionID
    /// What the caller asks for.
    public let command: ControlCommand
    /// The kernel-reported PID of the caller.
    public let peerPID: pid_t
    /// Answers the caller once.
    public let responder: ControlResponder
}
