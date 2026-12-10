import Foundation

/// Everything needed to start a child process on a new PTY.
///
/// Adapters produce a `SpawnSpec` for an agent CLI; the terminal layer executes it.
/// `environment` is the complete environment of the child and may carry secrets, so a
/// `SpawnSpec` is never logged or persisted.
public struct SpawnSpec: Sendable, Equatable {
    /// Absolute path of the executable.
    public var executable: String
    /// The name the child sees as `argv[0]`; nil uses `executable`. A login shell sets `-zsh`.
    public var argv0: String?
    /// Arguments after `argv[0]`.
    public var arguments: [String]
    /// The directory the child starts in.
    public var workingDirectory: URL
    /// The complete environment of the child.
    public var environment: [String: String]
    /// The grid size the PTY starts with.
    public var initialSize: TerminalSize

    /// Creates a spawn specification.
    public init(
        executable: String,
        argv0: String? = nil,
        arguments: [String] = [],
        workingDirectory: URL,
        environment: [String: String],
        initialSize: TerminalSize = .standard
    ) {
        self.executable = executable
        self.argv0 = argv0
        self.arguments = arguments
        self.workingDirectory = workingDirectory
        self.environment = environment
        self.initialSize = initialSize
    }
}

/// A point-in-time description of one process under a PTY, used to recognise agent CLIs.
///
/// `arguments` are read only to match an agent and are never stored.
public struct ProcessInfoSnapshot: Sendable, Equatable {
    /// Process identifier.
    public var pid: Int32
    /// Parent process identifier.
    public var parentPID: Int32
    /// The short process name (`comm`).
    public var name: String
    /// Absolute path of the executable, when it could be read.
    public var executablePath: String?
    /// The argument vector, when it could be read.
    public var arguments: [String]
    /// The working directory, when it could be read.
    public var workingDirectory: URL?

    /// Creates a process snapshot.
    public init(
        pid: Int32,
        parentPID: Int32,
        name: String,
        executablePath: String? = nil,
        arguments: [String] = [],
        workingDirectory: URL? = nil
    ) {
        self.pid = pid
        self.parentPID = parentPID
        self.name = name
        self.executablePath = executablePath
        self.arguments = arguments
        self.workingDirectory = workingDirectory
    }
}
