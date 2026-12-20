import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

@Suite("Autopilot: waking on what happens in the terminals", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotWakeTests {
    private let request = ApprovalRequest(id: "r1", toolName: "Bash", command: "npm test")

    @Test("an agent that waits for an approval wakes the assistant, which answers it")
    func approvalWakes() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api", buffer: ["Allow Bash: npm test?"])
        let web = try await window.agent("web", buffer: ["idle"])
        window.use(.unrestricted)
        window.allowKeystrokes()
        window.model.setAutopilot(true)
        await window.ask("onayları ver")
        window.service.queue(window.answer(#"[{"action":"approve","terminal":"T1"}]"#))

        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        await window.settle()

        #expect(window.service.requests.count == 2)
        let woken = try #require(window.service.requests.last)
        #expect(woken.message == AppModel.autopilotWakeMessage)
        let brief = try #require(woken.autopilot)
        #expect(brief.instruction == "onayları ver")
        #expect(brief.events == ["T1 (api): waits for a tool approval"])
        #expect(
            brief.terminals.map(\.text) == ["Allow Bash: npm test?", nil], "only the terminal of the event is read")
        #expect(brief.terminals[1].status == .idle)
        #expect(try window.process(of: api).written == [0x0D])
        #expect(try window.process(of: web).written.isEmpty)
        #expect(window.model.autopilot.automaticTurns == 1)
        #expect(
            window.transcript.contains(
                "N:" + Strings.format("assistant.autopilot.event.approval", "api") + " — Bash · npm test"))
    }

    @Test("an agent whose turn ended is given its next task")
    func completionWakes() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        window.model.setAutopilot(true)
        await window.ask("ROADMAP.md'deki Faz 4 paketlerini sırayla yaptır")
        window.service.queue(window.answer(#"[{"action":"send","terminal":"T1","text":"F4-UI-02 paketine başla"}]"#))

        window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: api)
        await window.settle()

        #expect(
            window.service.requests.last?.autopilot?.events == ["T1 (api): finished its turn and waits at its prompt"])
        #expect(try window.typed(into: api).contains("F4-UI-02 paketine başla"))
    }

    @Test("nothing wakes it without an instruction, for a plain shell, or while it is off")
    func noWake() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        let shell = try await window.sessions.openShell(in: window.group, cwd: window.home)

        window.model.setAutopilot(true)
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        await window.settle()
        #expect(window.service.requests.isEmpty, "no instruction yet")

        await window.ask("izle")
        let engine = try #require(window.sessions.sessions[shell]?.engine as? FakeEngine)
        for signal in [TerminalSignal.promptStart, .commandExecuted, .commandFinished(exitCode: 1)] {
            engine.emit(signal)
        }
        await window.fixture.settle()
        #expect(window.status(of: shell) == .failed)
        await window.settle()
        #expect(window.service.requests.count == 1, "a shell's command is no event")

        window.model.setAutopilot(false)
        window.apply(.turnCompleted, to: api)
        await window.settle()
        #expect(window.service.requests.count == 1)
        #expect(window.model.autopilot.instruction == nil)
    }

    @Test("what happens while the assistant answers waits for the answer, then runs as one turn")
    func gathers() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        let web = try await window.agent("web")
        window.model.setAutopilot(true)
        await window.ask("izle")
        window.service.hold()
        window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: api)
        await window.asked(2)

        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: web)
        window.apply(.promptSubmitted(text: "y"), .turnFailed(message: nil), to: api)
        #expect(window.service.requests.count == 2)
        window.service.release()
        await window.settle()

        #expect(window.service.requests.count == 3)
        #expect(
            window.service.requests.last?.autopilot?.events == [
                "T2 (web): waits for a tool approval", "T1 (api): its turn failed",
            ])
    }

    @Test("turned off while an answer is on its way, its actions do not run")
    func turnedOffMeanwhile() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        window.model.setAutopilot(true)
        window.service.hold()
        window.service.queue(window.answer(#"[{"action":"approve","terminal":"T1"}]"#))
        window.model.assistant.draft = "onayları ver"
        let turn = window.model.sendToAssistant()
        await window.asked(1)

        window.model.setAutopilot(false)
        window.service.release()
        await turn?.value

        #expect(try window.process(of: api).written.isEmpty)
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(
            window.transcript.suffix(2) == [
                "A:Tamam.", "N:" + Strings.format("assistant.autopilot.notice.skipped", 1),
            ])
    }

    @Test("a read is answered with more of the terminal in a turn that follows at once")
    func read() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api", buffer: (1...600).map { "line \($0)" })
        window.model.setAutopilot(true)
        window.service.queue(window.answer(#"[{"action":"read","terminal":"T1","lines":2000}]"#))

        await window.ask("api ne yapıyor?")
        await window.settle()

        #expect(window.service.requests.count == 2)
        let first = try #require(window.service.requests.first?.autopilot?.terminals.first?.text)
        #expect(first.split(separator: "\n").count == AppModel.autopilotLines)
        let brief = try #require(window.service.requests.last?.autopilot)
        #expect(brief.terminals.first?.text?.split(separator: "\n").count == 600)
        #expect(brief.results == ["read T1: its last 1000 lines are in the terminals block"])
        #expect(brief.instruction == "api ne yapıyor?")
        _ = api
    }

    @Test("it turns itself off at the limit of automatic turns and after failures in a row")
    func limits() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        window.model.setAutopilot(true)
        await window.ask("izle")

        window.service.queue(.failed("x"), .reply(AssistantReply(text: "ok")), .failed("x"), .failed("x"), .failed("x"))
        for _ in 0..<4 {
            window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: api)
            await window.settle()
        }
        #expect(window.model.autopilot.isOn, "a success between failures starts the count again")
        window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: api)
        await window.settle()
        #expect(!window.model.autopilot.isOn)
        #expect(window.transcript.last == "N:" + Strings.text("assistant.autopilot.notice.failures"))

        window.model.setAutopilot(true)
        await window.ask("izle")
        window.model.autopilot.automaticTurns = AssistantAutopilot.maxAutomaticTurns
        let asked = window.service.requests.count
        window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: api)
        await window.settle()
        #expect(!window.model.autopilot.isOn)
        #expect(window.service.requests.count == asked)
        #expect(window.transcript.last == "N:" + Strings.text("assistant.autopilot.notice.limit"))
    }

    @Test("another account or a new chat takes the authority back")
    func turnsOff() async throws {
        let window = AutopilotFixture()
        window.model.setAutopilot(true)
        await window.ask("izle")
        #expect(window.model.autopilot.isOn)

        window.model.resetAssistant()
        #expect(!window.model.autopilot.isOn && window.model.assistant.messages.isEmpty)

        window.model.setAutopilot(true)
        window.model.selectAssistantAccount(nil)
        #expect(!window.model.autopilot.isOn)
    }
}
