import Foundation
import KovanCore

/// Everything Kovan needs to know about one agent CLI (design: "Adaptör sözleşmesi").
///
/// Supporting a new CLI means writing one adapter; nothing else in the app names a concrete CLI.
public protocol AgentAdapter: Sendable {
    /// The agent this adapter handles.
    var kind: AgentKind { get }

    /// The oldest CLI version the adapter was written against, as printed by `<cli> --version`.
    var minimumCLIVersion: String { get }

    /// Whether a process under a terminal belongs to this agent (for agents the user starts by hand).
    func matches(_ process: ProcessInfoSnapshot) -> Bool

    /// The command line and the environment additions that start the CLI for a profile.
    /// - Parameters:
    ///   - profile: the account profile; its configuration directory isolates the account.
    ///   - model: the model to start with, or nil for the CLI's default.
    ///   - agentSessionID: the CLI's own session identifier to resume, when known.
    func launchPlan(profile: AccountProfile, model: ModelRef?, resume agentSessionID: String?) throws -> AgentLaunchPlan

    /// Installs or refreshes Kovan's hooks in the profile's CLI configuration. Idempotent.
    /// - Parameter options: `dryRun` computes the change without writing, for the diff shown to the user.
    func installHooks(into profile: AccountProfile, options: HookInstallOptions) throws -> HookInstallReport

    /// Removes Kovan's hooks and restores what installation replaced. Idempotent.
    func uninstallHooks(from profile: AccountProfile, options: HookInstallOptions) throws -> HookInstallReport

    /// Turns one raw hook event of this CLI into normalized events. Unknown events yield nothing;
    /// missing or malformed fields never fail.
    func normalize(_ raw: RawHookEvent) -> [AgentEvent]

    /// A fallback event guessed from a terminal signal, used only when no hook reported recently.
    func infer(from signal: TerminalSignal, current: SessionStatus) -> AgentEvent?

    /// How the model of a running session can be changed.
    func modelSwitchStrategy(to model: ModelRef) -> ModelSwitchStrategy

    /// How an approval decision can reach the CLI.
    var approvalCapability: ApprovalCapability { get }

    /// The exact text the CLI expects on the hook's standard output for a decision, or nil when the
    /// decision should be left to the CLI's own prompt.
    func decisionOutput(for decision: ApprovalDecision, request: RawHookEvent) -> String?

    /// The keys that give a decision at the CLI's own approval prompt, when no hook waits for one, or nil
    /// when the CLI has no such keys. Fragile — the prompt's layout belongs to the CLI — and used only by
    /// the assistant's autopilot (ADR-0027); the approval card never types.
    func approvalKeystrokes(for decision: ApprovalDecision) -> [UInt8]?

    /// Whether the CLI has a non-interactive mode a side assistant can use.
    var hasAssistantMode: Bool { get }

    /// The plan for one turn of a side assistant: the CLI run without a terminal — it reads the
    /// message from standard input, prints its answer and exits. Nil when the CLI has no such mode.
    /// - Parameter turn: which conversation the turn belongs to and whether it opens it.
    func assistantPlan(profile: AccountProfile, model: ModelRef?, turn: AssistantTurn) throws -> AgentLaunchPlan?

    /// Reads what the CLI printed for a side-assistant turn. Nil when nothing usable was printed.
    func assistantReply(from output: Data) -> AssistantReply?

    /// What one line the CLI printed during a side-assistant turn says it is doing, or nil. Only the
    /// kind of step and its target (a file, a pattern, a command) are read.
    func assistantProgress(fromLine line: Data) -> AssistantProgress?

    /// The query that makes the CLI print the models it offers to this account, or nil when the CLI has
    /// no such listing (ADR-0038).
    func modelListQuery(profile: AccountProfile) throws -> AgentQuery?

    /// The models in what that run printed, in the CLI's order; empty when nothing usable was printed.
    func models(fromListing output: Data) -> [CatalogModel]

    /// The query that makes the CLI print how much of the account's limits is used, or nil when the CLI has
    /// no such request or the account no plan limits (ADR-0038).
    func usageQuery(profile: AccountProfile) throws -> AgentQuery?

    /// The limits in what that run printed; nil when nothing usable was printed.
    func usage(fromQuery output: Data) -> AccountUsage?

    /// The CLI's own session transcript (JSON Lines) a hook payload points at, or nil (sdd 14.4).
    func transcriptPath(in raw: RawHookEvent) -> URL?

