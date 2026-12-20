import AppKit
import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

/// A clock the tests move by hand.
final class TestClock: @unchecked Sendable {
    // Safe: only touched from the main actor in tests, and read through the closure it hands out.
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_800_000_000)

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return current
    }

    func advance(by seconds: TimeInterval) {
        lock.lock()
        current = current.addingTimeInterval(seconds)
        lock.unlock()
    }
}

/// Two tab groups with an agent each, the autopilot on with an instruction, and a clock to move.
@MainActor
struct PauseWindow {
    let window: AutopilotFixture
    let clock = TestClock()
    let first: GroupID
    let second: GroupID
    let api: SessionID
    let web: SessionID

    init(buffers: (String, String) = ("api text", "web text"), allowKeys: [UInt8]? = [0x0D]) async throws {
        window = AutopilotFixture(allowKeys: allowKeys)
        first = window.group
        second = window.model.workspace.createGroup(name: "g2")
        api = try await window.agent("api", buffer: [buffers.0])
        web = try await window.agent("web", buffer: [buffers.1], in: second)
        let clock = clock
        window.model.autopilot.now = { clock.now }
    }

    var model: AppModel { window.model }
    var autopilot: AssistantAutopilot { window.model.autopilot }

    /// Turns the autopilot on and gives it an instruction.
    func start() async {
        model.setAutopilot(true)
        await window.ask("izle")
    }

    func request(_ id: String = "r1") -> ApprovalRequest {
        ApprovalRequest(
            id: id, toolName: "Bash", command: "npm test", call: .make(kind: .shell, command: "npm test"))
    }

    func waiting(_ session: SessionID, _ id: String = "r1") {
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request(id)), to: session)
    }

    func budget(_ group: GroupID, turns: Int, minutes: Int) {
        var rules = model.workspace.group(group)?.autopilotRules ?? .default
        rules.budget = AutopilotBudget(automaticTurns: turns, minutes: minutes)
        model.workspace.setAutopilotRules(rules, for: group)
    }

    func notices(containing text: String) -> [String] {
        window.transcript.filter { $0.hasPrefix("N:") && $0.contains(text) }
    }
}

