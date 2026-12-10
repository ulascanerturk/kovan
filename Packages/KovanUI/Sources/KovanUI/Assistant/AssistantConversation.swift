import Foundation
import Observation

/// The side assistant's conversation of one session: what was asked and answered, kept in memory only.
///
/// It is a conversation of its own — a separate CLI session next to the one in the terminal — so it
/// neither sees nor disturbs what the agent in the terminal is doing.
@MainActor
@Observable
public final class AssistantConversation {
    /// One entry of the transcript.
    public struct Message: Identifiable, Equatable, Sendable {
        /// Who the entry is from.
        public enum Role: Sendable, Equatable {
            /// The user's message.
            case user
            /// The assistant's answer.
            case assistant
            /// Something went wrong; the text says what.
            case error
        }

        /// Identifies the entry in the list.
        public let id: UUID
        /// Who the entry is from.
        public let role: Role
        /// The text.
        public let text: String

        /// Creates an entry.
        public init(id: UUID = UUID(), role: Role, text: String) {
            self.id = id
            self.role = role
            self.text = text
        }
    }

    /// The transcript, oldest first.
    public internal(set) var messages: [Message] = []
    /// What the user is typing.
    public var draft = ""
    /// Whether an answer is being waited for.
    public internal(set) var isBusy = false

    /// The CLI conversation the next message belongs to.
    @ObservationIgnored var conversationID = AssistantConversation.newConversationID()
    /// Whether the CLI has answered in this conversation, so the next message continues it.
    @ObservationIgnored var hasStarted = false
    @ObservationIgnored var task: Task<Void, Never>?

    /// Creates an empty conversation.
    public init() {}

    /// A fresh conversation identifier (the CLI wants a UUID).
    static func newConversationID() -> String { UUID().uuidString.lowercased() }

    /// Forgets the transcript and starts a new conversation with the next message.
    func reset() {
        task?.cancel()
        task = nil
        messages = []
        isBusy = false
        hasStarted = false
        conversationID = Self.newConversationID()
    }
}
