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

/// What kind of thing a tool does, as the adapter classifies it from the CLI's tool name.
///
/// A tool the adapter does not know is `.other`; the kind is never guessed.
public enum ToolKind: String, Codable, Sendable, CaseIterable {
    /// Reads files or searches them.
    case read
    /// Writes or edits files.
    case edit
    /// Runs a shell command.
    case shell
    /// Reaches the network.
    case network
    /// A tool of an MCP server.
    case mcp
    /// Anything the adapter does not know.
    case other
}

/// The structured input of a tool call that waits for a decision (design §10.1, ADR-0036).
///
/// It exists for the decision only: it is in memory, is not `Codable`, and `ApprovalRequest` leaves it
/// out of its encoded form, so it can never reach the event log, the database or a diagnostic bundle.
public struct ToolCall: Sendable, Hashable {
    /// The most bytes of a command that are kept (64 KiB, UTF-8).
    public static let commandByteLimit = 65_536

    /// What kind of tool this is.
    public var kind: ToolKind
    /// The whole shell command, line breaks kept; nil for a tool that runs no command.
    public var commandText: String?
    /// The paths the tool targets, as the CLI named them.
    public var paths: [String]
    /// The working directory the CLI reported.
    public var workingDirectory: String?
    /// True when the command was longer than ``commandByteLimit`` and was cut.
    public var isTruncated: Bool
    /// True when the command (without surrounding whitespace) has more than one line.
    public var isMultiline: Bool
    /// True when the tool input carried something the structured fields do not capture (an option such as
    /// `run_in_background`, a search pattern): the decision cannot rest on the fields alone.
    public var hasUnrecognizedInput: Bool

    /// Creates a call.
    public init(
        kind: ToolKind, commandText: String? = nil, paths: [String] = [], workingDirectory: String? = nil,
        isTruncated: Bool = false, isMultiline: Bool = false, hasUnrecognizedInput: Bool = false
    ) {
        self.kind = kind
        self.commandText = commandText
        self.paths = paths
        self.workingDirectory = workingDirectory
        self.isTruncated = isTruncated
        self.isMultiline = isMultiline
        self.hasUnrecognizedInput = hasUnrecognizedInput
    }

    /// Builds a call from a command text: cuts it to ``commandByteLimit`` bytes on a character boundary
    /// (setting `isTruncated`) and derives `isMultiline` from the command as the CLI sent it.
    public static func make(
        kind: ToolKind, command: String?, paths: [String] = [], workingDirectory: String? = nil,
        hasUnrecognizedInput: Bool = false
    ) -> ToolCall {
        guard let command else {
            return ToolCall(
                kind: kind, paths: paths, workingDirectory: workingDirectory,
                hasUnrecognizedInput: hasUnrecognizedInput)
        }
        let (text, cut) = cut(command, toByteLimit: commandByteLimit)
        let multiline = command.trimmingCharacters(in: .whitespacesAndNewlines).contains(where: \.isNewline)
        return ToolCall(
            kind: kind, commandText: text, paths: paths, workingDirectory: workingDirectory,
            isTruncated: cut, isMultiline: multiline, hasUnrecognizedInput: hasUnrecognizedInput)
    }

    /// Cuts `text` to at most `limit` UTF-8 bytes without splitting a character.
    static func cut(_ text: String, toByteLimit limit: Int) -> (text: String, truncated: Bool) {
        guard text.utf8.count > limit else { return (text, false) }
        var end = text.startIndex
        var used = 0
        for index in text.indices {
            let next = text.index(after: index)
            let size = text[index..<next].utf8.count
            if used + size > limit { break }
            used += size
            end = next
        }
        return (String(text[..<end]), true)
    }
}

/// A tool call that waits for the user's approval.
///
/// The coded form carries `id`, `toolName`, `command` and `explanation` only. `call` is the structured
/// input for the decision: it is left out of encoding (decoding gives nil) so that the tool input can never
/// reach the event log, the database or a diagnostic bundle.
public struct ApprovalRequest: Codable, Sendable, Hashable {
    /// Identity of the IPC request, used to answer it. It must be unique per received request and is assigned by
    /// the receiver: it is not derived from the payload (the recorded `PermissionRequest` payloads carry no
    /// `tool_use_id`, and `prompt_id` / `turn_id` repeat within a turn, so a payload-derived id can collide).
    public var id: String
    /// Name of the tool, for example `Bash`.
    public var toolName: String
    /// One-line summary of the command.
    public var command: String
    /// Explanation the adapter supplied.
    public var explanation: String?
    /// The whole tool call, in memory only; nil when the source carried no tool details.
    public var call: ToolCall?

    private enum CodingKeys: String, CodingKey {
        case id, toolName, command, explanation
    }

    /// Creates a request.
    public init(
        id: String, toolName: String, command: String, explanation: String? = nil, call: ToolCall? = nil
    ) {
        self.id = id
        self.toolName = toolName
        self.command = command
        self.explanation = explanation
        self.call = call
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
