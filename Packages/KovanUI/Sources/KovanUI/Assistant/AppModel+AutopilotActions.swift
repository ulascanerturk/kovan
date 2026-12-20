import Foundation
import KovanAgents
import KovanCore

/// Running the actions of the assistant's answers (ADR-0027, design §15.11).
extension AppModel {
    // MARK: Actions

    /// Runs the actions of an answer, one after the other, and writes what became of each into the
    /// transcript; the results go to the model with its next turn. Nothing runs when the autopilot was turned
    /// off — or off and on again — since the turn started, and an approval that is being decided when it is
    /// turned off is not applied; the actions after it do not run either.
    func applyAutopilot(_ reply: AutopilotReply, plan: AutopilotTurnPlan, approvals: [SessionID: String]) async {
        func isCurrent() -> Bool { autopilot.isOn && autopilot.generation == plan.generation }
        func skipped(_ count: Int) {
            guard count > 0 else { return }
            assistant.messages.append(
                .init(role: .notice, text: Strings.format("assistant.autopilot.notice.skipped", count)))
        }
        guard isCurrent() else {
            skipped(reply.actions.count)
            return
        }
        for (index, action) in reply.actions.enumerated() {
            guard isCurrent() else {
                skipped(reply.actions.count - index)
                return
            }
            guard let outcome = await perform(action, plan: plan, approvals: approvals) else {
                skipped(reply.actions.count - index)
                return
            }
            assistant.messages.append(
                .init(role: outcome.role ?? (outcome.succeeded ? .action : .error), text: outcome.line))
            autopilot.results.append(outcome.report)
        }
        if reply.rejected > 0 {
            assistant.messages.append(
                .init(role: .error, text: Strings.format("assistant.autopilot.result.rejected", reply.rejected)))
            autopilot.results.append(
                "\(reply.rejected) entries of the actions block were ignored: not understood, or more than "
                    + "\(AutopilotReply.maxActions) in one reply")
        }
    }

    /// Runs one action after checking it against what the window shows now. Nil when the autopilot was
    /// turned off while an approval was being decided: nothing was applied.
    private func perform(
        _ action: AutopilotAction, plan: AutopilotTurnPlan, approvals: [SessionID: String]
    ) async -> AutopilotOutcome? {
        let (name, ref): (String, String) =
            switch action {
            case .approve(let terminal): ("approve", terminal)
            case .deny(let terminal): ("deny", terminal)
            case .send(let terminal, _): ("send", terminal)
            case .read(let terminal, _): ("read", terminal)
            }
        guard let id = autopilot.session(for: ref), let runtime = sessions.sessions[id] else {
            return AutopilotOutcome(
                succeeded: false, line: Strings.format("assistant.autopilot.result.noTerminal", ref),
                report: "\(name) \(ref): failed — no such terminal (it may have closed)")
        }
        let title = runtime.meta.title
        if let reason = pauseReason(forActionIn: runtime.meta.groupID) {
            return Self.pausedOutcome(reason, action: name, ref: ref, title: title)
        }
        func failure(_ key: String, _ reason: String) -> AutopilotOutcome {
            AutopilotOutcome(
                succeeded: false, line: Strings.format(key, title), report: "\(name) \(ref): failed — \(reason)")
        }
        switch action {
        case .approve:
            return await approve(in: runtime, ref: ref, request: approvals[id], plan: plan, failure: failure)
        case .deny:
            return deny(in: runtime, ref: ref, request: approvals[id], failure: failure)
        case .send(_, let text):
            return send(text, to: runtime, ref: ref, failure: failure)
        case .read(_, let lines):
            autopilot.reads[id] = lines
            return AutopilotOutcome(
                succeeded: true, line: Strings.format("assistant.autopilot.result.read", title, lines),
                report: "read \(ref): its last \(lines) lines are in the terminals block")
        }
    }

    /// Types a prompt of the assistant into the agent of a session, or queues it for the end of its turn.
    private func send(
        _ text: String, to runtime: SessionRuntime, ref: String, failure: (String, String) -> AutopilotOutcome
    ) -> AutopilotOutcome {
        let id = runtime.id
        let title = runtime.meta.title
        let prompt = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !prompt.isEmpty, prompt.count <= AssistantAutopilot.maxPromptLength else {
            return failure(
                "assistant.autopilot.result.badPrompt",
                "the text is empty or longer than \(AssistantAutopilot.maxPromptLength) characters")
        }
        let delivery: PromptDelivery
        do {
            delivery = try sessions.sendPrompt(prompt, to: id, origin: .autopilot)
        } catch {
            return failure("assistant.autopilot.result.noAgent", "no agent is running in this terminal")
        }
        if case .refused(let reason) = delivery { return refusedPrompt(reason, title: title, ref: ref) }
        let isSent = delivery == .sent
        return AutopilotOutcome(
            succeeded: true,
            line: Strings.format(
                isSent ? "assistant.autopilot.result.sent" : "assistant.autopilot.result.queued", title,
                Self.preview(prompt)),
            report: "send \(ref): " + (isSent ? "typed into the agent" : "queued; typed when the agent's turn ends"))
    }

