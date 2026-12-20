import Foundation
import KovanCore
import Testing

@testable import KovanAgents

/// The structured input of an approval request (design §10.1), over the payloads recorded from the real CLIs.
@Suite("Approval request carries the whole tool call")
struct ApprovalToolCallTests {
    private static func recorded(_ agent: AgentKind, _ folder: String, _ name: String) throws -> RawHookEvent {
        let directory = agent == .claudeCode ? "claude-code" : "codex"
        let url = try #require(
            Bundle.module.url(
                forResource: name, withExtension: "json", subdirectory: "Fixtures/hooks/\(directory)/\(folder)"))
        return RawHookEvent(
            agent: agent, event: String(name.split(separator: ".")[0]), payload: try Data(contentsOf: url),
            receivedAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private static func request(_ agent: AgentKind, _ folder: String, _ name: String) throws -> ApprovalRequest {
        let adapter: any AgentAdapter = agent == .claudeCode ? ClaudeCodeAdapter() : CodexAdapter()
        let events = adapter.normalize(try recorded(agent, folder, name))
        guard case .approvalRequested(let request)? = events.first, events.count == 1 else {
            Issue.record("expected one approval, got \(events)")
            throw CancellationError()
        }
        return request
    }

    private static func claude(_ name: String) throws -> ApprovalRequest {
        try request(.claudeCode, "2.1.353", name)
    }

    private static func raw(_ agent: AgentKind, _ json: [String: Any]) throws -> RawHookEvent {
        RawHookEvent(
            agent: agent, event: "PermissionRequest", payload: try JSONSerialization.data(withJSONObject: json),
            receivedAt: Date(timeIntervalSince1970: 1_800_000_000))
    }

    private func toolCall(_ agent: AgentKind, _ json: [String: Any]) throws -> ToolCall? {
        let adapter: any AgentAdapter = agent == .claudeCode ? ClaudeCodeAdapter() : CodexAdapter()
        guard case .approvalRequested(let request)? = adapter.normalize(try Self.raw(agent, json)).first else {
            return nil
        }
        return request.call
    }

    @Test("Claude: a multi-line Bash command is kept whole, and the summary line stays its first line")
    func claudeMultilineBash() throws {
        let request = try Self.claude("PermissionRequest.Bash_multiline")
        let call = try #require(request.call)
        #expect(call.kind == .shell)
        #expect(call.commandText == "python3 -m unittest -q test_hesap\npython3 -c 'print(2)'")
        #expect(call.isMultiline && !call.isTruncated)
        #expect(call.workingDirectory == "/Users/kovan/project")
        #expect(call.paths.isEmpty)
        #expect(request.command == "python3 -m unittest -q test_hesap")
    }

    @Test("Claude: a one-line Bash command is not multiline")
    func claudeSingleLineBash() throws {
        let call = try #require(try Self.claude("PermissionRequest.Bash").call)
        #expect(call.kind == .shell && call.commandText == "python3 -m unittest -v test_hesap 2>&1")
        #expect(!call.isMultiline && !call.isTruncated)
    }

    @Test("Claude: Edit and Write are edits with the file path and no command")
    func claudeEdits() throws {
        let edit = try #require(try Self.claude("PermissionRequest.Edit").call)
        #expect(edit.kind == .edit && edit.commandText == nil)
        #expect(edit.paths == ["/Users/kovan/project/hesap.py"])
        let write = try #require(try Self.claude("PermissionRequest").call)
        #expect(write.kind == .edit && write.commandText == nil)
        #expect(write.paths == ["/Users/kovan/project/test_hesap.py"])
    }

    @Test("Claude: Read keeps a path outside the project; WebFetch is network with no path and no command")
    func claudeReadAndNetwork() throws {
        let read = try #require(try Self.claude("PermissionRequest.Read").call)
        #expect(read.kind == .read && read.paths == ["/etc/hosts"] && read.commandText == nil)
        let fetch = try Self.claude("PermissionRequest.WebFetch")
        let call = try #require(fetch.call)
        #expect(call.kind == .network && call.paths.isEmpty && call.commandText == nil)
        #expect(fetch.command == "https://example.com")
    }

    @Test("Codex: recorded Bash requests, one line and two lines")
    func codexBash() throws {
        let single = try #require(try Self.request(.codex, "0.175.0", "PermissionRequest").call)
        #expect(single.kind == .shell && single.commandText == "curl -sI https://example.com")
        #expect(!single.isMultiline && single.workingDirectory == "/Users/kovan/project")
        let multi = try Self.request(.codex, "0.175.0", "PermissionRequest.Bash_multiline")
        let call = try #require(multi.call)
        #expect(call.kind == .shell)
        #expect(call.commandText == "curl -s https://example.com/robots.txt\necho tamam")
        #expect(call.isMultiline && !call.isTruncated)
        #expect(multi.command == "curl -s https://example.com/robots.txt")
    }

    @Test("tool names map to kinds per CLI; an unknown name is other")
    func kindTables() throws {
        let claude: [String: ToolKind] = [
            "Bash": .shell, "Read": .read, "Grep": .read, "Glob": .read, "LS": .read, "NotebookRead": .read,
            "Edit": .edit, "Write": .edit, "MultiEdit": .edit, "NotebookEdit": .edit, "WebFetch": .network,
            "WebSearch": .network, "mcp__server__tool": .mcp, "SomethingNew": .other, "apply_patch": .other,
        ]
        for (name, kind) in claude {
            #expect(
                try toolCall(.claudeCode, ["tool_name": name, "tool_input": [String: Any]()])?.kind == kind, "\(name)")
        }
        let codex: [String: ToolKind] = [
            "Bash": .shell, "shell": .shell, "apply_patch": .edit, "mcp__server__tool": .mcp, "Read": .other,
        ]
        for (name, kind) in codex {
            #expect(try toolCall(.codex, ["tool_name": name, "tool_input": [String: Any]()])?.kind == kind, "\(name)")
        }
        #expect(try toolCall(.claudeCode, [:])?.kind == .other)
    }

