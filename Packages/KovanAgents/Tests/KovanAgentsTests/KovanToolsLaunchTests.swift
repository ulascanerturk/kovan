import Foundation
import KovanCore
import Testing

@testable import KovanAgents

/// The `kovan` commands as tools of an agent Kovan starts: given at launch, never written into the CLI's
/// configuration (ADR-0030, 2026-12-15).
@Suite("Kovan tools at launch")
struct KovanToolsLaunchTests {
    private func profile(
        _ agent: AgentKind, tools: Bool = true, local: LocalModelServer.Kind? = nil, devices: Set<DeviceTool> = []
    ) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: "Şirket", badgeLetter: "Ş", colorToken: "account.teal",
            provider: local != nil ? .local : agent == .codex ? .openai : .anthropic, agent: agent,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-test/profiles/sirket/\(agent.rawValue)"),
            defaultModelID: local == nil ? nil : "qwen-test", localServer: local.map { LocalModelServer(kind: $0) },
            offersKovanTools: tools, deviceTools: devices)
    }

    private static let claudeServer =
        #"{"mcpServers":{"kovan":{"command":"/bin/sh","args":["-c","exec \"${KOVAN_CLI:-kovan}\" mcp"]}}}"#
    private static let codexServer = [
        "-c", #"mcp_servers.kovan.command="/bin/sh""#,
        "-c", #"mcp_servers.kovan.args=["-c", "exec \"${KOVAN_CLI:-kovan}\" mcp"]"#,
        "-c", #"mcp_servers.kovan.env_vars=["KOVAN_CLI", "KOVAN_SESSION_ID", "KOVAN_TOKEN", "KOVAN_SOCKET"]"#,
    ]

    @Test("Claude Code gets the server as --mcp-config, always followed by a flag or by nothing")
    func claude() throws {
        let adapter = ClaudeCodeAdapter()
        let model = ModelRef(id: "claude-opus-5-5", displayName: "Opus 5.5", provider: .anthropic)
        #expect(
            try adapter.launchPlan(profile: profile(.claudeCode), model: nil, resume: nil).command
                == ["claude", "--mcp-config", Self.claudeServer])
        #expect(
            try adapter.launchPlan(profile: profile(.claudeCode), model: model, resume: "abc123").command
                == ["claude", "--mcp-config", Self.claudeServer, "--model", "claude-opus-5-5", "--resume", "abc123"])
        // The flag takes several values: a positional argument right after it would be swallowed.
        for resume in [nil, "abc123"] {
            let command = try adapter.launchPlan(profile: profile(.claudeCode), model: model, resume: resume).command
            let flag = try #require(command.firstIndex(of: "--mcp-config"))
            #expect(command[flag + 2].hasPrefix("--"))
        }
        #expect(
            try adapter.launchPlan(profile: profile(.claudeCode, local: .ollama), model: nil, resume: nil).command
                == ["claude", "--mcp-config", Self.claudeServer, "--model", "qwen-test"])
    }

    @Test("Codex gets the server as configuration overrides, with the names of the session's variables")
    func codex() throws {
        let adapter = CodexAdapter()
        let model = ModelRef(id: "gpt-5", displayName: "GPT-5", provider: .openai)
        #expect(
            try adapter.launchPlan(profile: profile(.codex), model: nil, resume: nil).command
                == ["codex", "--no-daemon"] + Self.codexServer)
        #expect(
            try adapter.launchPlan(profile: profile(.codex), model: model, resume: "019a").command
                == ["codex", "resume", "019a", "--no-daemon"] + Self.codexServer + ["--model", "gpt-5"])
        #expect(
            try adapter.launchPlan(profile: profile(.codex, local: .lmStudio), model: nil, resume: nil).command
                == ["codex", "--no-daemon", "--oss", "--local-provider", "lmstudio"] + Self.codexServer
                + ["--model", "qwen-test"])
    }

    @Test("a profile that turned the tools off is launched without them")
    func off() throws {
        #expect(
            try ClaudeCodeAdapter().launchPlan(profile: profile(.claudeCode, tools: false), model: nil, resume: nil)
                .command == ["claude"])
        #expect(
            try CodexAdapter().launchPlan(profile: profile(.codex, tools: false), model: nil, resume: nil).command
                == ["codex", "--no-daemon"])
    }

    @Test("device tools the profile turned on are given the same way, beside Kovan's own or alone (ADR-0032)")
    func deviceTools() throws {
        let both = profile(.claudeCode, devices: [.mobile, .mobileBuild])
        let claude = try ClaudeCodeAdapter().launchPlan(profile: both, model: nil, resume: "abc").command
        #expect(claude.count == 5 && claude[1] == "--mcp-config" && Array(claude[3...]) == ["--resume", "abc"])
        #expect(claude[2] == AgentToolServer.claudeConfiguration(both.launchServers))
        #expect(claude[2].contains(#""mobile-mcp":{"command":"npx""#) && claude[2].contains("mobilebuildmcp@latest"))

        let alone = profile(.codex, tools: false, devices: [.mobile])
        #expect(
            try CodexAdapter().launchPlan(profile: alone, model: nil, resume: nil).command == [
                "codex", "--no-daemon", "-c", #"mcp_servers.mobile-mcp.command="npx""#,
                "-c", #"mcp_servers.mobile-mcp.args=["-y", "@mobilenext/mobile-mcp@latest"]"#,
                "-c", #"mcp_servers.mobile-mcp.env={MOBILEMCP_DISABLE_TELEMETRY = "1"}"#,
            ])
        // Nothing needs a single quote inside: the shell hands every word on unchanged.
        let all = profile(.codex, devices: [.mobile, .mobileBuild])
        let words = try CodexAdapter().launchPlan(profile: all, model: nil, resume: nil).command
        #expect(!words.joined().contains("'") && !claude[2].contains("'"))
    }

    @Test("the side assistant never gets the tools: it has no session of its own")
    func assistant() throws {
        let turn = AssistantTurn(conversationID: "7E0C1D2A-0000-4000-8000-000000000001", isFirst: true)
        let claude = try #require(
            try ClaudeCodeAdapter().assistantPlan(
                profile: profile(.claudeCode, devices: [.mobile]), model: nil, turn: turn))
        #expect(!claude.command.contains("--mcp-config") && claude.command.contains("--strict-mcp-config"))
        let codex = try #require(
            try CodexAdapter().assistantPlan(profile: profile(.codex, devices: [.mobile]), model: nil, turn: turn))
        #expect(!codex.command.contains { $0.hasPrefix("mcp_servers.") })
    }

    @Test("the server survives the shell the agent is started through")
    func quoting() throws {
        let launcher = AgentLauncher(secrets: NoSecrets())
        let plan = try ClaudeCodeAdapter().launchPlan(profile: profile(.claudeCode), model: nil, resume: nil)
        let spec = try launcher.spawnSpec(
            for: plan, shellPath: "/bin/zsh", baseEnvironment: ["PATH": "/usr/bin"],
            workingDirectory: URL(fileURLWithPath: "/tmp"))
        // One single-quoted word: the shell expands nothing in it and hands the JSON on unchanged.
        #expect(spec.arguments.last?.hasSuffix("claude --mcp-config '\(Self.claudeServer)'") == true)
        #expect(!Self.claudeServer.contains("'"))
        #expect(!Self.codexServer.joined().contains("'"))
    }
}

