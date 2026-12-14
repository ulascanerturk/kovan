import Foundation
import KovanAgents
import KovanCore
import KovanTerminal
import Observation
import os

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
        gitBranch: @escaping @Sendable (URL) -> String? = { _ in nil }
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
    }
}

/// What the launcher needs to start an agent CLI for a session.
public struct AgentLaunchRequest: Sendable, Equatable {
    /// The session the process belongs to; hook events carry this identifier.
    public var sessionID: SessionID
    /// The account profile to run under.
    public var profile: AccountProfile
    /// The model to start with, or nil for the CLI's default.
    public var model: ModelRef?
    /// The CLI's own session to resume, when known.
    public var resume: String?
    /// Where the agent starts.
    public var workingDirectory: URL

    /// Creates a request.
    public init(sessionID: SessionID, profile: AccountProfile, model: ModelRef?, resume: String?, workingDirectory: URL)
    {
        self.sessionID = sessionID
        self.profile = profile
        self.model = model
        self.resume = resume
        self.workingDirectory = workingDirectory
    }
}

/// The sessions of the window: opening, focusing and closing them, and applying terminal signals
/// and process exits through the session state machine.
@MainActor
@Observable
public final class SessionStore {
    /// Every open session by identifier.
    public private(set) var sessions: [SessionID: SessionRuntime] = [:]
    /// The session shown in the content area.
    public private(set) var activeSessionID: SessionID?
    /// Receives the side effects of state transitions (notifications, badges); set by the app.
    @ObservationIgnored public var onSideEffects: (@MainActor (SessionID, [SideEffect]) -> Void)?

    /// Called when the active session changes.
    @ObservationIgnored var onActiveSessionChanged: (@MainActor (SessionID?) -> Void)?
    /// Called after a session was closed or moved to another position or group.
    @ObservationIgnored var onMembershipChanged: (@MainActor () -> Void)?
    /// Asked when the active session of a group closed, before the store chooses the tab that comes to
    /// the front: true when someone else — the pane beside it (design §15.4) — took the focus.
    @ObservationIgnored var focusSuccessor: (@MainActor (GroupID) -> Bool)?
    /// Called when a link was clicked in a session's terminal (design §15.12).
    @ObservationIgnored var onLinkActivated: (@MainActor (SessionID, URL) -> Void)?
    /// Called when a session's working tree may have changed: a tool ran, a turn or a shell command ended.
    @ObservationIgnored var onWorkingTreeMayHaveChanged: (@MainActor (SessionID) -> Void)?
    /// Called when a tab was opened (not when one was restored).
    @ObservationIgnored var onSessionAdded: (@MainActor (SessionID) -> Void)?
    /// Called when a prompt was typed into a session's agent.
    @ObservationIgnored var onPromptDelivered: (@MainActor (SessionID) -> Void)?
    /// Called when a prompt that waited was given up: the process ended or the agent left the tab.
    @ObservationIgnored var onPromptDropped: (@MainActor (SessionID) -> Void)?
    /// Called after an input moved a session to another status or to another approval request, with the
    /// state before and after. The assistant's autopilot wakes on these (ADR-0027).
    @ObservationIgnored var onStateChanged: (@MainActor (SessionID, SessionState, SessionState) -> Void)?
    /// The most written files remembered per session.
    static let writtenFilesLimit = 2000
    /// Sessions on screen beside the tab in front — the two tabs of a split (design §15.4): they stay
    /// visible and drawing when the other pane takes the focus. Set through ``setShownBeside(_:)``.
    public internal(set) var shownBeside: Set<SessionID> = []
    /// Called when an agent reports its account's usage limits.
    @ObservationIgnored var onAccountUsage: (@MainActor (AccountID, AccountUsage) -> Void)?
    /// Resolves the display name of a model from the catalog; set by the app.
    @ObservationIgnored public var modelNames: (@MainActor (ModelRef) -> String?)?

    /// Finds an account profile by identifier; set by the app model, used to open a tab like an existing one.
    @ObservationIgnored var accountProfile: (@MainActor (AccountID) -> AccountProfile?)?

    @ObservationIgnored let dependencies: SessionDependencies
    @ObservationIgnored var repository: (any SessionRepository)?
    @ObservationIgnored var writer: PersistenceWriter?

