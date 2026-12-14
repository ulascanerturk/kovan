import Foundation
import KovanCore
import Testing

@testable import KovanAgents

/// A throwaway home directory with Claude Code configuration directories in it; nothing here touches
/// a real `~/.claude`.
private struct TemporaryHome {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    /// Creates `~/<name>` the way the CLI leaves it: a state file with the signed-in account.
    @discardableResult
    func addAccount(_ name: String, email: String?, organization: String? = nil, secret: String = "") throws -> URL {
        let directory = url.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var state: [String: Any] = ["numStartups": 3, "secretLookingValue": secret]
        if let email {
            var account: [String: Any] = ["emailAddress": email, "accountUuid": "UUID-MARKER-7f3a"]
            account["organizationName"] = organization
            state["oauthAccount"] = account
        }
        let stateFile =
            name == ".claude"
            ? url.appendingPathComponent(".claude.json") : directory.appendingPathComponent(".claude.json")
        try JSONSerialization.data(withJSONObject: state).write(to: stateFile)
        return directory
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

@Suite("Existing Claude accounts")
struct ClaudeAccountDiscoveryTests {
    @Test("the accounts of a home directory: the default first, then by short code, with who is signed in")
    func accounts() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        try home.addAccount(".claude-work", email: "work@example.com", organization: "Example Inc")
        try home.addAccount(".claude", email: "me@example.com")
        try home.addAccount(".claude-acme-dev", email: nil)
        // Not configuration directories: an empty directory, a file, an unrelated dot directory.
        try FileManager.default.createDirectory(
            at: home.url.appendingPathComponent(".claude-empty"), withIntermediateDirectories: true)
        try Data().write(to: home.url.appendingPathComponent(".claude-file"))
        try FileManager.default.createDirectory(
            at: home.url.appendingPathComponent(".config"), withIntermediateDirectories: true)

        let found = ClaudeAccountDiscovery.accounts(home: home.url)

        #expect(found.map(\.shortCode) == ["claude", "claude-acme-dev", "claude-work"])
        #expect(found.map(\.emailAddress) == ["me@example.com", nil, "work@example.com"])
        #expect(found[2].organizationName == "Example Inc")
        #expect(found.map(\.isSignedIn) == [true, false, true])
        #expect(found[2].directory.lastPathComponent == ".claude-work")
    }

    @Test("a short code, its bare form, a tilde path and an absolute path all resolve to the account")
    func resolve() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let directory = try home.addAccount(".claude-shifter-emre", email: "emre@example.com")

        for text in [
            "claude-shifter-emre", " claude-shifter-emre ", ".claude-shifter-emre", "shifter-emre",
            "~/.claude-shifter-emre", directory.path,
        ] {
            let found = ClaudeAccountDiscovery.resolve(text, home: home.url)
            #expect(found?.shortCode == "claude-shifter-emre", "\(text)")
            #expect(found?.emailAddress == "emre@example.com", "\(text)")
        }
        #expect(ClaudeAccountDiscovery.resolve("claude-nobody", home: home.url) == nil)
        #expect(ClaudeAccountDiscovery.resolve("", home: home.url) == nil)
        #expect(ClaudeAccountDiscovery.resolve("some/relative/path", home: home.url) == nil)
    }

    @Test("only the e-mail address and the organisation leave the state file")
    func nothingElseIsRead() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        try home.addAccount(".claude-work", email: "work@example.com", organization: "Example", secret: "sk-ant-SECRET")

        let found = try #require(ClaudeAccountDiscovery.accounts(home: home.url).first)

        #expect(!String(describing: found).contains("sk-ant-SECRET"))
        #expect(!String(describing: found).contains("UUID-MARKER-7f3a"))
    }

    @Test("a readable name is suggested from the short code")
    func suggestedName() {
        func name(_ code: String) -> String {
            ExistingClaudeAccount(shortCode: code, directory: URL(fileURLWithPath: "/x")).suggestedName
        }
        #expect(name("claude-shifter-emre") == "Shifter Emre")
        #expect(name("claude") == "Claude")
        #expect(name("claude-work") == "Work")
        #expect(name("my_account") == "My Account")
    }

    @Test("a directory with settings but no state file is an account nobody signed in to yet")
    func withoutStateFile() throws {
        let home = try TemporaryHome()
        defer { home.remove() }
        let directory = home.url.appendingPathComponent(".claude-new", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: directory.appendingPathComponent("settings.json"))

        let found = try #require(ClaudeAccountDiscovery.resolve("claude-new", home: home.url))
        #expect(!found.isSignedIn)
    }
}

@Suite("Claude Code launch environment")
struct ClaudeLaunchEnvironmentTests {
    private let adapter = ClaudeCodeAdapter()

