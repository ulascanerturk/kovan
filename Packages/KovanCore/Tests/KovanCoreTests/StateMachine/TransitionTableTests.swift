import Foundation
import Testing

@testable import KovanCore

/// One row of the transition table: an input and the statuses it moves, `from -> to`.
/// Statuses absent from `moves` must stay unchanged and produce no side effect.
struct TransitionRow: Sendable {
    let name: String
    let input: SessionInput
    let moves: [SessionStatus: SessionStatus]

    /// A row that moves every live status to `target`.
    static func everywhere(_ name: String, _ input: SessionInput, to target: SessionStatus) -> TransitionRow {
        TransitionRow(
            name: name, input: input,
            moves: Dictionary(uniqueKeysWithValues: Fixtures.liveStatuses.map { ($0, target) }))
    }

    /// A row that never moves anything.
    static func none(_ name: String, _ input: SessionInput) -> TransitionRow {
        TransitionRow(name: name, input: input, moves: [:])
    }
}

/// One (status x input) pair with its expected outcome.
struct TransitionCase: Sendable, CustomTestStringConvertible {
    let row: TransitionRow
    let from: SessionStatus

    var expected: SessionStatus { row.moves[from] ?? from }
    var testDescription: String { "\(from.rawValue) + \(row.name) -> \(expected.rawValue)" }
}

enum TransitionTable {
    static let agentRows: [TransitionRow] = [
        TransitionRow(
            name: "sessionStarted", input: .agent(.sessionStarted(agentSessionID: "a", model: nil, source: .startup)),
            moves: [.starting: .idle]),
        .everywhere("sessionEnded", .agent(.sessionEnded(reason: nil)), to: .idle),
        .everywhere("promptSubmitted", .agent(.promptSubmitted(text: "hi")), to: .running),
        .none("toolWillRun", .agent(.toolWillRun(name: "Edit", input: ToolInputSummary()))),
        TransitionRow(
            name: "toolDidRun", input: .agent(.toolDidRun(name: "Bash", ok: true)), moves: [.awaitingApproval: .running]
        ),
        // The table's pending request carries no structured call, so a result that carries one is matched by name.
        TransitionRow(
            name: "toolDidRun with its call",
            input: .agent(.toolDidRun(name: "Bash", ok: true, call: ToolCall(kind: .shell, commandText: "make"))),
            moves: [.awaitingApproval: .running]),
        .none(
            "toolWillRun with its call",
            .agent(
                .toolWillRun(
                    name: "Bash", input: ToolInputSummary(), call: ToolCall(kind: .shell, commandText: "make")))),
        .everywhere("approvalRequested", .agent(.approvalRequested(Fixtures.request)), to: .awaitingApproval),
        TransitionRow(
            name: "awaitingInput", input: .agent(.awaitingInput(message: nil)), moves: [.running: .awaitingInput]),
        .everywhere("turnCompleted", .agent(.turnCompleted), to: .completed),
        .everywhere("turnFailed", .agent(.turnFailed(message: "boom")), to: .failed),
        .none("contextUpdated", .agent(.contextUpdated(ContextUsage(usedTokens: 1)))),
        .none("modelChanged", .agent(.modelChanged(Fixtures.model))),
        .none("notification", .agent(.notification(title: nil, body: "b"))),
        .none("compacting", .agent(.compacting)),
        .none("accountUsageUpdated", .agent(.accountUsageUpdated(AccountUsage(windows: [])))),
    ]

    /// The same events delivered as heuristic inferences must follow the same table.
    static let inferredRows: [TransitionRow] = agentRows.compactMap { row in
        guard case .agent(let event) = row.input else { return nil }
        return TransitionRow(name: "inferred \(row.name)", input: .inferred(event), moves: row.moves)
    }

    static let terminalRows: [TransitionRow] = [
        TransitionRow(name: "promptStart", input: .terminal(.promptStart), moves: [.starting: .idle]),
        .none("commandStart", .terminal(.commandStart)),
        TransitionRow(
            name: "commandExecuted", input: .terminal(.commandExecuted),
            moves: [.starting: .running, .idle: .running, .completed: .running, .failed: .running]),
        TransitionRow(
            name: "commandFinished(0)", input: .terminal(.commandFinished(exitCode: 0)), moves: [.running: .completed]),
        TransitionRow(
            name: "commandFinished(2)", input: .terminal(.commandFinished(exitCode: 2)), moves: [.running: .failed]),
        TransitionRow(
            name: "commandFinished(nil)", input: .terminal(.commandFinished(exitCode: nil)),
            moves: [.running: .completed]),
        .none("title", .terminal(.title("t"))),
        .none("workingDirectory", .terminal(.workingDirectory(URL(fileURLWithPath: "/tmp")))),
        .none("notification", .terminal(.notification(title: nil, body: "b"))),
        .none("progress", .terminal(.progress(state: .normal, percent: 10))),
        .none("bell", .terminal(.bell)),
        .none("hyperlink", .terminal(.hyperlink(URL(fileURLWithPath: "/tmp")))),
        .none("clipboardWrite", .terminal(.clipboardWrite("x"))),
    ]

    static let userRows: [TransitionRow] =
        ApprovalDecision.allCases.map {
            TransitionRow(
                name: "approvalResolved(\($0.rawValue))", input: .approvalResolved($0),
                moves: [.awaitingApproval: .running])
        } + [
            TransitionRow(name: "viewed", input: .viewed, moves: [.completed: .idle]),
            .everywhere("processExited(0)", .processExited(exitCode: 0), to: .exited),
            .everywhere("processExited(1)", .processExited(exitCode: 1), to: .exited),
            .everywhere("processExited(nil)", .processExited(exitCode: nil), to: .exited),
        ]