    /// An action that was not applied because the autopilot is paused in the terminal's group.
    private static func pausedOutcome(
        _ reason: AutopilotPauseReason, action: String, ref: String, title: String
    ) -> AutopilotOutcome {
        AutopilotOutcome(
            succeeded: false, line: Strings.format("assistant.autopilot.result.paused.\(reason.rawValue)", title),
            report: "\(action) \(ref): not applied — the autopilot is paused in this terminal's group", role: .notice)
    }

    /// The outcome of a prompt the rules for typing refused.
    private func refusedPrompt(_ reason: PromptRefusal, title: String, ref: String) -> AutopilotOutcome {
        let (key, report): (String, String) =
            switch reason {
            case .promptNotConfirmedByHook:
                (
                    "assistant.autopilot.result.promptNotConfirmed",
                    "Kovan does not know from the agent's own hooks that it waits at its prompt"
                )
            case .approvalPending:
                (
                    "assistant.autopilot.result.promptApprovalPending",
                    "an approval request of this terminal is unanswered"
                )
            case .noAccountProfile:
                (
                    "assistant.autopilot.result.promptNoAccount",
                    "this agent was not started by Kovan with an account profile"
                )
            }
        return AutopilotOutcome(
            succeeded: false, line: Strings.format(key, title), report: "send \(ref): not typed — \(report)")
    }

    /// Refuses the request the assistant saw. The rules never hold a refusal back, and it may be typed.
    private func deny(
        in runtime: SessionRuntime, ref: String, request: String?, failure: (String, String) -> AutopilotOutcome
    ) -> AutopilotOutcome {
        guard let request else {
            return failure(
                "assistant.autopilot.result.notWaiting", "the terminal showed no pending approval when you looked")
        }
        let summary = runtime.state.pendingApproval.map(Self.summary) ?? ""
        // What the rules would have said about the request the assistant saw, copied before the answer.
        var captured: (DecisionContext, AutopilotPolicyPlan)?
        if let pending = runtime.state.pendingApproval, pending.id == request,
            let context = decisionContext(for: runtime.id, request: pending),
            let plan = autopilotPolicyPlan(for: runtime.id)
        {
            captured = (context, plan)
        }
        let answer = sessions.answerApproval(runtime.id, .deny, request: request, allowsKeystrokes: true)
        if let (context, plan) = captured {
            logDecision(
                context, plan: plan, decidedBy: .assistant, outcome: Self.decisionOutcome(of: answer, approves: false))
        }
        return outcome(
            of: answer, approves: false, request: (runtime, ref, summary), failure: failure)
    }

