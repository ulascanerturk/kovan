import Foundation

/// The vendor behind a model or an account profile.
///
/// Raw values are stored in SQLite and `config.toml`; renaming one is a schema change.
public enum ProviderKind: String, Codable, Sendable, CaseIterable {
    /// Anthropic (Claude).
    case anthropic
    /// OpenAI (GPT, Codex).
    case openai
    /// Google (Gemini).
    case google
    /// A locally hosted model.
    case local
    /// Any other, user-defined provider.
    case custom
}

/// Which agent CLI a session or profile is about.
///
/// Raw values are stored in SQLite and `config.toml`; renaming one is a schema change.
public enum AgentKind: String, Codable, Sendable, CaseIterable {
    /// Claude Code.
    case claudeCode = "claude-code"
    /// OpenAI Codex CLI.
    case codex
    /// Gemini CLI.
    case geminiCLI = "gemini-cli"
    /// An unrecognised agent or command.
    case generic
    /// A plain shell without an agent.
    case none
}

/// What a session is being used for; drives the tab icon.
///
/// Raw values are stored in SQLite; the declaration order is the tie-break order of the classifier.
public enum Purpose: String, Codable, CaseIterable, Sendable {
    /// Writing or changing code.
    case code
    /// Reviewing a change or pull request.
    case review
    /// Writing or running tests.
    case test
    /// Investigating a defect.
    case debug
    /// Writing documentation.
    case docs
    /// Shipping a build or change.
    case deploy
    /// Restructuring existing code.
    case refactor
    /// Reading and exploring.
    case research
    /// A plain shell.
    case shell
}

/// Whether a session's purpose was inferred or chosen by the user.
public enum PurposeSource: String, Codable, Sendable {
    /// The classifier decides.
    case automatic
    /// The user chose; the classifier never replaces it.
    case manual
}

/// The lifecycle and attention state of a session.
///
/// Raw values are stored in SQLite; see ``SessionStateMachine`` for the transitions.
public enum SessionStatus: String, Codable, Sendable, CaseIterable {
    /// The process is starting.
    case starting
    /// Waiting for the user; no turn is running.
    case idle
    /// A turn or command is running.
    case running
    /// The agent waits for an approval decision.
    case awaitingApproval
    /// The agent waits for a user reply.
    case awaitingInput
    /// The last turn or command finished successfully.
    case completed
    /// The last turn or command failed.
    case failed
    /// The process has exited; terminal state.
    case exited
}
