import Foundation
import KovanCore
import Testing
import os

@testable import KovanUI

/// The inspector's session section: the branch Kovan reads itself, and the context a transcript reports
/// next to the status line's cost (sdd 14.4).
@MainActor
@Suite("Session info")
struct SessionInfoTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests/checkout")
    private let other = URL(fileURLWithPath: "/tmp/kovan-tests/other")

    @Test("the branch of the session's directory is read at open and again when the directory changes")
    func branchFollowsDirectory() async throws {
        let branches = ["/tmp/kovan-tests/checkout": "fix/login-timeout", "/tmp/kovan-tests/other": "main"]
        let fixture = StoreFixture(gitBranch: { branches[$0.path] })
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        await fixture.settle()
        #expect(fixture.model.sessions.sessions[id]?.meta.gitBranch == "fix/login-timeout")

        fixture.engines.engines[0].emit(.workingDirectory(other))
        await fixture.settle()
        #expect(fixture.model.sessions.sessions[id]?.meta.gitBranch == "main")

        fixture.engines.engines[0].emit(.workingDirectory(URL(fileURLWithPath: "/tmp")))
        await fixture.settle()
        #expect(fixture.model.sessions.sessions[id]?.meta.gitBranch == nil)
    }

    @Test("a branch switched by the agent shows after the turn; its prefix feeds the purpose scores")
    func branchAfterTurn() async throws {
        let branch = BranchBox("main")
        let fixture = StoreFixture(gitBranch: { _ in branch.value })
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        await fixture.settle()
        let sessions = fixture.model.sessions
        sessions.apply(.sessionStarted(agentSessionID: "a", model: nil, source: .startup), from: .claudeCode, to: id)
        await fixture.settle()
        #expect(sessions.sessions[id]?.meta.gitBranch == "main")

        branch.value = "test/checkout-e2e"
        sessions.apply(.turnCompleted, from: .claudeCode, to: id)
        await fixture.settle()
        #expect(sessions.sessions[id]?.meta.gitBranch == "test/checkout-e2e")
        // A branch prefix weighs 1.0, under the 1.5 margin: it adds to the score but does not change the
        // icon alone (sdd 13.2).
        #expect(sessions.sessions[id]?.classifier.scores[.test] == PurposeWeights.branchPrefix)
        #expect(sessions.sessions[id]?.meta.purpose == .code)
    }

    @Test("a transcript's context without cost keeps the cost the status line reported")
    func contextKeepsCost() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openShell(in: group, cwd: home)
        let sessions = fixture.model.sessions
        sessions.apply(.sessionStarted(agentSessionID: "a", model: nil, source: .startup), from: .claudeCode, to: id)
        sessions.apply(
            .contextUpdated(ContextUsage(usedTokens: 10_000, windowTokens: 200_000, usedPercent: 5, costUSD: 0.42)),
            from: .claudeCode, to: id)
        sessions.apply(
            .contextUpdated(ContextUsage(usedTokens: 50_000, windowTokens: 200_000, usedPercent: 25, costUSD: nil)),
            from: .claudeCode, to: id)
        let context = try #require(sessions.sessions[id]?.meta.context)
        #expect(context.usedTokens == 50_000)
        #expect(context.costUSD == 0.42)
    }
}

/// A branch the test changes while the store reads it from another thread.
final class BranchBox: Sendable {
    private let lock: OSAllocatedUnfairLock<String?>
    init(_ value: String?) { lock = OSAllocatedUnfairLock(initialState: value) }
    var value: String? {
        get { lock.withLock { $0 } }
        set { lock.withLock { $0 = newValue } }
    }
}
