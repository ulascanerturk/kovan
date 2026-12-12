import Darwin
import Dispatch
import KovanCore

/// Decides whether the process that connected belongs to the session it claims.
///
/// The process tree lives in another package, so the app injects the check. The first argument is
/// the peer PID read with `getsockopt(LOCAL_PEERPID)` (`-1` when the kernel could not tell).
public typealias PeerValidator = @Sendable (_ peer: pid_t, _ session: SessionID) -> Bool

/// Tunables of an ``EventBridge``.
public struct EventBridgeConfiguration: Sendable {
    /// Events buffered per session before the overflow rule applies.
    public var maxEventsPerSession = 256
    /// CLI event names that may be dropped first on overflow (the app passes the tool-finished names).
    public var coalescableEvents: Set<String> = []
    /// How long a decision request waits for the user before the bridge answers `ask`.
    public var decisionTimeout: Duration = .seconds(30)
    /// How long a client may take to send its request line (also bounds connections that stay silent).
    public var lineTimeout: Duration = .seconds(5)
    /// Open connections beyond this number are refused.
    public var maxConnections = 128
    /// The process-tree check; the default accepts every peer.
    public var peerValidator: PeerValidator = { _, _ in true }
    /// The process-tree check of control requests (design §11.5). It is only asked about a peer the
    /// kernel named; the default refuses every one, so control needs the app to say how to check.
    public var controlPeerValidator: PeerValidator = { _, _ in false }
    /// How long a control request waits for the app before the bridge answers `timeout`.
    public var controlTimeout: Duration = .seconds(10)

    /// Creates the default configuration.
    public init() {}

    func dispatchInterval(_ duration: Duration) -> DispatchTimeInterval {
        let parts = duration.components
        let nanos = parts.seconds * 1_000_000_000 + parts.attoseconds / 1_000_000_000
        return .nanoseconds(Int(clamping: nanos))
    }
}

/// A validated event delivered by the bridge.
///
/// Normalisation into domain events happens outside this package.
public struct BridgeEvent: Sendable {
    /// The session the event belongs to.
    public let session: SessionID
    /// The event as the CLI delivered it.
    public let raw: RawHookEvent
    /// The kernel-reported PID of the connecting process (`-1` when unknown).
    public let peerPID: pid_t
    /// Present when the hook waits for a decision; use it to answer once.
    public let responder: DecisionResponder?

    /// Creates an event.
    public init(session: SessionID, raw: RawHookEvent, peerPID: pid_t, responder: DecisionResponder? = nil) {
        self.session = session
        self.raw = raw
        self.peerPID = peerPID
        self.responder = responder
    }
}

/// Errors of starting a bridge.
public enum BridgeError: Error, Equatable, Sendable {
    /// The socket path does not fit `sockaddr_un.sun_path`.
    case socketPathTooLong(length: Int, limit: Int)
    /// Another process answers on the socket path.
    case addressInUse
    /// The path exists and is not a socket; it is left alone.
    case pathNotSocket
    /// A system call failed.
    case system(operation: String, errno: Int32)
    /// `start()` was called twice.
    case alreadyStarted
    /// The bridge was stopped; create a new one.
    case stopped
}
