import Foundation

/// The Kovan side of the hook channel: a unix socket speaking JSON Lines, schema version 1.
///
/// For every line the bridge parses, checks the version, the session, the token (constant time)
/// and the peer process, then queues the event per session (bounded, see
/// ``EventBridgeConfiguration``). Consumers read ``events``; normalisation into domain events
/// happens outside this package. A bridge is one-shot: after ``stop()`` create a new one.
///
/// Socket I/O runs on a dedicated Dispatch queue with non-blocking descriptors, so slow or
/// hostile clients cannot stall others and no Swift concurrency thread is ever blocked.
public actor EventBridge {
    /// Validated events, per-session ordered; ends after ``stop()`` once drained. Single consumer.
    public nonisolated let events: AsyncStream<BridgeEvent>
    /// Verified control requests from the `kovan` CLI, in arrival order; ends after ``stop()``.
    /// Single consumer; every request must be answered through its responder.
    public nonisolated let controlRequests: AsyncStream<ControlEvent>
    /// The sessions this bridge accepts events from.
    public nonisolated let sessions: SessionRegistry
    /// The socket path.
    public nonisolated let socketPath: String

    private enum Lifecycle { case idle, running, stopped }

    private let server: SocketServer
    private let hub: EventHub
    private let controls: AsyncStream<ControlEvent>.Continuation
    private let stats = BridgeStats()
    private var lifecycle = Lifecycle.idle

    /// Creates a bridge for `socketURL`; nothing is bound until ``start()``.
    public init(
        socketURL: URL,
        sessions: SessionRegistry,
        configuration: EventBridgeConfiguration = EventBridgeConfiguration()
    ) {
        let hub = EventHub(
            limit: configuration.maxEventsPerSession,
            coalescable: configuration.coalescableEvents,
            stats: stats
        )
        self.hub = hub
        self.sessions = sessions
        self.socketPath = socketURL.path
        self.events = AsyncStream(unfolding: { await hub.next() })
        let (controlRequests, controls) = AsyncStream<ControlEvent>.makeStream()
        self.controlRequests = controlRequests
        self.controls = controls
        self.server = SocketServer(
            path: socketURL.path,
            configuration: configuration,
            sessions: sessions,
            hub: hub,
            controls: controls,
            stats: stats
        )
    }

    /// Binds the socket (mode 0600) and starts accepting.
    ///
    /// A stale socket file is removed only when nothing answers on it.
    /// - Throws: ``BridgeError``.
    public func start() throws(BridgeError) {
        switch lifecycle {
        case .running: throw .alreadyStarted
        case .stopped: throw .stopped
        case .idle: break
        }
        try server.start()
        lifecycle = .running
    }

    /// Closes the listener and all connections, removes the socket file and ends ``events``.
    public func stop() async {
        guard lifecycle != .stopped else { return }
        lifecycle = .stopped
        await server.stop()
        hub.finish()
        controls.finish()
    }

    /// A snapshot of the counters.
    public nonisolated var diagnostics: BridgeDiagnostics { stats.snapshot() }
}
