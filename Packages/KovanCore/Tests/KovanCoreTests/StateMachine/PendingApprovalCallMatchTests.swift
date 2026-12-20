import Foundation
import Testing

@testable import KovanCore

/// A pending approval is released only by the result of its own call (design §12.1, F7-AGT-03): the tool's
/// name, and — when both the request and the result carry the structured call — the same call.
@Suite("Session state machine: a finished tool is matched to the pending approval by its call")
struct PendingApprovalCallMatchTests {
    private static let awaited = ToolCall(
        kind: .shell, commandText: "swift test\nswift build", workingDirectory: "/work/proj", isMultiline: true)

    private func state(call: ToolCall? = awaited, tool: String = "Bash") -> SessionState {
        SessionState(
            status: .awaitingApproval,
            pendingApproval: ApprovalRequest(id: "req-1", toolName: tool, command: "swift test", call: call))
    }

    private func reduce(_ event: AgentEvent, from state: SessionState, inferred: Bool = false) -> SessionState {
        SessionStateMachine.reduce(state, inferred ? .inferred(event) : .agent(event), Fixtures.visible).0
    }

    @Test("the result of the awaited call settles the approval, whether it succeeded or not", arguments: [true, false])
    func sameCall(ok: Bool) {
        let next = reduce(.toolDidRun(name: "Bash", ok: ok, call: Self.awaited), from: state())
        #expect(next.status == .running)
        #expect(next.pendingApproval == nil)
    }

    @Test(
        "another call of the same tool leaves the approval pending",
        arguments: [
            ToolCall(kind: .shell, commandText: "swift test"),
            ToolCall(kind: .shell, commandText: "swift test\nswift build "),
            ToolCall(kind: .shell, commandText: "swift test\nswift build", paths: ["a.swift"]),
            ToolCall(kind: .shell, commandText: nil),
            ToolCall(kind: .other, commandText: "swift test\nswift build"),
        ])
    func otherCall(_ finished: ToolCall) {
        let before = state()
        let next = reduce(.toolDidRun(name: "Bash", ok: true, call: finished), from: before)
        #expect(next.status == .awaitingApproval)
        #expect(next.pendingApproval == before.pendingApproval)
        // It is still a hook event: the priority window opens.
        #expect(next.lastHookEventAt == Fixtures.visible.now)
    }

    @Test("the working directory and the derived flags do not take part in the match")
    func ignoredFields() {
        var finished = Self.awaited
        finished.workingDirectory = "/work/proj/sub"
        finished.isMultiline = false
        finished.isTruncated = true
        finished.hasUnrecognizedInput = true
        #expect(reduce(.toolDidRun(name: "Bash", ok: true, call: finished), from: state()).status == .running)
    }

    @Test("a different tool name is unrelated even with an equal call")
    func otherName() {
        let next = reduce(.toolDidRun(name: "bash", ok: true, call: Self.awaited), from: state())
        #expect(next.status == .awaitingApproval)
    }

    @Test("when the result carries no call, the name alone decides")
    func resultWithoutCall() {
        #expect(reduce(.toolDidRun(name: "Bash", ok: true), from: state()).status == .running)
        #expect(reduce(.toolDidRun(name: "Edit", ok: true), from: state()).status == .awaitingApproval)
    }

