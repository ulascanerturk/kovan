import Foundation
import KovanCore

/// The adapter for the Codex CLI (design: "Codex CLI adaptörü").
///
/// Account isolation: each profile has its own `CODEX_HOME`, which holds `config.toml`, the sign-in and
/// `hooks.json`. Kovan never opens the CLI's credentials. Codex asks the user to review and trust
/// non-managed hooks the first time they would run (`/hooks` in the CLI); Kovan never passes a flag that
/// bypasses that check, and the setup screen tells the user to expect the prompt. The user's
/// `config.toml` (including `notify`) is left untouched.
public struct CodexAdapter: AgentAdapter {
    /// The command name of the CLI.
    public static let command = "codex"

    /// The hook events Kovan installs, in configuration order.
    public static let hookEvents = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PermissionRequest",
        "PreCompact", "Stop", "SessionEnd",
    ]

    /// Creates the adapter.
    public init() {}

    /// Codex CLI.
    public var kind: AgentKind { .codex }

    /// The documentation gives no version for the hooks feature; like the Claude adapter this is the
    /// version the adapter was written against and is refined when contract recordings exist.
    public var minimumCLIVersion: String { "0.0.0" }

    /// Hook decisions: the `PermissionRequest` hook can allow or deny.
    public var approvalCapability: ApprovalCapability { .hookDecision }

    /// `codex` itself, or node running the `@openai/codex` package.
    public func matches(_ process: ProcessInfoSnapshot) -> Bool {
        if process.name == Self.command { return true }
        if let path = process.executablePath, URL(fileURLWithPath: path).lastPathComponent == Self.command {
            return true
        }
        return process.arguments.contains { $0.contains("/@openai/codex/") || $0.hasSuffix("/@openai/codex") }
    }

    /// `codex --no-daemon [--model <id>]`, or `codex resume <session> --no-daemon [--model <id>]`, with the
    /// profile's `CODEX_HOME`.
    ///
    /// `--no-daemon`: Codex otherwise hands the session's work to a background server shared by every
    /// session of its `CODEX_HOME`. That server keeps the environment of the session that started it and
    /// outlives it, so the hooks of later sessions ran with another tab's `KOVAN_SESSION_ID` and token and
    /// the bridge refused them as an unknown session (seen with codex-cli 0.175.0 and a 0.179.0 server,
    /// 2026-12-20). Without the server the work, and with it the hooks, stays in the tab's own process tree.
    public func launchPlan(profile: AccountProfile, model: ModelRef?, resume agentSessionID: String?) throws
        -> AgentLaunchPlan
    {
        var command = [Self.command]
        if let agentSessionID { command += ["resume", agentSessionID] }
        command += Self.sessionArguments
        command += Self.localArguments(for: profile, model: model)
        command += Self.toolArguments(for: profile)
        command += Self.modelArguments(model, for: profile)
        return try plan(for: profile, command: command)
    }

    /// What every terminal session of Codex is started with: no shared background server (see
    /// ``launchPlan(profile:model:resume:)``). `codex exec` and `codex debug models` do not use that server
    /// and do not know the flag.
    static let sessionArguments = ["--no-daemon"]

    /// `-c mcp_servers.<name>.…`: the MCP servers of this session — the `kovan` commands as tools when the
    /// profile offers them (ADR-0030) and the device tools it turned on (ADR-0032). `config.toml` is neither
    /// read nor written, and `codex exec` gets none.
    ///
    /// Codex passes no environment to an MCP server unless the variables are named (`env_vars`). Its help
    /// calls `-c` deprecated (codex-cli 0.175.0) while it works; registering by hand is the way back.
    static func toolArguments(for profile: AccountProfile) -> [String] {
        AgentToolServer.codexArguments(profile.launchServers)
    }

    /// At Codex's approval prompt `y` approves and esc refuses (ADR-0027; from the CLI's prompt text, to
    /// be verified with the real CLI).
    public func approvalKeystrokes(for decision: ApprovalDecision) -> [UInt8]? {
        switch decision {
        case .allowOnce: Array("y".utf8)
        case .deny: [0x1B]
        case .allowForSession: nil
        }
    }

    /// `codex exec` reads a message from standard input, prints JSON Lines events and exits.
    public var hasAssistantMode: Bool { true }

    /// `codex exec --json --sandbox read-only --skip-git-repo-check [--model <id>] -`, and for a later turn
    /// `… resume <thread> -`: read-only, the message on standard input, events as JSON Lines. Codex names
    /// the thread itself, so the first turn's identifier is not passed on (ADR-0015, 2026-12-11).
    public func assistantPlan(profile: AccountProfile, model: ModelRef?, turn: AssistantTurn) throws -> AgentLaunchPlan?
    {
        var command = [Self.command, "exec", "--json", "--sandbox", "read-only", "--skip-git-repo-check"]
        command += Self.localArguments(for: profile, model: model)
        command += Self.modelArguments(model, for: profile)
        if !turn.isFirst { command += ["resume", turn.conversationID] }
        command.append("-")
        return try plan(for: profile, command: command)
    }

    /// The events `codex exec --json` printed: the thread from `thread.started`, the answer from the last
    /// `agent_message` item, an error from `turn.failed` or `error`. Lines that do not parse are skipped.
    public func assistantReply(from output: Data) -> AssistantReply? {
        var thread: String?
        var answer: String?
        var failure: String?
        for line in output.split(separator: UInt8(ascii: "\n")) {
            guard let event = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            switch event["type"] as? String {
            case "thread.started":
                thread = event["thread_id"] as? String ?? thread
            case "item.completed":
                let item = event["item"] as? [String: Any]
                if item?["type"] as? String == "agent_message", let text = item?["text"] as? String, !text.isEmpty {
                    answer = text
                }
            case "turn.failed":
                failure = (event["error"] as? [String: Any])?["message"] as? String ?? failure
            case "error":
                failure = event["message"] as? String ?? failure
            default:
                continue
            }
        }
        if let answer { return AssistantReply(text: answer, conversationID: thread) }
        if let failure { return AssistantReply(text: failure, conversationID: thread, isError: true) }
        return nil
    }

    /// An item that started or completed: reasoning, a command, a tool call or the answer.
    public func assistantProgress(fromLine line: Data) -> AssistantProgress? {
        guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            ["item.started", "item.updated", "item.completed"].contains(event["type"] as? String ?? ""),
            let item = event["item"] as? [String: Any]
        else { return nil }
        switch item["type"] as? String {
        case "reasoning": return .thinking
        case "agent_message": return .answering
        case "command_execution": return .running(item["command"] as? String ?? "")
        case "mcp_tool_call": return .tool(item["tool"] as? String ?? "MCP")
        case "web_search": return .searching(item["query"] as? String ?? "")
        default: return nil
        }
    }

    /// `codex debug models`: the CLI's own model catalog for this account (codex-cli 0.175.0). A local
    /// profile has none: its models are the local server's (ADR-0022).
    public func modelListQuery(profile: AccountProfile) throws -> AgentQuery? {
        guard !profile.isLocal else { return nil }
        return AgentQuery(plan: try plan(for: profile, command: [Self.command, "debug", "models"]))
    }

    /// `codex app-server`, asked for the account's limits (ADR-0038). A local profile and one with an API
    /// key have no plan limits.
    public func usageQuery(profile: AccountProfile) throws -> AgentQuery? {
        guard !profile.isLocal, profile.secretRefs.isEmpty else { return nil }
        return AgentQuery(
            plan: try plan(for: profile, command: [Self.command] + CodexLimitsQuery.command),
            input: CodexLimitsQuery.input, isAnswer: { CodexLimitsQuery.isAnswer($0) })
    }

    /// The account's windows in the app server's answer.
    public func usage(fromQuery output: Data) -> AccountUsage? {
        CodexLimitsQuery.usage(in: output)
    }

    /// `--oss --local-provider <ollama|lmstudio>` for a local profile (codex-cli 0.175.0): the provider
    /// is always named, because without it `codex` asks and `codex exec` fails.
    ///
    /// When the server said how much context it loaded the model with, Codex is told (`-c
    /// model_context_window=<n>`, ADR-0022, 2026-12-15): it has no metadata for a local model and would
    /// plan with a fallback window.
    static func localArguments(for profile: AccountProfile, model: ModelRef? = nil) -> [String] {
        guard let server = profile.localServer else { return [] }
        var arguments = ["--oss", "--local-provider", server.kind.codexProviderName]
        if let window = model?.contextWindow, window > 0 { arguments += ["-c", "model_context_window=\(window)"] }
        return arguments
    }

    /// `--model <id>` for the chosen model, or for a local profile's own when none was chosen.
    static func modelArguments(_ model: ModelRef?, for profile: AccountProfile) -> [String] {
        let id = model?.id ?? (profile.isLocal ? profile.defaultModelID : nil)
        guard let id, !id.isEmpty else { return [] }
        return ["--model", id]
    }

    /// The models the CLI lists (`visibility == "list"`), in its order (`priority`); hidden ones are left out.
    public func models(fromListing output: Data) -> [CatalogModel] {
        guard let root = try? JSONSerialization.jsonObject(with: output) as? [String: Any],
            let entries = root["models"] as? [[String: Any]]
        else { return [] }
        let listed = entries.enumerated().compactMap { index, entry -> (Int, CatalogModel)? in
            guard let slug = entry["slug"] as? String, !slug.isEmpty,
                (entry["visibility"] as? String ?? "list") == "list"
            else { return nil }
            let name = (entry["display_name"] as? String).flatMap { $0.isEmpty ? nil : $0 } ?? slug
            let order = entry["priority"] as? Int ?? index
            return (
                order,
                CatalogModel(id: slug, display: name, short: name, contextWindow: entry["context_window"] as? Int)
            )
        }
        return listed.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// The command with the profile's account around it: its `CODEX_HOME` and its own variables and secrets.
    private func plan(for profile: AccountProfile, command: [String]) throws -> AgentLaunchPlan {
        guard profile.agent == kind else { throw AgentAdapterError.wrongAgent(expected: kind, actual: profile.agent) }
        var environment = profile.environment
        if let directory = profile.configDirectory {
            environment["CODEX_HOME"] = directory.path
        }
        return AgentLaunchPlan(command: command, environment: environment, secretEnvironment: profile.secretRefs)
    }

    /// Writes Kovan's hooks into `<CODEX_HOME>/hooks.json`.
    public func installHooks(into profile: AccountProfile, options: HookInstallOptions) throws -> HookInstallReport {
        try CodexHookInstaller(directory: configurationDirectory(of: profile)).install(options)
    }

    /// Removes Kovan's hooks from `<CODEX_HOME>/hooks.json`.
    public func uninstallHooks(from profile: AccountProfile, options: HookInstallOptions) throws -> HookInstallReport {
        try CodexHookInstaller(directory: configurationDirectory(of: profile)).uninstall(options)
    }

    /// Maps Codex's hook payloads to normalized events.
    public func normalize(_ raw: RawHookEvent) -> [AgentEvent] {
        CodexEventNormalizer.normalize(raw)
    }

    /// Codex hook payloads name the session's rollout file.
    public func transcriptPath(in raw: RawHookEvent) -> URL? {
        Transcript.path(in: raw)
    }

    /// The model of the last turn and the context of the last request.
    public func transcriptEvents(from lines: [Data]) -> [AgentEvent] {
        CodexTranscript.events(from: lines, catalog: Self.catalog)
    }

    private static let catalog = (try? ModelCatalog.bundled()) ?? ModelCatalog()

    /// Codex reports what Kovan needs through hooks; terminal signals add nothing reliable.
    public func infer(from signal: TerminalSignal, current: SessionStatus) -> AgentEvent? {
        nil
    }

    /// The documented `/model [model]` command, typed into the CLI.
    public func modelSwitchStrategy(to model: ModelRef) -> ModelSwitchStrategy {
        .injectInput("/model \(model.id)\r")
    }

    /// The `PermissionRequest` hook output for a decision.
    public func decisionOutput(for decision: ApprovalDecision, request: RawHookEvent) -> String? {
        CodexEventNormalizer.decisionOutput(for: decision, request: request)
    }

    private func configurationDirectory(of profile: AccountProfile) throws -> URL {
        guard profile.agent == kind else { throw AgentAdapterError.wrongAgent(expected: kind, actual: profile.agent) }
        guard let directory = profile.configDirectory else { throw AgentAdapterError.missingConfigurationDirectory }
        return directory
    }
}
