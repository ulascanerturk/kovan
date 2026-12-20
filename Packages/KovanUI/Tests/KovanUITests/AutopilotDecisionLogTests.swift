import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

/// A window with two groups, a recording log and the autopilot on.
@MainActor
struct DecisionFixture {
    let ap: PauseWindow
    let log = RecordingDecisionLog()

    init(keeps: Bool = true, withLog: Bool = true, allowKeys: [UInt8]? = [0x0D]) async throws {
        ap = try await PauseWindow(allowKeys: allowKeys)
        if withLog { ap.model.decisionLog = log }
        ap.model.setKeepsAutopilotDecisions(keeps)
    }

    var model: AppModel { ap.model }
    var window: AutopilotFixture { ap.window }

    func read(_ id: String = "r1") -> ApprovalRequest {
        ApprovalRequest(
            id: id, toolName: "Read", command: "Read README.md",
            call: .make(kind: .read, command: nil, paths: ["/tmp/kovan-tests/autopilot/api/README.md"]))
    }

    /// The request waits in `session`; with `hook` a hook waits for the card's decision.
    func waiting(_ session: SessionID? = nil, _ request: ApprovalRequest? = nil, hook: Bool = false) {
        let id = session ?? ap.api
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request ?? read()), to: id)
        if hook { model.sessions.approvalAwaitsDecision(id, until: ap.clock.now.addingTimeInterval(30), armedAfter: 0) }
    }

    func answer(_ actions: String) {
        window.service.queue(window.answer("[" + actions + "]"))
    }

    func rows(_ count: Int) async -> Bool { await eventually { log.rows.count >= count } }
}

