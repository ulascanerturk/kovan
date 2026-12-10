import Foundation
import KovanAgents
import KovanCore
import KovanTerminal
import Testing
import os

@testable import KovanUI

/// Lets a test hold an asynchronous step until it says so.
private actor Gate {
    private var isOpen = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiters.append($0) }
    }

    func open() {
        isOpen = true
        for waiter in waiters { waiter.resume() }
        waiters = []
    }
}

/// A host that waits at a gate before it starts the process, or refuses to start any.
private final class GatedHost: TerminalHosting {
    struct Refused: Error, Equatable {}

    let inner = FakeHost()
    let gate: Gate?
    let refuses: Bool

    init(gate: Gate? = nil, refuses: Bool = false) {
        self.gate = gate
        self.refuses = refuses
    }

    func start(
        _ spec: SpawnSpec,
        onOutput: @escaping @Sendable ([UInt8]) -> Void,
        onExit: @escaping @Sendable (PTYExit) -> Void
    ) async throws -> any TerminalProcess {
        await gate?.wait()
        if refuses { throw Refused() }
        return try await inner.start(spec, onOutput: onOutput, onExit: onExit)
    }

    func stop(_ process: any TerminalProcess, grace: Duration) async {
        await inner.stop(process, grace: grace)
    }
}

