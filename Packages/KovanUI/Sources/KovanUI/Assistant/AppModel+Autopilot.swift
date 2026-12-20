import Foundation
import KovanAgents
import KovanCore

/// What one autopilot turn reads and reports, fixed when the turn starts.
struct AutopilotTurnPlan {
    /// The sessions whose text the turn reads; nil reads every terminal (the user's own turn).
    var focus: Set<SessionID>?
    /// The sessions the assistant asked to read more of, with the lines asked for.
    var reads: [SessionID: Int]
    /// What happened since the last turn, for the model.
    var events: [String]
    /// What became of the last actions, for the model.
    var results: [String]
    /// The standing instruction, for a turn Kovan started by itself.
    var instruction: String?
    /// The autopilot's generation when the turn started.
    var generation: Int

    /// Whether Kovan started the turn by itself.
    var isAutomatic: Bool { instruction != nil }
}

/// What became of one action, for the transcript and for the model's next turn.
private struct AutopilotOutcome {
    var succeeded: Bool
    /// The transcript line, in the user's language.
    var line: String
    /// The line of the model's next input.
    var report: String
    /// The transcript role when it is not the usual one for success or failure: an approval the rules left
    /// to the user is not an error.
    var role: AssistantConversation.Message.Role?
}

/// The assistant's autopilot (ADR-0027, design §15.11): reading every terminal, waking on what happens in
/// them and running the actions of the assistant's answers.
extension AppModel {
    /// What a turn Kovan starts by itself asks; the events and the instruction go with it.
    static let autopilotWakeMessage =
        "Something happened in the terminals: see the events. Act by the standing instruction; "
        + "if nothing needs doing, say so in one line."

    /// The most characters of terminal text a user's turn carries, shared among the terminals.
    static let autopilotTextBudget = 40_000
    /// The least each terminal gets of that budget.
    static let autopilotMinimumShare = 1500
    /// The lines read of a terminal by default, and the most characters of one an automatic turn carries.
    static let autopilotLines = 150
    /// The most characters of a terminal an automatic turn carries.
    static let autopilotFocusCharacters = 8000
    /// The most directories given to the assistant's CLI as readable.
    static let autopilotDirectoryLimit = 12

    // MARK: Switching

    /// Turns the autopilot on or off. Turning it on gives the assistant no instruction yet: the user's
    /// next message is one. Turning it off drops what waited, and an answer still on its way runs no action.
    public func setAutopilot(_ isOn: Bool) {
        guard autopilot.isOn != isOn else { return }
        resetAutopilot(isOn: isOn, noticeKey: isOn ? "assistant.autopilot.notice.on" : "assistant.autopilot.notice.off")
    }

    /// Turns the autopilot off by itself and says why in the transcript.
    func stopAutopilot(noticeKey: String) {
        resetAutopilot(isOn: false, noticeKey: noticeKey)
    }

    /// Starts afresh, on or off: nothing waits, there is no instruction, and an answer of before the
    /// switch runs no action. The transcript says what happened.
    private func resetAutopilot(isOn: Bool, noticeKey: String) {
        autopilot.isOn = isOn
        autopilot.generation += 1
        autopilot.clearPending()
        autopilot.instruction = nil
        autopilot.automaticTurns = 0
        assistant.messages.append(.init(role: .notice, text: Strings.text(noticeKey)))
    }

    // MARK: Turns

    /// The plan of the user's own turn while the autopilot is on, or nil while it is off: the message
    /// becomes the instruction, every terminal is read, and what waited goes along.
    func autopilotPlan(forUserMessage message: String) -> AutopilotTurnPlan? {
        guard autopilot.isOn else { return nil }
        autopilot.instruction = message
        autopilot.automaticTurns = 0
        autopilot.failures = 0
        autopilot.wake?.cancel()
        autopilot.wake = nil
        return takeAutopilotPlan(focus: nil, instruction: nil)
    }

    /// Takes what waited for a turn into a plan.
    private func takeAutopilotPlan(focus: Set<SessionID>?, instruction: String?) -> AutopilotTurnPlan {
        let events = autopilot.events.compactMap { event -> String? in
            guard let runtime = sessions.sessions[event.session] else { return nil }
            return "\(autopilot.ref(for: event.session)) (\(runtime.meta.title)): \(event.kind.report)"
        }
        let plan = AutopilotTurnPlan(
            focus: focus, reads: autopilot.reads, events: events, results: autopilot.results,
            instruction: instruction, generation: autopilot.generation)
        autopilot.events = []
        autopilot.reads = [:]
        autopilot.results = []
        return plan
    }

