import Foundation
import Testing

@testable import KovanCore

@Suite("Session state machine: priority, unread and the 30 s rule")
struct PriorityAndUnreadTests {
    /// Offsets in seconds since the last hook event, and whether heuristics are still blocked.
    static let hookWindow: [(offset: TimeInterval, blocked: Bool)] = [
        (0, true), (10, true), (29.9, true), (30, false), (60, false),
    ]

    @Test("a recent hook event blocks OSC signals and inferences", arguments: hookWindow)
    func hookBlocksLowerPriority(_ item: (offset: TimeInterval, blocked: Bool)) {
        let state = SessionState(status: .idle, lastHookEventAt: Fixtures.now)
        let context = Fixtures.context(at: item.offset)
        let osc = SessionStateMachine.reduce(state, .terminal(.commandExecuted), context).0
        let inferred = SessionStateMachine.reduce(state, .inferred(.promptSubmitted(text: "x")), context).0
        #expect((osc.status == .idle) == item.blocked)
        #expect((inferred.status == .idle) == item.blocked)
    }

    @Test("a hook event always applies, whatever came before it")
    func hookBeatsEverything() {
        let state = SessionState(status: .idle, lastHookEventAt: Fixtures.now, lastTerminalSignalAt: Fixtures.now)
        let next = SessionStateMachine.reduce(state, .agent(.promptSubmitted(text: "x")), Fixtures.context(at: 1)).0
        #expect(next.status == .running)
    }

    @Test("an OSC transition blocks inferences for 30 s but not further OSC signals")
    func terminalBeatsInferred() {
        let state = SessionState(status: .idle, lastTerminalSignalAt: Fixtures.now)
        let blocked = SessionStateMachine.reduce(
            state, .inferred(.promptSubmitted(text: "x")), Fixtures.context(at: 10))
        #expect(blocked.0.status == .idle)
        let late = SessionStateMachine.reduce(state, .inferred(.promptSubmitted(text: "x")), Fixtures.context(at: 30))
        #expect(late.0.status == .running)
        let osc = SessionStateMachine.reduce(state, .terminal(.commandExecuted), Fixtures.context(at: 10))
        #expect(osc.0.status == .running)
    }

    @Test("an applied OSC signal records its time; an unmapped one does not")
    func terminalRecordsTime() {
        let applied = SessionStateMachine.reduce(
            Fixtures.state(.idle), .terminal(.commandExecuted), Fixtures.context(at: 3)
        ).0
        #expect(applied.lastTerminalSignalAt == Fixtures.now.addingTimeInterval(3))
        let ignored = SessionStateMachine.reduce(Fixtures.state(.idle), .terminal(.bell), Fixtures.context(at: 3)).0
        #expect(ignored.lastTerminalSignalAt == nil)
    }

    @Test("an inference does not touch the hook or OSC timestamps")
    func inferenceLeavesTimestamps() {
        let next = SessionStateMachine.reduce(Fixtures.state(.idle), .inferred(.turnCompleted), Fixtures.visible).0
        #expect(next.status == .completed)
        #expect(next.lastHookEventAt == nil && next.lastTerminalSignalAt == nil)
    }

