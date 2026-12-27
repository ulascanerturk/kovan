import Foundation
import KovanCore
import Testing
import os

@testable import KovanAgents

/// Profiles that run against a model server on this Mac (ADR-0022).
private func localProfile(
    _ agent: AgentKind, _ kind: LocalModelServer.Kind, address: String? = nil, model: String? = "qwen-test",
    environment: [String: String] = [:]
) -> AccountProfile {
    AccountProfile(
        id: AccountID(), displayName: "Yerel", badgeLetter: "Y", colorToken: "account.teal", provider: .local,
        agent: agent, configDirectory: URL(fileURLWithPath: "/tmp/kovan-test/profiles/yerel/\(agent.rawValue)"),
        environment: environment, defaultModelID: model,
        localServer: LocalModelServer(kind: kind, baseURL: address.flatMap(URL.init(string:))),
        // The tools Kovan offers an agent at launch have a suite of their own (KovanToolsLaunchTests).
        offersKovanTools: false)
}

/// A secret store with nothing in it: a local profile has no secrets.
private struct NoSecrets: SecretStore {
    func read(_ ref: KeychainRef) throws -> String? { nil }
    func write(_ value: String, for ref: KeychainRef) throws {}
    func delete(_ ref: KeychainRef) throws {}
}

@Suite("Local model profile: launch plans")
struct LocalModelLaunchTests {
    private let claude = ClaudeCodeAdapter()
    private let codex = CodexAdapter()