    /// Starts a turn by itself for what happened in the terminals, when the autopilot is on, has an
    /// instruction and the assistant is free. Nil when there is nothing to do or it cannot run now —
    /// what waits then runs when the turn under way has ended.
    @discardableResult
    func runAutopilotTurn() -> Task<Void, Never>? {
        guard autopilot.isOn, let instruction = autopilot.instruction, !assistant.isBusy,
            !autopilot.events.isEmpty || !autopilot.reads.isEmpty,
            case .available = assistantAvailability, assistantService != nil
        else { return nil }
        guard autopilot.automaticTurns < AssistantAutopilot.maxAutomaticTurns else {
            stopAutopilot(noticeKey: "assistant.autopilot.notice.limit")
            return nil
        }
        autopilot.automaticTurns += 1
        var focus = Set(autopilot.reads.keys)
        for event in autopilot.events {
            guard let runtime = sessions.sessions[event.session] else { continue }
            focus.insert(event.session)
            var line = Strings.format(event.kind.noticeKey, runtime.meta.title)
            if event.kind == .approvalRequested, let request = runtime.state.pendingApproval {
                line += " — " + Self.summary(of: request)
            }
            assistant.messages.append(.init(role: .notice, text: line))
        }
        let plan = takeAutopilotPlan(focus: focus, instruction: instruction)
        return startAssistantTurn(message: Self.autopilotWakeMessage, source: nil, autopilot: plan)
    }

