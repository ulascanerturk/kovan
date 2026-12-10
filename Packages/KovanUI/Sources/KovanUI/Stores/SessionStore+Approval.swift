import Foundation
import KovanCore

extension SessionStore {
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
