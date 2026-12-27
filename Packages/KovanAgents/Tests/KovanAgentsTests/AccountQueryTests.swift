import Foundation
import KovanCore
import Testing

@testable import KovanAgents

/// The questions to an account's CLI (ADR-0038). The answers have the form Claude Code 2.1.358 and codex-cli
/// 0.175.0 gave on 2026-12-27; the values are made up.
@Suite("Account queries")
struct AccountQueryTests {
    private let claude = ClaudeCodeAdapter()
    private let codex = CodexAdapter()

    private func profile(_ agent: AgentKind) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal",
            provider: agent == .codex ? .openai : .anthropic, agent: agent,
            configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/work"))
    }

    private func answer(_ id: String, _ response: String) -> Data {
        Data(
            """
            Welcome to zsh
            {"type":"control_response","response":{"subtype":"success","request_id":"other","response":{}}}
            {"type":"control_response","response":{"subtype":"success","request_id":"\(id)","response":\(response)}}

            """.utf8)
    }

    // MARK: Claude Code

    @Test("Claude Code is asked in print mode without hooks, MCP servers or a recorded session")
    func claudeQueries() throws {
        for query in [
            try #require(try claude.modelListQuery(profile: profile(.claudeCode))),
            try #require(try claude.usageQuery(profile: profile(.claudeCode))),
        ] {
            #expect(query.plan.command.starts(with: ["claude", "--print", "--input-format", "stream-json"]))
            #expect(query.plan.command.contains("--no-session-persistence"))
            #expect(query.plan.command.contains("--strict-mcp-config"))
            #expect(query.plan.command.last == #"{"disableAllHooks":true}"#)
            #expect(query.plan.environment["CLAUDE_CONFIG_DIR"] == "/tmp/kovan-tests/profiles/work")
            #expect(query.plan.removedEnvironment.contains("ANTHROPIC_API_KEY"))
        }
        let requests = AgentQuery.objects(in: try #require(try claude.usageQuery(profile: profile(.claudeCode))).input)
        #expect(
            requests.compactMap { ($0["request"] as? [String: Any])?["subtype"] as? String }
                == ["initialize", "get_usage"])
        #expect((requests.last?["request"] as? [String: Any])?["skip_behaviors"] as? Bool == true)
    }

    @Test("the answer is told from the other lines, an error is an answer too")
    func claudeAnswers() throws {
        let query = try #require(try claude.usageQuery(profile: profile(.claudeCode)))
        let isAnswer = try #require(query.isAnswer)
        #expect(!isAnswer(Data("zsh: hello".utf8)))
        #expect(!isAnswer(answer("kovan-models", "{}")))
        #expect(isAnswer(answer("kovan-usage", "{}")))
        let error =
            #"{"type":"control_response","response":{"subtype":"error","request_id":"kovan-usage","error":"x"}}"#
        #expect(isAnswer(Data(error.utf8)))
        #expect(claude.usage(fromQuery: Data(error.utf8)) == nil)
    }

    @Test("every model is listed once, under its version, in the CLI's order")
    func claudeModels() {
        let listing = answer(
            "kovan-models",
            """
            {"models":[{"value":"default","resolvedModel":"claude-opus-5-6","displayName":"Default (recommended)"},\
            {"value":"opus","resolvedModel":"claude-opus-5-6","displayName":"Opus"},\
            {"value":"fable","resolvedModel":"claude-fable-5-2","displayName":"Fable"},\
            {"value":"claude-fable-5-1","resolvedModel":"claude-fable-5-1","displayName":"Fable 5.1"},\
            {"value":"claude-haiku-4-5-20251001","displayName":"Haiku 4.5"},\
            {"value":"opus[1m]","resolvedModel":"claude-opus-4-6","displayName":"Opus 4.6 (1M)"},\
            {"value":"team-model","displayName":"Team model"},{"displayName":"broken"}],"account":{"email":"x"}}
            """)
        let models = claude.models(fromListing: listing)
        #expect(
            models.map(\.id) == [
                "claude-opus-5-6", "claude-fable-5-2", "claude-fable-5-1", "claude-haiku-4-5-20251001",
                "claude-opus-4-6[1m]", "team-model",
            ])
        #expect(
            models.map(\.short) == [
                "Opus 5.6", "Fable 5.2", "Fable 5.1", "Haiku 4.5", "Opus 4.6 (1M)", "Team model",
            ])
        #expect(models[2].display == "Claude Fable 5.1")
        #expect(models[0].contextWindow == 1_000_000, "what the catalog knows of a model is kept")
        #expect(claude.models(fromListing: Data("Not logged in".utf8)).isEmpty)
    }

    @Test("the limits carry the weekly window of a single model, which the status line leaves out")
    func claudeUsage() throws {
        let usage = try #require(
            claude.usage(
                fromQuery: answer(
                    "kovan-usage",
                    """
                    {"rate_limits_available":true,"rate_limits":{\
                    "five_hour":{"utilization":4,"utilization_precise":3.3,"resets_at":"2027-01-15T08:00:00+00:00"},\
                    "seven_day":{"utilization":2,"resets_at":"2027-01-15T08:00:00.123456+00:00"},\
                    "seven_day_opus":null,"seven_day_oauth_apps":{"utilization":9,"resets_at":null},\
                    "extra_usage":{"utilization":50},\
                    "model_scoped":[{"display_name":"Fable","utilization":61,"resets_at":null},{"utilization":1}]}}
                    """)))
        #expect(usage.windows.map(\.id) == ["fiveHour", "sevenDay", "sevenDay:Fable"])
        #expect(usage.windows.map(\.usedPercent) == [3.3, 2, 61])
        #expect(usage.windows[0].resetsAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(usage.windows[1].resetsAt != nil)
        #expect(usage.isComplete)
    }

    @Test("an answer from the CLI's cache says nothing of single models and is partial; no plan, no report")
    func claudeUsageEdges() {
        let cached = answer("kovan-usage", #"{"rate_limits":{"five_hour":{"utilization":4,"resets_at":null}}}"#)
        #expect(claude.usage(fromQuery: cached)?.isComplete == false)
        let none = answer("kovan-usage", #"{"rate_limits_available":false,"rate_limits":null}"#)
        #expect(claude.usage(fromQuery: none) == nil)
    }

    // MARK: Codex

    @Test("Codex is asked through its app server, and every set of limits is read by the rollout's rules")
    func codexUsage() throws {
        let query = try #require(try codex.usageQuery(profile: profile(.codex)))
        #expect(query.plan.command == ["codex", "app-server"])
        #expect(query.plan.environment["CODEX_HOME"] == "/tmp/kovan-tests/profiles/work")
        #expect(
            AgentQuery.objects(in: query.input).compactMap { $0["method"] as? String }
                == ["initialize", "initialized", "account/rateLimits/read"])
        let output = Data(
            """
            {"id":1,"result":{"userAgent":"kovan"}}
            {"method":"configWarning","params":{}}
            {"id":2,"result":{"rateLimits":{"limitId":"codex","primary":{"usedPercent":15}},"rateLimitsByLimitId":{\
            "codex":{"limitId":"codex","limitName":null,\
            "primary":{"usedPercent":15,"windowDurationMins":300,"resetsAt":1800000000},\
            "secondary":{"usedPercent":3,"windowDurationMins":10080,"resetsAt":1800400000}},\
            "codex_sol":{"limitId":"codex_sol","limitName":"Sol",\
            "primary":{"usedPercent":7,"windowDurationMins":10080},\
            "secondary":null}}}}
            """.utf8)
        let lines = output.split(separator: 10).map { Data($0) }
        let isAnswer = try #require(query.isAnswer)
        #expect(lines.map(isAnswer) == [false, false, true])
        let usage = try #require(codex.usage(fromQuery: output))
        #expect(usage.windows.map(\.id) == ["fiveHour", "sevenDay", "sevenDay:Sol"])
        #expect(usage.windows.map(\.usedPercent) == [15, 3, 7])
        #expect(usage.windows[0].resetsAt == Date(timeIntervalSince1970: 1_800_000_000))
        #expect(usage.isComplete)
        let error = Data(#"{"error":{"code":-32600,"message":"authentication required"},"id":2}"#.utf8)
        #expect(isAnswer(error))
        #expect(codex.usage(fromQuery: error) == nil)
    }

    // MARK: Who is asked

    @Test("a local profile is asked for neither; an account with an API key has no plan limits")
    func excluded() throws {
        for (adapter, agent) in [(claude as any AgentAdapter, AgentKind.claudeCode), (codex, .codex)] {
            var local = profile(agent)
            local.localServer = LocalModelServer(kind: .ollama)
            #expect(try adapter.modelListQuery(profile: local) == nil)
            #expect(try adapter.usageQuery(profile: local) == nil)
            var key = profile(agent)
            key.secretRefs = ["API_KEY": KeychainRef(service: "app.kovan.test", account: "x")]
            #expect(try adapter.modelListQuery(profile: key) != nil)
            #expect(try adapter.usageQuery(profile: key) == nil)
        }
    }
}
