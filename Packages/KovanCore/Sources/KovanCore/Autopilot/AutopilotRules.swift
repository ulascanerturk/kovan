import Foundation

/// The rule set of a tab group: what the autopilot may approve without asking the user (ADR-0036).
public enum AutopilotRuleSet: String, Codable, Sendable, CaseIterable {
    /// Nothing is approved by rule. The default.
    case askOnly
    /// Local read tools inside the project.
    case read
    /// Read, file edits inside the project (protected paths excepted) and the listed commands.
    case safeDevelopment
    /// The rules decide nothing; the assistant's action is applied. Never the default.
    case unrestricted
}

/// One line of the command list of a group.
public struct ApprovedCommand: Codable, Sendable, Hashable {
    /// The command, matched exactly (after the whitespace normalisation of ``AutopilotPolicy``). It may contain
    /// a pipe or a redirection: the user wrote it.
    public var text: String
    /// Every project file the line points at (project-relative path) mapped to the digest of the approved content.
    public var scriptDigests: [String: String]
    /// Whether the autopilot may approve this command where approving means running it outside the CLI's
    /// sandbox (a Codex request). Off unless the user turned it on for this line (ADR-0036).
    public var allowsSandboxEscape: Bool

    /// Creates a listed command.
    public init(text: String, scriptDigests: [String: String] = [:], allowsSandboxEscape: Bool = false) {
        self.text = text
        self.scriptDigests = scriptDigests
        self.allowsSandboxEscape = allowsSandboxEscape
    }

    /// Decodes a listed command; a missing `scriptDigests` is empty.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try container.decode(String.self, forKey: .text)
        self.scriptDigests = try container.decodeIfPresent([String: String].self, forKey: .scriptDigests) ?? [:]
        self.allowsSandboxEscape = try container.decodeIfPresent(Bool.self, forKey: .allowsSandboxEscape) ?? false
    }

    private enum CodingKeys: String, CodingKey {
        case text, scriptDigests, allowsSandboxEscape
    }
}

/// The autopilot settings of a tab group.
public struct AutopilotGroupRules: Codable, Sendable, Hashable {
    /// The rule set. `askOnly` by default.
    public var ruleSet: AutopilotRuleSet
    /// The command list of `safeDevelopment`.
    public var commands: [ApprovedCommand]
    /// Project-relative paths added to the built-in protected list; each protects the path and everything under it.
    public var extraProtectedPaths: [String]

    /// Creates group rules.
    public init(
        ruleSet: AutopilotRuleSet = .askOnly, commands: [ApprovedCommand] = [], extraProtectedPaths: [String] = []
    ) {
        self.ruleSet = ruleSet
        self.commands = commands
        self.extraProtectedPaths = extraProtectedPaths
    }

    /// The rules a new group starts with: `askOnly`, no commands, no extra paths.
    public static let `default` = AutopilotGroupRules()

    /// Decodes group rules; a missing key takes its default (an unknown rule set decodes as an error).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.ruleSet = try container.decodeIfPresent(AutopilotRuleSet.self, forKey: .ruleSet) ?? .askOnly
        self.commands = try container.decodeIfPresent([ApprovedCommand].self, forKey: .commands) ?? []
        self.extraProtectedPaths = try container.decodeIfPresent([String].self, forKey: .extraProtectedPaths) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case ruleSet, commands, extraProtectedPaths
    }
}

/// The identifier of the rule behind a verdict. Raw values are shown in the conversation and stored in
/// the decision log: renaming one is a contract change.
public enum PolicyRule: String, Codable, Sendable, CaseIterable {
    /// A read inside the project.
    case readInProject = "allow.read-in-project"
    /// An edit inside the project, outside the protected paths.
    case editInProject = "allow.edit-in-project"
    /// A command equal to a line of the command list.
    case listedCommand = "allow.listed-command"
    /// The rule set does not cover this kind of call.
    case ruleSet = "ask.rule-set"
    /// A listed command that is not run from the project root.
    case workingDirectory = "ask.working-directory"
    /// A listed command whose approval would run it outside the sandbox, and the line does not allow that.
    case sandboxEscape = "ask.sandbox-escape"
    /// A shell command that is not on the list.
    case unmatched = "ask.unmatched"
    /// No structured input, a truncated one, or a shell call without a command.
    case unstructured = "ask.unstructured"
    /// An unlisted command with a shell metacharacter, a control character or a line break.
    case compoundCommand = "ask.compound-command"
    /// A path outside the project.
    case outsideProject = "ask.outside-project"
    /// An edit of a protected path, or a read of `.env`.
    case protectedPath = "ask.protected-path"
    /// A listed command whose script changed, vanished or cannot be checked.
    case scriptChanged = "ask.script-changed"
    /// A listed line that holds shell expansion (`$`, a backtick, `*`, `?`, `[`, `{`, a word starting with `~`) or a
    /// directory change (`cd`, `pushd`, `popd`): which file would run cannot be read from its text.
    case shellExpansion = "ask.shell-expansion"
    /// A tool that reaches the network.
    case networkTool = "ask.network-tool"
    /// A tool of an MCP server.
    case mcpTool = "ask.mcp-tool"
    /// A tool the adapter does not know.
    case unknownTool = "ask.unknown-tool"
    /// A read or an edit that names no path.
    case noTarget = "ask.no-target"
    /// Produced by the caller, not by the evaluator: a keystroke approval the profile does not allow.
    case keystrokePath = "ask.keystroke-path"
    /// The `unrestricted` rule set: the model decides.
    case freeModelDecides = "free.model-decides"
}
