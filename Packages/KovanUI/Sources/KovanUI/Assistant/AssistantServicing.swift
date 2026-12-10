import Foundation
import KovanAgents
import KovanCore

/// One message for the side assistant of a session.
public struct AssistantRequest: Sendable, Equatable {
    /// The account the assistant runs under: the session's own.
    public var profile: AccountProfile
    /// The model of the session, or nil for the CLI's default.
    public var model: ModelRef?
    /// Which of the assistant's conversations this is and whether the message opens it.
    public var turn: AssistantTurn
    /// What the user asked.
    public var message: String
    /// Where the assistant works: the session's directory.
    public var workingDirectory: URL

    /// Creates a request.
    public init(profile: AccountProfile, model: ModelRef?, turn: AssistantTurn, message: String, workingDirectory: URL)
    {
        self.profile = profile
        self.model = model
        self.turn = turn
        self.message = message
        self.workingDirectory = workingDirectory
    }
}

/// What came back for a message.
public enum AssistantOutcome: Sendable, Equatable {
    /// The CLI answered (the reply may itself be an error the CLI reported).
    case reply(AssistantReply)
    /// The CLI could not be run or printed nothing usable; the text says why.
    case failed(String)
}

/// Runs the side assistant (ADR-0015): the session's agent CLI in its non-interactive mode, one run per
/// message. `App/` implements it; Kovan itself never calls a model.
public protocol AssistantServicing: Sendable {
    /// Whether the agent's CLI has a mode the assistant can use.
    func supports(_ agent: AgentKind) -> Bool
    /// Sends one message and waits for the answer. Cancelling the task ends the CLI run.
    func send(_ request: AssistantRequest) async -> AssistantOutcome
}
