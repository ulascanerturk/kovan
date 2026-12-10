import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// An agent tab's status follows its terminal activity when no hook arrives (sdd 12.2).
@Suite("Agent activity")
@MainActor
struct AgentActivityTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests/checkout")

    private func openAgent(_ fixture: StoreFixture) async throws -> SessionID {
        let group = fixture.model.workspace.createGroup(name: "g")
        let profile = AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal", provider: .anthropic,
            agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/work"))
        return try await fixture.model.sessions.openAgent(profile: profile, model: nil, in: group, cwd: home)
    }

    /// The agent's "working" indicator: output every 0.1 s for `seconds`, the clock moving with it.
    private func animate(_ fixture: StoreFixture, seconds: TimeInterval) {
        for _ in 0..<Int(seconds * 10) {
            fixture.host.output(0, "·")
            fixture.clock.advance(0.1)
        }
    }

    @Test("an agent that draws its screen and falls quiet is idle, works while it writes, completes when quiet")
    func statusFollowsActivity() async throws {
        let fixture = StoreFixture()
        let id = try await openAgent(fixture)
        let sessions = fixture.model.sessions
        #expect(sessions.sessions[id]?.status == .starting)
        #expect(sessions.sessions[id]?.activityTask != nil)

        fixture.host.output(0, "welcome")
        fixture.clock.advance(3)
        sessions.evaluateAgentActivity(id)
        #expect(sessions.sessions[id]?.status == .idle)

        animate(fixture, seconds: 2)
        sessions.evaluateAgentActivity(id)
        #expect(sessions.sessions[id]?.status == .running)

        fixture.clock.advance(3)
        sessions.evaluateAgentActivity(id)
        #expect(sessions.sessions[id]?.status == .completed)
    }

    @Test("the status line's model and context do not keep the activity from showing")
    func statusLineDoesNotSilence() async throws {
        let fixture = StoreFixture()
        let id = try await openAgent(fixture)
        let sessions = fixture.model.sessions
        sessions.apply(
            .contextUpdated(ContextUsage(usedTokens: 1_000, windowTokens: 200_000, usedPercent: 0.5, costUSD: nil)),
            from: .claudeCode, to: id)
        animate(fixture, seconds: 2)
        sessions.evaluateAgentActivity(id)
        #expect(sessions.sessions[id]?.status == .running)
    }

    @Test("a hook event wins: right after the CLI reported the end of its turn, activity does not restart it")
    func hookWins() async throws {
        let fixture = StoreFixture()
        let id = try await openAgent(fixture)
        let sessions = fixture.model.sessions
        sessions.apply(.turnCompleted, from: .claudeCode, to: id)
        animate(fixture, seconds: 2)
        sessions.evaluateAgentActivity(id)
        #expect(sessions.sessions[id]?.status == .completed)
    }

    @Test("a plain shell tab is not watched, and a closed agent tab stops being watched")
    func onlyAgentTabs() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let shell = try await fixture.model.sessions.openShell(in: group, cwd: home)
        #expect(fixture.model.sessions.sessions[shell]?.activityTask == nil)

        let id = try await openAgent(fixture)
        let runtime = try #require(fixture.model.sessions.sessions[id])
        #expect(runtime.activityTask != nil)
        await fixture.model.sessions.close(id)
        #expect(runtime.activityTask == nil)
    }
}
