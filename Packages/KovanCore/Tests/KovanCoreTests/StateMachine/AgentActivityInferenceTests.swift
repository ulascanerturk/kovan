import Foundation
import Testing

@testable import KovanCore

/// The status of an agent session read from when its terminal writes (sdd 12.2, "Çıktı etkinliğinden sezgi").
@Suite("Agent activity inference")
struct AgentActivityInferenceTests {
    /// The start of a slice, so that offsets in slices are exact.
    private let start = Date(timeIntervalSinceReferenceDate: 1_000_000)

    private func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    /// Output every 0.1 s from `from` until `to` (exclusive), like a spinner.
    private func animate(_ inference: inout AgentActivityInference, from: TimeInterval, to: TimeInterval) {
        var time = from
        while time < to {
            inference.noteOutput(at: at(time))
            time += 0.1
        }
    }

    @Test("an indicator that keeps writing makes an idle, completed or starting session run")
    func sustainedOutputRuns() {
        var inference = AgentActivityInference()
        animate(&inference, from: 0, to: 1.6)
        for status in [SessionStatus.starting, .idle, .completed, .failed, .awaitingInput] {
            #expect(inference.evaluate(status: status, now: at(1.6)) == .promptSubmitted(text: ""))
        }
        #expect(inference.evaluate(status: .running, now: at(1.6)) == nil)
        #expect(inference.evaluate(status: .awaitingApproval, now: at(1.6)) == nil)
    }

    @Test("a short burst (a redraw, a resize) is not work")
    func burstIsNotBusy() {
        var inference = AgentActivityInference()
        animate(&inference, from: 0, to: 0.9)
        #expect(inference.evaluate(status: .idle, now: at(1.6)) == nil)
    }

    @Test("the echo of typing is not work, however long the user types")
    func typingIsNotBusy() {
        var inference = AgentActivityInference()
        var time = 0.0
        while time < 3 {
            inference.noteInput(at: at(time))
            inference.noteOutput(at: at(time + 0.02))
            time += 0.15
        }
        #expect(inference.evaluate(status: .idle, now: at(3)) == nil)
    }

    @Test("three seconds without output end a running turn; less does not")
    func quietCompletes() {
        var inference = AgentActivityInference()
        animate(&inference, from: 0, to: 2)
        let last = inference.lastOutputAt!
        #expect(inference.evaluate(status: .running, now: last.addingTimeInterval(2.9)) == nil)
        #expect(inference.evaluate(status: .running, now: last.addingTimeInterval(3)) == .turnCompleted)
        // A completed session that stays quiet has nothing new to report.
        #expect(inference.evaluate(status: .completed, now: last.addingTimeInterval(10)) == nil)
    }

    @Test("a starting agent that drew its screen and fell quiet is idle; before any output it waits")
    func startUpSettles() {
        var inference = AgentActivityInference()
        #expect(inference.evaluate(status: .starting, now: at(30)) == nil)
        animate(&inference, from: 0, to: 0.4)
        #expect(inference.evaluate(status: .starting, now: at(1)) == nil)
        #expect(
            inference.evaluate(status: .starting, now: at(3.4))
                == .sessionStarted(agentSessionID: nil, model: nil, source: .startup))
    }

    @Test("the inference keeps a bounded number of slices however long it runs")
    func boundedMemory() {
        var inference = AgentActivityInference()
        animate(&inference, from: 0, to: 600)
        #expect(inference.evaluate(status: .idle, now: at(600)) == .promptSubmitted(text: ""))
        #expect(inference.evaluate(status: .running, now: at(603)) == .turnCompleted)
    }
}

/// The status line's data is not a sign that hooks work: it must not silence the heuristics (sdd 12.2).
@Suite("Session state machine: informational hook events")
struct InformationalHookEventTests {
    @Test("context, model and account usage do not open the priority window")
    func informationalEventsDoNotBlock() {
        let usage = ContextUsage(usedTokens: 1, windowTokens: 2, usedPercent: 50, costUSD: nil)
        let informational: [AgentEvent] = [
            .contextUpdated(usage), .modelChanged(Fixtures.model), .accountUsageUpdated(AccountUsage(windows: [])),
        ]
        for event in informational {
            #expect(event.isInformational)
            let afterStatusLine = SessionStateMachine.reduce(
                Fixtures.state(.idle), .agent(event), Fixtures.context(at: 0)
            ).0
            #expect(afterStatusLine.lastHookEventAt == nil)
            let inferred = SessionStateMachine.reduce(
                afterStatusLine, .inferred(.promptSubmitted(text: "")), Fixtures.context(at: 1)
            ).0
            #expect(inferred.status == .running)
        }
    }

    @Test("an event that can carry a status still blocks inferences, even when it changes nothing")
    func statusEventsBlock() {
        let state = SessionStateMachine.reduce(
            Fixtures.state(.idle), .agent(.toolWillRun(name: "Bash", input: ToolInputSummary())),
            Fixtures.context(at: 0)
        ).0
        #expect(!AgentEvent.toolWillRun(name: "Bash", input: ToolInputSummary()).isInformational)
        #expect(state.lastHookEventAt == Fixtures.now)
        let inferred = SessionStateMachine.reduce(state, .inferred(.promptSubmitted(text: "")), Fixtures.context(at: 1))
            .0
        #expect(inferred.status == .idle)
    }
}
