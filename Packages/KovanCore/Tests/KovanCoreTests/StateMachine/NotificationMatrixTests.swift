import Foundation
import Testing

@testable import KovanCore

/// One cell of the notification policy matrix of sdd §12.3.
struct MatrixCell: Sendable, CustomTestStringConvertible {
    let name: String
    let from: SessionStatus
    let input: SessionInput
    let context: ReduceContext
    let expected: [SideEffect]

    var testDescription: String { name }
}

enum NotificationMatrix {
    static let long = Fixtures.now.addingTimeInterval(-60)

    static let cells: [MatrixCell] = [
        // -> awaitingApproval
        cell(
            "approval / visible", .running, .agent(.approvalRequested(Fixtures.request)), Fixtures.visible,
            [.showApprovalCard(Fixtures.request)]),
        cell(
            "approval / hidden", .running, .agent(.approvalRequested(Fixtures.request)), Fixtures.hidden,
            [.setSidebarBadge(.awaitingApproval), .playApprovalSound]),
        cell(
            "approval / background", .running, .agent(.approvalRequested(Fixtures.request)), Fixtures.background,
            [.postSystemNotification(.approvalRequested), .setDockBadge(raised: true)]),
        // -> awaitingInput
        cell("input / visible", .running, .agent(.awaitingInput(message: nil)), Fixtures.visible, []),
        cell(
            "input / hidden", .running, .agent(.awaitingInput(message: nil)), Fixtures.hidden,
            [.setSidebarBadge(.awaitingInput)]),
        cell(
            "input / background", .running, .agent(.awaitingInput(message: nil)), Fixtures.background,
            [.postSystemNotification(.inputRequested)]),
        // -> completed (a turn that ran 60 s)
        cell("completed / visible", .running, .agent(.turnCompleted), Fixtures.visible, []),
        cell("completed / hidden", .running, .agent(.turnCompleted), Fixtures.hidden, [.setUnreadMark(true)]),
        cell(
            "completed / background", .running, .agent(.turnCompleted), Fixtures.background,
            [.postSystemNotification(.completed)]),
        // -> failed
        cell(
            "failed / visible", .running, .agent(.turnFailed(message: "boom")), Fixtures.visible,
            [.showInlineFailure(message: "boom")]),
        cell(
            "failed / hidden", .running, .agent(.turnFailed(message: "boom")), Fixtures.hidden,
            [.setSidebarBadge(.failed)]),
        cell(
            "failed / background", .running, .agent(.turnFailed(message: "boom")), Fixtures.background,
            [.postSystemNotification(.failed)]),
    ]

    private static func cell(
        _ name: String, _ from: SessionStatus, _ input: SessionInput, _ context: ReduceContext,
        _ expected: [SideEffect]
    ) -> MatrixCell {
        MatrixCell(name: name, from: from, input: input, context: context, expected: expected)
    }
}

@Suite("Session state machine: notification matrix")
struct NotificationMatrixTests {
    @Test("each cell of the policy matrix yields exactly its side effects", arguments: NotificationMatrix.cells)
    func matrixCell(_ cell: MatrixCell) {
        let isCompletion = cell.input == .agent(.turnCompleted)
        let start = Fixtures.state(cell.from, turnStartedAt: isCompletion ? NotificationMatrix.long : nil)
        let (_, effects) = SessionStateMachine.reduce(start, cell.input, cell.context)
        #expect(effects == cell.expected)
    }

    @Test("the context columns are chosen from visibility and app activity")
    func columnSelection() {
        let table: [(visible: Bool, active: Bool, column: NotificationContext)] = [
            (true, true, .sessionVisible), (false, true, .sessionHidden),
            (true, false, .appInBackground), (false, false, .appInBackground),
        ]
        for row in table {
            let context = ReduceContext(now: Fixtures.now, isSessionVisible: row.visible, isAppActive: row.active)
            #expect(context.notificationContext == row.column)
        }
        #expect(Set(table.map(\.column)) == Set(NotificationContext.allCases))
    }

    @Test("a hidden session in a backgrounded app gets the unread mark and the long-turn notification")
    func hiddenAndBackground() {
        let context = ReduceContext(now: Fixtures.now, isSessionVisible: false, isAppActive: false)
        let start = Fixtures.state(.running, turnStartedAt: NotificationMatrix.long)
        let (next, effects) = SessionStateMachine.reduce(start, .agent(.turnCompleted), context)
        #expect(next.hasUnreadCompletion)
        #expect(effects == [.setUnreadMark(true), .postSystemNotification(.completed)])
    }

    @Test("a failure badge is removed when the session moves on")
    func failureBadgeCleared() {
        let (_, effects) = SessionStateMachine.reduce(
            Fixtures.state(.failed), .agent(.promptSubmitted(text: "retry")), Fixtures.hidden)
        #expect(effects == [.clearSidebarBadge])
    }

    @Test("a repeated completion does not notify twice")
    func repeatedCompletion() {
        let state = SessionState(status: .completed, hasUnreadCompletion: true)
        let (_, effects) = SessionStateMachine.reduce(state, .agent(.turnCompleted), Fixtures.background)
        #expect(effects.isEmpty)
    }

    @Test("a second approval request replaces the first and shows its own card")
    func secondApproval() {
        let second = ApprovalRequest(id: "req-2", toolName: "Edit", command: "edit a.swift")
        let (next, effects) = SessionStateMachine.reduce(
            Fixtures.state(.awaitingApproval), .agent(.approvalRequested(second)), Fixtures.visible)
        #expect(next.pendingApproval == second)
        #expect(effects == [.showApprovalCard(second)])
    }
}
