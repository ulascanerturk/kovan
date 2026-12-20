import Foundation

/// The pure session state machine of sdd §12 and ADR-0013.
///
/// `reduce` performs no I/O, reads no clock and touches no store: time and visibility arrive in
/// ``ReduceContext``, and notifications, badges, sound and the unread mark leave as ``SideEffect`` values.
/// An input with no transition from the current status leaves the state unchanged and never traps.
public enum SessionStateMachine {
    /// How long a hook event (or an OSC transition, for heuristics) outranks lower-priority inputs.
    public static let priorityWindow: TimeInterval = 30

    /// Applies one input to a session state.
    ///
    /// Priority: hook events (`.agent`) over OSC signals (`.terminal`) over heuristics (`.inferred`).
    /// `exited` is terminal and absorbs every input.
    /// - Returns: the next state and the side effects the store must apply.
    public static func reduce(
        _ state: SessionState,
        _ input: SessionInput,
        _ context: ReduceContext
    ) -> (SessionState, [SideEffect]) {
        guard state.status != .exited else { return (state, []) }
        switch input {
        case .agent(let event):
            var next = state
            // Only events that can carry a status open the priority window: the status line's data
            // arrives every few seconds and would otherwise keep the heuristics silent for good.
            if !event.isInformational { next.lastHookEventAt = context.now }
            guard !isUnrelatedToolResult(event, state),
                let move = move(for: event, from: state.status)
            else { return (next, []) }
            return enter(move, next, context)
        case .inferred(let event):
            guard !isRecent(state.lastHookEventAt, context), !isRecent(state.lastTerminalSignalAt, context),
                !isUnrelatedToolResult(event, state),
                let move = move(for: event, from: state.status)
            else { return (state, []) }
            return enter(move, state, context)
        case .terminal(let signal):
            guard !isRecent(state.lastHookEventAt, context), let move = move(for: signal, from: state.status)
            else { return (state, []) }
            var next = state
            next.lastTerminalSignalAt = context.now
            return enter(move, next, context)
        case .approvalResolved:
            guard state.status == .awaitingApproval else { return (state, []) }
            return enter(.running, state, context)
        case .viewed:
            return view(state)
        case .processExited:
            return enter(.exited, state, context)
        }
    }

    /// True for a `toolDidRun` that cannot be the call a pending approval waits for. While a request is pending the
    /// CLI still shows its prompt; a tool that finished meanwhile (a parallel subagent's, or another call of the
    /// same tool) must not release it. A different tool name is unrelated. With the same name, when both the
    /// pending request and the event carry the structured call, they must be the same call
    /// (``ToolCall/isSameCall(as:)``); when either carries none, the name alone decides.
    static func isUnrelatedToolResult(_ event: AgentEvent, _ state: SessionState) -> Bool {
        guard state.status == .awaitingApproval, let pending = state.pendingApproval,
            case .toolDidRun(let name, _, let finished) = event
        else { return false }
        guard name == pending.toolName else { return true }
        guard let awaited = pending.call, let finished else { return false }
        return !awaited.isSameCall(as: finished)
    }

    /// Whether `date` lies within the priority window before `context.now` (a future date counts as recent).
    static func isRecent(_ date: Date?, _ context: ReduceContext) -> Bool {
        guard let date else { return false }
        return context.now.timeIntervalSince(date) < priorityWindow
    }

    /// The user looked at the session: clear the unread mark, `completed` becomes `idle`, a pending
    /// approval gets its card.
    private static func view(_ state: SessionState) -> (SessionState, [SideEffect]) {
        var next = state
        var effects: [SideEffect] = []
        if state.hasUnreadCompletion {
            next.hasUnreadCompletion = false
            effects.append(.setUnreadMark(false))
        }
        if state.status == .completed {
            next.status = .idle
        }
        if state.status == .awaitingApproval, let request = state.pendingApproval {
            effects += [.showApprovalCard(request), .clearSidebarBadge, .setDockBadge(raised: false)]
        }
        return (next, effects)
    }
}

/// A transition target; the payload carries what the entry needs.
enum Move: Equatable {
    case idle
    case running
    case awaitingApproval(ApprovalRequest)
    case awaitingInput
    case completed
    case failed(message: String?)
    case exited

    var status: SessionStatus {
        switch self {
        case .idle: .idle
        case .running: .running
        case .awaitingApproval: .awaitingApproval
        case .awaitingInput: .awaitingInput
        case .completed: .completed
        case .failed: .failed
        case .exited: .exited
        }
    }
}

extension SessionStateMachine {
    /// The transition table for agent events (hook or inferred) from a live status; nil means "no transition".
    ///
    /// Hook events are authoritative (ADR-0013 §3): a missed event never locks the machine, so
    /// `promptSubmitted`, `turnCompleted`, `turnFailed` and `approvalRequested` apply from every live status.
    static func move(for event: AgentEvent, from status: SessionStatus) -> Move? {
        switch event {
        case .sessionStarted:
            return status == .starting ? .idle : nil
        case .sessionEnded:
            return .idle
        case .promptSubmitted:
            return .running
        case .toolDidRun:
            return status == .awaitingApproval ? .running : nil
        case .approvalRequested(let request):
            return .awaitingApproval(request)
        case .awaitingInput:
            return status == .running ? .awaitingInput : nil
        case .turnCompleted:
            return .completed
        case .turnFailed(let message):
            return .failed(message: message)
        case .toolWillRun, .contextUpdated, .modelChanged, .notification, .compacting, .accountUsageUpdated:
            return nil
        }
    }

    /// The transition table for OSC signals from a live status; nil means "no transition".
    static func move(for signal: TerminalSignal, from status: SessionStatus) -> Move? {
        switch signal {
        case .promptStart:
            return status == .starting ? .idle : nil
        case .commandExecuted:
            switch status {
            case .starting, .idle, .completed, .failed: return .running
            default: return nil
            }
        case .commandFinished(let exitCode):
            guard status == .running else { return nil }
            return (exitCode ?? 0) == 0 ? .completed : .failed(message: nil)
        default:
            return nil
        }
    }
}

extension AgentEvent {
    /// Data about the session that never moves its status: model, context and account usage — what
    /// Claude Code's status line reports. Such an event does not count as a sign that hooks work (sdd 12.2).
    public var isInformational: Bool {
        switch self {
        case .contextUpdated, .modelChanged, .accountUsageUpdated: true
        default: false
        }
    }
}