    /// Creates a store.
    public init(dependencies: SessionDependencies) {
        self.dependencies = dependencies
    }

    // MARK: Reading

    /// The active session.
    public var activeSession: SessionRuntime? {
        activeSessionID.flatMap { sessions[$0] }
    }

    /// Sessions of a group in tab order.
    public func sessions(in group: GroupID) -> [SessionRuntime] {
        sessions.values
            .filter { $0.meta.groupID == group }
            .sorted { ($0.meta.sortIndex, $0.meta.createdAt) < ($1.meta.sortIndex, $1.meta.createdAt) }
    }

    /// Number of sessions with a running agent or command.
    public var runningCount: Int {
        sessions.values.count { $0.status == .running }
    }

    /// Number of sessions waiting for an approval or for input.
    public var waitingCount: Int {
        sessions.values.count { $0.status == .awaitingApproval || $0.status == .awaitingInput }
    }

    // MARK: Intents

    /// Opens a plain shell tab in a group and, unless told not to, focuses it.
    @discardableResult
    public func openShell(in group: GroupID, cwd: URL, focusing: Bool = true) async throws -> SessionID {
        let id = SessionID(raw: UUID())
        let spec = dependencies.shellSpec(id, cwd)
        let now = dependencies.now()
        let meta = SessionMeta(
            id: id,
            groupID: group,
            title: URL(fileURLWithPath: spec.executable).lastPathComponent,
            workingDirectory: cwd,
            agent: .none,
            purpose: .shell,
            status: .starting,
            sortIndex: (sessions(in: group).map(\.meta.sortIndex).max() ?? -1) + 1,
            createdAt: now,
            lastActivityAt: now
        )
        let runtime = makeRuntime(meta)
        onSessionAdded?(meta.id)
        persist(runtime)
        if focusing { focus(meta.id) }
        runtime.isStarting = true
        defer { runtime.isStarting = false }
        do {
            try await start(runtime, spec)
        } catch {
            // The tab stays, ended, so it can be started again instead of sitting in "starting".
            if sessions[id] === runtime { reduce(runtime, .processExited(exitCode: nil)) }
            throw error
        }
        return meta.id
    }

    /// Opens an agent tab for an account profile and, unless told not to, focuses it.
    @discardableResult
    public func openAgent(
        profile: AccountProfile, model: ModelRef?, in group: GroupID, cwd: URL, focusing: Bool = true
    ) async throws -> SessionID {
        let now = dependencies.now()
        let meta = SessionMeta(
            id: SessionID(raw: UUID()),
            groupID: group,
            title: cwd.lastPathComponent.isEmpty ? profile.displayName : cwd.lastPathComponent,
            workingDirectory: cwd,
            agent: profile.agent,
            accountID: profile.id,
            modelID: model?.id,
            modelDisplayName: model?.displayName,
            purpose: PurposeClassifier.initialPurpose(for: profile.agent),
            status: .starting,
            sortIndex: (sessions(in: group).map(\.meta.sortIndex).max() ?? -1) + 1,
            createdAt: now,
            lastActivityAt: now
        )
        let runtime = makeRuntime(meta)
        onSessionAdded?(meta.id)
        persist(runtime)
        if focusing { focus(meta.id) }
        let request = AgentLaunchRequest(
            sessionID: meta.id, profile: profile, model: model, resume: nil, workingDirectory: cwd)
        runtime.isStarting = true
        defer { runtime.isStarting = false }
        do {
            let spec = try await dependencies.agentSpec(request)
            // Building the specification can take long (a Keychain prompt); the tab may be gone.
            guard sessions[meta.id] === runtime else {
                dependencies.sessionEnded(meta.id)
                return meta.id
            }
            try await start(runtime, spec)
        } catch {
            // The tab stays, exited, so the user sees what failed instead of a tab that vanished —
            // unless the user closed it meanwhile: a closed tab is not written back.
            if sessions[meta.id] === runtime { reduce(runtime, .processExited(exitCode: nil)) }
            throw error
        }
        return meta.id
    }

