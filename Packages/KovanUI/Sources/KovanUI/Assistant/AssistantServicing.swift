import Foundation
import KovanAgents
import KovanCore

/// What the side assistant reads of the tab in front when its context switch is on (ADR-0015,
/// 2026-12-11): the terminal's text, scrollback included, or the open document.
public struct AssistantContext: Sendable, Equatable {
    /// What kind of tab the text comes from.
    public enum Kind: String, Sendable, Equatable {
        /// A terminal with an agent running in it.
        case agentTerminal = "agent-terminal"
        /// A terminal with a plain shell (or a program in it).
        case terminal
        /// A terminal connected to another machine with `ssh`.
        case remoteTerminal = "ssh-terminal"
        /// A file open in an editor tab.
        case document
        /// The changes of a session's working tree (design §15.10).
        case changes
        /// The page of a session's browser tab (design §15.12).
        case browser = "browser-page"
    }

    /// The most lines of a terminal that are read.
    public static let maxLines = 1000
    /// The most characters sent; a longer text loses its beginning.
    public static let maxCharacters = 50_000

    /// What kind of tab it is.
    public var kind: Kind
    /// The tab's title, or the file's name.
    public var title: String
    /// The terminal's directory (`user@host:path` over ssh) or the file's path.
    public var location: String?
    /// The text, at most ``maxCharacters`` long.
    public var text: String
    /// Whether the beginning of the text was cut off.
    public var isTruncated: Bool

    /// Creates a context; a text longer than ``maxCharacters`` keeps only its end.
    public init(kind: Kind, title: String, location: String?, text: String) {
        self.kind = kind
        self.title = title
        self.location = location
        if text.count > Self.maxCharacters {
            self.text = String(text.suffix(Self.maxCharacters))
            isTruncated = true
        } else {
            self.text = text
            isTruncated = false
        }
    }
}

/// One message for the side assistant.
public struct AssistantRequest: Sendable, Equatable {
    /// The account the assistant runs under: the one chosen for the assistant, not a session's.
    public var profile: AccountProfile
    /// The model chosen for the assistant, or nil for the CLI's default.
    public var model: ModelRef?
    /// Which of the assistant's conversations this is and whether the message opens it.
    public var turn: AssistantTurn
    /// What the user asked.
    public var message: String
    /// Where the assistant works: fixed when its conversation opened.
    public var workingDirectory: URL
    /// The tab in front, when the context switch is on and a tab is open.
    public var context: AssistantContext?
    /// Every terminal of the window and what happened in them, when the autopilot is on (ADR-0027); the
    /// answer may then carry actions for Kovan.
    public var autopilot: AutopilotBrief?

    /// Creates a request.
    public init(
        profile: AccountProfile, model: ModelRef?, turn: AssistantTurn, message: String, workingDirectory: URL,
        context: AssistantContext? = nil, autopilot: AutopilotBrief? = nil
    ) {
        self.profile = profile
        self.model = model
        self.turn = turn
        self.message = message
        self.workingDirectory = workingDirectory
        self.context = context
        self.autopilot = autopilot
    }
}

/// What came back for a message.
public enum AssistantOutcome: Sendable, Equatable {
    /// The CLI answered (the reply may itself be an error the CLI reported).
    case reply(AssistantReply)
    /// The CLI could not be run or printed nothing usable; the text says why.
    case failed(String)
}

/// Runs the side assistant (ADR-0015): the chosen account's agent CLI in its non-interactive mode, one
/// run per message. `App/` implements it; Kovan itself never calls a model.
public protocol AssistantServicing: Sendable {
    /// Whether the agent's CLI has a mode the assistant can use.
    func supports(_ agent: AgentKind) -> Bool
    /// Sends one message and waits for the answer, reporting what the CLI is doing on the way.
    /// Cancelling the task ends the CLI run.
    func send(_ request: AssistantRequest, progress: @escaping @Sendable (AssistantProgress) -> Void) async
        -> AssistantOutcome
    /// The models the account's CLI offers, from the CLI itself; nil when it has no listing or the
    /// listing failed (the bundled catalog is used then).
    func models(for profile: AccountProfile) async -> [CatalogModel]?
}

extension AssistantServicing {
    /// By default the CLI lists no models.
    public func models(for profile: AccountProfile) async -> [CatalogModel]? { nil }
}