    static let rows = agentRows + inferredRows + terminalRows + userRows

    /// Every (status x input) pair of the table, `exited` included.
    static let cases: [TransitionCase] = rows.flatMap { row in
        SessionStatus.allCases.map { TransitionCase(row: row, from: $0) }
    }
}

@Suite("Session state machine: transition table")
struct TransitionTableTests {
    @Test("every status x input pair lands on the table's status", arguments: TransitionTable.cases)
    func tableRow(_ item: TransitionCase) {
        let (next, effects) = SessionStateMachine.reduce(Fixtures.state(item.from), item.row.input, Fixtures.visible)
        #expect(next.status == item.expected)
        // Viewing a session that waits for approval keeps its status but shows the card (tested separately).
        let showsCard = item.row.input == .viewed && item.from == .awaitingApproval
        if item.row.moves[item.from] == nil && !showsCard {
            #expect(effects.isEmpty, "an undefined pair must not produce side effects")
        }
    }

    @Test("the table covers all 8 statuses for every input")
    func tableIsTotal() {
        #expect(TransitionTable.cases.count == TransitionTable.rows.count * SessionStatus.allCases.count)
        #expect(SessionStatus.allCases.count == 8)
    }

    @Test("exited absorbs every input unchanged", arguments: TransitionTable.rows)
    func exitedIsTerminal(_ row: TransitionRow) {
        let exited = SessionState(status: .exited, hasUnreadCompletion: true, lastHookEventAt: Fixtures.now)
        let (next, effects) = SessionStateMachine.reduce(exited, row.input, Fixtures.hidden)
        #expect(next == exited)
        #expect(effects.isEmpty)
    }

    @Test(
        "processExited from every status ends in exited and drops the pending approval",
        arguments: Fixtures.liveStatuses)
    func processExitedFromEveryStatus(_ status: SessionStatus) {
        let start = Fixtures.state(status, turnStartedAt: Fixtures.now)
        let (next, _) = SessionStateMachine.reduce(start, .processExited(exitCode: 0), Fixtures.visible)
        #expect(next.status == .exited)
        #expect(next.pendingApproval == nil)
        #expect(next.turnStartedAt == nil)
    }

    @Test("leaving awaitingApproval removes the card, the Dock badge and the sidebar badge")
    func leavingApprovalClearsMarkers() {
        let start = Fixtures.state(.awaitingApproval)
        let (next, effects) = SessionStateMachine.reduce(start, .approvalResolved(.allowOnce), Fixtures.visible)
        #expect(next.status == .running)
        #expect(next.pendingApproval == nil)
        #expect(effects == [.dismissApprovalCard, .setDockBadge(raised: false), .clearSidebarBadge])
    }

    @Test("a restored session loads as exited and keeps only the unread mark")
    func restoredState() {
        let state = SessionState.restored(hasUnreadCompletion: true)
        #expect(state.status == .exited)
        #expect(state.hasUnreadCompletion)
        #expect(state.pendingApproval == nil && state.lastHookEventAt == nil && state.turnStartedAt == nil)
    }

    @Test("a hook event always records its time, even when it moves nothing")
    func hookEventRecordsTime() {
        let (next, effects) = SessionStateMachine.reduce(
            Fixtures.state(.idle), .agent(.compacting), Fixtures.context(at: 5))
        #expect(next.status == .idle)
        #expect(next.lastHookEventAt == Fixtures.now.addingTimeInterval(5))
        #expect(effects.isEmpty)
    }
}

@Suite("Session state machine: a finished tool and a pending approval")
struct PendingApprovalToolResultTests {
    private func reduce(_ input: SessionInput, from status: SessionStatus = .awaitingApproval) -> SessionState {
        SessionStateMachine.reduce(Fixtures.state(status), input, Fixtures.visible).0
    }

    @Test("a result of the awaited tool settles the approval", arguments: [true, false])
    func matchingTool(ok: Bool) {
        let next = reduce(.agent(.toolDidRun(name: Fixtures.request.toolName, ok: ok)))
        #expect(next.status == .running)
        #expect(next.pendingApproval == nil)
    }

    @Test("a result of another tool leaves the approval pending", arguments: ["Edit", "Read", "bash", ""])
    func unrelatedTool(name: String) {
        let next = reduce(.agent(.toolDidRun(name: name, ok: true)))
        #expect(next.status == .awaitingApproval)
        #expect(next.pendingApproval == Fixtures.request)
    }

    @Test("the same holds for an inferred result")
    func inferred() {
        #expect(reduce(.inferred(.toolDidRun(name: "Edit", ok: true))).status == .awaitingApproval)
        #expect(reduce(.inferred(.toolDidRun(name: "Bash", ok: true))).status == .running)
    }

    @Test("an unrelated result still counts as a hook event")
    func hookEventTime() {
        let next = reduce(.agent(.toolDidRun(name: "Edit", ok: true)))
        #expect(next.lastHookEventAt == Fixtures.visible.now)
    }

    @Test("without a pending request the old rule stands: a result leaves awaitingApproval")
    func noPending() {
        var state = Fixtures.state(.awaitingApproval)
        state.pendingApproval = nil
        let next = SessionStateMachine.reduce(state, .agent(.toolDidRun(name: "Edit", ok: true)), Fixtures.visible).0
        #expect(next.status == .running)
    }

    @Test("the user's decision still settles it")
    func decision() {
        #expect(reduce(.approvalResolved(.allowOnce)).status == .running)
    }
}
