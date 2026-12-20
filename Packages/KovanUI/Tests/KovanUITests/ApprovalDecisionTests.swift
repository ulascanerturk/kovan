import Foundation
import KovanCore
import KovanTerminal
import Testing
import os

@testable import KovanUI

@Suite("Deciding approvals on the card", .timeLimit(.minutes(1)))
@MainActor
struct ApprovalDecisionTests {
    private let home = FileManager.default.temporaryDirectory
    private let request = ApprovalRequest(id: "r", toolName: "Bash", command: "docker compose up")

    /// The sessions whose waiting hook the store let go.
    private let released = OSAllocatedUnfairLock(initialState: [SessionID]())

    /// A store whose decisions are recorded; `delivers` says whether a hook still waits.
    private func makeStore(delivers: Bool = true) -> (SessionStore, FakeHost, OSAllocatedUnfairLock<[ApprovalDecision]>)
    {
        let host = FakeHost()
        let released = released
        let sent = OSAllocatedUnfairLock(initialState: [ApprovalDecision]())
        let dependencies = SessionDependencies(
            host: host,
            makeEngine: { FakeEngine() },
            shellSpec: { SpawnSpec(executable: "/bin/zsh", workingDirectory: $1, environment: [:]) },
            agentSpec: { SpawnSpec(executable: "/bin/zsh", workingDirectory: $0.workingDirectory, environment: [:]) },
            sendDecision: { _, decision, _ in
                sent.withLock { $0.append(decision) }
                return delivers ? .delivered : .noWaitingHook
            },
            releaseDecision: { id, _ in released.withLock { $0.append(id) } },
            appearance: TerminalTheme.dark
        )
        return (SessionStore(dependencies: dependencies), host, sent)
    }

