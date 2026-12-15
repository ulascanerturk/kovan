import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

@Suite("Agent sessions")
@MainActor
struct AgentSessionTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests/checkout")
    private let opus = ModelRef(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", provider: .anthropic)

    private func profile(_ name: String = "Work") -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: String(name.prefix(1)), colorToken: "teal",
            provider: .anthropic, agent: .claudeCode,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/\(name)"))
    }

    private func open(_ fixture: StoreFixture, model: ModelRef? = nil) async throws -> (SessionID, AccountProfile) {
        let group = fixture.model.workspace.createGroup(name: "g")
        let profile = profile()
        let id = try await fixture.model.sessions.openAgent(profile: profile, model: model, in: group, cwd: home)
        return (id, profile)
    }

    @Test("opening an agent creates a focused session of that account and starts the launcher's process")
    func openAgent() async throws {
        let fixture = StoreFixture()
        let (id, profile) = try await open(fixture, model: opus)

        let session = try #require(fixture.model.sessions.sessions[id])
        #expect(session.meta.agent == .claudeCode)
        #expect(session.meta.accountID == profile.id)
        #expect(session.meta.modelID == "claude-opus-5-5")
        #expect(session.meta.modelDisplayName == "Claude Opus 5.5")
        #expect(session.meta.purpose == .code)
        #expect(session.meta.title == "checkout")
        #expect(session.status == .starting)
        #expect(fixture.model.sessions.activeSessionID == id)

        let request = try #require(fixture.agents.requests.first)
        #expect(request.sessionID == id)
        #expect(request.profile == profile)
        #expect(request.model == opus)
        #expect(request.workingDirectory == home)
        #expect(fixture.host.specs.map(\.arguments) == [["-i", "-c", "exec claude"]])
        #expect(fixture.agents.notes == [.started(id, 4242)])
    }

    @Test("a launch that fails leaves an exited tab and reports the error")
    func launchFailure() async throws {
        let fixture = StoreFixture()
        fixture.agents.failNextLaunch()
        let group = fixture.model.workspace.createGroup(name: "g")

        await #expect(throws: AgentRecorder.Failure.self) {
            try await fixture.model.sessions.openAgent(profile: profile(), model: nil, in: group, cwd: home)
        }

        let session = try #require(fixture.model.sessions.sessions.values.first)
        #expect(session.status == .exited)
        #expect(fixture.host.specs.isEmpty)
    }

    @Test("a store composed without agent support refuses to open an agent")
    func agentsUnavailable() async throws {
        let dependencies = SessionDependencies(
            host: FakeHost(),
            makeEngine: { FakeEngine() },
            shellSpec: { SpawnSpec(executable: "/bin/zsh", workingDirectory: $1, environment: [:]) },
            appearance: TerminalTheme.dark
        )
        let store = SessionStore(dependencies: dependencies)

        await #expect(throws: SessionError.agentsUnavailable) {
            try await store.openAgent(profile: profile(), model: nil, in: GroupID(), cwd: home)
        }
    }

    @Test("hook events drive the status: start, prompt, completion")
    func statusFromEvents() async throws {
        let fixture = StoreFixture()
        let (id, _) = try await open(fixture)
        let sessions = fixture.model.sessions

        sessions.apply(.sessionStarted(agentSessionID: "abc", model: opus, source: .startup), from: .claudeCode, to: id)
        #expect(sessions.sessions[id]?.status == .idle)
        #expect(sessions.sessions[id]?.meta.agentSessionID == "abc")
        #expect(sessions.sessions[id]?.meta.modelID == "claude-opus-5-5")

        sessions.apply(.promptSubmitted(text: "fix the login bug"), from: .claudeCode, to: id)
        #expect(sessions.sessions[id]?.status == .running)

        sessions.apply(.turnCompleted, from: .claudeCode, to: id)
        #expect(sessions.sessions[id]?.status != .running)
    }

    @Test("the first prompt and tool decide the purpose")
    func purposeFromEvents() async throws {
        let fixture = StoreFixture()
        let (id, _) = try await open(fixture)
        let sessions = fixture.model.sessions

        sessions.apply(.promptSubmitted(text: "checkout akışı için testleri yaz"), from: .claudeCode, to: id)
        sessions.apply(
            .toolWillRun(name: "Bash", input: ToolInputSummary(commandPrefix: "npm test")), from: .claudeCode, to: id)

        #expect(sessions.sessions[id]?.meta.purpose == .test)
    }

    @Test("context usage and model changes update the session; the catalog names a bare model identifier")
    func contextAndModel() async throws {
        let fixture = StoreFixture()
        let (id, _) = try await open(fixture, model: opus)
        let sessions = fixture.model.sessions
        sessions.modelNames = { $0.id == "claude-sonnet-5-5" ? "Claude Sonnet 5.5" : nil }

        sessions.apply(
            .contextUpdated(ContextUsage(usedTokens: 124_000, windowTokens: 200_000, usedPercent: 62)),
            from: .claudeCode, to: id)
        #expect(sessions.sessions[id]?.meta.context?.usedTokens == 124_000)

        // The same model reported by its bare identifier keeps the readable name.
        sessions.apply(
            .modelChanged(ModelRef(id: "claude-opus-5-5", displayName: "claude-opus-5-5", provider: .anthropic)),
            from: .claudeCode, to: id
        )
        #expect(sessions.sessions[id]?.meta.modelDisplayName == "Claude Opus 5.5")

        sessions.apply(
            .modelChanged(ModelRef(id: "claude-sonnet-5-5", displayName: "claude-sonnet-5-5", provider: .anthropic)),
            from: .claudeCode,
            to: id)
        #expect(sessions.sessions[id]?.meta.modelID == "claude-sonnet-5-5")
        #expect(sessions.sessions[id]?.meta.modelDisplayName == "Claude Sonnet 5.5")
    }

    @Test("usage limits an agent reports land on its account")
    func accountUsage() async throws {
        let fixture = StoreFixture()
        let (id, profile) = try await open(fixture)
        fixture.model.accounts.save(profile)
        let usage = AccountUsage(windows: [UsageWindow(kind: .fiveHour, usedPercent: 58)])

        fixture.model.sessions.apply(.accountUsageUpdated(usage), from: .claudeCode, to: id)

        // Stamped with when it arrived.
        let stamped = UsageWindow(kind: .fiveHour, usedPercent: 58, reportedAt: fixture.clock.now)
        #expect(fixture.model.accounts.usage[profile.id]?.windows == [stamped])
    }

    @Test("an event for a session that is gone is ignored")
    func unknownSession() async throws {
        let fixture = StoreFixture()
        fixture.model.sessions.apply(.turnCompleted, from: .claudeCode, to: SessionID(raw: UUID()))
        #expect(fixture.model.sessions.sessions.isEmpty)
    }

    @Test("a shell tab becomes an agent session at the agent's first event and a shell tab again when it ends")
    func handStartedAgent() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let sessions = fixture.model.sessions

        sessions.apply(.sessionStarted(agentSessionID: "abc", model: opus, source: .startup), from: .claudeCode, to: id)
        #expect(sessions.sessions[id]?.meta.agent == .claudeCode)
        #expect(sessions.sessions[id]?.meta.purpose == .code)
        #expect(sessions.sessions[id]?.meta.modelDisplayName == "Claude Opus 5.5")

        sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: id)
        #expect(sessions.sessions[id]?.status == .running)

        sessions.apply(.sessionEnded(reason: "exit"), from: .claudeCode, to: id)
        let meta = try #require(sessions.sessions[id]?.meta)
        #expect(meta.agent == .none)
        #expect(meta.purpose == .shell)
        #expect(meta.modelID == nil)
        #expect(meta.agentSessionID == nil)
        #expect(sessions.sessions[id]?.status == .idle)
    }

    @Test("an agent tab keeps its agent and model when the agent's session ends")
    func launchedAgentEnds() async throws {
        let fixture = StoreFixture()
        let (id, _) = try await open(fixture, model: opus)

        fixture.model.sessions.apply(.sessionEnded(reason: nil), from: .claudeCode, to: id)

        #expect(fixture.model.sessions.sessions[id]?.meta.agent == .claudeCode)
        #expect(fixture.model.sessions.sessions[id]?.meta.modelID == "claude-opus-5-5")
    }

    @Test("the launcher is told when a session's process ends and when the session is closed")
    func lifecycleNotes() async throws {
        let fixture = StoreFixture()
        let (id, _) = try await open(fixture)

        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        #expect(fixture.agents.notes.contains(.ended(id)))

        await fixture.model.sessions.close(id)
        #expect(fixture.agents.notes.filter { $0 == .ended(id) }.count >= 1)
        #expect(fixture.model.sessions.sessions[id] == nil)
    }
}

