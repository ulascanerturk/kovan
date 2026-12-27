import Foundation
import KovanCore

/// The adapter for Claude Code (design: "Claude Code adaptörü").
///
/// Account isolation: each profile has its own configuration directory, passed as `CLAUDE_CONFIG_DIR`.
/// Kovan never reads the CLI's tokens; the first launch in a new directory shows the CLI's own sign-in.
public struct ClaudeCodeAdapter: AgentAdapter {
    /// The command name of the CLI.
    public static let command = "claude"

    /// The hook events Kovan installs, in configuration order.
    public static let hookEvents = [
        "SessionStart", "UserPromptSubmit", "PreToolUse", "PostToolUse", "PostToolUseFailure", "PermissionRequest",
        "Notification", "Stop", "StopFailure", "SessionEnd",
    ]

    /// Creates the adapter.
    public init() {}

    /// Claude Code.
    public var kind: AgentKind { .claudeCode }

    /// The version whose documented hook events this adapter installs.
    public var minimumCLIVersion: String { "2.1.339" }

    /// Hook decisions: the `PermissionRequest` hook can allow or deny.
    public var approvalCapability: ApprovalCapability { .hookDecision }

    /// `claude` itself, or node running the `@anthropic-ai/claude-code` package.
    public func matches(_ process: ProcessInfoSnapshot) -> Bool {
        if process.name == Self.command { return true }
        if let path = process.executablePath, URL(fileURLWithPath: path).lastPathComponent == Self.command {
            return true
        }
        return process.arguments.contains { $0.contains("/@anthropic-ai/claude-code/") }
    }

    /// `claude [--model <id>] [--resume <session>]` with the profile's `CLAUDE_CONFIG_DIR`.
    public func launchPlan(profile: AccountProfile, model: ModelRef?, resume agentSessionID: String?) throws
        -> AgentLaunchPlan
    {
        var command = [Self.command]
        command += Self.toolArguments(for: profile)
        command += Self.modelArguments(model, for: profile)
        if let agentSessionID { command += ["--resume", agentSessionID] }
        return try plan(for: profile, command: command, model: model)
    }

    /// `--mcp-config <json>`: the MCP servers of this session — the `kovan` commands as tools when the
    /// profile offers them (ADR-0030) and the device tools it turned on (ADR-0032). Nothing is written into
    /// the CLI's configuration, and the side assistant gets none.
    ///
    /// The flag takes several values, so it also swallows a positional argument that follows it: what
    /// comes next in the command must be another flag, or nothing.
    static func toolArguments(for profile: AccountProfile) -> [String] {
        AgentToolServer.claudeConfiguration(profile.launchServers).map { ["--mcp-config", $0] } ?? []
    }

    /// At Claude Code's permission prompt ⏎ takes the first option ("Yes") and esc refuses (ADR-0027;
    /// observed in 2.1.340, to be verified with the real CLI). "Always allow" has no stable key.
    public func approvalKeystrokes(for decision: ApprovalDecision) -> [UInt8]? {
        switch decision {
        case .allowOnce: [0x0D]
        case .deny: [0x1B]
        case .allowForSession: nil
        }
    }

    /// Claude Code's print mode serves the side assistant.
    public var hasAssistantMode: Bool { true }

    /// The tools the side assistant has: reading and searching only, so it cannot change a file or run
    /// a command.
    public static let assistantTools = "Read,Glob,Grep"

    /// One turn of the side assistant: print mode, events as JSON Lines, read-only.
    ///
    /// Read-only comes from the tool set — reading and searching, nothing that writes or runs — and the
    /// user's MCP servers are not loaded (`--strict-mcp-config`): the assistant works next to the agent
    /// in the terminal, on the same directory, with nobody to approve its actions. Plan mode is not used:
    /// it steered the model into long research ending in a plan nobody could approve.
    public func assistantPlan(profile: AccountProfile, model: ModelRef?, turn: AssistantTurn) throws -> AgentLaunchPlan?
    {
        var command = [
            Self.command, "--print", "--output-format", "stream-json", "--verbose", "--tools", Self.assistantTools,
            "--strict-mcp-config",
        ]
        // The directories of the terminals an autopilot turn looks after: readable, like the one it runs in.
        if !turn.readableDirectories.isEmpty {
            command += ["--add-dir"] + turn.readableDirectories.map(\.path)
        }
        command += Self.modelArguments(model, for: profile)
        command += [turn.isFirst ? "--session-id" : "--resume", turn.conversationID]
        return try plan(for: profile, command: command, model: model)
    }

