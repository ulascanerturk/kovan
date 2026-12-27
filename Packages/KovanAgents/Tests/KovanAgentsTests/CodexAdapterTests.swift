import Foundation
import KovanCore
import Testing

@testable import KovanAgents

private func codexFixture(_ name: String) throws -> RawHookEvent {
    let url = try #require(
        Bundle.module.url(
            forResource: name, withExtension: "json", subdirectory: "Fixtures/hooks/codex/docs-2026-12"))
    return RawHookEvent(
        agent: .codex,
        event: String(name.split(separator: ".")[0]),
        payload: try Data(contentsOf: url),
        receivedAt: Date(timeIntervalSince1970: 1_800_000_000)
    )
}

@Suite("Codex adapter")
struct CodexAdapterTests {
    private let adapter = CodexAdapter()

    private func profile(_ directory: URL? = URL(fileURLWithPath: "/tmp/kovan-test/profiles/sirket/codex"))
        -> AccountProfile
    {
        AccountProfile(
            id: AccountID(), displayName: "Şirket", badgeLetter: "Ş", colorToken: "account.green",
            provider: .openai, agent: .codex, configDirectory: directory,
            environment: ["EDITOR": "vim"],
            secretRefs: ["OPENAI_API_KEY": KeychainRef(service: "app.kovan.account", account: "x")],
            // The tools Kovan offers an agent at launch have a suite of their own (KovanToolsLaunchTests).
            offersKovanTools: false)
    }

    @Test("processes are recognised by name, by path or by the npm package")
    func matches() {
        #expect(adapter.matches(ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "codex")))
        #expect(
            adapter.matches(
                ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "x", executablePath: "/opt/homebrew/bin/codex")))
        let node = ProcessInfoSnapshot(
            pid: 1, parentPID: 0, name: "node",
            arguments: ["node", "/opt/homebrew/lib/node_modules/@openai/codex/bin/codex.js"])
        #expect(adapter.matches(node))
        #expect(!adapter.matches(ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "zsh")))
        #expect(
            !adapter.matches(ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "node", arguments: ["node", "server.js"])))
    }

    @Test("the launch plan isolates the account with CODEX_HOME and names secrets only by reference")
    func launchPlan() throws {
        let model = ModelRef(id: "gpt-5", displayName: "GPT-5", provider: .openai)
        let plan = try adapter.launchPlan(profile: profile(), model: model, resume: nil)

        #expect(plan.command == ["codex", "--no-daemon", "--model", "gpt-5"])
        #expect(plan.environment == ["CODEX_HOME": "/tmp/kovan-test/profiles/sirket/codex", "EDITOR": "vim"])
        #expect(plan.secretEnvironment.keys.sorted() == ["OPENAI_API_KEY"])
        #expect(
            try adapter.launchPlan(profile: profile(), model: nil, resume: nil).command == ["codex", "--no-daemon"])
    }

    @Test("a terminal session runs without Codex's shared background server; a headless run is not given the flag")
    func noSharedServer() throws {
        // The server keeps the environment of the session that started it: hooks of a later tab would
        // run with that tab's Kovan identity and be refused as an unknown session.
        #expect(try adapter.launchPlan(profile: profile(), model: nil, resume: nil).command.contains("--no-daemon"))
        #expect(try adapter.launchPlan(profile: profile(), model: nil, resume: "019a").command.contains("--no-daemon"))
        let turn = AssistantTurn(conversationID: "c", isFirst: true)
        let headless = try #require(try adapter.assistantPlan(profile: profile(), model: nil, turn: turn))
        #expect(!headless.command.contains("--no-daemon"))
        #expect(try adapter.modelListQuery(profile: profile())?.plan.command.contains("--no-daemon") != true)
    }

    @Test("resuming uses the resume subcommand")
    func resume() throws {
        let model = ModelRef(id: "gpt-5", displayName: "GPT-5", provider: .openai)
        #expect(
            try adapter.launchPlan(profile: profile(), model: model, resume: "019a").command
                == ["codex", "resume", "019a", "--no-daemon", "--model", "gpt-5"])
        #expect(
            try adapter.launchPlan(profile: profile(), model: nil, resume: "019a").command == [
                "codex", "resume", "019a", "--no-daemon",
            ])
    }

    @Test("a profile of another agent or without a directory is refused")
    func errors() {
        var other = profile()
        other.agent = .claudeCode
        #expect(throws: AgentAdapterError.wrongAgent(expected: .codex, actual: .claudeCode)) {
            try adapter.launchPlan(profile: other, model: nil, resume: nil)
        }
        #expect(throws: AgentAdapterError.missingConfigurationDirectory) {
            try adapter.installHooks(into: profile(nil), options: HookInstallOptions())
        }
        #expect(throws: AgentAdapterError.wrongAgent(expected: .codex, actual: .claudeCode)) {
            try adapter.uninstallHooks(from: other, options: HookInstallOptions())
        }
    }

    @Test("the model is switched with /model, approvals go through the hook, no terminal inference")
    func strategies() {
        let model = ModelRef(id: "gpt-5", displayName: "GPT-5", provider: .openai)
        #expect(adapter.modelSwitchStrategy(to: model) == .injectInput("/model gpt-5\r"))
        #expect(adapter.approvalCapability == .hookDecision)
        #expect(adapter.infer(from: .bell, current: .running) == nil)
    }

    @Test("decision output exists only for permission requests")
    func decisions() throws {
        let request = try codexFixture("PermissionRequest")
        #expect(
            adapter.decisionOutput(for: .allowOnce, request: request)
                == #"{"hookSpecificOutput":{"decision":{"behavior":"allow"},"hookEventName":"PermissionRequest"}}"#)
        let deny = try #require(adapter.decisionOutput(for: .deny, request: request))
        #expect(deny.contains(#""behavior":"deny""#))
        #expect(deny.contains(#""message""#))
        #expect(adapter.decisionOutput(for: .allowOnce, request: try codexFixture("Stop")) == nil)
    }

    @Test("the registry finds the adapter by agent and by process")
    func registry() {
        let registry = AdapterRegistry.standard
        #expect(registry.adapter(for: .codex)?.kind == .codex)
        #expect(registry.adapter(matching: ProcessInfoSnapshot(pid: 1, parentPID: 0, name: "codex"))?.kind == .codex)
    }
}

