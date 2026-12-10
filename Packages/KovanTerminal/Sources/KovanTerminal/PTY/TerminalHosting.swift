import KovanCore

/// A running child process on a terminal, as the UI layer sees it.
///
/// The UI depends on this protocol, never on the concrete PTY types (ADR-0009).
public protocol TerminalProcess: AnyObject, Sendable {
    /// Process identifier of the child.
    var processID: Int32 { get }
    /// The exit of the child, once it has ended.
    var exit: PTYExit? { get }
    /// Queues input bytes for the child.
    func write(_ bytes: [UInt8])
    /// Tells the child the new grid size.
    func resize(_ size: TerminalSize)

    /// The process in the foreground of the terminal, looked up now.
    ///
    /// Nil when the shell (the root process) itself is in the foreground, when the child has ended and
    /// when the process cannot be determined. Arguments in the snapshot are for agent recognition only
    /// and must not be stored or logged by the caller.
    func foregroundProcess() -> ProcessInfoSnapshot?

    /// Whether the root process currently has child processes (a command is running in the shell).
    var hasRunningChildren: Bool { get }

    /// Starts watching the foreground process; see ``ForegroundWatching``. The watcher does nothing until
    /// it is told about activity. The caller stops it when the process ends.
    func watchForeground(mode: ForegroundWatchMode) -> any ForegroundWatching
}

/// Starts and ends terminal child processes.
public protocol TerminalHosting: Sendable {
    /// Starts a child on a new terminal.
    /// - Parameters:
    ///   - spec: what to run and with which environment.
    ///   - onOutput: called off the main thread with each batch of output.
    ///   - onExit: called once, off the main thread, after the last batch.
    func start(
        _ spec: SpawnSpec,
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (PTYExit) -> Void
    ) async throws -> any TerminalProcess

    /// Ends a child and returns once it is gone.
    func stop(_ process: any TerminalProcess, grace: Duration) async
}

extension PTYHandle: TerminalProcess {
    /// The foreground process below the shell; nil while the shell itself is in the foreground.
    public func foregroundProcess() -> ProcessInfoSnapshot? {
        ProcessInspector.foregroundBelowRoot(of: self)
    }

    /// Whether the shell has child processes.
    public var hasRunningChildren: Bool {
        exit == nil && ProcessInspector.hasChildren(of: processID)
    }

    /// Creates an event-driven watcher that reports nil while the shell is in the foreground.
    public func watchForeground(mode: ForegroundWatchMode) -> any ForegroundWatching {
        ForegroundProcessWatcher(
            mode: mode,
            intervals: .standard,
            lookup: { [self] in ProcessInspector.foregroundBelowRoot(of: self) },
            isAlive: { [self] in exit == nil }
        )
    }
}

extension PTYHost: TerminalHosting {
    /// Starts a child on a new PTY.
    public func start(
        _ spec: SpawnSpec,
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (PTYExit) -> Void
    ) async throws -> any TerminalProcess {
        try spawn(spec, onOutput: onOutput, onExit: onExit)
    }

    /// Ends a child started by this host.
    public func stop(_ process: any TerminalProcess, grace: Duration) async {
        guard let handle = process as? PTYHandle else { return }
        await terminate(handle, grace: grace)
    }
}
