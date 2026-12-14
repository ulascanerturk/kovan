import Foundation
import KovanCore

/// What became of a decision the assistant's autopilot gave for a session's pending approval (ADR-0027).
public enum ApprovalAnswer: Sendable, Equatable {
    /// The waiting hook took the decision: the same path as the card.
    case decided
    /// No hook waited: the decision was typed at the CLI's own prompt.
    case typed
    /// The session does not wait for an approval (any more).
    case notWaiting
    /// The session waits on another request than the one the decision was meant for.
    case superseded
    /// Neither a hook waits nor can the CLI's prompt be answered with keys.
    case unavailable
}

extension SessionStore {
    /// Answers the pending approval of a session on the user's behalf, for the assistant's autopilot
    /// (ADR-0027): through the waiting hook when there is one, else with the keys the agent's CLI takes at
    /// its own prompt. Either way the session counts as running again, as after a decision on the card;
    /// should typed keys have missed the prompt, the CLI's permission notice brings the request back.
    /// - Parameter request: the identifier of the request the decision is meant for.
    @discardableResult
    public func answerApproval(_ id: SessionID, _ decision: ApprovalDecision, request: String) -> ApprovalAnswer {
        guard let runtime = sessions[id], runtime.status == .awaitingApproval, let process = runtime.process else {
            return .notWaiting
        }
        guard runtime.state.pendingApproval?.id == request else { return .superseded }
        if canDecide(id) {
            // The arming delay guards against a click aimed at what was on screen before; it does not
            // apply to an answer that names its request.
            runtime.decisionArmedAt = nil
            if resolveApproval(id, decision, request: request) { return .decided }
        }
        guard let keys = dependencies.approvalKeystrokes(runtime.meta.agent, decision), !keys.isEmpty else {
            return .unavailable
        }
        process.write(keys)
        reduce(runtime, .approvalResolved(decision))
        return .typed
    }

    /// How long after a request appears on the card a click starts to count.
    public static var decisionArmingDelay: TimeInterval { 0.4 }

    /// The approval request the session is waiting on can be answered on Kovan's card until `deadline`:
    /// the hook that reported it waits for the answer. Called by the app right after it applied the
    /// request; without this call the card only says that the decision is made in the terminal.
    /// - Parameter armedAfter: how long clicks are ignored first (see ``decisionArmingDelay``).
    public func approvalAwaitsDecision(
        _ id: SessionID, until deadline: Date, armedAfter: TimeInterval = SessionStore.decisionArmingDelay
    ) {
        guard let runtime = sessions[id], runtime.status == .awaitingApproval else { return }
        runtime.decisionDeadline = deadline
        runtime.decisionArmedAt = dependencies.now().addingTimeInterval(armedAfter)
        let wait = max(deadline.timeIntervalSince(dependencies.now()), 0)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            // The offer ran out: the hook is let go and the CLI shows its own prompt.
            guard let self, let runtime = self.sessions[id], runtime.decisionDeadline == deadline else { return }
            runtime.decisionDeadline = nil
            self.dependencies.releaseDecision(id)
        }
    }

    /// The app answered the waiting hook itself (a newer request took its place): the card stops
    /// offering a decision until the next call of ``approvalAwaitsDecision(_:until:armedAfter:)``.
    public func withdrawDecisionOffer(_ id: SessionID) {
        sessions[id]?.decisionDeadline = nil
    }

    /// Whether the pending approval of a session can be answered on the card right now.
    public func canDecide(_ id: SessionID) -> Bool {
        guard let runtime = sessions[id], runtime.status == .awaitingApproval,
            let deadline = runtime.decisionDeadline
        else { return false }
        return dependencies.now() < deadline
    }

    /// Answers the pending approval of a session from the card (design §15.5).
    ///
    /// Returns false when the answer does not count or could not be delivered: the click came before
    /// the request was armed or was meant for another request (nothing changes), or the hook stopped
    /// waiting (the card stops offering the buttons and the CLI's prompt decides).
    /// - Parameter request: the identifier of the request the card showed when it was clicked.
    @discardableResult
    public func resolveApproval(_ id: SessionID, _ decision: ApprovalDecision, request: String? = nil) -> Bool {
        guard let runtime = sessions[id], canDecide(id) else { return false }
        if let request, runtime.state.pendingApproval?.id != request { return false }
        if let armedAt = runtime.decisionArmedAt, dependencies.now() < armedAt { return false }
        runtime.decisionDeadline = nil
        guard dependencies.sendDecision(id, decision) else { return false }
        reduce(runtime, .approvalResolved(decision))
        return true
    }
}
