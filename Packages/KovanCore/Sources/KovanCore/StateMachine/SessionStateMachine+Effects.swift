import Foundation

extension SessionStateMachine {
    /// Moves the state to `move` and derives the side effects from the notification policy matrix.
    static func enter(_ move: Move, _ state: SessionState, _ context: ReduceContext) -> (SessionState, [SideEffect]) {
        var next = state
        var effects: [SideEffect] = []
        let changed = move.status != state.status
        if changed { effects += leaveEffects(from: state.status) }

        next.status = move.status
        next.pendingApproval = nil
        switch move {
        case .running:
            next.turnStartedAt = state.turnStartedAt ?? context.now
        case .awaitingApproval(let request):
            next.pendingApproval = request
            next.turnStartedAt = state.turnStartedAt ?? context.now
        case .awaitingInput:
            next.turnStartedAt = state.turnStartedAt ?? context.now
        case .idle, .completed, .failed, .exited:
            next.turnStartedAt = nil
        }

        if move == .completed && changed && !context.isSessionVisible {
            next.hasUnreadCompletion = true
            effects.append(.setUnreadMark(true))
        }
        if changed || move.status == .awaitingApproval {
            effects += entryEffects(move, turnStartedAt: state.turnStartedAt, context)
        }
        return (next, effects)
    }

    /// Effects that undo the attention markers of the status being left.
    private static func leaveEffects(from status: SessionStatus) -> [SideEffect] {
        switch status {
        case .awaitingApproval: [.dismissApprovalCard, .setDockBadge(raised: false), .clearSidebarBadge]
        case .awaitingInput, .failed: [.clearSidebarBadge]
        default: []
        }
    }

    /// The cell of sdd §12.3 for entering `move`'s status in the context's column.
    private static func entryEffects(_ move: Move, turnStartedAt: Date?, _ context: ReduceContext) -> [SideEffect] {
        let column = context.notificationContext
        switch move {
        case .awaitingApproval(let request):
            switch column {
            case .sessionVisible: return [.showApprovalCard(request)]
            case .sessionHidden: return [.setSidebarBadge(.awaitingApproval), .playApprovalSound]
            case .appInBackground: return [.postSystemNotification(.approvalRequested), .setDockBadge(raised: true)]
            }
        case .awaitingInput:
            switch column {
            case .sessionVisible: return []
            case .sessionHidden: return [.setSidebarBadge(.awaitingInput)]
            case .appInBackground: return [.postSystemNotification(.inputRequested)]
            }
        case .completed:
            // The unread dot of the "hidden" column is the `setUnreadMark` effect added by the caller.
            guard column == .appInBackground, let started = turnStartedAt,
                context.now.timeIntervalSince(started) >= context.completionNotificationThreshold
            else { return [] }
            return [.postSystemNotification(.completed)]
        case .failed(let message):
            switch column {
            case .sessionVisible: return [.showInlineFailure(message: message)]
            case .sessionHidden: return [.setSidebarBadge(.failed)]
            case .appInBackground: return [.postSystemNotification(.failed)]
            }
        case .idle, .running, .exited:
            return []
        }
    }
}