    private func profile(directory: URL, secrets: [String: KeychainRef] = [:], environment: [String: String] = [:])
        -> AccountProfile
    {
        AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal",
            provider: .anthropic, agent: .claudeCode, configDirectory: directory, environment: environment,
            secretRefs: secrets)
    }

    @Test("a signed-in account drops every variable that would switch the account or the endpoint")
    func subscriptionAccount() throws {
        let directory = URL(fileURLWithPath: "/tmp/kovan-tests/.claude-work")
        let plan = try adapter.launchPlan(profile: profile(directory: directory), model: nil, resume: nil)

        #expect(plan.environment["CLAUDE_CONFIG_DIR"] == directory.path)
        #expect(plan.removedEnvironment == ClaudeCodeAdapter.accountOverridingVariables)
        #expect(plan.removedEnvironment.contains("ANTHROPIC_API_KEY"))
        #expect(plan.removedEnvironment.contains("CLAUDE_CODE_OAUTH_TOKEN"))
        #expect(plan.removedEnvironment.contains("ANTHROPIC_BASE_URL"))
    }

    @Test("what the profile provides itself is kept: its API key and its own endpoint")
    func apiKeyAccount() throws {
        let reference = KeychainRef(service: "app.kovan.account", account: "x")
        let plan = try adapter.launchPlan(
            profile: profile(
                directory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/work/claude"),
                secrets: ["ANTHROPIC_API_KEY": reference], environment: ["ANTHROPIC_BASE_URL": "https://proxy.example"]),
            model: nil, resume: nil)

        #expect(!plan.removedEnvironment.contains("ANTHROPIC_API_KEY"))
        #expect(!plan.removedEnvironment.contains("ANTHROPIC_BASE_URL"))
        #expect(plan.removedEnvironment.contains("ANTHROPIC_AUTH_TOKEN"))
    }

    @Test("the CLI's own default directory is not named: the variable is removed instead")
    func defaultDirectory() throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude")
        let plan = try adapter.launchPlan(profile: profile(directory: directory), model: nil, resume: nil)

        #expect(plan.environment["CLAUDE_CONFIG_DIR"] == nil)
        #expect(plan.removedEnvironment.contains("CLAUDE_CONFIG_DIR"))
    }

    @Test("the launcher drops the variables from the environment and again after the shell's startup files")
    func launcher() throws {
        let launcher = AgentLauncher(secrets: NoSecrets())
        let plan = AgentLaunchPlan(
            command: ["claude", "--model", "opus"], environment: ["CLAUDE_CONFIG_DIR": "/x"],
            removedEnvironment: ["ANTHROPIC_BASE_URL", "ANTHROPIC_API_KEY"])

        let spec = try launcher.spawnSpec(
            for: plan, shellPath: "/bin/zsh",
            baseEnvironment: ["ANTHROPIC_API_KEY": "leak", "PATH": "/usr/bin", "ANTHROPIC_BASE_URL": "http://x"],
            workingDirectory: URL(fileURLWithPath: "/tmp"))

        #expect(spec.environment["ANTHROPIC_API_KEY"] == nil)
        #expect(spec.environment["ANTHROPIC_BASE_URL"] == nil)
        #expect(spec.environment["PATH"] == "/usr/bin")
        #expect(spec.environment["CLAUDE_CONFIG_DIR"] == "/x")
        #expect(
            spec.arguments == [
                "-i", "-c", "exec env -u ANTHROPIC_API_KEY -u ANTHROPIC_BASE_URL claude --model opus",
            ])
    }
}

/// A secret store with nothing in it.
private struct NoSecrets: SecretStore {
    func read(_ reference: KeychainRef) throws -> String? { nil }
    func write(_ secret: String, for reference: KeychainRef) throws {}
    func delete(_ reference: KeychainRef) throws {}
}

@Suite("Side assistant: Claude Code in print mode")
struct ClaudeAssistantTests {
    private let adapter = ClaudeCodeAdapter()
    private let profile = AccountProfile(
        id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal",
        provider: .anthropic, agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/.claude-work")
    )

    @Test("the first turn opens a conversation of its own: read-only tools, no MCP servers, events as JSON Lines")
    func firstTurn() throws {
        let plan = try #require(
            try adapter.assistantPlan(
                profile: profile, model: ModelRef(id: "claude-opus-5-5", displayName: "Opus", provider: .anthropic),
                turn: AssistantTurn(conversationID: "11111111-2222-3333-4444-555555555555", isFirst: true)))