@Suite("Decision log: what is recorded", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotDecisionLogTests {
    // MARK: Off means nothing

    @Test("with the preference off the log is not called at all, whatever the autopilot does")
    func preferenceOff() async throws {
        let fixture = try await DecisionFixture(keeps: false)
        fixture.window.use(.read)
        fixture.waiting(hook: true)
        await fixture.ap.start()
        fixture.answer(#"{"action":"approve","terminal":"T1"}"#)
        await fixture.window.ask("onayla")
        fixture.waiting(fixture.ap.web, fixture.read("w1"), hook: true)
        fixture.answer(#"{"action":"deny","terminal":"T2"}"#)
        await fixture.window.ask("reddet")
        fixture.waiting(fixture.ap.api, fixture.read("r2"), hook: true)
        #expect(fixture.model.decideOnCard(fixture.ap.api, .allowOnce, request: "r2"))

        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.log.allCalls.isEmpty)
    }

    @Test("with the autopilot off a decision on the card is not recorded either")
    func autopilotOff() async throws {
        let fixture = try await DecisionFixture()
        fixture.waiting(hook: true)
        #expect(fixture.model.decideOnCard(fixture.ap.api, .allowOnce, request: "r1"))
        try await Task.sleep(for: .milliseconds(50))
        #expect(fixture.log.allCalls.isEmpty)
    }

    @Test("without a log nothing breaks")
    func noLog() async throws {
        let fixture = try await DecisionFixture(withLog: false)
        fixture.waiting(hook: true)
        await fixture.ap.start()
        fixture.answer(#"{"action":"approve","terminal":"T1"}"#)
        await fixture.window.ask("onayla")
        fixture.waiting(fixture.ap.web, fixture.read("w1"), hook: true)
        #expect(fixture.model.decideOnCard(fixture.ap.web, .deny, request: "w1"))
        #expect(fixture.model.decisionLog == nil)
    }

    // MARK: The assistant's approve

    @Test("an approve the rules leave to the user: decided by the policy, left waiting")
    func heldByRule() async throws {
        let fixture = try await DecisionFixture()
        fixture.waiting()  // ask only
        await fixture.ap.start()
        fixture.answer(#"{"action":"approve","terminal":"T1"}"#)
        await fixture.window.ask("onayla")

        #expect(await fixture.rows(1))
        #expect(
            fixture.log.rows == [
                AutopilotDecisionRecord(
                    timestamp: fixture.ap.clock.now, sessionID: fixture.ap.api, groupID: fixture.ap.first,
                    agent: .claudeCode, toolName: "Read", toolKind: .read, policyVerdict: .ask(.ruleSet),
                    decidedBy: .policy, outcome: .leftWaiting)
            ])
        #expect(fixture.log.rows[0].policyVersion == AutopilotPolicy.version)
    }

    @Test("an allow that would have to be typed, when the profile does not allow typing: left waiting, keystroke rule")
    func heldByKeystrokePath() async throws {
        let fixture = try await DecisionFixture()
        fixture.window.use(.read)
        fixture.waiting()  // no hook waits
        await fixture.ap.start()
        fixture.answer(#"{"action":"approve","terminal":"T1"}"#)
        await fixture.window.ask("onayla")

        #expect(await fixture.rows(1))
        let row = try #require(fixture.log.rows.first)
        #expect(row.verdict == .ask && row.rule == .keystrokePath)
        #expect(row.decidedBy == .policy && row.outcome == .leftWaiting)
    }

    @Test("an approve the rules allow and the hook took: decided by the assistant, approved")
    func approved() async throws {
        let fixture = try await DecisionFixture()
        fixture.window.use(.read)
        fixture.waiting(hook: true)
        await fixture.ap.start()
        fixture.answer(#"{"action":"approve","terminal":"T1"}"#)
        await fixture.window.ask("onayla")

        #expect(await fixture.rows(1))
        let row = try #require(fixture.log.rows.first)
        #expect(row.verdict == .allow && row.rule == .readInProject)
        #expect(row.decidedBy == .assistant && row.outcome == .approved)
        #expect(row.shadowRule == nil && row.shadowAllows == nil)
        #expect(row.toolName == "Read" && row.toolKind == .read)
        #expect(row.sessionID == fixture.ap.api && row.groupID == fixture.ap.first && row.agent == .claudeCode)
    }

    @Test("an allowed approve that could not be delivered is undelivered")
    func undelivered() async throws {
        let fixture = try await DecisionFixture(allowKeys: nil)
        fixture.window.use(.read)
        fixture.window.allowKeystrokes()
        fixture.waiting()  // no hook, and the CLI has no key for it
        await fixture.ap.start()
        fixture.answer(#"{"action":"approve","terminal":"T1"}"#)
        await fixture.window.ask("onayla")

        #expect(await fixture.rows(1))
        let row = try #require(fixture.log.rows.first)
        #expect(row.verdict == .allow && row.decidedBy == .assistant && row.outcome == .undelivered)
    }

    @Test("a request replaced while the rules were evaluated is superseded, with the verdict that was computed")
    func supersededAfterVerdict() async throws {
        let fixture = try await DecisionFixture()
        fixture.window.use(.read)
        fixture.window.allowKeystrokes()
        fixture.waiting()
        fixture.model.setAutopilot(true)  // its own message is the first the service sees
        let turn = await fixture.window.holdingApproveEvaluation()

        let other = ApprovalRequest(
            id: "r2", toolName: "Read", command: "Read secret.txt",
            call: .make(kind: .read, command: nil, paths: ["/tmp/kovan-tests/autopilot/api/secret.txt"]))
        fixture.window.apply(.approvalRequested(other), to: fixture.ap.api)
        fixture.window.disk.release()
        await turn?.value

        #expect(await fixture.rows(1))
        let row = try #require(fixture.log.rows.first)
        #expect(row.verdict == .allow && row.decidedBy == .assistant && row.outcome == .superseded)
    }

    @Test("an unrestricted group's row carries the shadow")
    func unrestrictedShadow() async throws {
        let fixture = try await DecisionFixture()
        fixture.window.use(.unrestricted)
        let shell = ApprovalRequest(
            id: "s1", toolName: "Bash", command: "npm test", call: .make(kind: .shell, command: "npm test"))
        fixture.waiting(fixture.ap.api, shell, hook: true)
        await fixture.ap.start()
        fixture.answer(#"{"action":"approve","terminal":"T1"}"#)
        await fixture.window.ask("onayla")

        #expect(await fixture.rows(1))
        let row = try #require(fixture.log.rows.first)
        #expect(row.verdict == .unrestricted && row.rule == .freeModelDecides)
        #expect(row.shadowRule == .unmatched && row.shadowAllows == false)
        #expect(row.decidedBy == .assistant && row.outcome == .approved && row.toolKind == .shell)
    }

    @Test("a deny is written with what the rules would have said")
    func denied() async throws {
        let fixture = try await DecisionFixture()
        fixture.window.use(.read)
        fixture.window.allowKeystrokes()
        fixture.waiting()
        await fixture.ap.start()
        fixture.answer(#"{"action":"deny","terminal":"T1"}"#)
        await fixture.window.ask("reddet")

        #expect(await fixture.rows(1))
        let row = try #require(fixture.log.rows.first)
        #expect(row.verdict == .allow && row.rule == .readInProject)
        #expect(row.decidedBy == .assistant && row.outcome == .denied)
    }

    // MARK: Nothing to write

    @Test("no row for an action that fails before a verdict, for a paused group, or for a decision not made")
    func writesNothing() async throws {
        let fixture = try await DecisionFixture()
        await fixture.ap.start()
        fixture.window.use(.read)

        // No such terminal, nothing pending, another request than the one the assistant saw.
        let actions = [
            #"{"action":"approve","terminal":"T9"}"#, #"{"action":"approve","terminal":"T1"}"#,
            #"{"action":"deny","terminal":"T1"}"#,
        ]
        fixture.answer(actions.joined(separator: ","))
        await fixture.window.ask("dene")
        // A paused group.
        fixture.waiting(fixture.ap.web, fixture.read("w1"), hook: true)
        fixture.model.pauseAutopilot(in: fixture.ap.second)
        fixture.answer(#"{"action":"approve","terminal":"T2"},{"action":"deny","terminal":"T2"}"#)
        await fixture.window.ask("dene")
        // A card decision that cannot be made: no hook waits.
        fixture.waiting(fixture.ap.api, fixture.read("r5"), hook: false)
        #expect(fixture.model.decideOnCard(fixture.ap.api, .allowOnce, request: "r5") == false)

        try await Task.sleep(for: .milliseconds(80))
        #expect(fixture.log.rows.isEmpty)
        #expect(fixture.log.allCalls.isEmpty)
    }

    // MARK: The card

    @Test("the user's allow once, allow for the session and deny on the card are written with the rules' verdict")
    func cardDecisions() async throws {
        let fixture = try await DecisionFixture()
        fixture.window.use(.read)
        await fixture.ap.start()
        let cases: [(ApprovalDecision, AutopilotDecisionRecord.Outcome)] = [
            (.allowOnce, .approved), (.allowForSession, .approved), (.deny, .denied),
        ]
        for (index, (decision, outcome)) in cases.enumerated() {
            fixture.waiting(fixture.ap.api, fixture.read("c\(index)"), hook: true)
            #expect(fixture.model.decideOnCard(fixture.ap.api, decision, request: "c\(index)"))
            #expect(await fixture.rows(index + 1))
            let row = fixture.log.rows[index]
            #expect(row.decidedBy == .user && row.outcome == outcome)
            #expect(row.verdict == .allow && row.rule == .readInProject)
        }
    }

    @Test("a decision on the card is not delayed by a slow evaluation, and a failing log changes no outcome")
    func cardIsNotDelayed() async throws {
        let fixture = try await DecisionFixture()
        fixture.window.use(.read)
        await fixture.ap.start()
        fixture.waiting(hook: true)
        fixture.log.fail()
        fixture.window.disk.hold()

        let made = fixture.model.decideOnCard(fixture.ap.api, .allowOnce, request: "r1")

        #expect(made)
        #expect(fixture.window.decisions.withLock { $0 } == [.allowOnce], "applied at once")
        #expect(fixture.window.status(of: fixture.ap.api) == .running)
        #expect(fixture.log.rows.isEmpty && fixture.log.allCalls.isEmpty, "the row waits for the evaluation")
        #expect(await eventually { fixture.window.disk.isBlocked })
        fixture.window.disk.release()
        #expect(await eventually { fixture.log.allCalls == ["append"] }, "the write was tried and failed")
        #expect(fixture.window.status(of: fixture.ap.api) == .running)
    }

    // MARK: Retention

    @Test("old rows are purged at start and again after the interval, with the preference on and off")
    func retention() async throws {
        for keeps in [true, false] {
            let fixture = try await DecisionFixture(keeps: keeps)
            let clock = fixture.ap.clock
            fixture.model.startDecisionRetention(interval: .milliseconds(20), now: { clock.now })
            #expect(await eventually { fixture.log.cutoffs.count >= 2 })
            fixture.model.stopDecisionRetention()
            let expected = clock.now.addingTimeInterval(-AutopilotDecisionRecord.retention)
            #expect(fixture.log.cutoffs.allSatisfy { $0 == expected })
            #expect(Set(fixture.log.allCalls) == ["purge"])
        }
    }

    // MARK: Leaks

    @Test("no marker of the request, the group, the tab or the directory gets into a row, an export or a bundle")
    func noLeaks() async throws {
        let fixture = try await DecisionFixture()
        let markers = ["MARKER_CMD", "MARKER_PATH", "MARKER_GROUP", "MARKER_TAB", "MARKER_DIR"]
        fixture.model.workspace.rename(fixture.ap.first, to: "MARKER_GROUP")
        fixture.model.sessions.rename(fixture.ap.api, to: "MARKER_TAB")
        fixture.window.use(.read)
        let request = ApprovalRequest(
            id: "m1", toolName: "Bash", command: "curl MARKER_CMD",
            explanation: "MARKER_CMD",
            call: .make(
                kind: .shell, command: "curl MARKER_CMD",
                paths: ["/tmp/kovan-tests/autopilot/MARKER_DIR/MARKER_PATH"],
                workingDirectory: "/tmp/kovan-tests/autopilot/MARKER_DIR"))
        await fixture.ap.start()
        fixture.waiting(fixture.ap.api, request, hook: true)
        fixture.answer(#"{"action":"approve","terminal":"T1"}"#)
        await fixture.window.ask("onayla")
        fixture.waiting(fixture.ap.api, fixture.read("m2"), hook: true)
        fixture.answer(#"{"action":"deny","terminal":"T1"}"#)
        await fixture.window.ask("reddet")
        fixture.waiting(fixture.ap.api, request, hook: true)
        _ = fixture.model.decideOnCard(fixture.ap.api, .deny, request: "m1")
        #expect(await fixture.rows(3))

        let records = fixture.log.rows
        let json = try #require(String(bytes: AutopilotDecisionExport.json(records), encoding: .utf8))
        let markdown = AutopilotDecisionExport.markdown(records, generatedAt: fixture.ap.clock.now)
        let bundle = await fixture.model.diagnosticText()
        let encoded = try #require(String(bytes: JSONEncoder().encode(records), encoding: .utf8))
        for marker in markers {
            for (name, text) in [("json", json), ("markdown", markdown), ("bundle", bundle), ("coded", encoded)] {
                #expect(!text.contains(marker), "\(marker) in the \(name)")
            }
        }
        #expect(bundle.contains("Autopilot decisions"))
    }
}
