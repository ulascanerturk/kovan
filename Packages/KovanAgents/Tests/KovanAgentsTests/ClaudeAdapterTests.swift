import Foundation
import KovanCore
import Testing

@testable import KovanAgents

@Suite("Claude Code adapter")
struct ClaudeAdapterTests {
    private let adapter = ClaudeCodeAdapter()

    private func profile(_ directory: URL? = URL(fileURLWithPath: "/tmp/kovan-test/profiles/sirket/claude"))
        -> AccountProfile
    {
        AccountProfile(
            id: AccountID(), displayName: "Şirket", badgeLetter: "Ş", colorToken: "account.teal",
            provider: .anthropic, agent: .claudeCode, configDirectory: directory,
            environment: ["EDITOR": "vim"],
            secretRefs: ["ANTHROPIC_API_KEY": KeychainRef(service: "app.kovan.account", account: "x")],
            // The tools Kovan offers an agent at launch have a suite of their own (KovanToolsLaunchTests).
            offersKovanTools: false)
    }

    @Test("processes are recognised by name, by path or by the npm package")
    func matches() {
        #expect(adapter.matches(ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "claude")))
        #expect(
            adapter.matches(
                ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "2.1.339", executablePath: "/Users/x/.local/bin/claude")
            ))
        let node = ProcessInfoSnapshot(
            pid: 1, parentPID: 0, name: "node",
            arguments: ["node", "/opt/homebrew/lib/node_modules/@anthropic-ai/claude-code/cli.js"])
        #expect(adapter.matches(node))
        #expect(!adapter.matches(ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "zsh")))
        #expect(
            !adapter.matches(ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "node", arguments: ["node", "server.js"])))
    }

    @Test("the launch plan isolates the account and names secrets only by reference")
    func launchPlan() throws {
        let model = ModelRef(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", provider: .anthropic)
        let plan = try adapter.launchPlan(profile: profile(), model: model, resume: "abc123")

        #expect(plan.command == ["claude", "--model", "claude-opus-5-5", "--resume", "abc123"])
        #expect(plan.environment == ["CLAUDE_CONFIG_DIR": "/tmp/kovan-test/profiles/sirket/claude", "EDITOR": "vim"])
        #expect(plan.secretEnvironment.keys.sorted() == ["ANTHROPIC_API_KEY"])
        #expect(try adapter.launchPlan(profile: profile(), model: nil, resume: nil).command == ["claude"])
    }

    @Test("a profile of another agent is refused")
    func wrongAgent() {
        var other = profile()
        other.agent = .codex
        #expect(throws: AgentAdapterError.wrongAgent(expected: .claudeCode, actual: .codex)) {
            try adapter.launchPlan(profile: other, model: nil, resume: nil)
        }
        #expect(throws: AgentAdapterError.missingConfigurationDirectory) {
            try adapter.installHooks(into: profile(nil), options: HookInstallOptions())
        }
    }

    @Test("the model is switched with the slash command and approvals go through the hook")
    func strategies() {
        let model = ModelRef(id: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", provider: .anthropic)
        #expect(adapter.modelSwitchStrategy(to: model) == .injectInput("/model claude-sonnet-5-5\r"))
        #expect(adapter.approvalCapability == .hookDecision)
        #expect(adapter.infer(from: .bell, current: .running) == nil)
    }

    @Test("the registry finds adapters by agent and by process")
    func registry() {
        let registry = AdapterRegistry.standard
        #expect(registry.adapter(for: .claudeCode)?.kind == .claudeCode)
        #expect(registry.adapter(for: .geminiCLI) == nil)
        #expect(
            registry.adapter(matching: ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "claude"))?.kind == .claudeCode)
        #expect(registry.adapter(matching: ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "vim")) == nil)
    }
}

@Suite("Model catalog")
struct ModelCatalogTests {
    @Test("the bundled catalog loads and resolves models")
    func bundled() throws {
        let catalog = try ModelCatalog.bundled()
        #expect(
            catalog.models(for: .anthropic).map(\.short) == [
                "Opus 5.6", "Fable 5.2", "Sonnet 5.6", "Haiku 5.5", "Opus 5.5", "Sonnet 5.5",
            ])
        #expect(
            catalog.reference(id: "gpt-6.2-sol")
                == ModelRef(id: "gpt-6.2-sol", displayName: "GPT-6.2-Sol", provider: .openai))
        #expect(catalog.model(id: "gpt-6.2-sol")?.model.contextWindow == 500_000)
        #expect(catalog.model(id: "claude-opus-5-5")?.model.contextWindow == 1_000_000)
        #expect(catalog.reference(id: "unknown-model") == nil)
        #expect(catalog.models(for: .local).isEmpty)
    }

    @Test("short names come from the catalog, else from what the CLI reported")
    func shortNames() throws {
        let catalog = try ModelCatalog.bundled()
        #expect(catalog.shortName(id: "claude-sonnet-5-5", displayName: "Sonnet") == "Sonnet 5.5")
        #expect(catalog.shortName(id: "claude-next", displayName: "Claude Next") == "Claude Next")
        #expect(catalog.shortName(id: nil, displayName: nil) == nil)
    }

    @Test("user overrides replace entries by identifier and add new ones")
    func merging() throws {
        let overrides = ModelCatalog([
            .anthropic: [
                CatalogModel(id: "claude-opus-5-5", display: "Opus (1M)", short: "Opus 1M", contextWindow: 1_000_000)
            ],
            .local: [CatalogModel(id: "qwen", display: "Qwen", short: "Qwen")],
        ])
        let merged = try ModelCatalog.bundled().merging(overrides)
        #expect(merged.model(id: "claude-opus-5-5")?.model.contextWindow == 1_000_000)
        #expect(merged.models(for: .anthropic).count == 6)
        #expect(merged.models(for: .local).map(\.id) == ["qwen"])
    }

    @Test("an unsupported version and unknown providers are handled")
    func decoding() throws {
        #expect(throws: CatalogError.unsupportedVersion(2)) {
            try ModelCatalog(data: Data(#"{"version":2,"providers":{}}"#.utf8))
        }
        let catalog = try ModelCatalog(
            data: Data(#"{"version":1,"providers":{"mistral":[{"id":"m","display":"M","short":"M"}]}}"#.utf8))
        #expect(catalog == ModelCatalog())
    }
}