    /// Starts the next automatic turn after a moment, so that events arriving together make one turn.
    func scheduleAutopilotTurn(after delay: Duration? = nil) {
        autopilot.wake?.cancel()
        let generation = autopilot.generation
        let delay = delay ?? autopilot.gatherDelay
        autopilot.wake = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, self.autopilot.generation == generation else { return }
            self.autopilot.wake = nil
            self.runAutopilotTurn()
        }
    }

    /// A turn of the autopilot ended: failures in a row turn it off, and what waited meanwhile runs next.
    func autopilotTurnEnded(_ plan: AutopilotTurnPlan, failed: Bool) {
        guard autopilot.isOn, autopilot.generation == plan.generation else { return }
        if plan.isAutomatic {
            autopilot.failures = failed ? autopilot.failures + 1 : 0
            if autopilot.failures >= AssistantAutopilot.maxFailures {
                stopAutopilot(noticeKey: "assistant.autopilot.notice.failures")
                return
            }
        }
        if !autopilot.reads.isEmpty {
            scheduleAutopilotTurn(after: .zero)
        } else if !autopilot.events.isEmpty {
            scheduleAutopilotTurn()
        }
    }

    // MARK: Events

    /// A session moved to another status or to another approval request: for an agent's session that is
    /// something the autopilot wakes on, once it has its instruction.
    func autopilotStateChanged(_ id: SessionID, from old: SessionState, to new: SessionState) {
        guard autopilot.isOn, autopilot.instruction != nil, let runtime = sessions.sessions[id],
            runtime.meta.agent != .none
        else { return }
        let kind: AutopilotEvent.Kind
        switch new.status {
        case .awaitingApproval: kind = .approvalRequested
        case .awaitingInput: kind = .awaitingInput
        case .completed: kind = .turnCompleted
        case .failed: kind = .turnFailed
        case .exited: kind = .exited
        case .starting, .idle, .running: return
        }
        // The newest of a session is what counts.
        autopilot.events.removeAll { $0.session == id }
        autopilot.events.append(AutopilotEvent(session: id, kind: kind))
        scheduleAutopilotTurn()
    }

    /// A prompt was typed into a session's agent. The comments of its changes went with it when it was the
    /// user's own; the autopilot's prompt carries none.
    func promptDelivered(to id: SessionID, origin: PromptOrigin) {
        guard origin == .user else { return }
        changes.clearComments(in: id)
    }

    /// A prompt of the autopilot that waited for a turn to end was given up, because no hook of the agent
    /// confirmed that the turn had ended: it is said in the transcript and to the model.
    func autopilotPromptRefused(_ id: SessionID, _ reason: PromptRefusal) {
        guard autopilot.isOn, let runtime = sessions.sessions[id] else { return }
        let ref = autopilot.ref(for: id)
        assistant.messages.append(
            .init(role: .error, text: Strings.format("assistant.autopilot.result.promptDropped", runtime.meta.title)))
        autopilot.results.append(
            "send \(ref): the queued prompt was dropped — the end of the agent's turn was not confirmed by its hooks")
    }

    // MARK: Reading the terminals

    /// The project directories of the local terminals, for the assistant's CLI to read project documents
    /// in: without the one it runs in, each once, in sidebar order. These are the directories the sessions were
    /// started in, never where a terminal says it wandered to (OSC 7): that text is not to widen what the
    /// assistant's CLI may read.
    func autopilotDirectories(besides own: URL) -> [URL] {
        var seen: Set<String> = [own.standardizedFileURL.path]
        var directories: [URL] = []
        for runtime in orderedSessions where runtime.remoteTarget == nil {
            guard let directory = runtime.launchDirectory?.standardizedFileURL else { continue }
            guard seen.insert(directory.path).inserted else { continue }
            directories.append(directory)
            if directories.count == Self.autopilotDirectoryLimit { break }
        }
        return directories
    }

    /// Reads the terminals for a turn: every one with its state, and the text of those the plan names.
    /// - Returns: the brief, and for each session that waits for an approval the request it shows — an
    ///   answer is only given to the request the assistant saw.
    func autopilotBrief(for plan: AutopilotTurnPlan) async -> (AutopilotBrief, [SessionID: String]) {
        let runtimes = orderedSessions
        let share = max(Self.autopilotMinimumShare, Self.autopilotTextBudget / max(runtimes.count, 1))
        var read: [BriefEntry] = []
        for runtime in runtimes {
            var lines = 0
            var limit = 0
            if let asked = plan.reads[runtime.id] {
                (lines, limit) = (asked, AssistantContext.maxCharacters)
            } else if let focus = plan.focus {
                if focus.contains(runtime.id) { (lines, limit) = (Self.autopilotLines, Self.autopilotFocusCharacters) }
            } else {
                (lines, limit) = (Self.autopilotLines, share)
            }
            var text: String?
            var isTruncated = false
            if lines > 0 {
                let output = await runtime.engine.bufferText(lastLines: lines).joined(separator: "\n")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                if !output.isEmpty {
                    isTruncated = output.count > limit
                    text = isTruncated ? String(output.suffix(limit)) : output
                }
            }
            // The state is read after the text: what the assistant answers is what the session shows now.
            guard sessions.sessions[runtime.id] != nil else { continue }
            read.append(
                BriefEntry(
                    runtime: runtime, text: text, isTruncated: isTruncated,
                    terminal: autopilotTerminal(runtime, text: text, isTruncated: isTruncated)))
        }
        // The verdicts of all the waiting approvals are computed together: the worst case is one deadline.
        let first = await autopilotVerdicts(for: read.filter { $0.terminal.approval != nil }.map(\.runtime.id))
        var terminals: [AutopilotTerminal] = []
        var approvals: [SessionID: String] = [:]
        for entry in read {
            var terminal = entry.terminal
            // The rules' verdict for the request the assistant is shown, and for that request only: when another
            // one arrives while it is computed, the terminal is read again. A doubt reads as `ask`.
            var verdict = first[entry.runtime.id]
            for _ in 0..<3 {
                guard let shown = terminal.approval else { break }
                if let verdict, verdict.matches(shown) {
                    terminal.policy = verdict.verdict
                    break
                }
                guard let current = sessions.sessions[entry.runtime.id] else { break }
                terminal = autopilotTerminal(current, text: entry.text, isTruncated: entry.isTruncated)
                verdict = await autopilotVerdict(for: entry.runtime.id)
            }
            guard sessions.sessions[entry.runtime.id] != nil else { continue }
            if terminal.approval != nil, terminal.policy == nil { terminal.policy = .ask(.unstructured) }
            if let approval = terminal.approval { approvals[entry.runtime.id] = approval.id }
            terminals.append(terminal)
        }
        let brief = AutopilotBrief(
            terminals: terminals, events: plan.events, results: plan.results, instruction: plan.instruction)
        return (brief, approvals)
    }

    /// A terminal read for the brief, before its verdict is known.
    private struct BriefEntry {
        let runtime: SessionRuntime
        let text: String?
        let isTruncated: Bool
        let terminal: AutopilotTerminal
    }

    /// The verdicts of several sessions' approvals, computed at the same time; the evaluations run off the main
    /// actor, so a slow disk costs one deadline and not one per terminal.
    private func autopilotVerdicts(for ids: [SessionID]) async -> [SessionID: AutopilotVerdict] {
        // Every task starts before the first is awaited; each one's evaluation runs off the main actor.
        let tasks = ids.map { id in Task { await autopilotVerdict(for: id) } }
        var verdicts: [SessionID: AutopilotVerdict] = [:]
        for task in tasks {
            if let verdict = await task.value { verdicts[verdict.session] = verdict }
        }
        return verdicts
    }

    /// One terminal's state for the brief.
    private func autopilotTerminal(_ runtime: SessionRuntime, text: String?, isTruncated: Bool) -> AutopilotTerminal {
        let meta = runtime.meta
        var kind = meta.agent == .none ? AssistantContext.Kind.terminal : .agentTerminal
        var directory = meta.workingDirectory.path
        if let remote = runtime.remoteTarget {
            kind = .remoteTerminal
            directory = [remote.displayName, runtime.remoteDirectory].compactMap { $0 }.joined(separator: ":")
        }
        return AutopilotTerminal(
            ref: autopilot.ref(for: runtime.id), title: meta.title, group: workspace.group(meta.groupID)?.name,
            kind: kind, agent: meta.agent == .none ? nil : meta.agent,
            account: accounts.account(meta.accountID)?.displayName, model: meta.modelDisplayName ?? meta.modelID,
            status: runtime.status, directory: directory, isFront: frontTab == .session(runtime.id),
            approval: runtime.status == .awaitingApproval ? runtime.state.pendingApproval : nil,
            hasQueuedPrompt: runtime.pendingPrompt != nil || runtime.pendingAutopilotPrompt != nil, text: text,
            isTruncated: isTruncated)
    }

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
                report: "send \(ref): " + (isSent ? "typed into the agent" : "queued; typed when the agent's turn ends")
            )
        case .read(_, let lines):
            autopilot.reads[id] = lines
            return AutopilotOutcome(
                succeeded: true, line: Strings.format("assistant.autopilot.result.read", title, lines),
                report: "read \(ref): its last \(lines) lines are in the terminals block")
        }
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
        let answer = sessions.answerApproval(runtime.id, .deny, request: request, allowsKeystrokes: true)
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
        let computed = await autopilotVerdict(for: id)

        // Back on the main actor: what the evaluation was computed for must still be what is on screen.
        guard autopilot.isOn, autopilot.generation == plan.generation else { return nil }
        guard let current = sessions.sessions[id], current === runtime, current.status == .awaitingApproval,
            let now = current.state.pendingApproval
        else {
            return failure("assistant.autopilot.result.notWaiting", "it no longer waits for an approval")
        }
        // The id alone is not trusted: what was evaluated must be, call for call, what waits now.
        guard now.id == request, let computed, computed.request == request, computed.matches(now) else {
            return failure(
                "assistant.autopilot.result.superseded", "it waits on a newer request now; look at it before answering")
        }
        let summary = Self.summary(of: now)
        let verdict = computed.verdict
        let allowsKeystrokes = accounts.account(runtime.meta.accountID)?.autopilotKeystrokeApproval ?? false
        switch verdict {
        case .ask(let rule):
            return held(by: rule, runtime: runtime, ref: ref, summary: summary)
        case .allow, .unrestricted:
            let answer = sessions.answerApproval(id, .allowOnce, request: request, allowsKeystrokes: allowsKeystrokes)
            if answer == .keystrokesNotAllowed {
                return held(by: .keystrokePath, runtime: runtime, ref: ref, summary: summary)
            }
            var result = outcome(
                of: answer, approves: true, request: (runtime, ref, summary), failure: failure)
            if case .unrestricted = verdict, result.succeeded {
                result.line = Strings.format("assistant.autopilot.result.approvedFree", runtime.meta.title, summary)
                result.report = "approve \(ref): done (unrestricted group: the model decided)"
            }
            return result
        }
    }

    /// An approval the rules leave to the user: not applied, the request keeps waiting, and the transcript and the
    /// model are told which rule said so.
    private func held(by rule: PolicyRule, runtime: SessionRuntime, ref: String, summary: String) -> AutopilotOutcome {
        AutopilotOutcome(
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
