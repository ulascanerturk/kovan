import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

@Suite("Restarting an ended session")
@MainActor
struct SessionRestartTests {
    private let home = FileManager.default.temporaryDirectory
    private let opus = ModelRef(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", provider: .anthropic)

    private func profile() -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal",
            provider: .anthropic, agent: .claudeCode,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/work"))
    }

    @Test("a shell whose process ended starts again in the same tab, with the grid the terminal has")
    func shell() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openShell(in: group, cwd: home)
        let size = TerminalSize(cols: 132, rows: 40, pixelWidth: 0, pixelHeight: 0)
        fixture.engines.engines[0].emit(size)
        await fixture.settle()
        #expect(!sessions.canRestart(id))

        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        #expect(sessions.canRestart(id))
        #expect(!sessions.canResume(id))

        try await sessions.restart(id, resume: false)
        #expect(fixture.host.specs.count == 2)
        #expect(sessions.sessions[id]?.status == .starting)
        #expect(sessions.sessions[id]?.process === fixture.host.processes[1])
        #expect(fixture.host.processes[1].sizes == [size])
        #expect(fixture.engines.engines.count == 1)

        // The tab's one pair of stream consumers now serves the new process.
        let larger = TerminalSize(cols: 160, rows: 50, pixelWidth: 0, pixelHeight: 0)
        fixture.engines.engines[0].emit(larger)
        fixture.engines.engines[0].type("ls\r")
        await fixture.settle()
        #expect(fixture.host.processes[1].sizes == [size, larger])
        #expect(fixture.host.processes[0].sizes == [size])
        #expect(String(bytes: fixture.host.processes[1].written, encoding: .utf8) == "ls\r")
    }

    @Test("a running session cannot be restarted")
    func running() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)

        await #expect(throws: SessionError.stillRunning) {
            try await fixture.model.sessions.restart(id, resume: false)
        }
        #expect(fixture.host.specs.count == 1)
    }

    @Test("an agent tab resumes the CLI's own conversation, or starts a new one")
    func agent() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let profile = profile()
        fixture.model.accounts.save(profile)
        let id = try await sessions.openAgent(profile: profile, model: opus, in: group, cwd: home)
        sessions.apply(.sessionStarted(agentSessionID: "abc", model: opus, source: .startup), from: .claudeCode, to: id)

        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        #expect(sessions.canResume(id))

        try await sessions.restart(id, resume: true)
        let resumed = try #require(fixture.agents.requests.last)
        #expect(resumed.sessionID == id)
        #expect(resumed.profile == profile)
        #expect(resumed.model == opus)
        #expect(resumed.resume == "abc")
        #expect(sessions.sessions[id]?.status == .starting)

        fixture.host.exit(1, .exited(code: 0))
        await fixture.settle()
        try await sessions.restart(id, resume: false)
        #expect(fixture.agents.requests.last?.resume == nil)
        #expect(sessions.sessions[id]?.meta.agentSessionID == nil)
        #expect(fixture.agents.requests.count == 3)
    }

    @Test("an agent tab whose account is gone reports it and stays ended")
    func accountGone() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openAgent(profile: profile(), model: nil, in: group, cwd: home)
        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()

        await #expect(throws: SessionError.noAccountProfile) {
            try await sessions.restart(id, resume: false)
        }
        #expect(sessions.canRestart(id))
    }

    @Test("a launch that fails leaves the tab ended and reports the error")
    func launchFailure() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let profile = profile()
        fixture.model.accounts.save(profile)
        let id = try await sessions.openAgent(profile: profile, model: nil, in: group, cwd: home)
        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        fixture.agents.failNextLaunch()

        await #expect(throws: AgentRecorder.Failure.self) {
            try await sessions.restart(id, resume: false)
        }
        #expect(sessions.sessions[id]?.status == .exited)
        #expect(fixture.host.specs.count == 1)
    }

    @Test("after a relaunch a shell starts when it is shown; an agent tab waits to be resumed")
    func restored() async throws {
        let storage = MemoryStorage()
        let (first, _) = makeModel(storage)
        await first.restore()
        let group = first.newGroup(named: "g")
        // This model has no agent support: the launch fails and leaves an ended agent tab behind.
        _ = try? await first.sessions.openAgent(profile: profile(), model: nil, in: group, cwd: home)
        let agent = try #require(first.sessions.sessions.keys.first)
        await first.shutdown()

        let (second, host) = makeModel(storage)
        await second.restore()
        #expect(await eventually { second.sessions.sessions[agent]?.status == .exited })

        #expect(second.sessions.activeSessionID == agent)
        #expect(host.specs.isEmpty)
        #expect(second.sessions.canRestart(agent))
        #expect(second.sessions.sessions[agent]?.status == .exited)
    }
}
