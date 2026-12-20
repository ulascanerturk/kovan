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
    /// An approval could only be typed into the terminal and the caller did not allow keystrokes
    /// (ADR-0036 item 8). Nothing was typed and the request still waits.
    case keystrokesNotAllowed
}

extension SessionStore {
    /// Gives every approval request among freshly normalized events an id of Kovan's own.
    ///
    /// The id an adapter derives is the CLI's tool-use id when the payload has one; the recorded
    /// `PermissionRequest` payloads have none, and the adapters fall back to the turn's id, which every request
    /// of a turn shares. Two different requests would then look like one. Whatever receives events from a hook
    /// calls this first, so that no identity check — the card, the autopilot, the hook that waits — ever
    /// compares an id that came from a payload.
    public nonisolated static func receiving(
        _ events: [AgentEvent], makeID: () -> String = { UUID().uuidString }
    ) -> [AgentEvent] {
        events.map { event in
            guard case .approvalRequested(var request) = event else { return event }
            request.id = makeID()
            return .approvalRequested(request)
        }
    }

    /// Answers the pending approval of a session on the user's behalf, for the assistant's autopilot
    /// (ADR-0027): through the waiting hook when there is one, else with the keys the agent's CLI takes at
    /// its own prompt. Either way the session counts as running again, as after a decision on the card;
    /// should typed keys have missed the prompt, the CLI's permission notice brings the request back.
    /// - Parameters:
    ///   - request: the identifier of the request the decision is meant for.
    ///   - allowsKeystrokes: whether the decision may be typed into the terminal when no hook waits. With
    ///     false, an allow that has no waiting hook is refused (``ApprovalAnswer/keystrokesNotAllowed``); a
    ///     deny may always be typed. The card's own path (``resolveApproval(_:_:request:)``) does not pass here.
    @discardableResult
    public func answerApproval(
        _ id: SessionID, _ decision: ApprovalDecision, request: String, allowsKeystrokes: Bool
    ) -> ApprovalAnswer {
        guard let runtime = sessions[id], runtime.status == .awaitingApproval, let process = runtime.process else {
            return .notWaiting
        }
        guard runtime.state.pendingApproval?.id == request else { return .superseded }
        if canDecide(id) {
            // The arming delay guards against a click aimed at what was on screen before; it does not
            // apply to an answer that names its request.
            runtime.decisionArmedAt = nil
            switch resolve(id, decision, request: request) {
            case .resolved: return .decided
            // The hook that waits belongs to another request: nothing is sent, nothing is typed.
            case .wrongRequest: return .superseded
            case .notDelivered: break
            }
        }
        if decision != .deny, !allowsKeystrokes { return .keystrokesNotAllowed }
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
        let request = runtime.state.pendingApproval?.id
        let wait = max(deadline.timeIntervalSince(dependencies.now()), 0)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            // The offer ran out: the hook is let go and the CLI shows its own prompt.
            guard let self, let runtime = self.sessions[id], runtime.decisionDeadline == deadline else { return }
            runtime.decisionDeadline = nil
            if let request { self.dependencies.releaseDecision(id, request) }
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
        resolve(id, decision, request: request) == .resolved
    }

    /// What ``resolve(_:_:request:)`` did.
    enum Resolution: Equatable {
        /// The hook took the decision and the session moved on.
        case resolved
        /// The card was not offering, the click was early or meant for another request, or the hook is gone.
        case notDelivered
        /// A hook waits, but for another request than the pending one.
        case wrongRequest
    }

    func resolve(_ id: SessionID, _ decision: ApprovalDecision, request: String?) -> Resolution {
        guard let runtime = sessions[id], canDecide(id), let pending = runtime.state.pendingApproval?.id else {
            return .notDelivered
        }
        if let request, pending != request { return .notDelivered }
        if let armedAt = runtime.decisionArmedAt, dependencies.now() < armedAt { return .notDelivered }
        runtime.decisionDeadline = nil
        switch dependencies.sendDecision(id, decision, pending) {
        case .delivered:
            reduce(runtime, .approvalResolved(decision))
            return .resolved
        case .noWaitingHook: return .notDelivered
        case .wrongRequest: return .wrongRequest
        }
    }
}
