import Foundation
import KovanCore
import Testing

@testable import KovanAgents

extension AgentEvent {
    /// The event without the structured call a tool event carries, for tests that compare the rest.
    var withoutCall: AgentEvent {
        switch self {
        case .toolWillRun(let name, let input, _): .toolWillRun(name: name, input: input)
        case .toolDidRun(let name, let ok, _): .toolDidRun(name: name, ok: ok)
        default: self
        }
    }

    /// The structured call of a tool event or an approval request.
    var toolCall: ToolCall? {
        switch self {
        case .toolWillRun(_, _, let call), .toolDidRun(_, _, let call): call
        case .approvalRequested(let request): request.call
        default: nil
        }
    }
}

/// The tool events carry the same structured call an approval request does, so that a pending approval is
/// released only by its own call (design §12.1, F7-AGT-03). The payloads are the ones recorded from the real CLIs.
@Suite("Tool events carry the call of their approval request")
struct ToolCallMatchTests {
    private static func event(_ folder: String, _ name: String, agent: AgentKind) throws -> AgentEvent {
        let url = try #require(
            Bundle.module.url(forResource: name, withExtension: "json", subdirectory: "Fixtures/hooks/\(folder)"))
        let raw = RawHookEvent(
            agent: agent, event: String(name.split(separator: ".")[0]), payload: try Data(contentsOf: url),
            receivedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let events = agent == .claudeCode ? ClaudeCodeAdapter().normalize(raw) : CodexAdapter().normalize(raw)
        return try #require(events.first)
    }

    private static func claude(_ name: String) throws -> AgentEvent {
        try event("claude-code/2.1.353", name, agent: .claudeCode)
    }

    private static func codex(_ name: String) throws -> AgentEvent {
        try event("codex/0.175.0", name, agent: .codex)
    }

    private static func raw(_ agent: AgentKind, _ event: String, _ payload: [String: Any]) throws -> AgentEvent {
        let data = try JSONSerialization.data(withJSONObject: payload)
        let raw = RawHookEvent(agent: agent, event: event, payload: data, receivedAt: Date())
        let events = agent == .claudeCode ? ClaudeCodeAdapter().normalize(raw) : CodexAdapter().normalize(raw)
        return try #require(events.first)
    }

    @Test(
        "Claude Code: the request, the start and the end of one recorded call are the same call",
        arguments: [
            ("PermissionRequest", "PreToolUse.Write", "PostToolUse.Write"),
            ("PermissionRequest.Edit", "PreToolUse.Edit", "PostToolUse.Edit"),
            ("PermissionRequest.WebFetch", "PreToolUse.WebFetch", "PostToolUse.WebFetch"),
        ])
    func claudeTriples(request: String, start: String, end: String) throws {
        let asked = try #require(try Self.claude(request).toolCall)
        let started = try #require(try Self.claude(start).toolCall)
        let finished = try #require(try Self.claude(end).toolCall)
        #expect(asked.inputDigest?.hasPrefix("sha256:") == true)
        #expect(asked.isSameCall(as: started))
        #expect(asked.isSameCall(as: finished))
        #expect(asked.inputDigest == finished.inputDigest)
    }

    @Test("Claude Code: recorded calls of one tool with other input are other calls")
    func claudeOtherCalls() throws {
        // A read of another file.
        let askedRead = try #require(try Self.claude("PermissionRequest.Read").toolCall)
        let otherRead = try #require(try Self.claude("PostToolUse.Read").toolCall)
        #expect(!askedRead.isSameCall(as: otherRead))
        // Two shell commands.
        let askedBash = try #require(try Self.claude("PermissionRequest.Bash").toolCall)
        let otherBash = try #require(try Self.claude("PostToolUse").toolCall)
        #expect(!askedBash.isSameCall(as: otherBash))
        #expect(!askedBash.isSameCall(as: try #require(try Self.claude("PreToolUse.Bash_multiline").toolCall)))
    }

    @Test("Codex: the start and the end of one recorded call are the same call; another command is not")
    func codexRecorded() throws {
        let started = try #require(try Self.codex("PreToolUse").toolCall)
        let finished = try #require(try Self.codex("PostToolUse").toolCall)
        #expect(started.isSameCall(as: finished))
        let asked = try #require(try Self.codex("PermissionRequest").toolCall)
        #expect(!asked.isSameCall(as: finished))
    }

    @Test("Codex adds a description to the request only: the call is still the same")
    func codexDescription() throws {
        let command = "curl -sI https://example.com"
        let asked = try Self.raw(
            .codex, "PermissionRequest",
            [
                "tool_name": "Bash", "cwd": "/work/proj",
                "tool_input": ["command": command, "description": "May I send a request to example.com?"],
            ])
        let finished = try Self.raw(
            .codex, "PostToolUse", ["tool_name": "Bash", "cwd": "/work/proj", "tool_input": ["command": command]])
        let askedCall = try #require(asked.toolCall)
        let finishedCall = try #require(finished.toolCall)
        #expect(askedCall.isSameCall(as: finishedCall))
        #expect(askedCall.inputDigest == finishedCall.inputDigest)
    }

