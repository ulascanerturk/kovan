import Foundation
import KovanCore

/// The autopilot's decision log, the writing side (F7-CORE-02, ADR-0036 item 11, design §15.11).
///
/// A row is metadata only (see ``AutopilotDecisionRecord``). Rows are written only while the autopilot is on, the
/// user keeps the log and the app injected one; otherwise no code of this file calls the log. A row is written
/// after the action, off the main actor: it can neither delay nor change the action, and a failed write leaves one
/// line without content in the app log.
extension AppModel {
    // MARK: Preference

    /// Turns the decision log on or off. Rows that exist stay until the user deletes them or they are 30 days old.
    public func setKeepsAutopilotDecisions(_ keeps: Bool) {
        keepsAutopilotDecisions = keeps
    }

    /// Opens the decision log screen (assistant panel, palette, File menu).
    public func openAutopilotDecisions() {
        onOpenAutopilotDecisions?()
    }

    /// Whether a decision made now is written down.
    var recordsAutopilotDecisions: Bool {
        autopilot.isOn && keepsAutopilotDecisions && decisionLog != nil
    }

    // MARK: Capturing

    /// What a row says about the request, copied on the main actor at the moment of the decision.
    struct DecisionContext: Sendable {
        let log: any AutopilotDecisionLog
        let timestamp: Date
        let session: SessionID
        let group: GroupID
        let agent: AgentKind
        let toolName: String
        let toolKind: ToolKind
    }

    /// The facts for a row about the request a session waits on, or nil when nothing is recorded now. Capturing
    /// nothing is what makes "off" mean that the log is not called at all.
    func decisionContext(for id: SessionID, request: ApprovalRequest) -> DecisionContext? {
        guard recordsAutopilotDecisions, let log = decisionLog, let runtime = sessions.sessions[id],
            runtime.meta.agent != .none
        else { return nil }
        return DecisionContext(
            log: log, timestamp: autopilot.now(), session: id, group: runtime.meta.groupID,
            agent: runtime.meta.agent, toolName: request.toolName, toolKind: request.call?.kind ?? .other)
    }

    // MARK: Writing

    /// Writes a row for a decision that was made. With `verdict` the rules' answer is known; otherwise `plan` is
    /// evaluated now, off the main actor, with the same deadline and fallbacks as the autopilot's own verdicts.
    func logDecision(
        _ context: DecisionContext, verdict: PolicyVerdict? = nil, plan: AutopilotPolicyPlan? = nil,
        decidedBy: AutopilotDecisionRecord.Decider, outcome: AutopilotDecisionRecord.Outcome
    ) {
        Task { [weak self] in
            guard let self else { return }
            let answer: PolicyVerdict
            if let verdict {
                answer = verdict
            } else if let plan {
                answer = await autopilotVerdict(of: plan)
            } else {
                return
            }
            let record = AutopilotDecisionRecord(
                timestamp: context.timestamp, sessionID: context.session, groupID: context.group,
                agent: context.agent, toolName: context.toolName, toolKind: context.toolKind,
                policyVerdict: answer, decidedBy: decidedBy, outcome: outcome)
            let log = context.log
            Task.detached(priority: .utility) {
                do {
                    try await log.append(record)
                } catch {
                    NSLog("Kovan: a decision of the autopilot could not be written to its log")
                }
            }
        }
    }

    /// The user's decision on the card. It goes through exactly as without a log; while the autopilot is on and the
    /// log is kept, the rules' answer for the request is worked out afterwards from a copy taken before the decision.
    /// - Returns: whether the decision was made.
    @discardableResult
    func decideOnCard(_ id: SessionID, _ decision: ApprovalDecision, request: String) -> Bool {
        var captured: (DecisionContext, AutopilotPolicyPlan)?
        if let pending = sessions.sessions[id]?.state.pendingApproval, pending.id == request,
            let context = decisionContext(for: id, request: pending), let plan = autopilotPolicyPlan(for: id)
        {
            captured = (context, plan)
        }
        let made = sessions.resolveApproval(id, decision, request: request)
        if made, let (context, plan) = captured {
            logDecision(context, plan: plan, decidedBy: .user, outcome: decision == .deny ? .denied : .approved)
        }
        return made
    }

    // MARK: Retention

    /// Deletes the rows older than 30 days now and then once every `interval`, whether the log is kept or not.
    /// - Parameters:
    ///   - interval: the time between two purges (a day).
    ///   - now: the clock the cutoff is measured with.
    public func startDecisionRetention(
        interval: Duration = .seconds(24 * 60 * 60), now: @escaping @Sendable () -> Date = Date.init
    ) {
        decisionRetentionLoop?.cancel()
        guard let log = decisionLog else { return }
        decisionRetentionLoop = Task {
            while !Task.isCancelled {
                let cutoff = now().addingTimeInterval(-AutopilotDecisionRecord.retention)
                do {
                    _ = try await log.purge(olderThan: cutoff)
                } catch {
                    NSLog("Kovan: old decisions of the autopilot could not be purged")
                }
                try? await Task.sleep(for: interval)
            }
        }
    }

    /// Stops the purges.
    public func stopDecisionRetention() {
        decisionRetentionLoop?.cancel()
        decisionRetentionLoop = nil
    }

    // MARK: Diagnostics

    /// The log in numbers for the diagnostic bundle; nil when the app has no log.
    func decisionCounts() async -> DiagnosticDecisionCounts? {
        guard let log = decisionLog else { return nil }
        let records = (try? await log.records()) ?? []
        let total = (try? await log.count()) ?? records.count
        return DiagnosticDecisionCounts(isOn: keepsAutopilotDecisions, records: records, total: total)
    }
}