    @Test("Claude Code gets the server's address, a placeholder token and an empty API key, pinned")
    func claudeOllama() throws {
        let plan = try claude.launchPlan(profile: localProfile(.claudeCode, .ollama), model: nil, resume: nil)
        #expect(plan.command == ["claude", "--model", "qwen-test"], "the profile's model, not the CLI's default")
        var expected = [
            "ANTHROPIC_BASE_URL": "http://localhost:11434", "ANTHROPIC_AUTH_TOKEN": "ollama",
            "ANTHROPIC_API_KEY": "",
        ]
        // The model is made known to the CLI under every name it would otherwise ask a Claude model for.
        for name in ClaudeCodeAdapter.localModelVariables { expected[name] = "qwen-test" }
        #expect(plan.pinnedEnvironment == expected)
        #expect(
            plan.pinnedEnvironment["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] == nil, "unknown context: the CLI is not told one")
        #expect(plan.environment["CLAUDE_CONFIG_DIR"] == "/tmp/kovan-test/profiles/yerel/claude-code")
        #expect(plan.secretEnvironment.isEmpty, "the placeholder is not a secret")
        // What the profile pins is not removed; the rest of the account switches still are.
        for pinned in plan.pinnedEnvironment.keys { #expect(!plan.removedEnvironment.contains(pinned)) }
        #expect(plan.removedEnvironment.contains("CLAUDE_CODE_OAUTH_TOKEN"))
        #expect(plan.removedEnvironment.contains("CLAUDE_CODE_USE_BEDROCK"))
    }

    @Test("LM Studio adds its attribution switch and its own address and token")
    func claudeLMStudio() throws {
        let profile = localProfile(.claudeCode, .lmStudio, address: "http://127.0.0.1:4321")
        let model = ModelRef(id: "openai/gpt-oss-20b", displayName: "gpt-oss-20b", provider: .local)
        let plan = try claude.launchPlan(profile: profile, model: model, resume: "abc123")
        #expect(plan.command == ["claude", "--model", "openai/gpt-oss-20b", "--resume", "abc123"])
        var expected = [
            "ANTHROPIC_BASE_URL": "http://127.0.0.1:4321", "ANTHROPIC_AUTH_TOKEN": "lmstudio",
            "ANTHROPIC_API_KEY": "", "CLAUDE_CODE_ATTRIBUTION_HEADER": "0",
        ]
        for name in ClaudeCodeAdapter.localModelVariables { expected[name] = "openai/gpt-oss-20b" }
        #expect(plan.pinnedEnvironment == expected)
    }

    @Test("a model whose loaded context is known tells both CLIs the window (ADR-0022, 2026-12-15)")
    func loadedContext() throws {
        let model = ModelRef(id: "acme/coder-20b", displayName: "coder-20b", provider: .local, contextWindow: 32_768)
        let claudePlan = try claude.launchPlan(profile: localProfile(.claudeCode, .lmStudio), model: model, resume: nil)
        #expect(claudePlan.pinnedEnvironment["CLAUDE_CODE_MAX_CONTEXT_TOKENS"] == "32768")
        #expect(claudePlan.pinnedEnvironment["ANTHROPIC_CUSTOM_MODEL_OPTION"] == "acme/coder-20b")
        #expect(claudePlan.pinnedEnvironment["ANTHROPIC_DEFAULT_HAIKU_MODEL"] == "acme/coder-20b")
        #expect(claudePlan.command == ["claude", "--model", "acme/coder-20b"])

        let codexPlan = try codex.launchPlan(profile: localProfile(.codex, .lmStudio), model: model, resume: nil)
        #expect(
            codexPlan.command == [
                "codex", "--no-daemon", "--oss", "--local-provider", "lmstudio", "-c", "model_context_window=32768",
                "--model", "acme/coder-20b",
            ])

        // A cloud profile is never told a window or a custom model.
        let cloud = AccountProfile(
            id: AccountID(), displayName: "Bulut", badgeLetter: "B", colorToken: "account.teal", provider: .anthropic,
            agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-test/profiles/bulut/claude-code"))
        let cloudModel = ModelRef(id: "claude-opus-5-5", displayName: "Opus", provider: .anthropic, contextWindow: 9)
        let cloudPlan = try claude.launchPlan(profile: cloud, model: cloudModel, resume: nil)
        #expect(cloudPlan.pinnedEnvironment.isEmpty)
    }

    @Test("what the profile sets itself wins over the local defaults")
    func claudeOwnEnvironment() throws {
        let profile = localProfile(.claudeCode, .lmStudio, environment: ["ANTHROPIC_AUTH_TOKEN": "own-token"])
        let plan = try claude.launchPlan(profile: profile, model: nil, resume: nil)
        #expect(plan.environment["ANTHROPIC_AUTH_TOKEN"] == "own-token")
        #expect(plan.pinnedEnvironment["ANTHROPIC_AUTH_TOKEN"] == nil)
        #expect(plan.pinnedEnvironment["ANTHROPIC_BASE_URL"] == "http://localhost:1234")
        #expect(!plan.removedEnvironment.contains("ANTHROPIC_AUTH_TOKEN"))
    }

    @Test("the side assistant of a local Claude profile names the model too")
    func claudeAssistant() throws {
        let turn = AssistantTurn(conversationID: "c-1", isFirst: true)
        let plan = try #require(
            try claude.assistantPlan(profile: localProfile(.claudeCode, .ollama), model: nil, turn: turn))
        #expect(plan.command.contains("--model"))
        #expect(plan.command.contains("qwen-test"))
        #expect(plan.pinnedEnvironment["ANTHROPIC_BASE_URL"] == "http://localhost:11434")
    }

    @Test("a cloud profile is launched as before: nothing pinned, no model unless one is chosen")
    func cloudUnchanged() throws {
        var profile = localProfile(.claudeCode, .ollama, model: "claude-opus-5-5")
        profile.provider = .anthropic
        profile.localServer = nil
        let plan = try claude.launchPlan(profile: profile, model: nil, resume: nil)
        #expect(plan.command == ["claude"])
        #expect(plan.pinnedEnvironment.isEmpty)
        #expect(plan.removedEnvironment.contains("ANTHROPIC_BASE_URL"))
    }

    @Test(
        "Codex names the open-source provider on every command",
        arguments: [(LocalModelServer.Kind.ollama, "ollama"), (.lmStudio, "lmstudio")])
    func codexFlags(kind: LocalModelServer.Kind, provider: String) throws {
        let profile = localProfile(.codex, kind)
        let flags = ["--oss", "--local-provider", provider, "--model", "qwen-test"]
        #expect(
            try codex.launchPlan(profile: profile, model: nil, resume: nil).command
                == ["codex", "--no-daemon"] + flags)
        #expect(
            try codex.launchPlan(profile: profile, model: nil, resume: "019a").command
                == ["codex", "resume", "019a", "--no-daemon"] + flags)

