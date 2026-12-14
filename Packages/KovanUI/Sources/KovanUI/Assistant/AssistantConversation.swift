import Foundation
import KovanAgents
import Observation

/// The side assistant's conversation: what was asked and answered, kept in memory only.
///
/// There is one per window (ADR-0015, 2026-12-11): switching tabs or groups keeps it. It is a
/// conversation of its own — a separate CLI session next to the ones in the terminals — so it neither
/// sees nor disturbs what an agent in a terminal is doing; it only reads the tab in front when asked to.
/// The exception is the autopilot (ADR-0027), which the user turns on: then it reads every terminal and
/// Kovan runs the actions its answers ask for.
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
            /// A note of Kovan's in the transcript, such as a new conversation after an account change.
            case notice
            /// Something the autopilot did on the assistant's request: an approval given, a prompt typed.
            case action
        }

        /// Identifies the entry in the list.
        public let id: UUID
        /// Who the entry is from.
        public let role: Role
        /// The text.
        public let text: String
        /// For a user's message: the tab whose content went with it, if any.
        public let contextLabel: String?

        /// Creates an entry.
        public init(id: UUID = UUID(), role: Role, text: String, contextLabel: String? = nil) {
            self.id = id
            self.role = role
            self.text = text
            self.contextLabel = contextLabel
        }
    }

    /// The transcript, oldest first.
    public internal(set) var messages: [Message] = []
    /// What the user is typing.
    public var draft = ""
    /// Whether an answer is being waited for.
    public internal(set) var isBusy = false
    /// What the CLI said it is doing last while the answer is awaited.
    public internal(set) var progress: AssistantProgress?
    /// When the awaited message was sent.
    public internal(set) var busySince: Date?

    /// The CLI conversation the next message belongs to.
    @ObservationIgnored var conversationID = AssistantConversation.newConversationID()
    /// Whether the CLI has answered in this conversation, so the next message continues it.
    @ObservationIgnored var hasStarted = false
    /// The directory the CLI conversation runs in, fixed by its first message: the CLIs keep their
    /// sessions per directory, so a continuation elsewhere would not find it.
    @ObservationIgnored var workingDirectory: URL?
    @ObservationIgnored var task: Task<Void, Never>?

    /// Creates an empty conversation.
    public init() {}

    /// A fresh conversation identifier (the CLI wants a UUID).
    static func newConversationID() -> String { UUID().uuidString.lowercased() }

    /// Forgets the transcript and starts a new conversation with the next message.
    func reset() {
        startNewCLIConversation()
        messages = []
    }

    /// Keeps the transcript on screen, but the next message opens a new CLI conversation (another
    /// account cannot continue this one). A pending answer is dropped.
    func startNewCLIConversation() {
        task?.cancel()
        task = nil
        finishWaiting()
        hasStarted = false
        workingDirectory = nil
        conversationID = Self.newConversationID()
    }

    /// The answer came, failed or was stopped: nothing is awaited any more.
    func finishWaiting() {
        isBusy = false
        progress = nil
        busySince = nil
    }
}
