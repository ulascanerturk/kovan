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
struct AutopilotOutcome {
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
    /// next message is one. Turning it off (the chip) is a stop by the user. Either drops what waited, and an
    /// answer still on its way runs no action.
    public func setAutopilot(_ isOn: Bool) {
        guard autopilot.isOn != isOn else { return }
        if isOn {
            resetAutopilot(isOn: true, reason: nil, noticeKey: "assistant.autopilot.notice.on")
        } else {
            resetAutopilot(isOn: false, reason: .userStopped, noticeKey: "assistant.autopilot.notice.off")
        }
    }

    /// Turns the autopilot off by itself or by a menu, and says why in the transcript.
    func stopAutopilot(_ reason: AutopilotStopReason, noticeKey: String) {
        guard autopilot.isOn else { return }
        resetAutopilot(isOn: false, reason: reason, noticeKey: noticeKey)
    }

    /// "Stop all": turns the autopilot off at once, for the menu, the palette and the shortcut.
    /// - Returns: false when it was already off.
    @discardableResult
    public func stopAutopilotNow() -> Bool {
        guard autopilot.isOn else { return false }
        resetAutopilot(isOn: false, reason: .userStopped, noticeKey: "assistant.autopilot.notice.off")
        return true
    }

    /// Starts afresh, on or off: nothing waits, there is no instruction, and an answer of before the
    /// switch runs no action. Going off drops the prompts the autopilot queued for the agents and says how many.
    /// The transcript says what happened.
    private func resetAutopilot(isOn: Bool, reason: AutopilotStopReason?, noticeKey: String) {
        autopilot.isOn = isOn
        autopilot.generation += 1
        autopilot.clearPending()
        autopilot.instruction = nil
        autopilot.automaticTurns = 0
        autopilot.groupTurns = [:]
        autopilot.groupStarts = [:]
        autopilot.messageStart = nil
        autopilot.held = [:]
        assistant.messages.append(.init(role: .notice, text: Strings.text(noticeKey)))
        if isOn {
            autopilot.lastStop = nil
            // A budget is over with the message it counted from; the user's own pause stays.
            autopilot.pauses = autopilot.pauses.filter { $0.value == .user }
        } else {
            autopilot.lastStop = reason
            let dropped = dropAutopilotPrompts(in: nil)
            if dropped > 0 {
                assistant.messages.append(
                    .init(role: .notice, text: Strings.format("assistant.autopilot.notice.promptsDropped", dropped)))
            }
        }
    }

    /// Forgets the prompts the autopilot queued for agents (the user's own queued prompt stays).
    /// - Parameter group: only the sessions of this group, or every session when nil.
    /// - Returns: how many were dropped.
    @discardableResult
    func dropAutopilotPrompts(in group: GroupID?) -> Int {
        var dropped = 0
        for runtime in orderedSessions where group == nil || runtime.meta.groupID == group {
            guard runtime.pendingAutopilotPrompt != nil else { continue }
            runtime.pendingAutopilotPrompt = nil
            dropped += 1
        }
        return dropped
    }

    // MARK: Turns

    /// The plan of the user's own turn while the autopilot is on, or nil while it is off: the message
    /// becomes the instruction, every terminal is read, and what waited goes along.
    func autopilotPlan(forUserMessage message: String) -> AutopilotTurnPlan? {
        guard autopilot.isOn else { return nil }
        autopilot.instruction = message
        autopilot.automaticTurns = 0
        // The budgets count from this message, and the groups a budget paused go on.
        autopilot.groupTurns = [:]
        autopilot.groupStarts = [:]
        autopilot.messageStart = autopilot.now()
        autopilot.pauses = autopilot.pauses.filter { $0.value == .user }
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
        // A group whose budget is used up pauses and leaves the turn; with nobody left the turn does not run, and
        // does not count against the window's limit either.
        pauseGroupsOverBudget()
        guard !autopilot.events.isEmpty || !autopilot.reads.isEmpty else { return nil }
        guard autopilot.automaticTurns < AssistantAutopilot.maxAutomaticTurns else {
            stopAutopilot(.turnLimit, noticeKey: "assistant.autopilot.notice.limit")
            return nil
        }
        autopilot.automaticTurns += 1
        countGroupTurn()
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
                stopAutopilot(.repeatedFailures, noticeKey: "assistant.autopilot.notice.failures")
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
            runtime.meta.agent != .none, autopilot.pauses[runtime.meta.groupID] == nil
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
            let (lines, limit) = briefReading(of: runtime, plan: plan, share: share)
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

    /// How much of a terminal's text a turn reads: the lines and the characters. Nothing of a paused group.
    private func briefReading(of runtime: SessionRuntime, plan: AutopilotTurnPlan, share: Int) -> (Int, Int) {
        if autopilot.pauses[runtime.meta.groupID] != nil { return (0, 0) }
        if let asked = plan.reads[runtime.id] { return (asked, AssistantContext.maxCharacters) }
        guard let focus = plan.focus else { return (Self.autopilotLines, share) }
        return focus.contains(runtime.id) ? (Self.autopilotLines, Self.autopilotFocusCharacters) : (0, 0)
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
        // A paused group's terminals are listed with their status only.
        let isPaused = autopilot.pauses[meta.groupID] != nil
        return AutopilotTerminal(
            ref: autopilot.ref(for: runtime.id), title: meta.title, group: workspace.group(meta.groupID)?.name,
            kind: kind, agent: meta.agent == .none ? nil : meta.agent,
            account: accounts.account(meta.accountID)?.displayName, model: meta.modelDisplayName ?? meta.modelID,
            status: runtime.status, directory: directory, isFront: frontTab == .session(runtime.id),
            isPaused: isPaused,
            approval: !isPaused && runtime.status == .awaitingApproval ? runtime.state.pendingApproval : nil,
            hasQueuedPrompt: !isPaused && (runtime.pendingPrompt != nil || runtime.pendingAutopilotPrompt != nil),
            text: isPaused ? nil : text, isTruncated: isPaused ? false : isTruncated)
    }
}
