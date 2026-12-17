import Foundation

/// When and how often a remote machine's tab connects again by itself (ADR-0035).
///
/// Only an `ssh` that ended with its own error status is tried again: it could not connect, or the
/// connection dropped. A session the user ended (`exit`, status 0) and a remote command's own status
/// are left alone.
public struct ReconnectPolicy: Sendable, Equatable {
    /// The exit status `ssh` uses for its own errors.
    public static let connectionFailureStatus: Int32 = 255

    /// The wait before each attempt in seconds; their number is the most attempts in a row.
    public var delays: [Int]
    /// How long a connection has to stay up for the attempts to count from one again.
    public var stableAfter: TimeInterval

    /// Creates a policy.
    public init(delays: [Int] = [2, 5, 15, 30, 60], stableAfter: TimeInterval = 30) {
        self.delays = delays
        self.stableAfter = stableAfter
    }

    /// The policy of the design: after 2, 5, 15, 30 and 60 seconds, five attempts in a row.
    public static let standard = ReconnectPolicy()

    /// The most attempts in a row.
    public var maxAttempts: Int { delays.count }

    /// Whether a process that ended with this status is a connection to try again.
    public func shouldReconnect(exitCode: Int32?) -> Bool {
        exitCode == Self.connectionFailureStatus
    }

    /// The wait before an attempt, or nil when the attempts are used up.
    /// - Parameter attempt: the attempt's number, the first one being 1.
    public func delay(beforeAttempt attempt: Int) -> Int? {
        guard attempt >= 1, attempt <= delays.count else { return nil }
        return delays[attempt - 1]
    }

    /// The attempts that still count after a connection ended: none when it had stayed up long enough.
    /// - Parameters:
    ///   - attempts: the attempts made in a row before this connection.
    ///   - uptime: how long the connection's process ran.
    public func attemptsCarried(_ attempts: Int, afterUptime uptime: TimeInterval) -> Int {
        uptime >= stableAfter ? 0 : attempts
    }
}
