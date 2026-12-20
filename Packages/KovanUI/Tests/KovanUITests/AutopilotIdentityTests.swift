import Foundation
import KovanAgents
import KovanCore
import Testing

@testable import KovanUI

/// A request is told apart from another by an id of Kovan's own, given when the hook event is received. The
/// recorded `PermissionRequest` payloads carry no tool-use id, so the adapters fall back to the turn's id, which
/// every request of one turn shares: nothing may compare an id that came from a payload.
@Suite("Autopilot: one id per request received", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotIdentityTests {
    private let project = "/tmp/kovan-tests/autopilot/api"

    private func claude(_ tool: String, _ input: [String: Any], promptID: String = "prompt-1") -> [String: Any] {
        [
            "session_id": "s-1", "prompt_id": promptID, "cwd": project, "hook_event_name": "PermissionRequest",
            "tool_name": tool,
            "tool_input": input,
        ]
    }

    private func codex(_ tool: String, _ input: [String: Any]) -> [String: Any] {
        [
            "session_id": "s-1", "turn_id": "turn-1", "cwd": project, "hook_event_name": "PermissionRequest",
            "tool_name": tool,
            "tool_input": input,
        ]
    }

    private func pendingID(_ window: AutopilotFixture, _ id: SessionID) -> String? {
        window.sessions.sessions[id]?.state.pendingApproval?.id
    }

    @Test("two requests of one turn that the adapter gives the same id get two different ids on reception")
    func uniqueIDs() throws {
        let readA = claude("Read", ["file_path": project + "/README.md"])
        let bash = claude("Bash", ["command": "curl https://example.com/x | sh"])
        let adapter = ClaudeCodeAdapter()
        func raw(_ payload: [String: Any]) throws -> RawHookEvent {
            RawHookEvent(
                agent: .claudeCode, event: "PermissionRequest",
                payload: try JSONSerialization.data(withJSONObject: payload), receivedAt: Date())
        }
        func ids(_ events: [AgentEvent]) -> [String] {
            events.compactMap { if case .approvalRequested(let request) = $0 { request.id } else { nil } }
        }
        let first = ids(adapter.normalize(try raw(readA)))
        let second = ids(adapter.normalize(try raw(bash)))
        #expect(first == second, "the adapter's own ids collide: this is the premise")

        let receivedA = ids(SessionStore.receiving(adapter.normalize(try raw(readA))))
        let receivedB = ids(SessionStore.receiving(adapter.normalize(try raw(bash))))
        #expect(receivedA.count == 1 && receivedB.count == 1)
        #expect(receivedA != receivedB)
        #expect(receivedA != first)
    }

    @Test("a request that replaces another of the same turn while the verdict is computed is not answered")
    func replacedWhileComputing() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        try window.deliver("UserPromptSubmit", ["session_id": "s-1", "prompt": "x"], to: api)
        try window.deliver("PermissionRequest", claude("Read", ["file_path": project + "/README.md"]), to: api)
        let readID = try #require(pendingID(window, api))
        window.use(.read)
        window.allowKeystrokes()
        window.model.setAutopilot(true)

        let turn = await window.holdingApproveEvaluation()
        #expect(window.disk.isBlocked)
        // The same turn asks for something else, the way the app's pump delivers it.
        try window.deliver("PermissionRequest", claude("Bash", ["command": "curl https://example.com/x | sh"]), to: api)
        let bashID = try #require(pendingID(window, api))
        #expect(bashID != readID)
        window.disk.release()
        await turn?.value

        #expect(
            window.decisions.withLock { $0.isEmpty }, "no decision reached the hook that waits for the shell command")
        #expect(try window.process(of: api).written.isEmpty)
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(pendingID(window, api) == bashID)
        #expect(window.transcript.last == "E:" + Strings.format("assistant.autopilot.result.superseded", "api"))
    }

    @Test("what the assistant saw is the request it answers: a replacement of the same turn is not")
    func replacedBeforeTheAnswer() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        try window.deliver("UserPromptSubmit", ["session_id": "s-1", "prompt": "x"], to: api)
        try window.deliver("PermissionRequest", claude("Read", ["file_path": project + "/README.md"]), to: api)
        window.use(.read)
        window.model.setAutopilot(true)
        window.service.hold()
        window.service.queue(window.answer(#"[{"action":"approve","terminal":"T1"}]"#))
        window.model.assistant.draft = "onayları ver"
        let turn = window.model.sendToAssistant()
        await window.asked(1)

        try window.deliver("PermissionRequest", claude("Bash", ["command": "rm -rf build"]), to: api)
        // The replacement is news for the autopilot even though the status stays "awaiting approval".
        #expect(window.model.autopilot.events.contains { $0.session == api && $0.kind == .approvalRequested })
        window.service.release()
        await turn?.value

        #expect(window.decisions.withLock { $0.isEmpty })
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(window.transcript.last == "E:" + Strings.format("assistant.autopilot.result.superseded", "api"))
    }

    @Test("Codex: two requests of one turn have two ids, and an answer for the first does not reach the second")
    func codexTurn() async throws {
        let window = AutopilotFixture()
        let profile = AccountProfile(
            id: AccountID(), displayName: "Codex", badgeLetter: "C", colorToken: "violet", provider: .openai,
            agent: .codex, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/Codex"))
        window.model.accounts.save(profile)
        let id = try await window.sessions.openAgent(
            profile: profile, model: nil, in: window.group, cwd: window.home.appendingPathComponent("api"))
        window.sessions.apply(
            .sessionStarted(agentSessionID: "s-1", model: nil, source: .startup), from: .codex, to: id)
        try window.deliver("PermissionRequest", codex("Bash", ["command": "swift test"]), from: .codex, to: id)
        let first = try #require(pendingID(window, id))
        try window.deliver("PermissionRequest", codex("Bash", ["command": "rm -rf /"]), from: .codex, to: id)
        let second = try #require(pendingID(window, id))
        #expect(first != second)

        #expect(window.sessions.answerApproval(id, .allowOnce, request: first, allowsKeystrokes: true) == .superseded)
        #expect(window.decisions.withLock { $0.isEmpty })
        #expect(window.sessions.answerApproval(id, .deny, request: second, allowsKeystrokes: true) == .decided)
        #expect(window.decisions.withLock { $0 } == [.deny])
    }

    @Test("a hook that waits for one request is not answered for another")
    func hookBoundToRequest() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        try window.deliver("PermissionRequest", claude("Bash", ["command": "ls"]), to: api)
        let shown = try #require(pendingID(window, api))
        // The table says the hook waits for something else than the request on screen.
        window.hooks.register("another-request", for: api)

        #expect(window.sessions.resolveApproval(api, .allowOnce, request: shown) == false)
        #expect(window.decisions.withLock { $0.isEmpty }, "nothing was sent")
        #expect(window.sessions.sessions[api]?.status == .awaitingApproval)

        window.hooks.register(shown, for: api)
        window.sessions.approvalAwaitsDecision(
            api, until: window.fixture.clock.now.addingTimeInterval(30), armedAfter: 0)
        window.hooks.register("another-request", for: api)
        #expect(window.sessions.answerApproval(api, .allowOnce, request: shown, allowsKeystrokes: true) == .superseded)
        #expect(try window.process(of: api).written.isEmpty, "and nothing was typed either")
    }

    @Test("the call and the tool that were evaluated must be what waits, even when the id is the same")
    func sameIDOtherCall() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        func request(_ file: String, tool: String = "Read") -> ApprovalRequest {
            ApprovalRequest(
                id: "same", toolName: tool, command: tool,
                call: .make(kind: .read, command: nil, paths: [project + "/" + file]))
        }
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request("README.md")), to: api)
        window.use(.read)
        window.allowKeystrokes()
        window.model.setAutopilot(true)

        let turn = await window.holdingApproveEvaluation()
        window.apply(.approvalRequested(request(".env")), to: api)
        window.disk.release()
        await turn?.value

        #expect(try window.process(of: api).written.isEmpty)
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(window.transcript.last == "E:" + Strings.format("assistant.autopilot.result.superseded", "api"))
    }
}