    /// Approves the request the assistant saw — only when the group's rules let it (ADR-0036).
    ///
    /// The verdict is computed now, not taken from the start of the turn: a script the rule vouches for may
    /// have changed since. The evaluation runs off the main actor; afterwards everything that could have
    /// changed meanwhile is checked again — the autopilot is on and of the same generation, the session is
    /// the same and waits on the same request — and anything that does not hold leaves the request unanswered.
    private func approve(
        in runtime: SessionRuntime, ref: String, request: String?, plan: AutopilotTurnPlan,
        failure: (String, String) -> AutopilotOutcome
    ) async -> AutopilotOutcome? {
        guard let request else {
            return failure(
                "assistant.autopilot.result.notWaiting", "the terminal showed no pending approval when you looked")
        }
        let id = runtime.id
        // Cheap checks first: nothing is evaluated for a request the assistant did not see.
        guard runtime.status == .awaitingApproval, let pending = runtime.state.pendingApproval else {
            return failure("assistant.autopilot.result.notWaiting", "it no longer waits for an approval")
        }
        guard pending.id == request else {
            return failure(
                "assistant.autopilot.result.superseded", "it waits on a newer request now; look at it before answering")
        }
        let context = decisionContext(for: id, request: pending)
        let computed = await autopilotVerdict(for: id)
        func record(
            _ verdict: PolicyVerdict?, _ by: AutopilotDecisionRecord.Decider, _ outcome: AutopilotDecisionRecord.Outcome
        ) {
            // Rows are written for what the rules said; without a verdict there is nothing to say.
            guard let context, let verdict, autopilot.isOn, keepsAutopilotDecisions else { return }
            logDecision(context, verdict: verdict, decidedBy: by, outcome: outcome)
        }

        // Back on the main actor: what the evaluation was computed for must still be what is on screen.
        guard autopilot.isOn, autopilot.generation == plan.generation else { return nil }
        guard let current = sessions.sessions[id], current === runtime, current.status == .awaitingApproval,
            let now = current.state.pendingApproval
        else {
            record(computed?.verdict, .assistant, .superseded)
            return failure("assistant.autopilot.result.notWaiting", "it no longer waits for an approval")
        }
        // The group may have been paused while the rules were evaluated.
        if let reason = pauseReason(forActionIn: runtime.meta.groupID) {
            return Self.pausedOutcome(reason, action: "approve", ref: ref, title: runtime.meta.title)
        }
        // The id alone is not trusted: what was evaluated must be, call for call, what waits now.
        guard now.id == request, let computed, computed.request == request, computed.matches(now) else {
            record(computed?.verdict, .assistant, .superseded)
            return failure(
                "assistant.autopilot.result.superseded", "it waits on a newer request now; look at it before answering")
        }
        let summary = Self.summary(of: now)
        let verdict = computed.verdict
        let allowsKeystrokes = accounts.account(runtime.meta.accountID)?.autopilotKeystrokeApproval ?? false
        switch verdict {
        case .ask(let rule):
            record(verdict, .policy, .leftWaiting)
            return held(by: rule, runtime: runtime, ref: ref, summary: summary)
        case .allow, .unrestricted:
            let answer = sessions.answerApproval(id, .allowOnce, request: request, allowsKeystrokes: allowsKeystrokes)
            if answer == .keystrokesNotAllowed {
                record(.ask(.keystrokePath), .policy, .leftWaiting)
                return held(by: .keystrokePath, runtime: runtime, ref: ref, summary: summary)
            }
            record(verdict, .assistant, Self.decisionOutcome(of: answer, approves: true))
            var result = outcome(
                of: answer, approves: true, request: (runtime, ref, summary), failure: failure)
            if case .unrestricted = verdict, result.succeeded {
                result.line = Strings.format("assistant.autopilot.result.approvedFree", runtime.meta.title, summary)
                result.report = "approve \(ref): done (unrestricted group: the model decided)"
            }
            return result
        }
    }

    /// What became of a request the assistant answered, as the decision log says it.
    static func decisionOutcome(of answer: ApprovalAnswer, approves: Bool) -> AutopilotDecisionRecord.Outcome {
        switch answer {
        case .decided, .typed: approves ? .approved : .denied
        case .unavailable, .keystrokesNotAllowed: .undelivered
        case .notWaiting, .superseded: .superseded
        }
    }

    /// An approval the rules leave to the user: not applied, the request keeps waiting, and the transcript and the
    /// model are told which rule said so.
    private func held(by rule: PolicyRule, runtime: SessionRuntime, ref: String, summary: String) -> AutopilotOutcome {
        if let request = runtime.state.pendingApproval?.id {
            autopilot.held[runtime.id] = HeldApproval(request: request, rule: rule)
        }
        return AutopilotOutcome(
            succeeded: false,
            line: Strings.format(
                "assistant.autopilot.result.heldByRule", runtime.meta.title, summary, rule.reason, rule.rawValue),
            report: "approve \(ref): not applied — the rule leaves this to the user (\(rule.rawValue))", role: .notice)
    }

    /// What became of an `approve` or `deny` that was handed to the session.
    private func outcome(
        of answer: ApprovalAnswer, approves: Bool, request: (runtime: SessionRuntime, ref: String, summary: String),
        failure: (String, String) -> AutopilotOutcome
    ) -> AutopilotOutcome {
        let (runtime, ref, summary) = request
        switch answer {
        case .decided, .typed:
            return AutopilotOutcome(
                succeeded: true,
                line: Strings.format(
                    approves ? "assistant.autopilot.result.approved" : "assistant.autopilot.result.denied",
                    runtime.meta.title, summary),
                report: "\(approves ? "approve" : "deny") \(ref): done")
        case .notWaiting:
            return failure("assistant.autopilot.result.notWaiting", "it no longer waits for an approval")
        case .superseded:
            return failure(
                "assistant.autopilot.result.superseded", "it waits on a newer request now; look at it before answering")
        case .unavailable, .keystrokesNotAllowed:
            return failure(
                "assistant.autopilot.result.unavailable",
                "this agent's approval cannot be answered from Kovan; the user has to answer in the terminal")
        }
    }

    /// A request as one short line: the tool and its command.
    static func summary(of request: ApprovalRequest) -> String {
        preview([request.toolName, request.command].filter { !$0.isEmpty }.joined(separator: " · "))
    }

    /// The beginning of a text on one line, for a transcript row.
    static func preview(_ text: String, limit: Int = 140) -> String {
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        return line.count > limit ? String(line.prefix(limit)) + "…" : line
    }
}