    /// The model and context events in new lines of that transcript. Only these two kinds of event:
    /// prompts, tool input and answers in the transcript are never turned into anything.
    func transcriptEvents(from lines: [Data]) -> [AgentEvent]
}

extension AgentAdapter {
    /// By default a decision cannot be typed.
    public func approvalKeystrokes(for decision: ApprovalDecision) -> [UInt8]? { nil }

    /// By default a CLI has no side-assistant mode.
    public var hasAssistantMode: Bool { false }

    /// By default there is no plan.
    public func assistantPlan(profile: AccountProfile, model: ModelRef?, turn: AssistantTurn) throws -> AgentLaunchPlan?
    {
        nil
    }

    /// By default nothing is read.
    public func assistantReply(from output: Data) -> AssistantReply? { nil }

    /// By default nothing is read.
    public func assistantProgress(fromLine line: Data) -> AssistantProgress? { nil }

    /// By default the CLI lists no models; the bundled catalog is used.
    public func modelListQuery(profile: AccountProfile) throws -> AgentQuery? { nil }

    /// By default nothing is read.
    public func models(fromListing output: Data) -> [CatalogModel] { [] }

    /// By default the CLI cannot be asked for limits.
    public func usageQuery(profile: AccountProfile) throws -> AgentQuery? { nil }

    /// By default nothing is read.
    public func usage(fromQuery output: Data) -> AccountUsage? { nil }

    /// By default the CLI has no transcript Kovan reads.
    public func transcriptPath(in raw: RawHookEvent) -> URL? { nil }

    /// By default nothing is read.
    public func transcriptEvents(from lines: [Data]) -> [AgentEvent] { [] }
}

/// One turn of a side-assistant conversation: the conversation's own identifier — it is not the
/// session of the terminal — and whether this turn opens the conversation or continues it.
public struct AssistantTurn: Sendable, Equatable {
    /// The identifier of the assistant's conversation (a UUID string).
    public var conversationID: String
    /// Whether this is the first message of the conversation.
    public var isFirst: Bool
    /// Directories the CLI may read besides the one it runs in: the working directories of the
    /// terminals an autopilot turn looks after (ADR-0027). Empty for an ordinary turn.
    public var readableDirectories: [URL]

    /// Creates a turn.
    public init(conversationID: String, isFirst: Bool, readableDirectories: [URL] = []) {
        self.conversationID = conversationID
        self.isFirst = isFirst
        self.readableDirectories = readableDirectories
    }
}

/// The answer of a side assistant to one message.
public struct AssistantReply: Sendable, Equatable {
    /// The answer text.
    public var text: String
    /// The conversation the CLI says the answer belongs to, when it says so.
    public var conversationID: String?
    /// Whether the CLI reported the turn as failed; `text` is then its message.
    public var isError: Bool

    /// Creates a reply.
    public init(text: String, conversationID: String? = nil, isError: Bool = false) {
        self.text = text
        self.conversationID = conversationID
        self.isError = isError
    }
}

/// What a side-assistant turn is doing while the answer is awaited.
public enum AssistantProgress: Sendable, Equatable {
    /// The model is thinking.
    case thinking
    /// It reads a file; the path as the CLI gave it.
    case reading(String)
    /// It searches; the pattern.
    case searching(String)
    /// It runs a command (read-only); the command line.
    case running(String)
    /// It uses another tool; the tool's name.
    case tool(String)
    /// It writes the answer.
    case answering
}

/// How to start an agent CLI.
///
/// `command[0]` may be a bare command name: the launcher resolves it through the user's login shell,
/// because the CLI is on the user's `PATH`, not on Kovan's. `environment` holds only what the adapter
/// adds; the launcher merges it into the session environment. Secrets are named by reference and read
/// from the Keychain by the launcher at spawn time — an adapter never sees a secret value.
public struct AgentLaunchPlan: Sendable, Equatable {
    /// The command and its arguments.
    public var command: [String]
    /// Non-secret environment variables to add.
    public var environment: [String: String]
    /// Environment variables whose values are read from the Keychain.
    public var secretEnvironment: [String: KeychainRef]
    /// Environment variables the CLI must not inherit — not from Kovan's environment and not from the
    /// user's shell startup files — because they would make it use another account or endpoint than
    /// the profile's.
    public var removedEnvironment: [String]
    /// Non-secret variables the CLI must see with exactly these values, whatever the user's shell
    /// startup files export: the launcher sets them again right before the CLI starts. A local model
    /// profile pins its endpoint this way (ADR-0022). The values appear in the process arguments, so a
    /// secret never goes here.
    public var pinnedEnvironment: [String: String]