    /// Connects the store to its repository and recreates the sessions of the last launch.
    ///
    /// A restored session is `exited`: its process is gone (ADR-0013). A plain shell starts again when
    /// the session is first shown.
    func attach(_ repository: any SessionRepository, writer: PersistenceWriter, restoring metas: [SessionMeta]) {
        self.repository = repository
        self.writer = writer
        for var meta in metas {
            meta.status = .exited
            // A shell tab that hosted a hand-started agent comes back as the shell it is.
            if meta.accountID == nil, meta.agent != .none { Self.detachAgent(from: &meta) }
            let runtime = makeRuntime(meta)
            runtime.state = .restored(hasUnreadCompletion: meta.hasUnreadCompletion)
            runtime.awaitsRestore = true
        }
    }

    /// Ends every child process and writes pending changes, keeping the sessions for the next launch.
    public func shutdown() async {
        for runtime in sessions.values {
            for task in runtime.tasks { task.cancel() }
            stopWatchingAgentActivity(runtime)
            if let process = runtime.process, process.exit == nil {
                await dependencies.host.stop(process, grace: .seconds(2))
            }
        }
        await writer?.drain()
        try? await repository?.flush()
    }

    /// Shows a session in the content area and marks it as viewed.
    public func focus(_ id: SessionID) {
        guard let runtime = sessions[id] else { return }
        // The session in the other pane of a split stays on screen.
        if let previous = activeSession, previous.id != id, !shownBeside.contains(previous.id) {
            hide(previous)
        }
        activeSessionID = id
        onActiveSessionChanged?(id)
        show(runtime)
    }

    /// Closes a session: ends its process and removes it.
    public func close(_ id: SessionID) async {
        guard let runtime = sessions[id] else { return }
        for task in runtime.tasks { task.cancel() }
        stopWatchingAgentActivity(runtime)
        if let process = runtime.process, process.exit == nil {
            await dependencies.host.stop(process, grace: .seconds(2))
        }
        let siblings = sessions(in: runtime.meta.groupID).filter { $0.id != id }
        sessions[id] = nil
        dependencies.sessionEnded(id)
        if let repository {
            writer?.write { try await repository.delete(id) }
        }
        if activeSessionID == id {
            activeSessionID = nil
            onActiveSessionChanged?(nil)
            if focusSuccessor?(runtime.meta.groupID) == true {
                // A pane beside the closed one has the focus.
            } else if let next = siblings.last
                ?? sessions.values.max(by: { $0.meta.lastActivityAt < $1.meta.lastActivityAt })
            {
                focus(next.id)
            }
        }
        onMembershipChanged?()
    }

    /// Closes every session, for example before the app quits.
    public func closeAll() async {
        for id in Array(sessions.keys) {
            await close(id)
        }
    }

    /// Sets the purpose by hand, or returns to automatic classification with nil.
    public func setPurpose(_ id: SessionID, _ purpose: Purpose?) {
        guard let runtime = sessions[id] else { return }
        if let purpose {
            runtime.classifier.choose(purpose)
        } else {
            runtime.classifier.returnToAutomatic()
        }
        runtime.meta.purpose = runtime.classifier.current
        runtime.meta.purposeSource = runtime.classifier.source
        persist(runtime)
    }

    /// Renames a session; the title then no longer follows the terminal's title.
    public func rename(_ id: SessionID, to title: String) {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let runtime = sessions[id], !trimmed.isEmpty else { return }
        runtime.meta.title = trimmed
        runtime.meta.titleIsUserSet = true
        persist(runtime)
    }

    func persist(_ runtime: SessionRuntime) {
        guard let repository else { return }
        let meta = runtime.meta
        writer?.write { try await repository.upsert(meta) }
    }

    /// Creates the runtime of a session with a themed terminal surface and registers it.
    func makeRuntime(_ meta: SessionMeta) -> SessionRuntime {
        let runtime = SessionRuntime(meta: meta, engine: dependencies.makeEngine())
        runtime.surface.apply(dependencies.appearance)
        runtime.surface.isRenderingPaused = true
        sessions[meta.id] = runtime
        refreshGitBranch(runtime)
        return runtime
    }

    // MARK: Process and signals

