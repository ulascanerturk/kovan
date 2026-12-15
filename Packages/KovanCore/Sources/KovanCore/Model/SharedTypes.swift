import Foundation

/// A model an agent reports or a profile selects.
public struct ModelRef: Codable, Sendable, Hashable {
    /// Provider model identifier, for example `claude-opus-5-5`.
    public var id: String
    /// Human-readable name, for example "Claude Opus 5.5".
    public var displayName: String
    /// The vendor of the model.
    public var provider: ProviderKind
    /// The context the model runs with, in tokens, when the caller knows it: the length a local model
    /// server loaded the model with (ADR-0022). Nil for a cloud model; never stored.
    public var contextWindow: Int?

    /// Creates a model reference.
    public init(id: String, displayName: String, provider: ProviderKind, contextWindow: Int? = nil) {
        self.id = id
        self.displayName = displayName
        self.provider = provider
        self.contextWindow = contextWindow
    }
}

/// A pointer to a Keychain item; never the secret value itself.
public struct KeychainRef: Codable, Sendable, Hashable {
    /// Keychain service, `app.kovan.account` for profile secrets.
    public var service: String
    /// Keychain account, the profile UUID string.
    public var account: String

    /// Creates a reference.
    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }
}

/// A tool call that waits for the user's approval.
public struct ApprovalRequest: Codable, Sendable, Hashable {
    /// Identity of the IPC request, used to answer it.
    public var id: String
    /// Name of the tool, for example `Bash`.
    public var toolName: String
    /// One-line summary of the command.
    public var command: String
    /// Explanation the adapter supplied.
    public var explanation: String?

    /// Creates a request.
    public init(id: String, toolName: String, command: String, explanation: String? = nil) {
        self.id = id
        self.toolName = toolName
        self.command = command
        self.explanation = explanation
    }
}

/// The user's answer on the approval card.
public enum ApprovalDecision: String, Codable, Sendable, CaseIterable {
    /// Run this call once (`allow/once`).
    case allowOnce
    /// Allow this kind of call for the rest of the session (`allow/session`).
    case allowForSession
    /// Refuse and let the agent try another way (`deny`).
    case deny
}

/// The part of a tool input the classifier may look at: no file contents, no full commands.
public struct ToolInputSummary: Codable, Sendable, Hashable {
    /// The first words of a shell command.
    public var commandPrefix: String?
    /// Extension of the file a tool touches, with or without the dot.
    public var fileExtension: String?
    /// The files the tool is about to write, as the CLI named them (absolute, or relative to the
    /// session's directory). The changes pane attributes a file to its session by these (design §15.10).
    /// In memory only: never stored, logged or put into an event summary (§18.3) — the coding keys leave
    /// them out, so an encoded summary does not carry them either.
    public var writtenPaths: [String] = []

    /// Creates a summary.
    public init(commandPrefix: String? = nil, fileExtension: String? = nil, writtenPaths: [String] = []) {
        self.commandPrefix = commandPrefix
        self.fileExtension = fileExtension
        self.writtenPaths = writtenPaths
    }

    private enum CodingKeys: String, CodingKey {
        case commandPrefix, fileExtension
    }
}

/// Why an agent session started.
public enum StartSource: String, Codable, Sendable, CaseIterable {
    /// A fresh start.
    case startup
    /// Resumed from a stored conversation.
    case resume
    /// Started by `/clear`.
    case clear
    /// Started by compaction.
    case compact
    /// The CLI did not say.
    case unknown
}

/// A hook event exactly as the agent CLI delivered it, before an adapter normalises it.
public struct RawHookEvent: Sendable, Hashable {
    /// The CLI that sent it.
    public var agent: AgentKind
    /// The CLI's own event name.
    public var event: String
    /// Raw JSON bytes of the payload.
    public var payload: Data
    /// When Kovan received it.
    public var receivedAt: Date

    /// Creates a raw event.
    public init(agent: AgentKind, event: String, payload: Data, receivedAt: Date) {
        self.agent = agent
        self.event = event
        self.payload = payload
        self.receivedAt = receivedAt
    }
}