    @Test("when the pending request carries no call, the name alone decides")
    func requestWithoutCall() {
        let other = ToolCall(kind: .shell, commandText: "rm -r build")
        #expect(reduce(.toolDidRun(name: "Bash", ok: true, call: other), from: state(call: nil)).status == .running)
        #expect(
            reduce(.toolDidRun(name: "Edit", ok: true, call: other), from: state(call: nil)).status
                == .awaitingApproval)
    }

    @Test("edits are matched by their paths")
    func edits() {
        let pending = state(call: ToolCall(kind: .edit, paths: ["/work/proj/a.swift"]), tool: "Edit")
        let same = ToolCall(kind: .edit, paths: ["/work/proj/a.swift"], workingDirectory: "/work/proj")
        let other = ToolCall(kind: .edit, paths: ["/work/proj/b.swift"])
        #expect(reduce(.toolDidRun(name: "Edit", ok: true, call: same), from: pending).status == .running)
        #expect(reduce(.toolDidRun(name: "Edit", ok: true, call: other), from: pending).status == .awaitingApproval)
    }

    @Test("the inferred branch follows the same rule")
    func inferred() {
        let other = ToolCall(kind: .shell, commandText: "ls")
        #expect(
            reduce(.toolDidRun(name: "Bash", ok: true, call: other), from: state(), inferred: true).status
                == .awaitingApproval)
        #expect(
            reduce(.toolDidRun(name: "Bash", ok: true, call: Self.awaited), from: state(), inferred: true).status
                == .running)
    }

    @Test("a tool that is about to run never moves a pending approval, with or without its call")
    func willRun() {
        let event = AgentEvent.toolWillRun(name: "Bash", input: ToolInputSummary(), call: Self.awaited)
        #expect(reduce(event, from: state()).status == .awaitingApproval)
        #expect(reduce(event, from: state()).pendingApproval != nil)
    }

    @Test("the user's decision and the next turn still settle a request no result matched")
    func otherWaysOut() {
        let stuck = reduce(
            .toolDidRun(name: "Bash", ok: true, call: ToolCall(kind: .shell, commandText: "ls")), from: state())
        #expect(stuck.status == .awaitingApproval)
        #expect(SessionStateMachine.reduce(stuck, .approvalResolved(.allowOnce), Fixtures.visible).0.status == .running)
        #expect(reduce(.turnCompleted, from: stuck).status == .completed)
        #expect(reduce(.promptSubmitted(text: "next"), from: stuck).status == .running)
    }

    @Test("isSameCall compares the kind, the whole command and the paths")
    func isSameCall() {
        let call = ToolCall(kind: .shell, commandText: "make test", paths: ["Makefile"], workingDirectory: "/a")
        #expect(call.isSameCall(as: ToolCall(kind: .shell, commandText: "make test", paths: ["Makefile"])))
        #expect(!call.isSameCall(as: ToolCall(kind: .shell, commandText: "make  test", paths: ["Makefile"])))
        #expect(!call.isSameCall(as: ToolCall(kind: .shell, commandText: "make test", paths: ["makefile"])))
        #expect(!call.isSameCall(as: ToolCall(kind: .shell, commandText: "make test", paths: [])))
        #expect(!call.isSameCall(as: ToolCall(kind: .read, commandText: "make test", paths: ["Makefile"])))
        #expect(ToolCall(kind: .edit).isSameCall(as: ToolCall(kind: .edit, workingDirectory: "/x")))
    }

    @Test("the digest of the input tells apart calls that carry neither a command nor a path")
    func inputDigest() {
        let asked = ToolCall(kind: .network, inputDigest: "sha256:aa")
        #expect(asked.isSameCall(as: ToolCall(kind: .network, inputDigest: "sha256:aa")))
        #expect(!asked.isSameCall(as: ToolCall(kind: .network, inputDigest: "sha256:bb")))
        // A side without a digest is compared by the rest.
        #expect(asked.isSameCall(as: ToolCall(kind: .network)))
        #expect(ToolCall(kind: .network).isSameCall(as: asked))
        // An equal digest does not make calls of another kind, command or path the same.
        #expect(!asked.isSameCall(as: ToolCall(kind: .mcp, inputDigest: "sha256:aa")))
        let edit = ToolCall(kind: .edit, paths: ["a.swift"], inputDigest: "sha256:aa")
        #expect(!edit.isSameCall(as: ToolCall(kind: .edit, paths: ["b.swift"], inputDigest: "sha256:aa")))
        #expect(!edit.isSameCall(as: ToolCall(kind: .edit, paths: ["a.swift"], inputDigest: "sha256:cc")))
    }

    @Test("a pending fetch is released by the fetch with its digest, not by another fetch")
    func digestInTheStateMachine() {
        let pending = state(call: ToolCall(kind: .network, inputDigest: "sha256:aa"), tool: "WebFetch")
        let other = ToolCall(kind: .network, inputDigest: "sha256:bb")
        let same = ToolCall(kind: .network, workingDirectory: "/elsewhere", inputDigest: "sha256:aa")
        #expect(reduce(.toolDidRun(name: "WebFetch", ok: true, call: other), from: pending).status == .awaitingApproval)
        #expect(reduce(.toolDidRun(name: "WebFetch", ok: true, call: same), from: pending).status == .running)
    }

    @Test("the rules do not read the digest: a verdict is the same with and without it")
    func policyIgnoresDigest() {
        let disk = FakeDisk()
        let rules = AutopilotGroupRules(ruleSet: .safeDevelopment)
        var call = ToolCall(kind: .edit, paths: ["/work/dev/proj/a.swift"], workingDirectory: "/work/dev/proj")
        let plain = AutopilotPolicy.evaluate(
            call, toolName: "Edit", sessionDirectory: "/work/dev/proj", rules: rules, fileSystem: disk.fileSystem)
        call.inputDigest = "sha256:aa"
        let digested = AutopilotPolicy.evaluate(
            call, toolName: "Edit", sessionDirectory: "/work/dev/proj", rules: rules, fileSystem: disk.fileSystem)
        #expect(plain == digested)
        #expect(plain == .allow(.editInProject))
    }
}