@Suite("AccountStore")
@MainActor
struct AccountStoreTests {
    private func profile(_ name: String, letter: String) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: letter, colorToken: "teal",
            provider: .anthropic, agent: .claudeCode)
    }

    @Test("saving appends a valid profile after the others and replaces one with the same identifier")
    func save() {
        let store = AccountStore()
        var work = profile("Work", letter: "W")
        #expect(store.save(work).isEmpty)
        #expect(store.save(profile("Personal", letter: "P")).isEmpty)
        #expect(store.accounts.map(\.displayName) == ["Work", "Personal"])
        #expect(store.accounts.map(\.sortIndex) == [0, 1])

        work.displayName = "Office"
        #expect(store.save(work).isEmpty)
        #expect(store.accounts.map(\.displayName) == ["Office", "Personal"])
    }

    @Test("a profile with problems is not saved and the problems are returned")
    func invalid() {
        let store = AccountStore()
        store.save(profile("Work", letter: "W"))

        let issues = store.save(profile("Work", letter: "W"))

        #expect(!issues.isEmpty)
        #expect(store.accounts.count == 1)
    }

    @Test("removing a profile drops it and its usage")
    func remove() {
        let store = AccountStore()
        let work = profile("Work", letter: "W")
        store.save(work)
        store.setUsage(AccountUsage(windows: [UsageWindow(kind: .sevenDay, usedPercent: 10)]), for: work.id)

        store.remove(work.id)

        #expect(store.accounts.isEmpty)
        #expect(store.usage[work.id] == nil)
    }
}