    /// Creates a launch plan.
    public init(
        command: [String], environment: [String: String] = [:], secretEnvironment: [String: KeychainRef] = [:],
        removedEnvironment: [String] = [], pinnedEnvironment: [String: String] = [:]
    ) {
        self.command = command
        self.environment = environment
        self.secretEnvironment = secretEnvironment
        self.removedEnvironment = removedEnvironment
        self.pinnedEnvironment = pinnedEnvironment
    }
}

/// How the model of a running session is changed.
public enum ModelSwitchStrategy: Sendable, Equatable {
    /// Text typed into the CLI, for example `"/model <id>\r"`.
    case injectInput(String)
    /// The process is restarted and the CLI session resumed.
    case restartWithResume
    /// A new process and a new CLI session.
    case restartFresh
    /// The CLI cannot change its model.
    case unsupported
}

/// How an approval decision reaches the CLI.
public enum ApprovalCapability: Sendable, Equatable {
    /// The hook's output carries the decision.
    case hookDecision
    /// Keystrokes typed into the CLI's own prompt; fragile, behind a feature flag.
    case keystrokes(allow: [UInt8], deny: [UInt8])
    /// Kovan can only show the request and focus the tab.
    case none
}

/// Options of a hook installation or removal.
public struct HookInstallOptions: Sendable, Equatable {
    /// Compute the change without writing anything.
    public var dryRun: Bool
    /// When set, the approval hook waits this long for a decision from Kovan; nil leaves approvals to the CLI.
    public var decisionTimeoutMilliseconds: Int?

    /// Creates the options.
    public init(dryRun: Bool = false, decisionTimeoutMilliseconds: Int? = nil) {
        self.dryRun = dryRun
        self.decisionTimeoutMilliseconds = decisionTimeoutMilliseconds
    }
}

/// What a hook installation or removal changed, for the diff shown to the user.
public struct HookInstallReport: Sendable, Equatable {
    /// The configuration file that was (or would be) written.
    public var configurationFile: URL
    /// The file's text before the change; nil when it did not exist.
    public var before: String?
    /// The file's text after the change.
    public var after: String
    /// The copy of the previous file, when one was made.
    public var backupFile: URL?
    /// The hook events Kovan handles after the change.
    public var events: [String]

    /// Whether the change modifies the file.
    public var isChange: Bool { before != after }

    /// Creates a report.
    public init(configurationFile: URL, before: String?, after: String, backupFile: URL?, events: [String]) {
        self.configurationFile = configurationFile
        self.before = before
        self.after = after
        self.backupFile = backupFile
        self.events = events
    }
}

/// An error from an adapter.
public enum AgentAdapterError: LocalizedError, Equatable {
    /// The profile has no configuration directory.
    case missingConfigurationDirectory
    /// The CLI's configuration file exists but could not be understood; it was left untouched.
    case unreadableConfiguration(path: String)
    /// The profile belongs to another agent.
    case wrongAgent(expected: AgentKind, actual: AgentKind)

    /// A description of the failure.
    public var errorDescription: String? {
        switch self {
        case .missingConfigurationDirectory:
            "The account profile has no configuration directory."
        case .unreadableConfiguration(let path):
            "The configuration file at \(path) is not valid and was left unchanged."
        case .wrongAgent(let expected, let actual):
            "This profile is for \(actual.rawValue), not \(expected.rawValue)."
        }
    }
}

/// The adapters of this build, by agent.
public struct AdapterRegistry: Sendable {
    private let adapters: [AgentKind: any AgentAdapter]

    /// Creates a registry.
    public init(_ adapters: [any AgentAdapter]) {
        self.adapters = Dictionary(adapters.map { ($0.kind, $0) }) { first, _ in first }
    }

    /// The registry with every adapter this build ships.
    public static let standard = AdapterRegistry([ClaudeCodeAdapter(), CodexAdapter()])

    /// The adapter of an agent.
    public func adapter(for kind: AgentKind) -> (any AgentAdapter)? {
        adapters[kind]
    }

    /// The adapter that recognises a process, if any.
    public func adapter(matching process: ProcessInfoSnapshot) -> (any AgentAdapter)? {
        adapters.values.sorted { $0.kind.rawValue < $1.kind.rawValue }.first { $0.matches(process) }
    }
}
