import Foundation
import KovanAgents
import KovanCore
import KovanTerminal

/// What the session store needs from the layers below. `App/` builds the concrete values (ADR-0009).
public struct SessionDependencies: Sendable {
    /// Starts and ends terminal child processes.
    public var host: any TerminalHosting
    /// Creates a terminal engine for a new session.
    public var makeEngine: @MainActor @Sendable () -> any TerminalEngine
    /// Builds the specification of a plain login shell for a session and a working directory.
    public var shellSpec: @Sendable (SessionID, URL) -> SpawnSpec
    /// Builds the specification of an agent CLI for a launch request (adapter, hooks link, secrets).
    public var agentSpec: @Sendable (AgentLaunchRequest) async throws -> SpawnSpec
    /// Told when a session's process has started, with its process identifier.
    public var processStarted: @Sendable (SessionID, Int32) -> Void
    /// Told when a session's process has ended or the session was closed.
    public var sessionEnded: @Sendable (SessionID) -> Void
    /// Sends the user's answer to the approval request a session's hook is waiting on. False when
    /// nothing waits any more (the hook gave up and the CLI shows its own prompt).
    public var sendDecision: @Sendable (SessionID, ApprovalDecision) -> Bool
    /// Told when a session's pending approval will not be answered from the card after all (the
    /// request was settled elsewhere, or the offer ran out), so the waiting hook can be let go.
    public var releaseDecision: @Sendable (SessionID) -> Void
    /// The keys that give a decision at an agent CLI's own approval prompt, or nil when it has none;
    /// the app answers from the adapter. Used by the assistant's autopilot only (ADR-0027).
    public var approvalKeystrokes: @Sendable (AgentKind, ApprovalDecision) -> [UInt8]?
    /// Fonts and colours of every terminal surface.
    public var appearance: TerminalAppearance
    /// The clock; replaced in tests.
    public var now: @Sendable () -> Date
    /// Whether the app is frontmost; decides the notification column.
    public var isAppActive: @MainActor @Sendable () -> Bool
    /// How an agent's running session can change its model; the app answers from the adapter.
    public var modelSwitchStrategy: @Sendable (AgentKind, ModelRef) -> ModelSwitchStrategy
    /// The git branch of a working directory, or nil outside a repository; called off the main actor.
    public var gitBranch: @Sendable (URL) -> String?
    /// Builds the specification of the user's `ssh` for a remote machine profile (ADR-0035).
    public var remoteSpec: @Sendable (SessionID, RemoteHost) -> SpawnSpec
    /// Waits before a reconnect attempt; replaced in tests.
    public var reconnectSleep: @Sendable (Duration) async -> Void

    /// Creates the dependencies.
    public init(
        host: any TerminalHosting,
        makeEngine: @escaping @MainActor @Sendable () -> any TerminalEngine,
        shellSpec: @escaping @Sendable (SessionID, URL) -> SpawnSpec,
        agentSpec: @escaping @Sendable (AgentLaunchRequest) async throws -> SpawnSpec = { _ in
            throw SessionError.agentsUnavailable
        },
        processStarted: @escaping @Sendable (SessionID, Int32) -> Void = { _, _ in },
        sessionEnded: @escaping @Sendable (SessionID) -> Void = { _ in },
        sendDecision: @escaping @Sendable (SessionID, ApprovalDecision) -> Bool = { _, _ in false },
        releaseDecision: @escaping @Sendable (SessionID) -> Void = { _ in },
        approvalKeystrokes: @escaping @Sendable (AgentKind, ApprovalDecision) -> [UInt8]? = { _, _ in nil },
        appearance: TerminalAppearance,
        now: @escaping @Sendable () -> Date = { Date() },
        isAppActive: @escaping @MainActor @Sendable () -> Bool = { true },
        modelSwitchStrategy: @escaping @Sendable (AgentKind, ModelRef) -> ModelSwitchStrategy = { _, _ in
            .unsupported
        },
        gitBranch: @escaping @Sendable (URL) -> String? = { _ in nil },
        remoteSpec: @escaping @Sendable (SessionID, RemoteHost) -> SpawnSpec = { _, host in
            SpawnSpec(
                executable: "/usr/bin/ssh", arguments: host.sshArguments(),
                workingDirectory: FileManager.default.homeDirectoryForCurrentUser, environment: [:])
        },
        reconnectSleep: @escaping @Sendable (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    ) {
        self.host = host
        self.makeEngine = makeEngine
        self.shellSpec = shellSpec
        self.agentSpec = agentSpec
        self.processStarted = processStarted
        self.sessionEnded = sessionEnded
        self.sendDecision = sendDecision
        self.releaseDecision = releaseDecision
        self.approvalKeystrokes = approvalKeystrokes
        self.appearance = appearance
        self.now = now
        self.isAppActive = isAppActive
        self.modelSwitchStrategy = modelSwitchStrategy
        self.gitBranch = gitBranch
        self.remoteSpec = remoteSpec
        self.reconnectSleep = reconnectSleep
    }
}