    func start(_ runtime: SessionRuntime, _ spec: SpawnSpec) async throws {
        let id = runtime.id
        let engine = runtime.engine
        let sawOutput = OSAllocatedUnfairLock(initialState: false)
        let activity = ActivityRelay()
        let meter = ActivityMeter()
        let now = dependencies.now
        let generation = UUID()
        let process = try await dependencies.host.start(
            spec,
            onOutput: { [weak self] bytes in
                engine.feed(bytes)
                activity.ping()
                meter.noteOutput(at: now())
                if sawOutput.withLock({ seen in
                    defer { seen = true }
                    return !seen
                }) {
                    Task { @MainActor in self?.firstOutput(id) }
                }
            },
            onExit: { [weak self] exit in
                Task { @MainActor in self?.processExited(id, exit, generation) }
            }
        )
        // The tab was closed, or another start won, while the process was being created: this one
        // belongs to nobody and must not outlive the moment.
        guard sessions[id] === runtime, runtime.process == nil else {
            await dependencies.host.stop(process, grace: .zero)
            if sessions[id] == nil { dependencies.sessionEnded(id) }
            return
        }
        runtime.process = process
        runtime.activityMeter = meter
        runtime.processGeneration = generation
        runtime.processStartedAt = dependencies.now()
        dependencies.processStarted(id, process.processID)
        engine.setInputHandler {
            process.write($0)
            activity.ping()
            meter.noteInput(at: now())
        }
        startWatchingForeground(runtime, process, activity)
        watchAgentActivity(runtime)
        // A process started again in the same tab gets the grid the terminal already has.
        if let size = runtime.lastSize { process.resize(size) }
        // The engine's streams have one consumer each for the life of the tab, whatever process runs in it.
        guard !runtime.observesEngine else { return }
        runtime.observesEngine = true
        runtime.tasks.append(
            Task { [weak self] in
                for await signal in engine.signals {
                    self?.handle(signal, for: id)
                }
            }
        )
        runtime.tasks.append(
            Task { [weak self] in
                for await size in engine.sizeChanges {
                    guard let runtime = self?.sessions[id] else { continue }
                    runtime.lastSize = size
                    runtime.process?.resize(size)
                }
            }
        )
    }

    /// Applies one terminal signal: metadata that follows the terminal, then the state machine.
    func handle(_ signal: TerminalSignal, for id: SessionID) {
        guard let runtime = sessions[id] else { return }
        noteExplorerSignal(signal, for: runtime)
        switch signal {
        case .title(let title):
            if !runtime.meta.titleIsUserSet, !title.isEmpty { runtime.meta.title = title }
        case .workingDirectory(let url):
            runtime.meta.workingDirectory = url
            refreshGitBranch(runtime)
        case .alternateScreen(let active):
            runtime.isAlternateScreenActive = active
        case .hyperlink(let url):
            onLinkActivated?(id, url)
        default:
            break
        }
        runtime.meta.lastActivityAt = dependencies.now()
        reduce(runtime, .terminal(signal))
    }

    /// A plain shell without shell integration reports no prompt; its first output stands in for it.
    private func firstOutput(_ id: SessionID) {
        guard let runtime = sessions[id], runtime.meta.agent == .none else { return }
        reduce(runtime, .inferred(.sessionStarted(agentSessionID: nil, model: nil, source: .startup)))
    }

    private func processExited(_ id: SessionID, _ exit: PTYExit, _ generation: UUID) {
        // Only the process the tab currently runs ends it; an orphan stopped in `start` does not.
        guard let runtime = sessions[id], runtime.processGeneration == generation else { return }
        let code: Int32? = if case .exited(let code) = exit { code } else { nil }
        reduce(runtime, .processExited(exitCode: code))
        runtime.process = nil
        runtime.processGeneration = nil
        runtime.processStartedAt = nil
        runtime.pendingModelSwitch = nil
        dropPendingPrompt(runtime)
        runtime.isAlternateScreenActive = false
        stopWatchingForeground(runtime)
        stopWatchingAgentActivity(runtime)
        runtime.activityMeter = nil
        dependencies.sessionEnded(id)
    }

    // MARK: Agent events