/// Commands that run before the agent, in the session's terminal (a worktree being created, ADR-0031).
@Suite("Preparation before the agent")
struct LaunchPreparationTests {
    @Test("the commands run in order in the same shell, and the agent starts only after all of them succeeded")
    func preparation() throws {
        let launcher = AgentLauncher(secrets: NoSecrets())
        let plan = AgentLaunchPlan(
            command: ["claude", "--model", "opus"], environment: [:], removedEnvironment: ["ANTHROPIC_API_KEY"])
        let worktree = WorktreePlan(
            repository: URL(fileURLWithPath: "/Users/ada/Code/kovan"), name: "fix",
            directory: URL(fileURLWithPath: "/Users/ada/Code/kovan-worktrees/iki kelime"), branchExists: false,
            runsSetup: true)
        let spec = try launcher.spawnSpec(
            for: plan, shellPath: "/bin/zsh", baseEnvironment: ["PATH": "/usr/bin"],
            workingDirectory: worktree.repository, preparation: worktree.preparation)
        #expect(spec.workingDirectory == worktree.repository, "the worktree does not exist yet")
        #expect(
            spec.arguments == [
                "-i", "-c",
                "git -C /Users/ada/Code/kovan worktree add -b fix '/Users/ada/Code/kovan-worktrees/iki kelime'"
                    + " && cd '/Users/ada/Code/kovan-worktrees/iki kelime' && sh .kovan/worktree-setup.sh"
                    + " && exec env -u ANTHROPIC_API_KEY claude --model opus",
            ])
        // Without preparation the command is what it always was.
        let plain = try launcher.spawnSpec(
            for: plan, shellPath: "/bin/zsh", baseEnvironment: [:], workingDirectory: worktree.repository)
        #expect(plain.arguments.last == "exec env -u ANTHROPIC_API_KEY claude --model opus")
    }
}

/// A secret store with nothing in it.
private struct NoSecrets: SecretStore {
    func read(_ ref: KeychainRef) throws -> String? { nil }
    func write(_ value: String, for ref: KeychainRef) throws {}
    func delete(_ ref: KeychainRef) throws {}
}
