import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

/// The autopilot's `send` presses Enter. Where the CLI shows a permission prompt that Enter is the approval
/// itself, no rule asked: so a prompt is typed only where the agent's own hooks say it waits at its prompt.
@Suite("Autopilot: a prompt is typed only where hooks say the agent waits", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotPromptTests {
    private let sendT1 = #"[{"action":"send","terminal":"T1","text":"devam et"}]"#
    private let pasted = "\u{1b}[200~devam et\u{1b}[201~"

    /// An agent tab that has reported nothing: its status is "starting".
    private func silentAgent(_ window: AutopilotFixture) async throws -> SessionID {
        try await window.sessions.openAgent(
            profile: window.work, model: nil, in: window.group, cwd: window.home.appendingPathComponent("api"))
    }

    /// Moves a session to `idle` by an OSC 133 prompt mark, not by a hook: the status is inferred.
    private func inferredIdle(_ window: AutopilotFixture, _ id: SessionID) throws {
        let runtime = try #require(window.sessions.sessions[id])
        window.sessions.reduce(runtime, .terminal(.promptStart))
        #expect(runtime.status == .idle && !runtime.statusIsFromHook)
    }

    // MARK: Immediately

    @Test("an agent at its prompt by an inference is not typed into; with the profile's permission it is")
    func inferredPrompt() async throws {
        let window = AutopilotFixture()
        let id = try await silentAgent(window)
        try inferredIdle(window, id)

        #expect(
            try window.sessions.sendPrompt("devam et", to: id, origin: .autopilot)
                == .refused(.promptNotConfirmedByHook))
        #expect(try window.typed(into: id).isEmpty)

        window.allowKeystrokes()
        #expect(try window.sessions.sendPrompt("devam et", to: id, origin: .autopilot) == .sent)
        #expect(try window.typed(into: id) == pasted)
    }

    @Test("a session that has not reported yet (starting) is not typed into, whatever the grace period")
    func startingSession() async throws {
        let window = AutopilotFixture()
        let id = try await silentAgent(window)
        window.fixture.clock.advance(60)
        #expect(window.sessions.sessions[id]?.status == .starting)

        #expect(
            try window.sessions.sendPrompt("devam et", to: id, origin: .autopilot)
                == .refused(.promptNotConfirmedByHook))
        #expect(try window.typed(into: id).isEmpty)
        // Not even with the profile's permission: a start-up dialog is the likelier thing on screen.
        window.allowKeystrokes()
        #expect(
            try window.sessions.sendPrompt("devam et", to: id, origin: .autopilot)
                == .refused(.promptNotConfirmedByHook))
        #expect(try window.typed(into: id).isEmpty)
        // The user's own prompt keeps today's rule: typed after the grace period.
        #expect(try window.sessions.sendPrompt("elle", to: id) == .sent)
    }

    @Test("a hook that says the turn ended makes the prompt typeable")
    func hookStop() async throws {
        let window = AutopilotFixture()
        let id = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: id)
        #expect(window.sessions.sessions[id]?.statusIsFromHook == true)

        #expect(try window.sessions.sendPrompt("devam et", to: id, origin: .autopilot) == .sent)
        #expect(try window.typed(into: id) == pasted)
    }

    @Test("a completion that was only inferred is not a hook's word, however long the agent was silent")
    func inferredCompletion() async throws {
        let window = AutopilotFixture()
        let id = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), to: id)
        window.fixture.clock.advance(31)
        let runtime = try #require(window.sessions.sessions[id])
        window.sessions.reduce(runtime, .inferred(.turnCompleted))
        #expect(runtime.status == .completed && !runtime.statusIsFromHook)

        #expect(
            try window.sessions.sendPrompt("devam et", to: id, origin: .autopilot)
                == .refused(.promptNotConfirmedByHook))
        // Looking at the session changes `completed` to `idle` and nothing about how it is known.
        window.sessions.reduce(runtime, .viewed)
        #expect(runtime.status == .idle && !runtime.statusIsFromHook)
        // A hook that repeats the end of the turn vouches for it.
        window.apply(.turnCompleted, to: id)
        #expect(runtime.statusIsFromHook)
    }

    @Test("an unanswered approval request: not typed, with or without the permission")
    func approvalPending() async throws {
        let window = AutopilotFixture()
        let id = try await window.agent("api")
        window.apply(
            .promptSubmitted(text: "x"), .approvalRequested(ApprovalRequest(id: "r", toolName: "Bash", command: "ls")),
            to: id)

        #expect(try window.sessions.sendPrompt("devam et", to: id, origin: .autopilot) == .refused(.approvalPending))
        window.allowKeystrokes()
        #expect(try window.sessions.sendPrompt("devam et", to: id, origin: .autopilot) == .refused(.approvalPending))
        #expect(try window.typed(into: id).isEmpty)
    }

    @Test("a hand-started agent, or one whose account is gone, is never typed into by the autopilot")
    func noAccount() async throws {
        let window = AutopilotFixture()
        let shell = try await window.sessions.openShell(in: window.group, cwd: window.home)
        window.sessions.apply(
            .sessionStarted(agentSessionID: "h", model: nil, source: .startup), from: .claudeCode, to: shell)
        #expect(window.sessions.sessions[shell]?.meta.agent == .claudeCode)
        #expect(window.sessions.sessions[shell]?.meta.accountID == nil)

        #expect(
            try window.sessions.sendPrompt("devam et", to: shell, origin: .autopilot) == .refused(.noAccountProfile))
        #expect(try window.typed(into: shell).isEmpty)
        #expect(try window.sessions.sendPrompt("elle", to: shell) == .sent, "the user's own prompt is unaffected")
    }

    @Test("the user's own prompts keep today's rule: an inferred prompt is typed into")
    func userUnaffected() async throws {
        let window = AutopilotFixture()
        let id = try await silentAgent(window)
        try inferredIdle(window, id)

        #expect(try window.sessions.sendPrompt("yorumlar", to: id) == .sent)
        #expect(try window.typed(into: id) == "\u{1b}[200~yorumlar\u{1b}[201~")
    }

    @Test("a second prompt of the autopilot waits behind the one just typed, until a hook reports the turn")
    func secondPrompt() async throws {
        let window = AutopilotFixture()
        let id = try await window.agent("api")
        #expect(try window.sessions.sendPrompt("bir", to: id, origin: .autopilot) == .sent)
        #expect(try window.sessions.sendPrompt("iki", to: id, origin: .autopilot) == .queued)
        #expect(window.sessions.sessions[id]?.pendingAutopilotPrompt == "iki")

        window.apply(.promptSubmitted(text: "bir"), .turnCompleted, to: id)
        #expect(try window.typed(into: id).contains("iki"), "typed when a hook ended the turn")
    }

    // MARK: Queued

    @Test("a queued prompt whose turn end was only inferred is dropped, and the transcript and the model say so")
    func queuedAndInferred() async throws {
        let window = AutopilotFixture()
        let id = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), to: id)
        window.model.setAutopilot(true)
        window.service.queue(window.answer(sendT1))
        await window.ask("sürdür")
        #expect(window.sessions.sessions[id]?.pendingAutopilotPrompt == "devam et")

        window.fixture.clock.advance(31)
        let runtime = try #require(window.sessions.sessions[id])
        window.sessions.reduce(runtime, .inferred(.turnCompleted))

        #expect(runtime.pendingAutopilotPrompt == nil)
        #expect(try window.typed(into: id).isEmpty, "nothing was typed")
        #expect(window.transcript.last == "E:" + Strings.format("assistant.autopilot.result.promptDropped", "api"))
        #expect(
            window.model.autopilot.results.last
                == "send T1: the queued prompt was dropped — the end of the agent's turn was not confirmed by its hooks"
        )
    }

    @Test("a queued prompt is typed when a hook ends the turn, and with the profile's permission when it was inferred")
    func queuedAndHook() async throws {
        let window = AutopilotFixture()
        let id = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), to: id)
        window.model.setAutopilot(true)
        window.service.queue(window.answer(sendT1))
        await window.ask("sürdür")

        window.apply(.turnCompleted, to: id)
        #expect(try window.typed(into: id) == pasted)

        // Another agent: the turn end is inferred, but the profile allows typing into the terminal.
        let other = try await window.agent("web")
        window.apply(.promptSubmitted(text: "x"), to: other)
        window.allowKeystrokes()
        #expect(try window.sessions.sendPrompt("devam et", to: other, origin: .autopilot) == .queued)
        window.fixture.clock.advance(31)
        let runtime = try #require(window.sessions.sessions[other])
        window.sessions.reduce(runtime, .inferred(.turnCompleted))
        #expect(try window.typed(into: other) == pasted)
    }

    @Test("what the user queued (comments on the changes) and what the autopilot queued are kept apart")
    func slotsApart() async throws {
        let window = AutopilotFixture()
        let id = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), to: id)
        try window.sessions.sendPrompt("yorum", to: id)
        try window.sessions.sendPrompt("görev", to: id, origin: .autopilot)
        #expect(window.sessions.sessions[id]?.pendingPrompt == "yorum")
        #expect(window.sessions.sessions[id]?.pendingAutopilotPrompt == "görev")

        // Even when the turn end is only inferred, the user's prompt is typed as it always was.
        window.fixture.clock.advance(31)
        let runtime = try #require(window.sessions.sessions[id])
        window.sessions.reduce(runtime, .inferred(.turnCompleted))
        #expect(try window.typed(into: id) == "\u{1b}[200~yorum\u{1b}[201~")
        #expect(runtime.pendingAutopilotPrompt == "görev", "the autopilot's waits for the next turn")
    }
}
