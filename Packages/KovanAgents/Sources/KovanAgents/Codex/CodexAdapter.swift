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

    /// `codex [--model <id>]`, or `codex resume <session> [--model <id>]`, with the profile's `CODEX_HOME`.
    public func launchPlan(profile: AccountProfile, model: ModelRef?, resume agentSessionID: String?) throws
        -> AgentLaunchPlan
    {
        guard profile.agent == kind else { throw AgentAdapterError.wrongAgent(expected: kind, actual: profile.agent) }
        var command = [Self.command]
        if let agentSessionID { command += ["resume", agentSessionID] }
        if let model { command += ["--model", model.id] }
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