@Suite("Regressions found in review", .timeLimit(.minutes(1)))
@MainActor
struct ReviewRegressionTests {
    private let home = FileManager.default.temporaryDirectory
    private let opus = ModelRef(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", provider: .anthropic)
    private let sonnet = ModelRef(id: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", provider: .anthropic)
    private let inject: @Sendable (AgentKind, ModelRef) -> ModelSwitchStrategy = { _, model in
        .injectInput("/model \(model.id)\r")
    }

    private func profile() -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal",
            provider: .anthropic, agent: .claudeCode,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/work"))
    }

    private func written(_ process: FakeProcess) -> String {
        String(bytes: process.written, encoding: .utf8) ?? ""
    }

    /// A model over a host and launcher the test controls, optionally writing to a storage fake.
    private func makeModel(
        host: any TerminalHosting,
        storage: MemoryStorage? = nil,
        agentSpec: @escaping @Sendable (AgentLaunchRequest) async throws -> SpawnSpec = { request in
            SpawnSpec(executable: "/bin/zsh", workingDirectory: request.workingDirectory, environment: [:])
        },
        ended: OSAllocatedUnfairLock<[SessionID]> = OSAllocatedUnfairLock(initialState: [])
    ) -> AppModel {
        let dependencies = SessionDependencies(
            host: host,
            makeEngine: { FakeEngine() },
            shellSpec: { SpawnSpec(executable: "/bin/zsh", workingDirectory: $1, environment: [:]) },
            agentSpec: agentSpec,
            sessionEnded: { id in ended.withLock { $0.append(id) } },
            appearance: TerminalTheme.dark
        )
        return AppModel(
            workspace: WorkspaceStore(),
            sessions: SessionStore(dependencies: dependencies),
            accounts: AccountStore(),
            persistence: storage.map { PersistencePorts(workspace: $0, sessions: $0, accounts: $0) }
        )
    }

    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(20))
    }

    // MARK: Accounts

    @Test("removing an account lets its open tabs go on without an account")
    func accountRemovedWithOpenTabs() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let profile = profile()
        fixture.model.accounts.save(profile)
        let id = try await fixture.model.sessions.openAgent(profile: profile, model: opus, in: group, cwd: home)

        fixture.model.accounts.remove(profile.id)

        let meta = try #require(fixture.model.sessions.sessions[id]?.meta)
        #expect(meta.accountID == nil)
        #expect(meta.agent == .claudeCode)
        #expect(fixture.model.sessions.sessions[id]?.process != nil)
    }

    // MARK: Closing while a session starts

    @Test("a tab closed while the launcher works starts no process and is not written back")
    func closedWhileLauncherWorks() async throws {
        let gate = Gate()
        let host = FakeHost()
        let storage = MemoryStorage()
        let ended = OSAllocatedUnfairLock(initialState: [SessionID]())
        let model = makeModel(
            host: host, storage: storage,
            agentSpec: { request in
                await gate.wait()
                return SpawnSpec(executable: "/bin/zsh", workingDirectory: request.workingDirectory, environment: [:])
            }, ended: ended)
        await model.restore()
        let group = model.newGroup(named: "g")
        let profile = profile()

        let opening = Task { try await model.sessions.openAgent(profile: profile, model: nil, in: group, cwd: home) }
        await settle()
        let id = try #require(model.sessions.sessions.keys.first)
        await model.sessions.close(id)
        await gate.open()
        _ = try await opening.value
        await model.shutdown()

        #expect(host.specs.isEmpty)
        #expect(model.sessions.sessions.isEmpty)
        #expect(await storage.sessions[id] == nil)
        #expect(ended.withLock { $0.last } == id)
    }

    @Test("a launch that fails after its tab was closed does not bring the tab back")
    func failedAfterClose() async throws {
        let gate = Gate()
        let storage = MemoryStorage()
        let model = makeModel(
            host: FakeHost(), storage: storage,
            agentSpec: { _ in
                await gate.wait()
                throw SessionError.agentsUnavailable
            })
        await model.restore()
        let group = model.newGroup(named: "g")
        let profile = profile()

        let opening = Task { try await model.sessions.openAgent(profile: profile, model: nil, in: group, cwd: home) }
        await settle()
        let id = try #require(model.sessions.sessions.keys.first)
        await model.sessions.close(id)
        await gate.open()
        await #expect(throws: SessionError.agentsUnavailable) { try await opening.value }
        await model.shutdown()

        #expect(model.sessions.sessions.isEmpty)
        #expect(await storage.sessions[id] == nil)
    }

    @Test("a process created for a tab that was closed meanwhile is stopped at once")
    func closedWhileProcessStarts() async throws {
        let gate = Gate()
        let host = GatedHost(gate: gate)
        let model = makeModel(host: host)
        let group = model.newGroup(named: "g")

        let opening = Task { try await model.sessions.openShell(in: group, cwd: home) }
        await settle()
        let id = try #require(model.sessions.sessions.keys.first)
        await model.sessions.close(id)
        await gate.open()
        _ = try await opening.value

        #expect(host.inner.processes.count == 1)
        #expect(host.inner.processes[0].exit != nil)
        #expect(model.sessions.sessions.isEmpty)
    }

    @Test("a shell whose process cannot be created ends, so it can be started again")
    func spawnFailure() async throws {
        let model = makeModel(host: GatedHost(refuses: true))
        let group = model.newGroup(named: "g")

        await #expect(throws: GatedHost.Refused.self) {
            try await model.sessions.openShell(in: group, cwd: home)
        }

        let id = try #require(model.sessions.sessions.keys.first)
        #expect(model.sessions.sessions[id]?.status == .exited)
        #expect(model.sessions.canRestart(id))
    }

    // MARK: Restart

    @Test("a second restart while the first is still launching is refused")
    func doubleRestart() async throws {
        let gate = Gate()
        let host = FakeHost()
        let calls = OSAllocatedUnfairLock(initialState: 0)
        let model = makeModel(
            host: host,
            agentSpec: { request in
                // The first launch (opening the tab) passes; the restart waits at the gate.
                if calls.withLock({ count in
                    count += 1
                    return count
                }) > 1 {
                    await gate.wait()
                }
                return SpawnSpec(executable: "/bin/zsh", workingDirectory: request.workingDirectory, environment: [:])
            })
        let group = model.newGroup(named: "g")
        let profile = profile()
        model.accounts.save(profile)
        let id = try await model.sessions.openAgent(profile: profile, model: nil, in: group, cwd: home)
        host.exit(0, .exited(code: 0))
        await settle()

        let first = Task { try await model.sessions.restart(id, resume: false) }
        await settle()
        #expect(!model.sessions.canRestart(id))
        await #expect(throws: SessionError.stillRunning) {
            try await model.sessions.restart(id, resume: false)
        }
        await gate.open()
        try await first.value

        #expect(host.specs.count == 2)
        #expect(calls.withLock { $0 } == 2)
    }

    @Test("starting a new conversation keeps the old one resumable when the launch fails")
    func startNewFailureKeepsResume() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let profile = profile()
        fixture.model.accounts.save(profile)
        let id = try await sessions.openAgent(profile: profile, model: nil, in: group, cwd: home)
        sessions.apply(.sessionStarted(agentSessionID: "abc", model: nil, source: .startup), from: .claudeCode, to: id)
        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        fixture.agents.failNextLaunch()

        await #expect(throws: AgentRecorder.Failure.self) {
            try await sessions.restart(id, resume: false)
        }

        #expect(sessions.sessions[id]?.meta.agentSessionID == "abc")
        #expect(sessions.canResume(id))
    }

    // MARK: Model switching

    @Test("after a failed turn the model is changed at once, not after the next turn")
    func switchAfterFailedTurn() async throws {
        let fixture = StoreFixture(modelSwitch: inject)
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openAgent(profile: profile(), model: opus, in: group, cwd: home)
        sessions.apply(.sessionStarted(agentSessionID: "a", model: opus, source: .startup), from: .claudeCode, to: id)
        sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: id)
        sessions.apply(.turnFailed(message: "overloaded"), from: .claudeCode, to: id)
        #expect(sessions.sessions[id]?.status == .failed)

        #expect(try await sessions.switchModel(id, to: sonnet) == .applied)
        #expect(written(fixture.host.processes[0]) == "/model claude-sonnet-5-5\r")
    }

    @Test("a model change that waits is dropped when the agent ends: nothing is typed into the shell")
    func pendingSwitchDroppedWhenAgentEnds() async throws {
        let fixture = StoreFixture(modelSwitch: inject)
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openShell(in: group, cwd: home)
        sessions.apply(.sessionStarted(agentSessionID: "a", model: opus, source: .startup), from: .claudeCode, to: id)
        sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: id)
        #expect(try await sessions.switchModel(id, to: sonnet) == .deferred)

        sessions.apply(.sessionEnded(reason: nil), from: .claudeCode, to: id)

        #expect(fixture.host.processes[0].written.isEmpty)
        #expect(sessions.sessions[id]?.meta.agent == AgentKind.none)
        #expect(sessions.sessions[id]?.meta.modelID == nil)
        #expect(sessions.sessions[id]?.pendingModelSwitch == nil)
    }

    @Test("a model change that waits does not survive the process")
    func pendingSwitchDroppedAtExit() async throws {
        let fixture = StoreFixture(modelSwitch: inject)
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let profile = profile()
        fixture.model.accounts.save(profile)
        let id = try await sessions.openAgent(profile: profile, model: opus, in: group, cwd: home)
        sessions.apply(.sessionStarted(agentSessionID: "a", model: opus, source: .startup), from: .claudeCode, to: id)
        sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: id)
        #expect(try await sessions.switchModel(id, to: sonnet) == .deferred)

        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        try await sessions.restart(id, resume: true)
        sessions.apply(.sessionStarted(agentSessionID: "a", model: opus, source: .resume), from: .claudeCode, to: id)

        #expect(fixture.host.processes[1].written.isEmpty)
        #expect(sessions.sessions[id]?.meta.modelID == "claude-opus-5-5")
    }

    @Test("an agent that never reports through hooks takes a model change once it has been up a while")
    func hooklessAgent() async throws {
        let fixture = StoreFixture(modelSwitch: inject)
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openAgent(profile: profile(), model: opus, in: group, cwd: home)
        #expect(sessions.modelSwitchPlan(for: id, to: sonnet) == .afterTurn)

        fixture.clock.advance(6)

        #expect(sessions.modelSwitchPlan(for: id, to: sonnet) == .live)
        #expect(try await sessions.switchModel(id, to: sonnet) == .applied)
        #expect(written(fixture.host.processes[0]) == "/model claude-sonnet-5-5\r")
    }

    // MARK: Marks and adoption

    @Test("viewing an ended tab clears its unread mark")
    func unreadOnEndedTab() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let agent = try await sessions.openAgent(profile: profile(), model: nil, in: group, cwd: home)
        let other = try await sessions.openShell(in: group, cwd: home)
        #expect(sessions.activeSessionID == other)
        sessions.apply(.sessionStarted(agentSessionID: "a", model: nil, source: .startup), from: .claudeCode, to: agent)
        sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: agent)
        sessions.apply(.turnCompleted, from: .claudeCode, to: agent)
        #expect(sessions.sessions[agent]?.state.hasUnreadCompletion == true)
        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        #expect(sessions.sessions[agent]?.status == .exited)
        #expect(sessions.sessions[agent]?.state.hasUnreadCompletion == true)

        sessions.focus(agent)

        #expect(sessions.sessions[agent]?.state.hasUnreadCompletion == false)
        #expect(sessions.sessions[agent]?.meta.hasUnreadCompletion == false)
    }

    @Test("a report that trails the agent's end does not turn the shell tab into an agent tab again")
    func lateEventAfterEnd() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openShell(in: group, cwd: home)
        sessions.apply(.sessionStarted(agentSessionID: "a", model: opus, source: .startup), from: .claudeCode, to: id)
        sessions.apply(.sessionEnded(reason: nil), from: .claudeCode, to: id)
        let status = sessions.sessions[id]?.status

        sessions.apply(.contextUpdated(ContextUsage(usedTokens: 1, windowTokens: 2)), from: .claudeCode, to: id)
        sessions.apply(.modelChanged(opus), from: .claudeCode, to: id)
        sessions.apply(.turnCompleted, from: .claudeCode, to: id)

        let session = try #require(sessions.sessions[id])
        #expect(session.meta.agent == AgentKind.none)
        #expect(session.meta.modelID == nil)
        #expect(session.meta.context == nil)
        #expect(session.status == status)
    }

    @Test("a hand-started agent whose end went unreported is gone when the shell is back at its prompt")
    func agentKilledWithoutReport() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openShell(in: group, cwd: home)
        let watcher = fixture.host.processes[0].watcher
        watcher.setForeground(ProcessInfoSnapshot(pid: 9, parentPID: 4242, name: "claude"))
        sessions.apply(.sessionStarted(agentSessionID: "a", model: opus, source: .startup), from: .claudeCode, to: id)
        await fixture.settle()
        #expect(sessions.sessions[id]?.meta.agent == .claudeCode)

        watcher.setForeground(nil)
        await fixture.settle()

        #expect(sessions.sessions[id]?.meta.agent == AgentKind.none)
        #expect(sessions.sessions[id]?.meta.purpose == .shell)
    }

    @Test("a first report that no command runs does not end an agent the tab already adopted")
    func firstForegroundReport() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openShell(in: group, cwd: home)
        sessions.apply(.sessionStarted(agentSessionID: "a", model: opus, source: .startup), from: .claudeCode, to: id)

        fixture.host.processes[0].watcher.setForeground(nil)
        await fixture.settle()

        #expect(sessions.sessions[id]?.meta.agent == .claudeCode)
    }

    @Test("an agent tab opened with an account stays an agent tab when its CLI leaves the foreground")
    func accountAgentKeepsItsAgent() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openAgent(profile: profile(), model: opus, in: group, cwd: home)
        let watcher = fixture.host.processes[0].watcher
        watcher.setForeground(ProcessInfoSnapshot(pid: 9, parentPID: 4242, name: "claude"))
        await fixture.settle()

        watcher.setForeground(nil)
        await fixture.settle()

        #expect(sessions.sessions[id]?.meta.agent == .claudeCode)
    }

    // MARK: Second review

    @Test("every close in the UI asks first when work is in progress, and closes at once otherwise")
    func closeAsksFirst() async throws {
        let fixture = StoreFixture()
        let model = fixture.model
        let group = model.workspace.createGroup(name: "g")
        let shell = try await model.sessions.openShell(in: group, cwd: home)
        let agent = try await model.sessions.openAgent(profile: profile(), model: nil, in: group, cwd: home)
        var asked: [SessionID] = []
        model.onConfirmClose = { asked.append($0) }

        model.requestClose(agent)
        #expect(asked == [agent])
        #expect(model.sessions.sessions[agent] != nil)

        model.requestClose(shell)
        await fixture.settle()
        #expect(asked == [agent])
        #expect(model.sessions.sessions[shell] == nil)

        // The palette's and the menu's "close tab" take the same path.
        model.sessions.focus(agent)
        model.closeActiveSession()
        #expect(asked == [agent, agent])
    }

    @Test("a restarted tab starts on a normal screen whatever the last program left behind")
    func restartResetsTheTerminal() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openShell(in: group, cwd: home)
        fixture.host.exit(0, .signaled(signal: 9))
        await fixture.settle()

        try await sessions.restart(id, resume: false)

        let fed = fixture.engines.engines[0].fedText
        #expect(fed.contains("\u{1b}[?1049l"))
        #expect(fed.contains("\u{1b}[?1000l"))
        #expect(fed.contains("\u{1b}[?25h"))
    }
}
