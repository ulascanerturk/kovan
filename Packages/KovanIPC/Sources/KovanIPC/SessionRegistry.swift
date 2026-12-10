import KovanCore
import os

/// Result of checking a session and token against the registry.
public enum SessionAuthentication: Sendable, Equatable {
    /// Session registered and token matches.
    case accepted
    /// No such session.
    case unknownSession
    /// The session exists but the token differs.
    case badToken
}

/// The sessions the bridge accepts events from, each with its random token.
///
/// Thread-safe; the app registers a session when it spawns the PTY and unregisters it when the
/// session ends. Tokens are only ever compared, never returned or logged.
public final class SessionRegistry: Sendable {
    private let tokens = OSAllocatedUnfairLock<[SessionID: [UInt8]]>(initialState: [:])

    /// Creates an empty registry.
    public init() {}

    /// Registers (or replaces) a session and its token.
    public func register(session: SessionID, token: String) {
        tokens.withLock { $0[session] = Array(token.utf8) }
    }

    /// Removes a session; later events for it are rejected.
    public func unregister(_ session: SessionID) {
        tokens.withLock { _ = $0.removeValue(forKey: session) }
    }

    /// Whether the session is registered.
    public func isRegistered(_ session: SessionID) -> Bool {
        tokens.withLock { $0[session] != nil }
    }

    /// The number of registered sessions.
    public var count: Int { tokens.withLock { $0.count } }

    /// Checks a claimed session and token; the token comparison takes the same time for equal-length
    /// inputs wherever they differ.
    public func authenticate(session: SessionID, token: String) -> SessionAuthentication {
        guard let expected = tokens.withLock({ $0[session] }) else { return .unknownSession }
        return Self.constantTimeEqual(expected, Array(token.utf8)) ? .accepted : .badToken
    }

    /// Compares two byte strings without exiting early on the first difference.
    static func constantTimeEqual(_ lhs: [UInt8], _ rhs: [UInt8]) -> Bool {
        var difference = UInt8(truncatingIfNeeded: lhs.count ^ rhs.count)
        difference |= UInt8(truncatingIfNeeded: (lhs.count ^ rhs.count) >> 8)
        for index in 0..<max(lhs.count, rhs.count) {
            let left = index < lhs.count ? lhs[index] : 0
            let right = index < rhs.count ? rhs[index] : 0
            difference |= left ^ right
        }
        return difference == 0
    }
}
