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

/// How long the autopilot may work by itself in one tab group after a message of the user (design §15.11):
/// when a limit is reached that group pauses, the others go on. `0` means "no such limit". The window-wide limit
/// of automatic turns is separate.
public struct AutopilotBudget: Codable, Sendable, Hashable {
    /// The most automatic turns a group can be given.
    public static let turnRange = 0...1000
    /// The most minutes a group can be given (a day).
    public static let minuteRange = 0...1440

    /// The most automatic turns that carry an event of the group; `0` for no limit. 30 by default.
    public var automaticTurns: Int
    /// The most minutes since the user's message; `0` for no limit. 60 by default.
    public var minutes: Int

    /// Creates a budget; values outside the ranges are brought into them.
    public init(automaticTurns: Int = 30, minutes: Int = 60) {
        self.automaticTurns = min(max(automaticTurns, Self.turnRange.lowerBound), Self.turnRange.upperBound)
        self.minutes = min(max(minutes, Self.minuteRange.lowerBound), Self.minuteRange.upperBound)
    }

    /// The budget a group starts with: 30 automatic turns, 60 minutes.
    public static let `default` = AutopilotBudget()

    /// Which limit is reached.
    public enum Limit: Sendable, Equatable {
        /// The automatic turns are used up.
        case turns
        /// The time is over.
        case time
    }

    /// The limit that is reached, or nil while there is budget left. The time is asked first: it is the one that
    /// passes without the autopilot doing anything.
    ///
    /// - Parameters:
    ///   - turns: The automatic turns already run for the group since the user's message.
    ///   - elapsed: The seconds since that message.
    public func exhausted(turns: Int, elapsed: TimeInterval) -> Limit? {
        if minutes > 0, elapsed >= TimeInterval(minutes) * 60 { return .time }
        if automaticTurns > 0, turns >= automaticTurns { return .turns }
        return nil
    }

    /// Decodes a budget; a missing key takes its default and a value outside its range is brought into it.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            automaticTurns: try container.decodeIfPresent(Int.self, forKey: .automaticTurns) ?? 30,
            minutes: try container.decodeIfPresent(Int.self, forKey: .minutes) ?? 60)
    }

    private enum CodingKeys: String, CodingKey {
        case automaticTurns, minutes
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
    /// How long the autopilot may work by itself in the group after a message of the user.
    public var budget: AutopilotBudget

    /// Creates group rules.
    public init(
        ruleSet: AutopilotRuleSet = .askOnly, commands: [ApprovedCommand] = [], extraProtectedPaths: [String] = [],
        budget: AutopilotBudget = .default
    ) {
        self.ruleSet = ruleSet
        self.commands = commands
        self.extraProtectedPaths = extraProtectedPaths
        self.budget = budget
    }

    /// The rules a new group starts with: `askOnly`, no commands, no extra paths, the default budget.
    public static let `default` = AutopilotGroupRules()

    /// Decodes group rules; a missing key takes its default (an unknown rule set decodes as an error).
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.ruleSet = try container.decodeIfPresent(AutopilotRuleSet.self, forKey: .ruleSet) ?? .askOnly
        self.commands = try container.decodeIfPresent([ApprovedCommand].self, forKey: .commands) ?? []
        self.extraProtectedPaths = try container.decodeIfPresent([String].self, forKey: .extraProtectedPaths) ?? []
        self.budget = try container.decodeIfPresent(AutopilotBudget.self, forKey: .budget) ?? .default
    }

    private enum CodingKeys: String, CodingKey {
        case ruleSet, commands, extraProtectedPaths, budget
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