        let first = try #require(
            try codex.assistantPlan(
                profile: profile, model: nil, turn: AssistantTurn(conversationID: "t", isFirst: true)))
        #expect(
            first.command
                == ["codex", "exec", "--json", "--sandbox", "read-only", "--skip-git-repo-check"] + flags + ["-"])
        let plan = try codex.launchPlan(profile: profile, model: nil, resume: nil)
        #expect(plan.pinnedEnvironment.isEmpty)
        #expect(plan.environment["CODEX_HOME"] == "/tmp/kovan-test/profiles/yerel/codex")
    }

    @Test("a local Codex profile has no CLI model listing: its models are the server's")
    func codexModelList() throws {
        #expect(try codex.modelListQuery(profile: localProfile(.codex, .ollama)) == nil)
        var cloud = localProfile(.codex, .ollama)
        cloud.localServer = nil
        #expect(try codex.modelListQuery(profile: cloud)?.plan.command == ["codex", "debug", "models"])
    }

    @Test("pinned variables are set again after the shell's startup files, next to the removals")
    func launcherPins() throws {
        let plan = AgentLaunchPlan(
            command: ["claude", "--model", "qwen-test"], removedEnvironment: ["CLAUDE_CODE_OAUTH_TOKEN"],
            pinnedEnvironment: ["ANTHROPIC_BASE_URL": "http://localhost:11434", "ANTHROPIC_API_KEY": ""])
        let spec = try AgentLauncher(secrets: NoSecrets()).spawnSpec(
            for: plan, shellPath: "/bin/zsh", baseEnvironment: ["ANTHROPIC_API_KEY": "inherited", "TERM": "xterm"],
            workingDirectory: URL(fileURLWithPath: "/tmp"))
        #expect(
            spec.arguments.last
                == "exec env -u CLAUDE_CODE_OAUTH_TOKEN ANTHROPIC_API_KEY= ANTHROPIC_BASE_URL=http://localhost:11434"
                + " claude --model qwen-test")
        #expect(spec.environment["ANTHROPIC_API_KEY"] == "")
        #expect(spec.environment["ANTHROPIC_BASE_URL"] == "http://localhost:11434")
    }
}

@Suite("Local model listing")
struct LocalModelListingTests {
    private func models(_ json: String) -> [CatalogModel]? {
        LocalModelListing.models(from: Data(json.utf8))
    }