        #expect(
            plan.command == [
                "claude", "--print", "--output-format", "stream-json", "--verbose", "--tools", "Read,Glob,Grep",
                "--strict-mcp-config", "--model", "claude-opus-5-5", "--session-id",
                "11111111-2222-3333-4444-555555555555",
            ])
        #expect(plan.environment["CLAUDE_CONFIG_DIR"] == "/tmp/kovan-tests/.claude-work")
        #expect(plan.removedEnvironment.contains("ANTHROPIC_API_KEY"))
    }

    @Test("a later turn resumes that conversation")
    func laterTurn() throws {
        let plan = try #require(
            try adapter.assistantPlan(
                profile: profile, model: nil, turn: AssistantTurn(conversationID: "abc", isFirst: false)))
        #expect(plan.command.suffix(2) == ["--resume", "abc"])
        #expect(!plan.command.contains("--session-id"))
        #expect(!plan.command.contains("--model"))
    }

    @Test("an autopilot turn may read the directories of the terminals it looks after")
    func readableDirectories() throws {
        let turn = AssistantTurn(
            conversationID: "abc", isFirst: false,
            readableDirectories: [URL(fileURLWithPath: "/tmp/bir"), URL(fileURLWithPath: "/tmp/iki proje")])
        let plan = try #require(try adapter.assistantPlan(profile: profile, model: nil, turn: turn))

        let flag = try #require(plan.command.firstIndex(of: "--add-dir"))
        #expect(Array(plan.command[flag...]) == ["--add-dir", "/tmp/bir", "/tmp/iki proje", "--resume", "abc"])
        #expect(plan.command.contains("Read,Glob,Grep"), "the assistant's own CLI stays read-only")
    }

    @Test("a decision can be typed at the CLI's own prompt: ⏎ approves, esc refuses")
    func approvalKeystrokes() {
        #expect(adapter.approvalKeystrokes(for: .allowOnce) == [0x0D])
        #expect(adapter.approvalKeystrokes(for: .deny) == [0x1B])
        #expect(adapter.approvalKeystrokes(for: .allowForSession) == nil)
    }

    @Test("the single JSON result is the answer; an array of messages ending in it is read too")
    func reply() {
        let object = Data(
            #"{"type":"result","subtype":"success","is_error":false,"result":"Merhaba","session_id":"s-1"}"#.utf8)
        #expect(adapter.assistantReply(from: object) == AssistantReply(text: "Merhaba", conversationID: "s-1"))

        let array = Data(
            #"[{"type":"system"},{"type":"assistant"},{"type":"result","result":"Tamam","session_id":"s-2"}]"#.utf8)
        #expect(adapter.assistantReply(from: array) == AssistantReply(text: "Tamam", conversationID: "s-2"))
    }

    @Test("the answer is the result event at the end of the JSON Lines stream")
    func streamReply() {
        let output = Data(
            """
            {"type":"system","subtype":"init","session_id":"s-4","model":"claude-opus-5-5"}
            {"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"a"}}]}}
            {"type":"assistant","message":{"content":[{"type":"text","text":"Merhaba"}]}}
            {"type":"result","subtype":"success","is_error":false,"result":"Merhaba","session_id":"s-4"}
            """.utf8)
        #expect(adapter.assistantReply(from: output) == AssistantReply(text: "Merhaba", conversationID: "s-4"))
        let unfinished = Data(#"{"type":"system","subtype":"init","session_id":"s-5"}"#.utf8 + [10])
        #expect(adapter.assistantReply(from: unfinished) == nil, "events without a result are no answer")
    }

    @Test("each assistant event says what the turn is doing: thinking, reading, searching, a tool, the answer")
    func progress() {
        func line(_ block: String) -> Data {
            Data(#"{"type":"assistant","message":{"content":[\#(block)]}}"#.utf8)
        }
        #expect(adapter.assistantProgress(fromLine: line(#"{"type":"thinking","thinking":"…"}"#)) == .thinking)
        #expect(
            adapter.assistantProgress(
                fromLine: line(#"{"type":"tool_use","name":"Read","input":{"file_path":"/p/a.swift"}}"#))
                == .reading("/p/a.swift"))
        #expect(
            adapter.assistantProgress(fromLine: line(#"{"type":"tool_use","name":"Grep","input":{"pattern":"TODO"}}"#))
                == .searching("TODO"))
        #expect(
            adapter.assistantProgress(fromLine: line(#"{"type":"tool_use","name":"Task","input":{}}"#)) == .tool("Task")
        )
        #expect(adapter.assistantProgress(fromLine: line(#"{"type":"text","text":"Mer"}"#)) == .answering)
        #expect(adapter.assistantProgress(fromLine: Data(#"{"type":"result","result":"x"}"#.utf8)) == nil)
        #expect(adapter.assistantProgress(fromLine: Data("not json".utf8)) == nil)
    }

    @Test("a failed turn is an error with the CLI's message; plain text is taken as it is; nothing is nothing")
    func otherOutputs() {
        let failed = Data(#"{"type":"result","is_error":true,"result":"Not logged in","session_id":"s-3"}"#.utf8)
        #expect(
            adapter.assistantReply(from: failed)
                == AssistantReply(text: "Not logged in", conversationID: "s-3", isError: true))
        #expect(adapter.assistantReply(from: Data("  plain answer\n".utf8)) == AssistantReply(text: "plain answer"))
        #expect(adapter.assistantReply(from: Data()) == nil)
        #expect(adapter.assistantReply(from: Data(#"{"type":"result","result":""}"#.utf8)) == nil)
    }

}