    @Test("a command over 64 KiB is cut and marked; the summary stays short")
    func largeCommand() throws {
        let command = String(repeating: "x", count: 70 * 1024)
        let payload: [String: Any] = ["tool_name": "Bash", "tool_input": ["command": command]]
        let call = try #require(try toolCall(.claudeCode, payload))
        #expect(call.isTruncated)
        #expect(call.commandText?.utf8.count == ToolCall.commandByteLimit)
    }

    @Test("paths are taken in order without duplicates; wrong types and a non-shell command are ignored")
    func tolerance() throws {
        let call = try #require(
            try toolCall(
                .claudeCode,
                [
                    "tool_name": "Edit", "cwd": 5,
                    "tool_input": [
                        "file_path": "/a", "path": "/a", "notebook_path": "/b", "command": "rm -rf /",
                        "url": "http://x",
                    ],
                ]))
        #expect(call.paths == ["/a", "/b"] && call.commandText == nil && call.workingDirectory == nil)
        let odd = try #require(
            try toolCall(.codex, ["tool_name": "Bash", "tool_input": ["command": 7, "file_path": 3]]))
        #expect(odd.kind == .shell && odd.commandText == nil && odd.paths.isEmpty && !odd.isMultiline)
        let bare = try #require(try toolCall(.claudeCode, ["tool_name": "Bash", "tool_input": "not an object"]))
        #expect(bare.commandText == nil)
    }

    @Test("the permission_prompt notification has no tool details, so no call")
    func notificationFallback() throws {
        let events = ClaudeCodeAdapter().normalize(
            RawHookEvent(
                agent: .claudeCode, event: "Notification",
                payload: try JSONSerialization.data(withJSONObject: [
                    "session_id": "abc", "notification_type": "permission_prompt", "message": "Claude needs permission",
                ]), receivedAt: Date(timeIntervalSince1970: 1_800_000_000)))
        guard case .approvalRequested(let request)? = events.first else {
            Issue.record("no approval")
            return
        }
        #expect(request.call == nil)
    }

    @Test("every recorded approval payload carries only inputs the structured call captures")
    func recordedPayloadsAreRecognized() throws {
        for name in [
            "PermissionRequest.Bash", "PermissionRequest.Bash_multiline", "PermissionRequest.Edit",
            "PermissionRequest.Read", "PermissionRequest.WebFetch", "PermissionRequest",
        ] {
            let call = try #require(try Self.claude(name).call, "\(name)")
            #expect(!call.hasUnrecognizedInput, "\(name)")
        }
        for name in ["PermissionRequest", "PermissionRequest.Bash_multiline"] {
            let call = try #require(try Self.request(.codex, "0.175.0", name).call, "\(name)")
            #expect(!call.hasUnrecognizedInput, "\(name)")
        }
    }

    private func toolCall(tool: String, inputJSON: String) throws -> ToolCall {
        let input = try #require(
            try JSONSerialization.jsonObject(with: Data(inputJSON.utf8)) as? [String: Any])
        return try #require(try toolCall(.claudeCode, ["tool_name": tool, "tool_input": input, "cwd": "/p"]))
    }

    @Test(
        "an option or a search parameter in the tool input sets hasUnrecognizedInput",
        arguments: [
            ("Bash", #"{"command":"swift test","run_in_background":true}"#),
            ("Bash", #"{"command":"swift test","dangerouslyDisableSandbox":true}"#),
            ("Bash", #"{"command":"swift test","description":"d","timeout":5,"extra":1}"#),
            ("Edit", #"{"file_path":"a","old_string":"x","new_string":"y","surprise":true}"#),
            ("Read", #"{"file_path":"a","pattern":"secret"}"#),
            ("Read", #"{"path":"a","glob":"**/*.env"}"#),
            ("Grep", #"{"pattern":"x","path":"src"}"#),
        ])
    func unrecognizedInput(tool: String, inputJSON: String) throws {
        #expect(try toolCall(tool: tool, inputJSON: inputJSON).hasUnrecognizedInput, "\(tool) \(inputJSON)")
    }

    @Test(
        "the harmless keys leave the flag unset",
        arguments: [
            ("Bash", #"{"command":"swift test","description":"d","timeout":5}"#),
            ("Edit", #"{"file_path":"a","old_string":"x","new_string":"y","replace_all":false}"#),
            ("Write", #"{"file_path":"a","content":"c"}"#),
            ("Read", #"{"file_path":"a","offset":1,"limit":2}"#),
            ("Bash", #"{"command":"swift test"}"#),
        ])
    func harmlessInput(tool: String, inputJSON: String) throws {
        #expect(!(try toolCall(tool: tool, inputJSON: inputJSON).hasUnrecognizedInput), "\(tool) \(inputJSON)")
    }

    @Test("a network tool is judged by its kind: unrecognised input does not hide it")
    func networkKeepsKind() throws {
        let call = try #require(
            try toolCall(
                .claudeCode, ["tool_name": "WebFetch", "tool_input": ["url": "x", "prompt": "p"], "cwd": "/p"]))
        #expect(call.kind == .network && !call.hasUnrecognizedInput)
    }

    @Test("a payload without a string cwd is not taken to run in the project", arguments: ["Bash", "Edit", "Read"])
    func missingDirectory(tool: String) throws {
        let input: [String: Any] = tool == "Bash" ? ["command": "swift test"] : ["file_path": "a"]
        let none = try #require(try toolCall(.claudeCode, ["tool_name": tool, "tool_input": input]))
        #expect(none.hasUnrecognizedInput)
        let wrong = try #require(try toolCall(.claudeCode, ["tool_name": tool, "tool_input": input, "cwd": 5]))
        #expect(wrong.hasUnrecognizedInput)
        let present = try #require(try toolCall(.claudeCode, ["tool_name": tool, "tool_input": input, "cwd": "/p"]))
        #expect(!present.hasUnrecognizedInput)
    }

    @Test("a network call does not need a directory")
    func networkWithoutDirectory() throws {
        let call = try #require(try toolCall(.claudeCode, ["tool_name": "WebFetch", "tool_input": ["url": "x"]]))
        #expect(call.kind == .network && !call.hasUnrecognizedInput)
    }

    @Test(
        "a patch or an input field on an edit is unrecognised until a real payload is recorded",
        arguments: [
            #"{"path":"README.md","input":"*** Update File: /Users/nobody/.zshrc"}"#,
            #"{"path":"README.md","patch":"*** Update File: x"}"#,
        ])
    func patchFields(inputJSON: String) throws {
        #expect(try toolCall(tool: "Edit", inputJSON: inputJSON).hasUnrecognizedInput)
    }

    @Test("every recorded approval payload carries a string cwd")
    func recordedPayloadsHaveDirectory() throws {
        let root = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
            .appendingPathComponent("hooks")
        let enumerator = try #require(FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil))
        var checked = 0
        for case let url as URL in enumerator where url.lastPathComponent.hasPrefix("PermissionRequest") {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
            #expect(object?["cwd"] is String, "\(url.lastPathComponent)")
            checked += 1
        }
        #expect(checked >= 8)
    }
}