@Suite("Autopilot: pausing a group", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotPauseTests {
    @Test("the events of a paused group wake nothing and are not kept; another group's event still wakes")
    func eventsDoNotWake() async throws {
        let ap = try await PauseWindow()
        await ap.start()
        ap.model.pauseAutopilot(in: ap.second)

        ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.web)
        await ap.window.settle()
        #expect(ap.window.service.requests.count == 1)
        #expect(ap.autopilot.events.isEmpty)

        ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.api)
        await ap.window.settle()
        #expect(ap.window.service.requests.count == 2)
        #expect(
            ap.window.service.requests.last?.autopilot?.events == [
                "T1 (api): finished its turn and waits at its prompt"
            ]
        )
    }

    @Test("pausing drops what waited for the group, writes its prompts off and says so; the user's prompt stays")
    func pauseDrops() async throws {
        let ap = try await PauseWindow()
        await ap.start()
        ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.web)
        ap.autopilot.reads[ap.web] = 100
        let runtime = try #require(ap.model.sessions.sessions[ap.web])
        runtime.pendingAutopilotPrompt = "autopilot"
        runtime.pendingPrompt = "user"
        let other = try #require(ap.model.sessions.sessions[ap.api])
        other.pendingAutopilotPrompt = "other group"

        ap.model.pauseAutopilot(in: ap.second)

        #expect(ap.autopilot.events.filter { $0.session == ap.web }.isEmpty)
        #expect(ap.autopilot.reads[ap.web] == nil)
        #expect(runtime.pendingAutopilotPrompt == nil)
        #expect(runtime.pendingPrompt == "user")
        #expect(other.pendingAutopilotPrompt == "other group")
        #expect(ap.autopilot.pauses == [ap.second: .user])
        #expect(ap.window.transcript.last == "N:" + Strings.format("assistant.autopilot.notice.groupPaused", "g2"))
    }

    @Test("every action on a terminal of a paused group is refused, in the transcript and to the model")
    func actionsRefused() async throws {
        let ap = try await PauseWindow()
        ap.window.allowKeystrokes()
        ap.window.use(.unrestricted)
        ap.waiting(ap.api)
        ap.waiting(ap.web)
        await ap.start()
        ap.model.pauseAutopilot(in: ap.second)
        let all = [
            #"{"action":"approve","terminal":"T2"}"#, #"{"action":"deny","terminal":"T2"}"#,
            #"{"action":"send","terminal":"T2","text":"hello"}"#, #"{"action":"read","terminal":"T2","lines":100}"#,
            #"{"action":"deny","terminal":"T1"}"#,
        ]
        ap.window.service.queue(ap.window.answer("[" + all.joined(separator: ",") + "]"))

        await ap.window.ask("hepsini dene")

        let line = "N:" + Strings.format("assistant.autopilot.result.paused.user", "web")
        #expect(ap.window.transcript.filter { $0 == line }.count == 4)
        #expect(try ap.window.process(of: ap.web).written.isEmpty)
        #expect(ap.autopilot.reads.isEmpty)
        #expect(
            try ap.window.process(of: ap.api).written == [0x1B], "the other group's action is applied in the same reply"
        )
        await ap.window.ask("ne oldu?")
        let results = try #require(ap.window.service.requests.last?.autopilot?.results)
        let report = "not applied — the autopilot is paused in this terminal's group"
        #expect(results.filter { $0.hasSuffix(report) }.count == 4)
        #expect(results.contains("approve T2: " + report))
        #expect(results.contains("read T2: " + report))
    }

    @Test("the brief lists a paused group's terminals by status only")
    func briefIsStatusOnly() async throws {
        let ap = try await PauseWindow(buffers: ("api text", "secret web text"))
        ap.waiting(ap.web)
        ap.model.pauseAutopilot(in: ap.second)
        let runtime = try #require(ap.model.sessions.sessions[ap.web])
        runtime.pendingAutopilotPrompt = "queued"
        runtime.pendingPrompt = "queued too"
        ap.model.setAutopilot(true)

        await ap.window.ask("izle")

        let terminals = try #require(ap.window.service.requests.first?.autopilot?.terminals)
        let paused = try #require(terminals.first { $0.title == "web" })
        #expect(paused.isPaused)
        #expect(paused.status == .awaitingApproval)
        #expect(paused.text == nil && paused.approval == nil && paused.policy == nil)
        #expect(!paused.hasQueuedPrompt)
        let live = try #require(terminals.first { $0.title == "api" })
        #expect(!live.isPaused)
        #expect(live.text == "api text")
    }

    @Test("a turn carries the text of a paused group's terminal for no one: not for a read either")
    func readIsNotSent() async throws {
        let ap = try await PauseWindow(buffers: ("a", "secret web text"))
        await ap.start()
        ap.autopilot.reads[ap.web] = 100
        ap.model.pauseAutopilot(in: ap.second)
        ap.autopilot.reads[ap.web] = 100  // whatever slipped in
        ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.api)
        await ap.window.settle()
        let brief = try #require(ap.window.service.requests.last?.autopilot)
        #expect(brief.terminals.first { $0.title == "web" }?.text == nil)
    }

    @Test("resuming resets the group's count and clock and wakes for what waits in it right now")
    func resumeWakes() async throws {
        let ap = try await PauseWindow()
        await ap.start()
        ap.model.pauseAutopilot(in: ap.second)
        ap.waiting(ap.web)
        await ap.window.settle()
        #expect(ap.window.service.requests.count == 1, "paused: nothing wakes")
        ap.autopilot.groupTurns[ap.second] = 5
        ap.clock.advance(by: 90)

        ap.model.resumeAutopilot(in: ap.second)
        await ap.window.settle()

        #expect(ap.autopilot.pauses.isEmpty)
        #expect(ap.autopilot.groupTurns[ap.second] == 1, "reset to zero, then the turn it woke counted once")
        #expect(ap.autopilot.groupStarts[ap.second] == ap.clock.now)
        #expect(ap.window.service.requests.last?.autopilot?.events == ["T2 (web): waits for a tool approval"])
        #expect(ap.window.transcript.contains("N:" + Strings.format("assistant.autopilot.notice.groupResumed", "g2")))
    }

    @Test("a user's pause survives turning the autopilot off and on, a budget pause does not; pausing works while off")
    func pauseLifetime() async throws {
        let ap = try await PauseWindow()
        ap.model.pauseAutopilot(in: ap.second)
        #expect(ap.model.isAutopilotPaused(ap.second), "usable while the autopilot is off")
        #expect(ap.model.autopilotGroupStatus(ap.second) == nil, "…but the sidebar says nothing while it is off")

        ap.model.setAutopilot(true)
        ap.autopilot.pauses[ap.first] = .turnBudget
        #expect(ap.autopilot.pauses == [ap.second: .user, ap.first: .turnBudget])
        ap.model.setAutopilot(false)
        ap.model.setAutopilot(true)
        #expect(ap.autopilot.pauses == [ap.second: .user])
        #expect(ap.model.autopilotGroupStatus(ap.second) == .paused(.user))

        ap.model.resumeAutopilot(in: ap.second)
        #expect(ap.autopilot.pauses.isEmpty)
        #expect(ap.model.autopilotGroupStatus(ap.second) == nil)
    }
}