@Suite("Codex contract: fixtures → AgentEvent")
struct CodexNormalizerTests {
    private let adapter = CodexAdapter()

    @Test("session start carries the CLI session, the model and the source")
    func sessionStart() throws {
        // The fixture's model is no longer in the catalog: it keeps the name the CLI gave.
        let known = ModelRef(id: "gpt-5", displayName: "gpt-5", provider: .openai)
        #expect(
            adapter.normalize(try codexFixture("SessionStart"))
                == [.sessionStarted(agentSessionID: "019a-codex-session", model: known, source: .startup)])
        #expect(
            adapter.normalize(try codexFixture("SessionStart.resume-no-model"))
                == [.sessionStarted(agentSessionID: "019a-codex-session", model: nil, source: .resume)])
        let unknown = ModelRef(id: "gpt-5-codex", displayName: "gpt-5-codex", provider: .openai)
        #expect(
            adapter.normalize(try codexFixture("SessionStart.fork"))
                == [.sessionStarted(agentSessionID: "019a-codex-fork", model: unknown, source: .unknown)])
    }

    @Test("a prompt is passed on for classification")
    func prompt() throws {
        #expect(
            adapter.normalize(try codexFixture("UserPromptSubmit"))
                == [.promptSubmitted(text: "checkout akışı için testleri yaz")])
    }

    @Test("tool events carry a command prefix or a file extension, and the file a writing tool names")
    func tools() throws {
        #expect(
            adapter.normalize(try codexFixture("PreToolUse")).map(\.withoutCall)
                == [
                    .toolWillRun(
                        name: "Bash", input: ToolInputSummary(commandPrefix: "npm test --", fileExtension: nil))
                ])
        // The path as the CLI gave it, relative to the session's directory; never the new content.
        let edited = ToolInputSummary(commandPrefix: nil, fileExtension: "ts", writtenPaths: ["src/Checkout.TS"])
        #expect(
            adapter.normalize(try codexFixture("PreToolUse.edit")).map(\.withoutCall) == [
                .toolWillRun(name: "Edit", input: edited)
            ])
        #expect(
            adapter.normalize(try codexFixture("PostToolUse")).map(\.withoutCall) == [
                .toolDidRun(name: "Bash", ok: true)
            ])
    }

    @Test("a permission request becomes an approval with a one-line command and the description")
    func permissionRequest() throws {
        let expected = ApprovalRequest(
            id: "turn-1", toolName: "Bash", command: "docker compose up -d postgres-test",
            explanation: "Start the test database",
            call: ToolCall(
                kind: .shell, commandText: "docker compose up -d postgres-test\necho done",
                workingDirectory: "/home/user/my-project", isMultiline: true,
                // The digest covers the whole input except the description (design §12.1).
                inputDigest: ApprovalToolCall.inputDigest(["command": "docker compose up -d postgres-test\necho done"]))
        )
        #expect(adapter.normalize(try codexFixture("PermissionRequest")) == [.approvalRequested(expected)])
    }

    @Test("compaction, turn end and session end")
    func lifecycle() throws {
        #expect(adapter.normalize(try codexFixture("PreCompact")) == [.compacting])
        #expect(adapter.normalize(try codexFixture("Stop")) == [.turnCompleted])
        #expect(adapter.normalize(try codexFixture("SessionEnd")) == [.sessionEnded(reason: "other")])
    }

    @Test("unknown events and payloads with fields removed never fail")
    func tolerant() throws {
        let now = Date()
        func raw(_ event: String, _ json: String) -> RawHookEvent {
            RawHookEvent(agent: .codex, event: event, payload: Data(json.utf8), receivedAt: now)
        }
        #expect(adapter.normalize(raw("Interrupt", "{}")).isEmpty)
        #expect(adapter.normalize(raw("PostModelRequest", "{\"x\":1}")).isEmpty)
        #expect(
            adapter.normalize(raw("PreToolUse", "not json")) == [
                .toolWillRun(name: "?", input: ToolInputSummary(commandPrefix: nil, fileExtension: nil))
            ])
        #expect(
            adapter.normalize(raw("SessionStart", "{}")) == [
                .sessionStarted(agentSessionID: nil, model: nil, source: .unknown)
            ])
        #expect(adapter.normalize(raw("PermissionRequest", "[]")).count == 1)
        for name in ["PermissionRequest", "PreToolUse", "UserPromptSubmit", "SessionEnd"] {
            #expect(adapter.normalize(raw(name, "{\"tool_input\":5,\"model\":7,\"source\":false}")).count <= 1)
        }
    }
}