    /// Applies one normalized agent event: metadata the event carries, the purpose classifier, then
    /// the state machine. Events for a session that is gone are ignored.
    ///
    /// A plain shell tab whose first event arrives becomes a session of that agent: the user started
    /// the CLI by hand. It is a shell tab again when the agent's own session ends.
    public func apply(_ event: AgentEvent, from agent: AgentKind, to id: SessionID) {
        guard let runtime = sessions[id], adoptIfHandStarted(runtime, agent: agent, event: event) else { return }
        // While the card offers a decision on one request, a second report of an approval (the CLI's
        // own "needs your permission" notification) must not replace what the buttons answer.
        if case .approvalRequested = event, runtime.decisionDeadline != nil { return }
        record(event, in: runtime)
        if case .toolWillRun(_, let input) = event { noteWrittenFiles(input.writtenPaths, in: runtime) }
        if event.mayChangeGitBranch {
            refreshGitBranch(runtime)
            onWorkingTreeMayHaveChanged?(id)
        }
        runtime.meta.lastActivityAt = dependencies.now()
        if case .sessionEnded = event, runtime.meta.accountID == nil {
            detachHandStartedAgent(runtime)
        }
        reduce(runtime, .agent(event))
    }

    /// Makes a shell tab a session of the agent whose event arrived, when the event shows the agent
    /// at work. Returns false when the event is to be ignored for this tab.
    private func adoptIfHandStarted(_ runtime: SessionRuntime, agent: AgentKind, event: AgentEvent) -> Bool {
        guard runtime.meta.agent == .none, agent != .none else { return true }
        // Hooks are separate processes and may arrive out of order: a status line or a stop that
        // trails the agent's end must not turn the shell tab back into an agent tab.
        guard event.startsAgentActivity else { return false }
        runtime.meta.agent = agent
        watchAgentActivity(runtime)
        if runtime.classifier.agentChanged(to: agent) != nil {
            runtime.meta.purpose = runtime.classifier.current
        }
        return true
    }

    /// Copies what an event carries into the session's record and feeds the purpose classifier.
    private func record(_ event: AgentEvent, in runtime: SessionRuntime) {
        switch event {
        case .sessionStarted(let agentSessionID, let model, _):
            if let agentSessionID { runtime.meta.agentSessionID = agentSessionID }
            if let model { setModel(model, on: runtime) }
        case .modelChanged(let model):
            setModel(model, on: runtime)
        case .contextUpdated(var usage):
            // The transcript knows no cost; the status line's stays until it reports a new one.
            if usage.costUSD == nil { usage.costUSD = runtime.meta.context?.costUSD }
            runtime.meta.context = usage
        case .accountUsageUpdated(let usage):
            if let account = runtime.meta.accountID { onAccountUsage?(account, usage) }
        case .promptSubmitted, .toolWillRun:
            if runtime.classifier.ingest(event) != nil {
                runtime.meta.purpose = runtime.classifier.current
            }
        default:
            break
        }
    }

    /// An account profile was removed: its open tabs keep running, without an account. The record
    /// must not point at a profile that no longer exists, or it could not be written again.
    func accountRemoved(_ account: AccountID) {
        for runtime in sessions.values where runtime.meta.accountID == account {
            runtime.meta.accountID = nil
            persist(runtime)
        }
    }

    /// The model the CLI reports wins over what the session was started with. A bare identifier does
    /// not replace a readable name already shown for the same model.
    private func setModel(_ model: ModelRef, on runtime: SessionRuntime) {
        let hasReadableName = model.displayName != model.id
        if runtime.meta.modelID != model.id || hasReadableName || runtime.meta.modelDisplayName == nil {
            runtime.meta.modelDisplayName = modelNames?(model) ?? model.displayName
        }
        runtime.meta.modelID = model.id
    }

    func reduce(_ runtime: SessionRuntime, _ input: SessionInput) {
        let context = ReduceContext(
            now: dependencies.now(),
            isSessionVisible: runtime.isVisible,
            isAppActive: dependencies.isAppActive()
        )
        let previous = runtime.state
        let (next, effects) = SessionStateMachine.reduce(previous, input, context)
        runtime.state = next
        runtime.meta.status = next.status
        runtime.meta.hasUnreadCompletion = next.hasUnreadCompletion
        // A decision can only be given while the request it belongs to is still waiting. When the
        // session moves on by itself, the hook that still waits for the card is let go.
        if next.status != .awaitingApproval, runtime.decisionDeadline != nil {
            runtime.decisionDeadline = nil
            dependencies.releaseDecision(runtime.id)
        }
        persist(runtime)
        applyPendingInput(runtime)
        if !effects.isEmpty {
            onSideEffects?(runtime.id, effects)
        }
        if previous.status != next.status || previous.pendingApproval?.id != next.pendingApproval?.id {
            onStateChanged?(runtime.id, previous, next)
        }
    }
}