    @Test("the OpenAI-style list gives the identifiers in the server's order")
    func openAIStyle() throws {
        let listed = try #require(
            models(
                #"""
                {"object":"list","data":[
                  {"id":"qwen-test:latest","object":"model","created":1,"owned_by":"library"},
                  {"id":"acme/coder-20b","object":"model","owned_by":"organization_owner"}]}
                """#))
        #expect(listed.map(\.id) == ["qwen-test:latest", "acme/coder-20b"])
        #expect(listed.map(\.short) == ["qwen-test:latest", "coder-20b"])
        #expect(listed.map(\.display) == ["qwen-test:latest", "acme/coder-20b"])
        #expect(listed.allSatisfy { $0.contextWindow == nil })
    }

    @Test("LM Studio's own list tells the kind and the context length; embedding models are left out")
    func lmStudioStyle() throws {
        let listed = try #require(
            models(
                #"""
                {"data":[
                  {"id":"acme/vision-26b","type":"vlm","state":"not-loaded","max_context_length":262144},
                  {"id":"text-embedder-0.6b","type":"embeddings","max_context_length":2048},
                  {"id":"acme/coder-20b","type":"llm","max_context_length":131072}]}
                """#))
        #expect(listed.map(\.id) == ["acme/vision-26b", "acme/coder-20b"])
        #expect(listed.map(\.contextWindow) == [262144, 131072])
        #expect(listed.map(\.isLoaded) == [false, nil], "the state is taken when the server gives it")
    }

    @Test("a loaded model carries the context it was loaded with; one that is not loaded carries none")
    func loadedContext() throws {
        let listed = try #require(
            models(
                #"""
                {"data":[
                  {"id":"acme/small","state":"loaded","max_context_length":131072,"loaded_context_length":8192},
                  {"id":"acme/idle","state":"not-loaded","max_context_length":131072,"loaded_context_length":4096},
                  {"id":"acme/odd","state":"loaded","loaded_context_length":-5}]}
                """#))
        #expect(listed.map(\.isLoaded) == [true, false, true])
        #expect(listed.map(\.loadedContextWindow) == [8192, nil, nil])
    }

    @Test("without a kind, a name that says embedding is left out")
    func embeddingByName() {
        let listed = models(#"{"data":[{"id":"nomic-embed-text"},{"id":"bitnet-embedding-0.6b"},{"id":"coder"}]}"#)
        #expect(listed?.map(\.id) == ["coder"])
    }

    @Test("names that are empty, too long, padded or carry control characters are dropped, as are repeats")
    func untrustedNames() {
        let long = String(repeating: "x", count: LocalModelListing.maximumNameLength + 1)
        let listed = models(
            #"{"data":[{"id":""},{"id":" padded "},{"id":"bad\u001bname"},{"id":"line\nbreak"},{"id":"\#(long)"},"#
                + #"{"id":42},"junk",{"name":"no-id"},{"id":"ok"},{"id":"ok"},"#
                + #"{"id":"also-ok","max_context_length":-5}]}"#)
        #expect(listed?.map(\.id) == ["ok", "also-ok"])
        #expect(listed?.last?.contextWindow == nil)
    }

    @Test("at most five hundred models are taken")
    func limit() {
        let entries = (0..<700).map { #"{"id":"m\#($0)"}"# }.joined(separator: ",")
        #expect(models(#"{"data":[\#(entries)]}"#)?.count == LocalModelListing.maximumModels)
    }

    @Test(
        "what is not a list of models is not read",
        arguments: ["", "not json", "[]", #"{"models":[{"name":"qwen"}]}"#, #"{"data":"none"}"#, #"{"error":"x"}"#])
    func otherShapes(json: String) {
        #expect(models(json) == nil)
    }

    @Test("an answer over the size limit is not parsed")
    func tooLarge() {
        let padding = String(repeating: " ", count: LocalModelListing.maximumBytes)
        #expect(models(#"{"data":[{"id":"ok"}]}"# + padding) == nil)
    }

    @Test("Ollama is asked the OpenAI-style path; LM Studio its own path first")
    func paths() {
        #expect(LocalModelListing.paths(for: .ollama) == ["/v1/models"])
        #expect(LocalModelListing.paths(for: .lmStudio) == ["/api/v0/models", "/v1/models"])
    }
}

/// Answers the client's requests in memory; nothing leaves the process.
private final class StubProtocol: URLProtocol, @unchecked Sendable {
    struct State {
        /// The answer for a path: a status and a body. A path without one answers `404`.
        var answers: [String: (status: Int, body: Data)] = [:]
        /// Whether every request fails to connect.
        var refusesConnection = false
        var requests: [URLRequest] = []
    }

    static let state = OSAllocatedUnfairLock(initialState: State())

    static func reset(_ answers: [String: (status: Int, body: Data)] = [:], refusesConnection: Bool = false) {
        state.withLock { $0 = State(answers: answers, refusesConnection: refusesConnection) }
    }

    static var requests: [URLRequest] { state.withLock { $0.requests } }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let (answer, refuses) = Self.state.withLock { state in
            state.requests.append(request)
            return (state.answers[request.url?.path ?? ""], state.refusesConnection)
        }
        guard !refuses, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.cannotConnectToHost))
            return
        }
        let status = answer?.status ?? 404
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: answer?.body ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }
}

@Suite("Local model client", .serialized)
struct LocalModelClientTests {
    private let client = LocalModelClient {
        let configuration = LocalModelClient.configuration()
        configuration.protocolClasses = [StubProtocol.self]
        return configuration
    }

    private func body(_ ids: String...) -> Data {
        Data(#"{"data":[\#(ids.map { #"{"id":"\#($0)"}"# }.joined(separator: ","))]}"#.utf8)
    }

    @Test("an address that is not this Mac's is refused before anything is sent")
    func notLoopback() async throws {
        StubProtocol.reset(["/v1/models": (200, body("m"))])
        for address in ["http://192.168.1.20:11434", "http://example.com", "http://localhost.example.com:11434"] {
            let server = LocalModelServer(kind: .ollama, baseURL: try #require(URL(string: address)))
            #expect(await client.models(on: server) == .failure(.notLoopback))
        }
        #expect(StubProtocol.requests.isEmpty)
    }

    @Test("Ollama is asked once, with a GET that carries nothing but the placeholder token")
    func ollama() async throws {
        StubProtocol.reset(["/v1/models": (200, body("qwen-test", "coder"))])
        let result = await client.models(on: LocalModelServer(kind: .ollama))
        #expect(try result.get().map(\.id) == ["qwen-test", "coder"])

        let request = try #require(StubProtocol.requests.first)
        #expect(StubProtocol.requests.count == 1)
        #expect(request.url?.absoluteString == "http://localhost:11434/v1/models")
        #expect(request.httpMethod == "GET")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer ollama")
        #expect(request.httpBody == nil && request.httpBodyStream == nil)
    }

    @Test("LM Studio's own list is enough; without it the OpenAI-style list is asked")
    func lmStudio() async throws {
        let server = LocalModelServer(kind: .lmStudio)
        StubProtocol.reset(["/api/v0/models": (200, body("acme/coder-20b"))])
        #expect(try await client.models(on: server).get().map(\.id) == ["acme/coder-20b"])
        #expect(StubProtocol.requests.map { $0.url?.path } == ["/api/v0/models"])

        StubProtocol.reset(["/v1/models": (200, body("fallback"))])
        #expect(try await client.models(on: server).get().map(\.id) == ["fallback"])
        #expect(StubProtocol.requests.map { $0.url?.path } == ["/api/v0/models", "/v1/models"])
        #expect(StubProtocol.requests.allSatisfy { $0.url?.host == "localhost" && $0.url?.port == 1234 })
    }

    @Test("a server that does not answer is unreachable; one that answers without a list is a bad response")
    func failures() async {
        StubProtocol.reset(refusesConnection: true)
        #expect(await client.models(on: LocalModelServer(kind: .ollama)) == .failure(.unreachable))
        #expect(StubProtocol.requests.count == 1, "a server that is down is not asked a second path")

        StubProtocol.reset()
        #expect(await client.models(on: LocalModelServer(kind: .lmStudio)) == .failure(.badResponse))

        StubProtocol.reset(["/v1/models": (200, Data("<html>".utf8))])
        #expect(await client.models(on: LocalModelServer(kind: .ollama)) == .failure(.badResponse))

        StubProtocol.reset(["/v1/models": (200, body())])
        #expect(await client.models(on: LocalModelServer(kind: .ollama)) == .failure(.badResponse), "an empty list")

        StubProtocol.reset(["/v1/models": (302, body("elsewhere"))])
        #expect(await client.models(on: LocalModelServer(kind: .ollama)) == .failure(.badResponse), "not a 200")
    }

    @Test("an answer over the size limit is given up on")
    func tooLarge() async {
        let large = Data(repeating: 0x20, count: LocalModelListing.maximumBytes + 16)
        StubProtocol.reset(["/v1/models": (200, large)])
        #expect(await client.models(on: LocalModelServer(kind: .ollama)) == .failure(.badResponse))
    }

    @Test("the session keeps nothing and uses no proxy")
    func configuration() {
        let configuration = LocalModelClient.configuration()
        #expect(configuration.urlCache == nil)
        #expect(configuration.httpCookieStorage == nil)
        #expect(configuration.urlCredentialStorage == nil)
        #expect(configuration.connectionProxyDictionary?.isEmpty == true)
        #expect(configuration.timeoutIntervalForRequest == 3)
    }
}
