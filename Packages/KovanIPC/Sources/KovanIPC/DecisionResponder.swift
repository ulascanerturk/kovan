import Dispatch
import os

/// Answers one decision request, once, on the connection that asked.
///
/// A client can only request a decision; the answer is written here after the user chose in the
/// UI. When nobody answers within the configured wait the responder sends `ask` by itself, which
/// hands the prompt back to the CLI. Using a responder after the wait expired, after it was already
/// used, or after the client disconnected does nothing.
public final class DecisionResponder: Sendable {
    private let resolved = OSAllocatedUnfairLock(initialState: false)
    private let connection: BridgeConnection
    private let stats: BridgeStats

    init(connection: BridgeConnection, stats: BridgeStats, timeout: DispatchTimeInterval) {
        self.connection = connection
        self.stats = stats
        // Fires once; a no-op when the responder was used before (it then only keeps `self` alive until then).
        connection.queue.asyncAfter(deadline: .now() + timeout) { [self] in
            _ = resolve(.ask(reason: "Kovan: decision timed out"), timedOut: true)
        }
    }

    /// Whether the responder can still deliver an answer.
    public var isPending: Bool { !resolved.withLock { $0 } && connection.isOpen }

    /// Sends `message` to the waiting hook.
    ///
    /// - Returns: `true` when this call claimed the responder and the connection was still open;
    ///   `false` when it was already used, expired or the client is gone.
    @discardableResult
    public func respond(_ message: DecisionMessage) -> Bool {
        resolve(message, timedOut: false)
    }

    private func resolve(_ message: DecisionMessage, timedOut: Bool) -> Bool {
        let claimed = resolved.withLock { flag -> Bool in
            defer { flag = true }
            return !flag
        }
        guard claimed else { return false }
        guard connection.isOpen, let line = try? message.encodedLine() else {
            stats.decisionUndeliverable()
            return false
        }
        let connection = connection
        let stats = stats
        connection.queue.async {
            if connection.writeAndClose(Array(line)) {
                stats.decisionSent(timedOut: timedOut)
            } else {
                stats.decisionUndeliverable()
            }
        }
        return true
    }
}