    private func waitingSession(in store: SessionStore) async throws -> SessionID {
        let profile = AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal",
            provider: .anthropic, agent: .claudeCode,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/work"))
        let id = try await store.openAgent(profile: profile, model: nil, in: GroupID(), cwd: home)
        store.apply(.sessionStarted(agentSessionID: "a", model: nil, source: .startup), from: .claudeCode, to: id)
        store.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: id)
        store.apply(.approvalRequested(request), from: .claudeCode, to: id)
        return id
    }

    @Test("without a waiting hook the card cannot decide: the decision is the terminal's")
    func notDecidable() async throws {
        let (store, _, sent) = makeStore()
        let id = try await waitingSession(in: store)

        #expect(!store.canDecide(id))
        #expect(!store.resolveApproval(id, .allowOnce))
        #expect(sent.withLock { $0.isEmpty })
        #expect(store.sessions[id]?.status == .awaitingApproval)
    }

    @Test("allowing sends the decision to the hook and the session runs on")
    func allow() async throws {
        let (store, _, sent) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)
        #expect(store.canDecide(id))
        #expect(store.sessions[id]?.decisionDeadline != nil)

        #expect(store.resolveApproval(id, .allowOnce))

        #expect(sent.withLock { $0 } == [.allowOnce])
        #expect(store.sessions[id]?.status == .running)
        #expect(store.sessions[id]?.decisionDeadline == nil)
        #expect(store.sessions[id]?.state.pendingApproval == nil)
        // A second click has nothing to answer.
        #expect(!store.resolveApproval(id, .deny))
        #expect(sent.withLock { $0.count } == 1)
    }

    @Test("denying sends the denial")
    func deny() async throws {
        let (store, _, sent) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)

        #expect(store.resolveApproval(id, .deny))
        #expect(sent.withLock { $0 } == [.deny])
        #expect(store.sessions[id]?.status == .running)
    }

    @Test("when the hook has stopped waiting the answer is not delivered and the card stops offering it")
    func undelivered() async throws {
        let (store, _, sent) = makeStore(delivers: false)
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)

        #expect(!store.resolveApproval(id, .allowOnce))

        #expect(sent.withLock { $0 } == [.allowOnce])
        #expect(store.sessions[id]?.status == .awaitingApproval)
        #expect(!store.canDecide(id))
    }

    @Test("the offer ends at its deadline")
    func deadline() async throws {
        let (store, _, _) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(0.05), armedAfter: 0)
        #expect(store.canDecide(id))

        #expect(await eventually { store.sessions[id]?.decisionDeadline == nil })

        #expect(!store.canDecide(id))
        #expect(store.sessions[id]?.status == .awaitingApproval)
    }

    @Test("an approval given in the terminal ends the offer on the card")
    func decidedInTerminal() async throws {
        let (store, _, sent) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)

        store.apply(.toolDidRun(name: "Bash", ok: true), from: .claudeCode, to: id)

        #expect(store.sessions[id]?.status == .running)
        #expect(store.sessions[id]?.decisionDeadline == nil)
        #expect(!store.resolveApproval(id, .deny))
        #expect(sent.withLock { $0.isEmpty })
    }

    @Test("another call of the same tool that finishes meanwhile leaves the card; the awaited call ends it")
    func otherCallOfTheSameTool() async throws {
        let (store, _, sent) = makeStore()
        let id = try await waitingSession(in: store)
        let awaited = ToolCall(kind: .shell, commandText: "swift test", inputDigest: "sha256:aa")
        let asked = ApprovalRequest(id: "asked", toolName: "Bash", command: "swift test", call: awaited)
        store.apply(.approvalRequested(asked), from: .claudeCode, to: id)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)
        let pending = try #require(store.sessions[id]?.state.pendingApproval)

        // A parallel subagent's shell call finishes: the request, the card's offer and the waiting hook stay.
        let other = ToolCall(kind: .shell, commandText: "ls -la", inputDigest: "sha256:bb")
        store.apply(.toolDidRun(name: "Bash", ok: true, call: other), from: .claudeCode, to: id)
        #expect(store.sessions[id]?.status == .awaitingApproval)
        #expect(store.sessions[id]?.state.pendingApproval == pending)
        #expect(store.sessions[id]?.decisionDeadline != nil)
        #expect(released.withLock { $0.isEmpty })

        // The awaited call finishes (approved in the terminal): the session moves on.
        var finished = awaited
        finished.workingDirectory = "/somewhere/else"
        store.apply(.toolDidRun(name: "Bash", ok: true, call: finished), from: .claudeCode, to: id)
        #expect(store.sessions[id]?.status == .running)
        #expect(store.sessions[id]?.decisionDeadline == nil)
        #expect(sent.withLock { $0.isEmpty })
    }

    @Test("the offer cannot be opened for a session that waits for nothing")
    func nothingPending() async throws {
        let (store, _, _) = makeStore()
        let id = try await store.openShell(in: GroupID(), cwd: home)

        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)

        #expect(!store.canDecide(id))
    }

    // MARK: Regressions found in review

    @Test("a click right after the request appeared does not count; a moment later it does")
    func armingDelay() async throws {
        let (store, _, sent) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0.15)

        #expect(!store.resolveApproval(id, .allowOnce))
        #expect(sent.withLock { $0.isEmpty })
        #expect(store.canDecide(id), "the offer stays")

        try await Task.sleep(for: .milliseconds(250))
        #expect(store.resolveApproval(id, .allowOnce))
        #expect(sent.withLock { $0 } == [.allowOnce])
    }

    @Test("a click meant for another request answers nothing")
    func otherRequest() async throws {
        let (store, _, sent) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)

        #expect(!store.resolveApproval(id, .allowOnce, request: "another"))
        #expect(sent.withLock { $0.isEmpty })
        #expect(store.resolveApproval(id, .allowOnce, request: request.id))
    }

    @Test("a second report of an approval does not replace the request the buttons answer")
    func secondReportIgnored() async throws {
        let (store, _, _) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)

        let notice = ApprovalRequest(id: "notice", toolName: "", command: "Claude needs your permission")
        store.apply(.approvalRequested(notice), from: .claudeCode, to: id)

        #expect(store.sessions[id]?.state.pendingApproval == request)
        #expect(store.canDecide(id))
    }

    @Test("without an offer on the card a newer report replaces the request as before")
    func secondReportWithoutOffer() async throws {
        let (store, _, _) = makeStore()
        let id = try await waitingSession(in: store)

        let newer = ApprovalRequest(id: "newer", toolName: "Edit", command: "main.swift")
        store.apply(.approvalRequested(newer), from: .claudeCode, to: id)

        #expect(store.sessions[id]?.state.pendingApproval == newer)
    }

    @Test("when the session moves on by itself the waiting hook is let go")
    func releasedWhenSettledElsewhere() async throws {
        let (store, _, sent) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)

        store.apply(.toolDidRun(name: "Bash", ok: true), from: .claudeCode, to: id)

        #expect(released.withLock { $0 } == [id])
        #expect(sent.withLock { $0.isEmpty })
    }

    @Test("a decision from the card does not also release the hook; an offer that runs out does")
    func releaseOnlyWhenUnanswered() async throws {
        let (store, _, _) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)
        #expect(store.resolveApproval(id, .allowOnce))
        #expect(released.withLock { $0.isEmpty })

        store.apply(.approvalRequested(request), from: .claudeCode, to: id)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(0.05), armedAfter: 0)
        #expect(await eventually { released.withLock { $0 } == [id] })
    }

    @Test("an offer the app withdrew can be opened again for a newer request")
    func withdrawn() async throws {
        let (store, _, _) = makeStore()
        let id = try await waitingSession(in: store)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)

        store.withdrawDecisionOffer(id)
        #expect(!store.canDecide(id))
        #expect(released.withLock { $0.isEmpty })

        let newer = ApprovalRequest(id: "newer", toolName: "Edit", command: "main.swift")
        store.apply(.approvalRequested(newer), from: .claudeCode, to: id)
        store.approvalAwaitsDecision(id, until: Date().addingTimeInterval(30), armedAfter: 0)
        #expect(store.sessions[id]?.state.pendingApproval == newer)
        #expect(store.resolveApproval(id, .deny, request: "newer"))
    }
}
