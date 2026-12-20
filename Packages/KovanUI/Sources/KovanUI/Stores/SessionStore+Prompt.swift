import Foundation
import KovanCore

/// What became of a prompt handed to a session.
public enum PromptDelivery: Sendable, Equatable {
    /// It was typed into the agent.
    case sent
    /// The agent is in a turn; the prompt is typed when the turn ends.
    case queued
    /// The autopilot's prompt was not typed, and not kept: see ``PromptRefusal``.
    case refused(PromptRefusal)
}

/// Who a prompt comes from. The assistant's autopilot is held to a stricter rule than the user.
public enum PromptOrigin: Sendable, Equatable {
    /// The user: the comments on the changes, a prompt written by hand.
    case user
    /// The assistant's autopilot.
    case autopilot
}

/// Why the autopilot's prompt was not typed (ADR-0036 item 8 and its extension to prompts).
///
/// Typing a prompt presses Enter. Where the CLI shows a permission prompt that Enter is the approval itself,
/// with no rule asked. So the autopilot types only where Kovan knows from the agent's own hooks that it waits at
/// its prompt.
public enum PromptRefusal: Sendable, Equatable {
    /// Kovan believes the agent waits at its prompt, or has no belief, but no hook of the agent said so: the
    /// status came from reading the terminal, or the session has not reported yet.
    case promptNotConfirmedByHook
    /// An approval request of the session is unanswered: the CLI shows its permission prompt.
    case approvalPending
    /// The agent was not started by Kovan with an account profile (a hand-started one, or its account is gone).
    case noAccountProfile
}

/// How a prompt is turned into the bytes typed into an agent's terminal (design §15.10).
enum PromptInjection {
    /// What starts a bracketed paste.
    static let pasteStart = Array("\u{1b}[200~".utf8)
    /// How long after the paste the Enter key follows, so that the CLI does not take it as part of the paste.
    static let submitDelay: Duration = .milliseconds(80)

    /// The text without anything a terminal would act on: line ends become `\n`, and every control
    /// character but `\n` and the tab goes — the escape character among them, so that a prompt cannot end
    /// the paste it travels in.
    static func sanitized(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
        let scalars = unified.unicodeScalars.filter { scalar in
            scalar == "\n" || scalar == "\t" || !CharacterSet.controlCharacters.contains(scalar)
        }
        return String(String.UnicodeScalarView(scalars)).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The bytes of the prompt, without the Enter that sends it. When the program in the terminal did not
    /// ask for bracketed paste, the line ends become spaces: each line would be sent as a prompt of its own.
    static func bytes(for text: String, encodePaste: (String) -> [UInt8]) -> [UInt8] {
        let clean = sanitized(text)
        let pasted = encodePaste(clean)
        if pasted.starts(with: pasteStart) { return pasted }
        let oneLine = clean.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        return Array(oneLine.utf8)
    }
}

/// Typing a prompt into a session's agent (design §15.10), by the rule of a model change (§25.1): at once
/// while the agent waits at its prompt, else when its turn has ended.
extension SessionStore {
    /// Whether a session has a running agent a prompt can be sent to.
    public func canSendPrompt(to id: SessionID) -> Bool {
        guard let runtime = sessions[id] else { return false }
        return runtime.meta.agent != .none && runtime.process != nil
    }

    /// Sends a prompt to a session's agent: typed now when the agent waits at its prompt, kept until its
    /// turn ends otherwise. A second prompt handed over while one waits is appended to it.
    ///
    /// The user's prompt goes where Kovan's status says the agent is at its prompt. The autopilot's goes only
    /// where a hook of the agent said so and no approval of the session is unanswered — or where the profile
    /// allows typing into the terminal (`autopilotKeystrokeApproval`); otherwise it is refused, not kept. A
    /// prompt of the autopilot that waits for a turn is kept apart from the user's and checked again when
    /// the turn ends.
    /// - Throws: ``SessionError/noAgentForPrompt`` for a plain shell, an ended process or an empty prompt.
    @discardableResult
    public func sendPrompt(_ text: String, to id: SessionID, origin: PromptOrigin = .user) throws -> PromptDelivery {
        let clean = PromptInjection.sanitized(text)
        guard let runtime = sessions[id], canSendPrompt(to: id), !clean.isEmpty else {
            throw SessionError.noAgentForPrompt
        }
        if origin == .autopilot { return sendAutopilotPrompt(clean, to: runtime) }
        guard canTypeCommand(into: runtime), runtime.pendingPrompt == nil else {
            runtime.pendingPrompt = [runtime.pendingPrompt, clean].compactMap { $0 }.joined(separator: "\n\n")
            return .queued
        }
        type(prompt: clean, into: runtime, origin: .user)
        return .sent
    }

    private func sendAutopilotPrompt(_ clean: String, to runtime: SessionRuntime) -> PromptDelivery {
        guard runtime.meta.accountID != nil, runtime.meta.remoteHostID == nil else {
            return .refused(.noAccountProfile)
        }
        guard runtime.state.pendingApproval == nil else { return .refused(.approvalPending) }
        func queue() -> PromptDelivery {
            runtime.pendingAutopilotPrompt = [runtime.pendingAutopilotPrompt, clean].compactMap { $0 }
                .joined(separator: "\n\n")
            return .queued
        }
        // The agent is in a turn, or was just given a prompt whose turn no hook has reported yet: wait for the
        // turn to end; the prompt is checked again then.
        if runtime.status == .running || (runtime.typedPromptAwaitsTurn && !mayTypeUnconfirmedPrompt(runtime)) {
            return queue()
        }
        guard canTypeAutopilotPrompt(into: runtime) else { return .refused(.promptNotConfirmedByHook) }
        if runtime.pendingPrompt != nil || runtime.pendingAutopilotPrompt != nil { return queue() }
        type(prompt: clean, into: runtime, origin: .autopilot)
        return .sent
    }

