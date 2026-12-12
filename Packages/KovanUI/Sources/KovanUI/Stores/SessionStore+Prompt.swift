import Foundation
import KovanCore

/// What became of a prompt handed to a session.
public enum PromptDelivery: Sendable, Equatable {
    /// It was typed into the agent.
    case sent
    /// The agent is in a turn; the prompt is typed when the turn ends.
    case queued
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
    /// - Throws: ``SessionError/noAgentForPrompt`` for a plain shell, an ended process or an empty prompt.
    @discardableResult
    public func sendPrompt(_ text: String, to id: SessionID) throws -> PromptDelivery {
        let clean = PromptInjection.sanitized(text)
        guard let runtime = sessions[id], canSendPrompt(to: id), !clean.isEmpty else {
            throw SessionError.noAgentForPrompt
        }
        guard canTypeCommand(into: runtime), runtime.pendingPrompt == nil else {
            runtime.pendingPrompt = [runtime.pendingPrompt, clean].compactMap { $0 }.joined(separator: "\n\n")
            return .queued
        }
        type(prompt: clean, into: runtime)
        return .sent
    }

    /// Gives up a prompt that waits for the turn to end.
    public func cancelPendingPrompt(_ id: SessionID) {
        sessions[id]?.pendingPrompt = nil
    }

    /// Types what waited for the turn to end, once the session is back at its prompt: a model change
    /// first, then — after a moment, so that the two do not run into each other — a prompt.
    func applyPendingInput(_ runtime: SessionRuntime) {
        let hadModelSwitch = runtime.pendingModelSwitch != nil
        applyPendingModelSwitch(runtime)
        guard runtime.pendingPrompt != nil else { return }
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

    /// Types a prompt that waited, when the agent is at its prompt; drops it when the agent is gone.
    func applyPendingPrompt(_ runtime: SessionRuntime) {
        guard let pending = runtime.pendingPrompt else { return }
        guard runtime.meta.agent != .none, runtime.process != nil else {
            dropPendingPrompt(runtime)
            return
        }
        guard runtime.status.acceptsTypedCommands else { return }
        type(prompt: pending, into: runtime)
    }

    /// Forgets a prompt that waited and says so: its process ended or the agent left the tab.
    func dropPendingPrompt(_ runtime: SessionRuntime) {
        guard runtime.pendingPrompt != nil else { return }
        runtime.pendingPrompt = nil
        onPromptDropped?(runtime.id)
    }

    /// Pastes the prompt into the terminal and, a moment later, presses Enter — if the same process is
    /// still there.
    private func type(prompt: String, into runtime: SessionRuntime) {
        let bytes = PromptInjection.bytes(for: prompt) { runtime.engine.encodePaste($0) }
        runtime.pendingPrompt = nil
        runtime.process?.write(bytes)
        let id = runtime.id
        let generation = runtime.processGeneration
        Task { [weak self] in
            try? await Task.sleep(for: PromptInjection.submitDelay)
            guard let runtime = self?.sessions[id], runtime.processGeneration == generation else { return }
            runtime.process?.write([0x0D])
        }
        onPromptDelivered?(id)
    }
}