    @Test("without any hook event heuristics and OSC signals work")
    func noHookNoBlock() {
        #expect(
            SessionStateMachine.reduce(Fixtures.state(.idle), .terminal(.commandExecuted), Fixtures.visible).0.status
                == .running)
        #expect(
            SessionStateMachine.reduce(Fixtures.state(.idle), .inferred(.turnCompleted), Fixtures.visible).0.status
                == .completed)
    }

    // MARK: Unread

    @Test("completing while hidden sets the unread mark; while visible it does not")
    func unreadOnCompletion() {
        let hiddenNext = SessionStateMachine.reduce(Fixtures.state(.running), .agent(.turnCompleted), Fixtures.hidden)
        #expect(hiddenNext.0.hasUnreadCompletion)
        #expect(hiddenNext.1.contains(.setUnreadMark(true)))
        let visibleNext = SessionStateMachine.reduce(Fixtures.state(.running), .agent(.turnCompleted), Fixtures.visible)
        #expect(!visibleNext.0.hasUnreadCompletion)
        #expect(visibleNext.0.status == .completed)
    }

    @Test("viewing clears the unread mark and moves completed to idle")
    func viewingClearsUnread() {
        let state = SessionState(status: .completed, hasUnreadCompletion: true)
        let (next, effects) = SessionStateMachine.reduce(state, .viewed, Fixtures.visible)
        #expect(next.status == .idle)
        #expect(!next.hasUnreadCompletion)
        #expect(effects == [.setUnreadMark(false)])
    }

    @Test("viewing a running session with an old unread mark clears only the mark")
    func viewingWhileRunning() {
        let state = SessionState(status: .running, hasUnreadCompletion: true)
        let (next, effects) = SessionStateMachine.reduce(state, .viewed, Fixtures.visible)
        #expect(next.status == .running)
        #expect(!next.hasUnreadCompletion)
        #expect(effects == [.setUnreadMark(false)])
    }

    @Test("viewing a session that waits for approval shows its card")
    func viewingShowsPendingApproval() {
        let (next, effects) = SessionStateMachine.reduce(Fixtures.state(.awaitingApproval), .viewed, Fixtures.visible)
        #expect(next.status == .awaitingApproval)
        #expect(effects == [.showApprovalCard(Fixtures.request), .clearSidebarBadge, .setDockBadge(raised: false)])
    }

    @Test("the unread mark survives a new turn until the session is viewed")
    func unreadSurvivesNewTurn() {
        let state = SessionState(status: .completed, hasUnreadCompletion: true)
        let next = SessionStateMachine.reduce(state, .agent(.promptSubmitted(text: "again")), Fixtures.hidden).0
        #expect(next.status == .running)
        #expect(next.hasUnreadCompletion)
    }

    // MARK: Turn length

    @Test("a turn starts when the prompt is submitted and keeps its start across approvals")
    func turnStart() {
        let started = SessionStateMachine.reduce(
            Fixtures.state(.idle), .agent(.promptSubmitted(text: "go")), Fixtures.context(at: 0)
        ).0
        #expect(started.turnStartedAt == Fixtures.now)
        let asked = SessionStateMachine.reduce(
            started, .agent(.approvalRequested(Fixtures.request)), Fixtures.context(at: 4)
        ).0
        #expect(asked.turnStartedAt == Fixtures.now)
        let resumed = SessionStateMachine.reduce(asked, .approvalResolved(.allowOnce), Fixtures.context(at: 9)).0
        #expect(resumed.turnStartedAt == Fixtures.now)
        let done = SessionStateMachine.reduce(resumed, .agent(.turnCompleted), Fixtures.context(at: 12)).0
        #expect(done.turnStartedAt == nil)
    }

    /// Turn length in seconds and whether a background completion posts a notification.
    static let turnLengths: [(length: TimeInterval, notifies: Bool)] = [
        (0, false), (29.9, false), (30, true), (300, true),
    ]

    @Test("only turns of at least 30 s notify a backgrounded app", arguments: turnLengths)
    func completionThreshold(_ item: (length: TimeInterval, notifies: Bool)) {
        let state = Fixtures.state(.running, turnStartedAt: Fixtures.now)
        let context = Fixtures.context(at: item.length, visible: true, active: false)
        let (_, effects) = SessionStateMachine.reduce(state, .agent(.turnCompleted), context)
        #expect(effects.contains(.postSystemNotification(.completed)) == item.notifies)
    }

    @Test("a completion with an unknown turn start never notifies")
    func unknownTurnStart() {
        let context = Fixtures.context(at: 500, visible: true, active: false)
        let (_, effects) = SessionStateMachine.reduce(Fixtures.state(.running), .agent(.turnCompleted), context)
        #expect(effects.isEmpty)
    }

    @Test("the threshold comes from the context")
    func customThreshold() {
        let state = Fixtures.state(.running, turnStartedAt: Fixtures.now)
        let context = ReduceContext(
            now: Fixtures.now.addingTimeInterval(5), isSessionVisible: true, isAppActive: false,
            completionNotificationThreshold: 5)
        #expect(
            SessionStateMachine.reduce(state, .agent(.turnCompleted), context).1 == [
                .postSystemNotification(.completed)
            ])
    }
}