    /// The CLI's result event: `{"type":"result","result":"…","session_id":"…","is_error":false}` — the last
    /// one of the JSON Lines events, or the single JSON value of `--output-format json` (an array of
    /// messages ending in it is read too). Anything else that was printed is taken as the answer text.
    public func assistantReply(from output: Data) -> AssistantReply? {
        let lines = output.split(separator: UInt8(ascii: "\n"))
        let events = lines.compactMap { try? JSONSerialization.jsonObject(with: Data($0)) as? [String: Any] }
        let parsed = events.isEmpty ? try? JSONSerialization.jsonObject(with: output) : nil
        let result =
            events.last { $0["type"] as? String == "result" }
            ?? (parsed as? [String: Any])
            ?? (parsed as? [[String: Any]])?.last { $0["type"] as? String == "result" }
        if let result {
            let text = (result["result"] as? String) ?? (result["error"] as? String) ?? ""
            let isError = (result["is_error"] as? Bool) ?? false
            guard !text.isEmpty || isError else { return nil }
            return AssistantReply(text: text, conversationID: result["session_id"] as? String, isError: isError)
        }
        guard events.isEmpty else { return nil }
        let text = (String(bytes: output, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : AssistantReply(text: text)
    }

    /// The last block of an `assistant` event: thinking, a tool call (its name and target) or text.
    public func assistantProgress(fromLine line: Data) -> AssistantProgress? {
        guard let event = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
            event["type"] as? String == "assistant",
            let block = ((event["message"] as? [String: Any])?["content"] as? [[String: Any]])?.last
        else { return nil }
        switch block["type"] as? String {
        case "thinking", "redacted_thinking": return .thinking
        case "text": return .answering
        case "tool_use":
            let name = block["name"] as? String ?? ""
            let input = block["input"] as? [String: Any] ?? [:]
            switch name {
            case "Read": return .reading(input["file_path"] as? String ?? "")
            case "Glob", "Grep": return .searching(input["pattern"] as? String ?? "")
            default: return .tool(name)
            }
        default: return nil
        }
    }

    /// Claude Code's own list of the models the account can use (ADR-0038). A local profile has none: its
    /// models are the local server's (ADR-0022).
    public func modelListQuery(profile: AccountProfile) throws -> AgentQuery? {
        guard !profile.isLocal else { return nil }
        return AgentQuery(
            plan: try plan(for: profile, command: [Self.command] + ClaudeControlQuery.command),
            input: ClaudeControlQuery.modelsInput, isAnswer: { ClaudeControlQuery.isModelsAnswer($0) })
    }

    /// The models of that list, each once, under its version.
    public func models(fromListing output: Data) -> [CatalogModel] {
        ClaudeControlQuery.models(in: output, catalog: Self.catalog)
    }

    /// The data behind the CLI's `/usage` screen (ADR-0038): the status line leaves out the weekly limits of
    /// single models. A local profile and one with an API key have no plan limits.
    public func usageQuery(profile: AccountProfile) throws -> AgentQuery? {
        guard !profile.isLocal, profile.secretRefs.isEmpty else { return nil }
        return AgentQuery(
            plan: try plan(for: profile, command: [Self.command] + ClaudeControlQuery.command),
            input: ClaudeControlQuery.usageInput, isAnswer: { ClaudeControlQuery.isUsageAnswer($0) })
    }

    /// The account's windows in the answer.
    public func usage(fromQuery output: Data) -> AccountUsage? {
        ClaudeControlQuery.usage(in: output)
    }

    /// The command with the profile's account around it: its configuration directory, its own
    /// variables and secrets, and none of the variables that would switch the account.
    private func plan(for profile: AccountProfile, command: [String], model: ModelRef? = nil) throws -> AgentLaunchPlan
    {
        guard profile.agent == kind else { throw AgentAdapterError.wrongAgent(expected: kind, actual: profile.agent) }
        var environment = profile.environment
        var removed = Self.accountOverridingVariables
        // A local profile's endpoint; what the profile sets itself wins.
        let local = profile.localServer.map {
            Self.localEnvironment(
                for: $0, modelID: model?.id ?? profile.defaultModelID, contextWindow: model?.contextWindow)
        }
        let pinned = (local ?? [:]).filter { environment[$0.key] == nil }
        if let directory = profile.configDirectory {
            let home = FileManager.default.homeDirectoryForCurrentUser
            if ClaudeAccountDiscovery.isDefaultDirectory(directory, home: home) {
                // The CLI's own default account: its state lives next to `~/.claude`, and naming the
                // directory explicitly would make the CLI look for it inside.
                removed.append("CLAUDE_CONFIG_DIR")
            } else {
                environment["CLAUDE_CONFIG_DIR"] = directory.path
            }
        }
        // What the profile sets itself (an API key, a custom endpoint) is of course kept.
        let provided = Set(environment.keys).union(profile.secretRefs.keys).union(pinned.keys)
        return AgentLaunchPlan(
            command: command, environment: environment, secretEnvironment: profile.secretRefs,
            removedEnvironment: removed.filter { !provided.contains($0) }, pinnedEnvironment: pinned)
    }

    /// `--model <id>` for the chosen model. A local profile always names one — its own when none was
    /// chosen — because the CLI's default is a Claude model the local server does not have (ADR-0022).
    static func modelArguments(_ model: ModelRef?, for profile: AccountProfile) -> [String] {
        let id = model?.id ?? (profile.isLocal ? profile.defaultModelID : nil)
        guard let id, !id.isEmpty else { return [] }
        return ["--model", id]
    }

    /// What points Claude Code at a model server on this Mac, as the servers' own guides give it: the
    /// address, a placeholder token the server ignores and an empty API key; LM Studio's guide also
    /// switches the attribution header off.
    ///
    /// The model is made known to the CLI as well (ADR-0022, 2026-12-15; Claude Code 2.1.347): as a custom
    /// model, which the CLI lists in its model picker and does not validate (print mode still logs
    /// `unrecognized_model`; that line is harmless); as the model behind the `haiku`, `sonnet` and
    /// `opus` names and of subagents, so that background requests do not ask the local server for a
    /// Claude model it does not have; and — when the server said how much context it loaded the model
    /// with — as the window the CLI compacts to. Without that the CLI assumes a million tokens.
    static func localEnvironment(
        for server: LocalModelServer, modelID: String? = nil, contextWindow: Int? = nil
    ) -> [String: String] {
        var environment = [
            "ANTHROPIC_BASE_URL": server.baseURL.absoluteString,
            "ANTHROPIC_AUTH_TOKEN": server.kind.placeholderToken,
            "ANTHROPIC_API_KEY": "",
        ]
        if server.kind == .lmStudio { environment["CLAUDE_CODE_ATTRIBUTION_HEADER"] = "0" }
        if let modelID, !modelID.isEmpty {
            for name in Self.localModelVariables { environment[name] = modelID }
        }
        if let contextWindow, contextWindow > 0 {
            environment["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] = String(contextWindow)
        }
        return environment
    }

    /// The variables that name a local profile's model to Claude Code.
    static let localModelVariables = [
        "ANTHROPIC_CUSTOM_MODEL_OPTION", "ANTHROPIC_DEFAULT_HAIKU_MODEL", "ANTHROPIC_DEFAULT_SONNET_MODEL",
        "ANTHROPIC_DEFAULT_OPUS_MODEL", "CLAUDE_CODE_SUBAGENT_MODEL",
    ]

    /// Variables that make Claude Code use an account or an endpoint other than the one signed in in
    /// its configuration directory. A session of an account profile must not inherit them.
    public static let accountOverridingVariables = [
        "ANTHROPIC_API_KEY", "ANTHROPIC_AUTH_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN", "ANTHROPIC_CUSTOM_HEADERS",
        "ANTHROPIC_BASE_URL", "CLAUDE_CODE_USE_BEDROCK", "CLAUDE_CODE_USE_VERTEX", "CLAUDE_CODE_USE_FOUNDRY",
        "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC",
    ]

    /// Writes Kovan's hooks and the status line bridge into `<CLAUDE_CONFIG_DIR>/settings.json`.
    public func installHooks(into profile: AccountProfile, options: HookInstallOptions) throws -> HookInstallReport {
        try ClaudeHookInstaller(directory: configurationDirectory(of: profile)).install(options)
    }

    /// Removes Kovan's hooks and restores the user's status line command.
    public func uninstallHooks(from profile: AccountProfile, options: HookInstallOptions) throws -> HookInstallReport {
        try ClaudeHookInstaller(directory: configurationDirectory(of: profile)).uninstall(options)
    }

    /// Maps Claude Code's hook payloads to normalized events.
    public func normalize(_ raw: RawHookEvent) -> [AgentEvent] {
        ClaudeEventNormalizer.normalize(raw)
    }

    /// Every Claude Code hook payload names the session's transcript.
    public func transcriptPath(in raw: RawHookEvent) -> URL? {
        Transcript.path(in: raw)
    }

    /// The model and the context window of the last assistant message.
    public func transcriptEvents(from lines: [Data]) -> [AgentEvent] {
        ClaudeTranscript.events(from: lines, catalog: Self.catalog)
    }

    private static let catalog = (try? ModelCatalog.bundled()) ?? ModelCatalog()

    /// Claude Code reports everything Kovan needs through hooks; terminal signals add nothing reliable.
    public func infer(from signal: TerminalSignal, current: SessionStatus) -> AgentEvent? {
        nil
    }

    /// The `/model` slash command, typed into the CLI.
    public func modelSwitchStrategy(to model: ModelRef) -> ModelSwitchStrategy {
        .injectInput("/model \(model.id)\r")
    }

    /// The `PermissionRequest` hook output for a decision.
    public func decisionOutput(for decision: ApprovalDecision, request: RawHookEvent) -> String? {
        ClaudeEventNormalizer.decisionOutput(for: decision, request: request)
    }

    private func configurationDirectory(of profile: AccountProfile) throws -> URL {
        guard profile.agent == kind else { throw AgentAdapterError.wrongAgent(expected: kind, actual: profile.agent) }
        guard let directory = profile.configDirectory else { throw AgentAdapterError.missingConfigurationDirectory }
        return directory
    }
}