@Suite("Autopilot: stopping", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotStopTests {
    @Test("every way the autopilot goes off sets its own reason; turning it on clears it")
    func reasons() async throws {
        let ap = try await PauseWindow()

        ap.model.setAutopilot(true)
        #expect(ap.autopilot.lastStop == nil)
        ap.model.setAutopilot(false)
        #expect(ap.autopilot.lastStop == .userStopped)
        #expect(ap.window.transcript.last == "N:" + Strings.text("assistant.autopilot.notice.off"))

        ap.model.setAutopilot(true)
        #expect(ap.autopilot.lastStop == nil)
        #expect(ap.model.stopAutopilotNow())
        #expect(ap.autopilot.lastStop == .userStopped)

        ap.model.setAutopilot(true)
        ap.model.selectAssistantAccount(nil)
        #expect(ap.autopilot.lastStop == .accountChanged)
        #expect(ap.window.transcript.last == "N:" + Strings.text("assistant.autopilot.notice.accountChanged"))

        ap.model.setAutopilot(true)
        ap.model.resetAssistant()
        #expect(ap.autopilot.lastStop == .newConversation)
    }

    @Test("the window's turn limit and repeated failures have their own reasons and lines")
    func limitsAndFailures() async throws {
        let ap = try await PauseWindow()
        await ap.start()
        ap.autopilot.automaticTurns = AssistantAutopilot.maxAutomaticTurns
        ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.api)
        await ap.window.settle()
        #expect(!ap.autopilot.isOn)
        #expect(ap.autopilot.lastStop == .turnLimit)
        #expect(ap.window.transcript.last == "N:" + Strings.text("assistant.autopilot.notice.limit"))

        await ap.start()
        ap.autopilot.failures = AssistantAutopilot.maxFailures - 1
        ap.window.service.queue(.failed("boom"))
        ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.api)
        await ap.window.settle()
        #expect(!ap.autopilot.isOn)
        #expect(ap.autopilot.lastStop == .repeatedFailures)
        #expect(ap.window.transcript.contains("N:" + Strings.text("assistant.autopilot.notice.failures")))
    }

    @Test("stopping drops the autopilot's queued prompts and says how many; the user's own queued prompt stays")
    func dropsQueuedPrompts() async throws {
        let ap = try await PauseWindow()
        await ap.start()
        let one = try #require(ap.model.sessions.sessions[ap.api])
        let two = try #require(ap.model.sessions.sessions[ap.web])
        one.pendingAutopilotPrompt = "a"
        two.pendingAutopilotPrompt = "b"
        one.pendingPrompt = "mine"

        #expect(ap.model.stopAutopilotNow())

        #expect(one.pendingAutopilotPrompt == nil && two.pendingAutopilotPrompt == nil)
        #expect(one.pendingPrompt == "mine")
        #expect(ap.window.transcript.last == "N:" + Strings.format("assistant.autopilot.notice.promptsDropped", 2))

        await ap.start()
        #expect(ap.model.stopAutopilotNow())
        #expect(
            !ap.window.transcript.suffix(2).contains {
                $0.contains(Strings.format("assistant.autopilot.notice.promptsDropped", 0))
            },
            "no line when nothing was queued")
    }

    @Test("an answer on its way when everything is stopped runs no action")
    func answerAfterStop() async throws {
        let ap = try await PauseWindow()
        ap.window.allowKeystrokes()
        ap.waiting(ap.api)
        await ap.start()
        ap.window.service.hold()
        ap.window.service.queue(ap.window.answer(#"[{"action":"deny","terminal":"T1"}]"#))
        ap.model.assistant.draft = "reddet"
        let turn = ap.model.sendToAssistant()
        await ap.window.asked(2)

        #expect(ap.model.stopAutopilotNow())
        ap.window.service.release()
        await turn?.value

        #expect(try ap.window.process(of: ap.api).written.isEmpty)
        #expect(ap.window.status(of: ap.api) == .awaitingApproval)
        #expect(ap.window.transcript.contains("N:" + Strings.format("assistant.autopilot.notice.skipped", 1)))
    }

    @Test("stopping all while it is off does nothing and says so")
    func offIsFalse() async throws {
        let ap = try await PauseWindow()
        let before = ap.window.transcript
        #expect(ap.model.stopAutopilotNow() == false)
        #expect(ap.autopilot.lastStop == nil)
        #expect(ap.window.transcript == before)
    }
}

@Suite("Autopilot: the budget of a group", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotBudgetTests {
    @Test("a group over its turn budget pauses; a second group in the same turn goes on and counts the turn")
    func turnBudgetPausesOnlyThatGroup() async throws {
        let ap = try await PauseWindow()
        ap.budget(ap.first, turns: 1, minutes: 0)
        await ap.start()
        ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.api)
        await ap.window.settle()
        #expect(ap.autopilot.groupTurns[ap.first] == 1)

        ap.window.apply(.promptSubmitted(text: "y"), .turnCompleted, to: ap.api)
        ap.window.apply(.promptSubmitted(text: "y"), .turnCompleted, to: ap.web)
        await ap.window.settle()

        #expect(ap.autopilot.pauses == [ap.first: .turnBudget])
        #expect(
            ap.window.service.requests.last?.autopilot?.events == [
                "T2 (web): finished its turn and waits at its prompt"
            ]
        )
        #expect(ap.autopilot.groupTurns[ap.second] == 1)
        #expect(ap.autopilot.groupTurns[ap.first] == 1, "the paused group is not counted again")
        #expect(ap.notices(containing: Strings.format("assistant.autopilot.notice.budgetTurns", "g", 1)).count == 1)
    }

    @Test("a turn whose only group is over budget does not run and does not count against the window's limit")
    func exhaustedTurnDoesNotRun() async throws {
        let ap = try await PauseWindow()
        ap.budget(ap.first, turns: 1, minutes: 0)
        await ap.start()
        ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.api)
        await ap.window.settle()
        let turns = ap.autopilot.automaticTurns
        let requests = ap.window.service.requests.count

        ap.window.apply(.promptSubmitted(text: "y"), .turnCompleted, to: ap.api)
        await ap.window.settle()

        #expect(ap.window.service.requests.count == requests)
        #expect(ap.autopilot.automaticTurns == turns)
        #expect(ap.autopilot.pauses[ap.first] == .turnBudget)
        #expect(ap.autopilot.events.isEmpty)
        #expect(ap.autopilot.isOn)
    }

    @Test("the time budget is measured with the clock, when a turn starts and when an action is applied")
    func timeBudget() async throws {
        let ap = try await PauseWindow()
        ap.budget(ap.first, turns: 0, minutes: 10)
        ap.waiting(ap.api)
        ap.window.allowKeystrokes()
        await ap.start()

        // At the start of a turn.
        ap.clock.advance(by: 9 * 60)
        ap.window.apply(.turnCompleted, to: ap.web)
        await ap.window.settle()
        #expect(ap.autopilot.pauses.isEmpty, "nine minutes of ten")
        ap.clock.advance(by: 120)
        ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.api)
        await ap.window.settle()
        #expect(ap.autopilot.pauses == [ap.first: .timeBudget])
        #expect(ap.notices(containing: Strings.format("assistant.autopilot.notice.budgetTime", "g", 10)).count == 1)

        // At the time an action is applied: the answer takes long.
        ap.model.resumeAutopilot(in: ap.first)
        ap.window.service.hold()
        ap.window.service.queue(ap.window.answer(#"[{"action":"deny","terminal":"T1"}]"#))
        ap.model.assistant.draft = "reddet"
        let count = ap.window.service.requests.count
        let turn = ap.model.sendToAssistant()
        await ap.window.asked(count + 1)
        ap.clock.advance(by: 11 * 60)
        ap.window.service.release()
        await turn?.value

        #expect(try ap.window.process(of: ap.api).written.isEmpty)
        #expect(ap.autopilot.pauses[ap.first] == .timeBudget)
        #expect(
            ap.window.transcript.contains("N:" + Strings.format("assistant.autopilot.result.paused.timeBudget", "api")))
    }

    @Test("a new message of the user resets the budgets and resumes the groups a budget paused, not the user's pause")
    func newMessageResets() async throws {
        let ap = try await PauseWindow()
        await ap.start()
        ap.autopilot.pauses = [ap.first: .turnBudget, ap.second: .user]
        ap.autopilot.groupTurns = [ap.first: 30]
        ap.clock.advance(by: 4000)

        await ap.window.ask("yeniden")

        #expect(ap.autopilot.pauses == [ap.second: .user])
        #expect(ap.autopilot.groupTurns.isEmpty)
        #expect(ap.autopilot.elapsed(in: ap.first) == 0)
    }

    @Test("a budget of 0 never pauses")
    func zeroIsNoLimit() async throws {
        let ap = try await PauseWindow()
        ap.budget(ap.first, turns: 0, minutes: 0)
        await ap.start()
        for _ in 0..<3 {
            ap.clock.advance(by: 100_000)
            ap.window.apply(.promptSubmitted(text: "x"), .turnCompleted, to: ap.api)
            await ap.window.settle()
        }
        #expect(ap.autopilot.pauses.isEmpty)
        #expect(ap.autopilot.groupTurns[ap.first] == 3)
    }
}