/// A throwaway profile directory; nothing here touches a real `~/.codex`.
private struct TemporaryCodexHome {
    let directory: URL
    var hooks: URL { directory.appendingPathComponent("hooks.json") }

    init() throws {
        let base = FileManager.default.temporaryDirectory
        directory = base.appendingPathComponent("kovan-codex-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    var profile: AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: "Test", badgeLetter: "T", colorToken: "account.green",
            provider: .openai, agent: .codex, configDirectory: directory)
    }

    func write(_ text: String) throws { try Data(text.utf8).write(to: hooks) }
    func text() throws -> String { try String(contentsOf: hooks, encoding: .utf8) }

    func read() throws -> [String: Any] {
        try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: hooks)) as? [String: Any])
    }

    func remove() { try? FileManager.default.removeItem(at: directory) }
}

private func commands(_ file: [String: Any], _ event: String) -> [String] {
    let groups = (file["hooks"] as? [String: Any])?[event] as? [[String: Any]] ?? []
    return groups.flatMap { ($0["hooks"] as? [[String: Any]] ?? []).compactMap { $0["command"] as? String } }
}

@Suite("Codex hook installation")
struct CodexHookInstallerTests {
    private let adapter = CodexAdapter()

    @Test("into an empty profile: every event, timeouts, no backup, no config.toml")
    func emptyProfile() throws {
        let home = try TemporaryCodexHome()
        defer { home.remove() }

        let report = try adapter.installHooks(into: home.profile, options: HookInstallOptions())
        let file = try home.read()

        #expect(report.before == nil)
        #expect(report.isChange)
        #expect(report.backupFile == nil)
        #expect(report.events == CodexAdapter.hookEvents)
        for event in CodexAdapter.hookEvents {
            #expect(commands(file, event) == ["\"${KOVAN_HOOK:-true}\" codex \(event)"])
        }
        let hooks = try #require(file["hooks"] as? [String: [[String: Any]]])
        #expect(hooks["PreToolUse"]?.first?["matcher"] as? String == ".*")
        #expect(hooks["Stop"]?.first?["matcher"] == nil)
        func timeout(_ event: String) -> Int? {
            (hooks[event]?.first?["hooks"] as? [[String: Any]])?.first?["timeout"] as? Int
        }
        #expect(timeout("Stop") == 5)
        #expect(timeout("SessionEnd") == 2)
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.directory.path) == ["hooks.json"])
    }

    @Test("the user's hooks and unknown top-level keys survive; the backup is the original file")
    func preservesUserConfiguration() throws {
        let home = try TemporaryCodexHome()
        defer { home.remove() }
        try home.write(
            #"""
            {
              "description": "my hooks",
              "hooks": {
                "PreToolUse": [{ "matcher": "Bash", "hooks": [{ "type": "command", "command": "~/bin/audit.sh" }] }],
                "PostCompact": [{ "hooks": [{ "type": "command", "command": "echo compacted" }] }]
              },
              "future": { "a": 1 }
            }
            """#)

        let report = try adapter.installHooks(into: home.profile, options: HookInstallOptions())
        let file = try home.read()

        #expect(file["description"] as? String == "my hooks")
        #expect((file["future"] as? [String: Int]) == ["a": 1])
        #expect(commands(file, "PreToolUse") == ["~/bin/audit.sh", "\"${KOVAN_HOOK:-true}\" codex PreToolUse"])
        #expect(commands(file, "PostCompact") == ["echo compacted"])
        let backup = try #require(report.backupFile)
        #expect(try String(contentsOf: backup, encoding: .utf8) == report.before)
    }

    @Test("installing twice changes nothing the second time")
    func idempotent() throws {
        let home = try TemporaryCodexHome()
        defer { home.remove() }
        _ = try adapter.installHooks(into: home.profile, options: HookInstallOptions())
        let first = try home.text()
        let second = try adapter.installHooks(into: home.profile, options: HookInstallOptions())

        #expect(!second.isChange)
        #expect(try home.text() == first)
        #expect(first.components(separatedBy: "codex Stop").count == 2)
    }

    @Test("a dry run reports the change and writes nothing")
    func dryRun() throws {
        let home = try TemporaryCodexHome()
        defer { home.remove() }

        let report = try adapter.installHooks(into: home.profile, options: HookInstallOptions(dryRun: true))

        #expect(report.isChange)
        #expect(report.after.contains("codex SessionStart"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: home.directory.path).isEmpty)
    }

    @Test("a hooks file that is not valid JSON is refused and left untouched")
    func corruptFile() throws {
        let home = try TemporaryCodexHome()
        defer { home.remove() }
        try home.write("{ \"hooks\": ")

        #expect(throws: AgentAdapterError.unreadableConfiguration(path: home.hooks.path)) {
            try adapter.installHooks(into: home.profile, options: HookInstallOptions())
        }
        #expect(try home.text() == "{ \"hooks\": ")
    }

    @Test("with approvals from Kovan the permission hook waits and gets a longer timeout")
    func decisionTimeout() throws {
        let home = try TemporaryCodexHome()
        defer { home.remove() }

        _ = try adapter.installHooks(
            into: home.profile, options: HookInstallOptions(decisionTimeoutMilliseconds: 120_000))
        let file = try home.read()

        #expect(
            commands(file, "PermissionRequest") == [
                "\"${KOVAN_HOOK:-true}\" codex PermissionRequest --decision-timeout 120000"
            ])
        let hooks = try #require(file["hooks"] as? [String: [[String: Any]]])
        let handler = try #require((hooks["PermissionRequest"]?.first?["hooks"] as? [[String: Any]])?.first)
        #expect(handler["timeout"] as? Int == 125)
    }

    @Test("uninstalling restores the original bytes and leaves the user's entries alone")
    func uninstallRoundTrip() throws {
        let home = try TemporaryCodexHome()
        defer { home.remove() }
        let original: [String: Any] = [
            "description": "mine",
            "hooks": [
                "PreToolUse": [["matcher": "Bash", "hooks": [["type": "command", "command": "~/bin/audit.sh"]]]]
            ],
        ]
        let data = try JSONSerialization.data(
            withJSONObject: original, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        let originalText = (String(bytes: data, encoding: .utf8) ?? "") + "\n"
        try home.write(originalText)
        _ = try adapter.installHooks(into: home.profile, options: HookInstallOptions())

        let report = try adapter.uninstallHooks(from: home.profile, options: HookInstallOptions())

        #expect(report.isChange)
        #expect(try home.text() == originalText)
        #expect(try !adapter.uninstallHooks(from: home.profile, options: HookInstallOptions()).isChange)
    }

    @Test("uninstalling never creates the file; after Kovan-only hooks it leaves no hooks")
    func uninstallEdges() throws {
        let home = try TemporaryCodexHome()
        defer { home.remove() }

        _ = try adapter.uninstallHooks(from: home.profile, options: HookInstallOptions())
        #expect(!FileManager.default.fileExists(atPath: home.hooks.path))

        _ = try adapter.installHooks(into: home.profile, options: HookInstallOptions())
        _ = try adapter.uninstallHooks(from: home.profile, options: HookInstallOptions())
        #expect(try home.read()["hooks"] == nil)
    }

    @Test("the backup keeps the user's own file through reinstalls and removal")
    func backupKeepsTheOriginal() throws {
        let home = try TemporaryCodexHome()
        defer { home.remove() }
        let adapter = CodexAdapter()
        let original = "{\n  \"description\" : \"mine\"\n}\n"
        try home.write(original)
        let backup = home.directory.appendingPathComponent("hooks.json.kovan-backup")

        try adapter.installHooks(into: home.profile, options: HookInstallOptions())
        #expect(try String(contentsOf: backup, encoding: .utf8) == original)

        let second = try adapter.installHooks(
            into: home.profile, options: HookInstallOptions(decisionTimeoutMilliseconds: 60_000))
        #expect(second.isChange)
        #expect(second.backupFile == nil)
        try adapter.uninstallHooks(from: home.profile, options: HookInstallOptions())

        #expect(try String(contentsOf: backup, encoding: .utf8) == original)
    }
}

@Suite("Side assistant: codex exec")
struct CodexAssistantTests {
    private let adapter = CodexAdapter()
    private let profile = AccountProfile(
        id: AccountID(), displayName: "Team", badgeLetter: "T", colorToken: "teal",
        provider: .openai, agent: .codex, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/codex-team"),
        secretRefs: ["OPENAI_API_KEY": KeychainRef(service: "app.kovan.account", account: "t")])

    @Test("the first turn runs read-only with the message on standard input and the profile's CODEX_HOME")
    func firstTurn() throws {
        let plan = try #require(
            try adapter.assistantPlan(
                profile: profile, model: ModelRef(id: "gpt-5.5", displayName: "GPT-5.5", provider: .openai),
                turn: AssistantTurn(conversationID: "ignored-uuid", isFirst: true)))
        #expect(adapter.hasAssistantMode)
        #expect(
            plan.command == [
                "codex", "exec", "--json", "--sandbox", "read-only", "--skip-git-repo-check", "--model", "gpt-5.5",
                "-",
            ])
        #expect(plan.environment["CODEX_HOME"] == "/tmp/kovan-tests/codex-team")
        #expect(plan.secretEnvironment == profile.secretRefs)
    }

    @Test("a later turn resumes the thread Codex named")
    func laterTurn() throws {
        let plan = try #require(
            try adapter.assistantPlan(
                profile: profile, model: nil, turn: AssistantTurn(conversationID: "thread-7", isFirst: false)))
        #expect(plan.command.suffix(3) == ["resume", "thread-7", "-"])
        #expect(plan.command.contains("read-only"))
        #expect(!plan.command.contains("--model"))
    }

    @Test("readable directories change nothing: the read-only sandbox reads them already")
    func readableDirectories() throws {
        let turn = AssistantTurn(
            conversationID: "thread-7", isFirst: false, readableDirectories: [URL(fileURLWithPath: "/tmp/bir")])
        let plan = try #require(try adapter.assistantPlan(profile: profile, model: nil, turn: turn))
        #expect(
            plan.command == [
                "codex", "exec", "--json", "--sandbox", "read-only", "--skip-git-repo-check", "resume", "thread-7", "-",
            ]
        )
    }

    @Test("a decision can be typed at the CLI's own prompt: y approves, esc refuses")
    func approvalKeystrokes() {
        #expect(adapter.approvalKeystrokes(for: .allowOnce) == Array("y".utf8))
        #expect(adapter.approvalKeystrokes(for: .deny) == [0x1B])
        #expect(adapter.approvalKeystrokes(for: .allowForSession) == nil)
    }

    @Test("the answer is the last agent message; the thread comes from thread.started")
    func reply() {
        let output = Data(
            """
            {"type":"thread.started","thread_id":"0199-abc"}
            {"type":"turn.started"}
            {"type":"item.completed","item":{"id":"item_0","type":"reasoning","text":"düşünüyor"}}
            {"type":"item.completed","item":{"id":"item_1","type":"command_execution","command":"ls"}}
            {"type":"item.completed","item":{"id":"item_2","type":"agent_message","text":"İlk taslak"}}
            {"type":"item.completed","item":{"id":"item_3","type":"agent_message","text":"Proje bir terminal."}}
            {"type":"turn.completed","usage":{"input_tokens":10,"output_tokens":4}}
            """.utf8)
        #expect(
            adapter.assistantReply(from: output)
                == AssistantReply(text: "Proje bir terminal.", conversationID: "0199-abc"))
    }

    @Test("a failed turn is an error with Codex's message; noise and nothing give nothing")
    func failures() {
        let failed = Data(
            """
            {"type":"thread.started","thread_id":"t-1"}
            {"type":"turn.failed","error":{"message":"You are not logged in"}}
            """.utf8)
        #expect(
            adapter.assistantReply(from: failed)
                == AssistantReply(text: "You are not logged in", conversationID: "t-1", isError: true))
        #expect(
            adapter.assistantReply(from: Data(#"{"type":"error","message":"stream disconnected"}"#.utf8))
                == AssistantReply(text: "stream disconnected", isError: true))
        #expect(adapter.assistantReply(from: Data("Reading prompt from stdin...\nnot json\n".utf8)) == nil)
        #expect(adapter.assistantReply(from: Data()) == nil)
    }

    @Test("items say what the turn is doing: reasoning, a command, the answer")
    func progress() {
        func line(_ type: String, _ item: String) -> Data { Data(#"{"type":"\#(type)","item":\#(item)}"#.utf8) }
        #expect(adapter.assistantProgress(fromLine: line("item.started", #"{"type":"reasoning"}"#)) == .thinking)
        #expect(
            adapter.assistantProgress(
                fromLine: line("item.started", #"{"type":"command_execution","command":"ls -la"}"#))
                == .running("ls -la"))
        #expect(
            adapter.assistantProgress(fromLine: line("item.completed", #"{"type":"agent_message","text":"x"}"#))
                == .answering)
        #expect(adapter.assistantProgress(fromLine: Data(#"{"type":"turn.started"}"#.utf8)) == nil)
    }

    @Test("the CLI lists its models: visible ones in its order, hidden ones left out")
    func models() throws {
        let plan = try #require(try adapter.modelListQuery(profile: profile)).plan
        #expect(plan.command == ["codex", "debug", "models"])
        #expect(plan.environment["CODEX_HOME"] == "/tmp/kovan-tests/codex-team")
        let listing = Data(
            """
            {"models":[
              {"slug":"gpt-hidden","display_name":"Hidden","visibility":"hide","priority":1},
              {"slug":"gpt-b","display_name":"GPT B","visibility":"list","priority":3,"context_window":272000},
              {"slug":"gpt-a","display_name":"GPT A","visibility":"list","priority":2,"context_window":500000},
              {"slug":"gpt-c","visibility":"list","priority":4}
            ]}
            """.utf8)
        #expect(
            adapter.models(fromListing: listing) == [
                CatalogModel(id: "gpt-a", display: "GPT A", short: "GPT A", contextWindow: 500_000),
                CatalogModel(id: "gpt-b", display: "GPT B", short: "GPT B", contextWindow: 272_000),
                CatalogModel(id: "gpt-c", display: "gpt-c", short: "gpt-c"),
            ])
        #expect(adapter.models(fromListing: Data("error: not logged in".utf8)).isEmpty)
    }

    @Test("a Claude profile is refused")
    func wrongAgent() {
        let claude = AccountProfile(
            id: AccountID(), displayName: "W", badgeLetter: "W", colorToken: "teal", provider: .anthropic,
            agent: .claudeCode)
        #expect(throws: AgentAdapterError.self) {
            try adapter.assistantPlan(
                profile: claude, model: nil, turn: AssistantTurn(conversationID: "x", isFirst: true))
        }
    }
}