    @Test("tools whose call carries neither a command nor a path are told apart by the digest of their input")
    func digestTellsApart() throws {
        func fetch(_ url: String, event: String) throws -> ToolCall {
            try #require(
                try Self.raw(
                    .claudeCode, event,
                    ["tool_name": "WebFetch", "cwd": "/work/proj", "tool_input": ["url": url, "prompt": "title"]]
                ).toolCall)
        }
        let asked = try fetch("https://example.com/a", event: "PermissionRequest")
        #expect(asked.commandText == nil && asked.paths.isEmpty)
        #expect(asked.isSameCall(as: try fetch("https://example.com/a", event: "PostToolUse")))
        #expect(!asked.isSameCall(as: try fetch("https://example.com/b", event: "PostToolUse")))
        // Two edits of one file with other content.
        func edit(_ new: String, event: String) throws -> ToolCall {
            try #require(
                try Self.raw(
                    .claudeCode, event,
                    [
                        "tool_name": "Edit", "cwd": "/work/proj",
                        "tool_input": ["file_path": "/work/proj/a.swift", "old_string": "x", "new_string": new],
                    ]
                ).toolCall)
        }
        #expect(try edit("y", event: "PermissionRequest").isSameCall(as: try edit("y", event: "PostToolUse")))
        #expect(!(try edit("y", event: "PermissionRequest").isSameCall(as: try edit("z", event: "PostToolUse"))))
        // An MCP tool's arguments.
        func mcp(_ id: Int, event: String) throws -> ToolCall {
            try #require(
                try Self.raw(
                    .codex, event, ["tool_name": "mcp__tracker__get", "cwd": "/work/proj", "tool_input": ["id": id]]
                ).toolCall)
        }
        #expect(try mcp(1, event: "PermissionRequest").isSameCall(as: try mcp(1, event: "PostToolUse")))
        #expect(!(try mcp(1, event: "PermissionRequest").isSameCall(as: try mcp(2, event: "PostToolUse"))))
    }

    @Test("the digest does not depend on the order of the keys and holds no part of the input")
    func digestShape() throws {
        let first = ApprovalToolCall.inputDigest(["b": 1, "a": ["y": "gizli içerik", "x": [1, 2]]])
        let second = ApprovalToolCall.inputDigest(["a": ["x": [1, 2], "y": "gizli içerik"], "b": 1])
        let digest = try #require(first)
        #expect(first == second)
        #expect(digest.count == "sha256:".count + 64 && !digest.contains("gizli"))
        #expect(ApprovalToolCall.inputDigest(["a": 1]) != ApprovalToolCall.inputDigest(["a": 2]))
        #expect(ApprovalToolCall.inputDigest(["a": 1, "description": "x"]) == ApprovalToolCall.inputDigest(["a": 1]))
        #expect(ApprovalToolCall.inputDigest(nil) == nil)
        #expect(ApprovalToolCall.inputDigest("not an object") == nil)
    }

    @Test("a payload without a tool input gives an event without a call: the name alone will decide")
    func noInput() throws {
        #expect(try Self.raw(.claudeCode, "PostToolUse", ["tool_name": "Bash"]).toolCall == nil)
        #expect(try Self.raw(.codex, "PostToolUse", ["tool_name": "Bash", "tool_input": "text"]).toolCall == nil)
        #expect(
            try Self.raw(.claudeCode, "PostToolUseFailure", ["tool_name": "Bash"])
                == .toolDidRun(name: "Bash", ok: false))
    }

    @Test("end to end with the recorded payloads: only the awaited call releases the pending approval")
    func stateMachine() throws {
        let context = ReduceContext(
            now: Date(timeIntervalSince1970: 1_800_000_000), isSessionVisible: true, isAppActive: true)
        func reduce(_ state: SessionState, _ event: AgentEvent) -> SessionState {
            SessionStateMachine.reduce(state, .agent(event), context).0
        }
        // The agent asks to write test_hesap.py.
        let waiting = reduce(SessionState(status: .running), try Self.claude("PermissionRequest"))
        #expect(waiting.status == .awaitingApproval)
        // A read, an edit of another file and a write that finished meanwhile are other calls.
        var state = reduce(waiting, try Self.claude("PostToolUse.Read"))
        state = reduce(state, try Self.claude("PostToolUse.Edit"))
        #expect(state.status == .awaitingApproval && state.pendingApproval == waiting.pendingApproval)
        let otherWrite = try Self.raw(
            .claudeCode, "PostToolUse",
            [
                "tool_name": "Write", "cwd": "/Users/kovan/project",
                "tool_input": ["file_path": "/Users/kovan/project/other.py", "content": "x"],
            ])
        #expect(reduce(state, otherWrite).status == .awaitingApproval)
        // The start of the awaited call moves nothing; its end releases the approval.
        #expect(reduce(state, try Self.claude("PreToolUse.Write")).status == .awaitingApproval)
        let done = reduce(state, try Self.claude("PostToolUse.Write"))
        #expect(done.status == .running && done.pendingApproval == nil)
    }
}
