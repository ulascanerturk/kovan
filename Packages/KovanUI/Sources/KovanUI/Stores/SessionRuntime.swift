import Foundation
import KovanCore
import KovanTerminal
import Observation

/// The live, non-persisted side of one session: its metadata, state machine state, terminal engine
/// and child process (design: "Çalışma zamanı nesneleri"; lives in `KovanUI` by ADR-0009).
@MainActor
@Observable
public final class SessionRuntime: Identifiable {
    /// The session identifier.
    public nonisolated let id: SessionID
    /// Persisted metadata; `meta.status` mirrors `state.status`.
    public internal(set) var meta: SessionMeta
    /// State machine state.
    public internal(set) var state: SessionState
    /// The terminal emulator of this session.
    public let engine: any TerminalEngine
    /// The child process, once it has been started and until it has ended.
    public internal(set) var process: (any TerminalProcess)?
    /// The command running in the foreground of the terminal, when known. Nil while the shell itself is in the
    /// foreground. The arguments are always empty: they are read for agent recognition only and not kept.
    public internal(set) var foregroundProcess: ProcessInfoSnapshot?
    /// The machine the `ssh` command in the foreground is connected to; nil while no such command runs.
    /// Read from the command line before its arguments are dropped; in memory only, never stored or
    /// logged (ADR-0016).
    public internal(set) var remoteTarget: SSHTarget?
    /// The working directory the remote shell reported last (OSC 7 naming another machine, or the
    /// prompt title's `user@host: dir`); nil when it reported none since the connection began.
    public internal(set) var remoteDirectory: String?
    /// The user the remote shell runs as now, from its prompt title; changes with `su` / `sudo -i`
    /// (ADR-0016 "Kullanıcı geçişi"). Nil when no prompt title reported one.
    public internal(set) var remoteUser: String?
    /// Whether the remote shell reports its directory through OSC 7; the title's directory is then
    /// ignored, so the two never move the explorer back and forth at the same prompt.
    var remoteReportsDirectory = false
    /// What the last window title said as a prompt title, kept so a connection recognised a moment
    /// after its first prompt still gets it.
    @ObservationIgnored var lastPromptIdentity: RemotePromptIdentity?
    /// The explorer of the inspector for this session (in memory only).
    @ObservationIgnored public let explorer = ExplorerTree()
    /// The files the agent's tools wrote, as the hook events named them: standardized absolute paths, and
    /// those with symbolic links resolved. The changes pane attributes files by them (design §15.10).
    /// In memory only (§18.3): never stored or logged.
    public internal(set) var writtenFiles: Set<String> = []
    /// What the sidebar row shows beside the model: changes, ports, pull request (ADR-0024). In memory only.
    public internal(set) var context = SessionContext()
    /// The directory and branch ``context`` changes were read for.
    @ObservationIgnored var contextKey: ContextKey?
    /// The read of the changes under way or waiting for the tree to be quiet.
    @ObservationIgnored var contextTask: Task<Void, Never>?
    /// Whether a full-screen program (vim, less, htop) owns the alternate screen right now.
    public internal(set) var isAlternateScreenActive = false
    /// Whether the session is shown in the window right now.
    public internal(set) var isVisible = false
    /// What the agent reported about its last failed turn, for the inline failure line; nil when it
    /// reported nothing or the session has not failed. Set by `NotificationService` from the
    /// `showInlineFailure` effect.
    public internal(set) var failureMessage: String?
    /// Purpose classifier of the session.
    var classifier: PurposeClassifier
    /// True for a session loaded from the last launch whose process has not been started again yet.
    var awaitsRestore = false
    /// Until when the pending approval can be answered on Kovan's card: the hook that asked is still
    /// waiting. Nil when the decision is the CLI's own prompt's.
    public internal(set) var decisionDeadline: Date?
    /// From when a click on the card counts: a moment after the request appeared, so that a click aimed
    /// at what was there before cannot answer it.
    @ObservationIgnored var decisionArmedAt: Date?
    /// True while a process is being started for the session (the launcher or the host is working).
    public internal(set) var isStarting = false
    /// The reconnect of a remote machine's tab that waits its turn (ADR-0035); nil when none waits.
    public internal(set) var pendingReconnect: PendingReconnect?
    /// Whether the reconnect attempts of a remote machine's tab were used up without a connection.
    public internal(set) var reconnectGaveUp = false
    /// The reconnect attempts made in a row.
    @ObservationIgnored var reconnectAttempts = 0
    /// Waits for the next reconnect attempt.
    @ObservationIgnored var reconnectTask: Task<Void, Never>?
    /// True while a start is a reconnect attempt, so that it does not count as the user's own restart.
    @ObservationIgnored var isReconnecting = false
    /// Identifies the process the session currently runs, so the exit of any other one is ignored.
    @ObservationIgnored var processGeneration: UUID?
    /// When the current process started.
    @ObservationIgnored var processStartedAt: Date?
    /// Whether the store already consumes the engine's signal and size streams.
    @ObservationIgnored var observesEngine = false
    /// The grid size the terminal reported last.
    @ObservationIgnored var lastSize: TerminalSize?
    /// A model change waiting for the running turn to end (set by `SessionStore.switchModel`).
    var pendingModelSwitch: PendingModelSwitch?
    /// A prompt that waits for the running turn to end before it is typed (design §15.10). In memory only.
    public internal(set) var pendingPrompt: String?
    /// Tasks that consume the engine's streams; cancelled when the session closes.
    @ObservationIgnored var tasks: [Task<Void, Never>] = []
    /// When the running child's terminal wrote and when the user typed; nil without a child.
    @ObservationIgnored var activityMeter: ActivityMeter?
    /// Reads an agent session's status from that activity; nil for shell tabs and without a child.
    @ObservationIgnored var activityTask: Task<Void, Never>?
    /// Watches the foreground process of the running child; nil without a child.
    @ObservationIgnored var foregroundWatcher: (any ForegroundWatching)?

    init(meta: SessionMeta, engine: any TerminalEngine) {
        id = meta.id
        self.meta = meta
        state = SessionState(status: meta.status)
        self.engine = engine
        classifier = PurposeClassifier(agent: meta.agent, purpose: meta.purpose, source: meta.purposeSource)
    }

    /// The drawing surface of the session's terminal.
    public var surface: any TerminalSurface { engine.makeSurface() }

    /// The current status.
    public var status: SessionStatus { state.status }

    /// The directory the explorer shows: the remote shell's while an `ssh` command runs in the foreground
    /// (its home directory until it reports one), otherwise the terminal's working directory.
    public var explorerLocation: ExplorerLocation {
        if let remoteTarget { return .remote(remoteTarget, path: remoteDirectory) }
        return .local(path: meta.workingDirectory.path)
    }
}
