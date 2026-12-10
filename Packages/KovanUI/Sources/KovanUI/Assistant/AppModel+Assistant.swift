import Foundation
import KovanAgents
import KovanCore

/// Why the side assistant can or cannot be used for a session.
public enum AssistantAvailability: Equatable, Sendable {
    /// The assistant works with this account.
    case available(AccountProfile)
    /// No session is open.
    case noSession
    /// A plain shell: no model is connected.
    case noModel
    /// An agent started by hand in a shell tab: Kovan does not know which account it uses.
    case noAccount
    /// The agent's CLI has no mode the assistant could use.
    case unsupported
}

/// The side assistant of the inspector (ADR-0015).
extension AppModel {
    /// Whether the assistant can be used for a session, and with which account.
    public func assistantAvailability(for id: SessionID?) -> AssistantAvailability {
        guard let id, let session = sessions.sessions[id] else { return .noSession }
        guard session.meta.agent != .none else { return .noModel }
        guard let profile = accounts.account(session.meta.accountID) else { return .noAccount }
        guard let assistantService, assistantService.supports(profile.agent) else { return .unsupported }
        return .available(profile)
    }

    /// Sends the session's draft to its assistant and adds the answer to the transcript.
    ///
    /// Nothing happens when the draft is empty, an answer is still awaited or the assistant is not
    /// available. The first message opens the assistant's own CLI conversation; later ones continue it.
    @discardableResult
    public func sendToAssistant(_ id: SessionID) -> Task<Void, Never>? {
        guard let session = sessions.sessions[id], case .available(let profile) = assistantAvailability(for: id),
            let service = assistantService
        else { return nil }
        let conversation = session.assistant
        let message = conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty, !conversation.isBusy else { return nil }

        conversation.draft = ""
        conversation.messages.append(.init(role: .user, text: message))
        conversation.isBusy = true
        let model = session.meta.modelID.map {
            ModelRef(id: $0, displayName: session.meta.modelDisplayName ?? $0, provider: profile.provider)
        }
        let request = AssistantRequest(
            profile: profile, model: model,
            turn: AssistantTurn(conversationID: conversation.conversationID, isFirst: !conversation.hasStarted),
            message: message, workingDirectory: session.meta.workingDirectory)
        let task = Task { [weak conversation] in
            let outcome = await service.send(request)
            guard let conversation, !Task.isCancelled, conversation.conversationID == request.turn.conversationID
            else { return }
            conversation.isBusy = false
            conversation.task = nil
            switch outcome {
            case .reply(let reply):
                conversation.messages.append(.init(role: reply.isError ? .error : .assistant, text: reply.text))
                if reply.isError {
                    // A conversation that never got going is opened afresh by the next message.
                    if !conversation.hasStarted {
                        conversation.conversationID = AssistantConversation.newConversationID()
                    }
                } else {
                    conversation.hasStarted = true
                    // The CLI names the conversation to continue; it may differ from the one resumed.
                    if let continued = reply.conversationID { conversation.conversationID = continued }
                }
            case .failed(let reason):
                conversation.messages.append(.init(role: .error, text: reason))
                if !conversation.hasStarted { conversation.conversationID = AssistantConversation.newConversationID() }
            }
        }
        conversation.task = task
        return task
    }

    /// Stops waiting for the answer; the CLI run is ended.
    public func cancelAssistant(_ id: SessionID) {
        guard let conversation = sessions.sessions[id]?.assistant, conversation.isBusy else { return }
        conversation.task?.cancel()
        conversation.task = nil
        conversation.isBusy = false
        conversation.messages.append(.init(role: .error, text: Strings.text("assistant.cancelled")))
        if !conversation.hasStarted { conversation.conversationID = AssistantConversation.newConversationID() }
    }

    /// Clears the transcript; the next message opens a new conversation.
    public func resetAssistant(_ id: SessionID) {
        sessions.sessions[id]?.assistant.reset()
    }
}