    /// Whether the profile lets the autopilot type into the terminal without a hook's word.
    private func mayTypeUnconfirmedPrompt(_ runtime: SessionRuntime) -> Bool {
        runtime.meta.accountID.flatMap { accountProfile?($0) }?.autopilotKeystrokeApproval == true
    }

    /// Whether the autopilot's prompt may be typed now: the agent is at its prompt by a hook's word and no
    /// approval waits; or the profile allows typing into the terminal and Kovan's own rule for typing holds.
    func canTypeAutopilotPrompt(into runtime: SessionRuntime) -> Bool {
        guard runtime.state.pendingApproval == nil, runtime.status != .awaitingApproval else { return false }
        if runtime.status.acceptsTypedCommands, runtime.statusIsFromHook { return true }
        // Not into a session that has not started: what is on screen is more likely a start-up dialog (folder
        // trust, sign-in) than a prompt, and Enter would answer it. The user's own prompts keep their rule.
        return runtime.status != .starting && mayTypeUnconfirmedPrompt(runtime) && canTypeCommand(into: runtime)
    }

    /// Gives up a prompt of the user's that waits for the turn to end.
    public func cancelPendingPrompt(_ id: SessionID) {
        sessions[id]?.pendingPrompt = nil
    }

    /// Types what waited for the turn to end, once the session is back at its prompt: a model change
    /// first, then — after a moment, so that the two do not run into each other — a prompt.
    func applyPendingInput(_ runtime: SessionRuntime) {
        let hadModelSwitch = runtime.pendingModelSwitch != nil
        applyPendingModelSwitch(runtime)
        guard runtime.pendingPrompt != nil || runtime.pendingAutopilotPrompt != nil else { return }
        guard hadModelSwitch, runtime.pendingModelSwitch == nil else {
            applyPendingPrompt(runtime)
            return
        }
        let id = runtime.id
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(500))
            if let self, let runtime = self.sessions[id] { self.applyPendingPrompt(runtime) }
        }
    }

    /// Types a prompt that waited, when the agent is at its prompt; drops it when the agent is gone. One prompt
    /// per turn end: the user's first, then — after that turn — the autopilot's.
    func applyPendingPrompt(_ runtime: SessionRuntime) {
        if let pending = runtime.pendingPrompt {
            guard runtime.meta.agent != .none, runtime.process != nil else {
                dropPendingPrompt(runtime)
                return
            }
            guard runtime.status.acceptsTypedCommands else { return }
            type(prompt: pending, into: runtime, origin: .user)
            return
        }
        applyPendingAutopilotPrompt(runtime)
    }

    /// Types the autopilot's prompt that waited, once the turn has ended — and only if a hook says so. A turn
    /// end that was only inferred from the terminal gives the prompt up, and the autopilot is told.
    private func applyPendingAutopilotPrompt(_ runtime: SessionRuntime) {
        guard let pending = runtime.pendingAutopilotPrompt else { return }
        guard runtime.meta.agent != .none, runtime.process != nil else {
            runtime.pendingAutopilotPrompt = nil
            return
        }
        guard runtime.status.acceptsTypedCommands, runtime.state.pendingApproval == nil else { return }
        if runtime.typedPromptAwaitsTurn, !mayTypeUnconfirmedPrompt(runtime) { return }
        if canTypeAutopilotPrompt(into: runtime) {
            type(prompt: pending, into: runtime, origin: .autopilot)
        } else {
            runtime.pendingAutopilotPrompt = nil
            onAutopilotPromptRefused?(runtime.id, .promptNotConfirmedByHook)
        }
    }

    /// Forgets prompts that waited and says so: their process ended or the agent left the tab.
    func dropPendingPrompt(_ runtime: SessionRuntime) {
        runtime.pendingAutopilotPrompt = nil
        guard runtime.pendingPrompt != nil else { return }
        runtime.pendingPrompt = nil
        onPromptDropped?(runtime.id)
    }

    /// Pastes the prompt into the terminal and, a moment later, presses Enter — if the same process is
    /// still there.
    private func type(prompt: String, into runtime: SessionRuntime, origin: PromptOrigin) {
        let bytes = PromptInjection.bytes(for: prompt) { runtime.engine.encodePaste($0) }
        if origin == .user { runtime.pendingPrompt = nil } else { runtime.pendingAutopilotPrompt = nil }
        runtime.process?.write(bytes)
        // Until a hook says what became of it, what the agent is doing is not known.
        runtime.statusIsFromHook = false
        runtime.typedPromptAwaitsTurn = true
        let id = runtime.id
        let generation = runtime.processGeneration
        Task { [weak self] in
            try? await Task.sleep(for: PromptInjection.submitDelay)
            guard let runtime = self?.sessions[id], runtime.processGeneration == generation else { return }
            runtime.process?.write([0x0D])
        }
        onPromptDelivered?(id, origin)
    }
}
