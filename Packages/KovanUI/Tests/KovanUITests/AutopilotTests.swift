import Foundation
import KovanAgents
import KovanCore
import Testing
import os

@testable import KovanUI

@Suite("Autopilot: reading the assistant's actions")
struct AutopilotReplyTests {
    private func block(_ json: String) -> String { "```kovan-actions\n\(json)\n```" }

    @Test("the block is taken out of the answer and its actions are read in order")
    func actions() {
        let reply = AutopilotReply.parse(
            """
            T1'in onayını verdim, T2'ye sıradaki işi yazdım.

            \(block(
                #"""
                [{"action": "approve", "terminal": "T1"},
                 {"action": "deny", "terminal": "t3"},
                 {"action": "send", "terminal": 2, "text": "F4-UI-01 paketine başla.\nÖnce planı göster."},
                 {"action": "read", "terminal": "4", "lines": 400}]
                """#))

            Başka bir şey gerekmiyor.
            """)

        #expect(reply.text == "T1'in onayını verdim, T2'ye sıradaki işi yazdım.\n\nBaşka bir şey gerekmiyor.")
        #expect(
            reply.actions == [
                .approve(terminal: "T1"), .deny(terminal: "T3"),
                .send(terminal: "T2", text: "F4-UI-01 paketine başla.\nÖnce planı göster."),
                .read(terminal: "T4", lines: 400),
            ])
        #expect(reply.rejected == 0)
    }

    @Test("an answer without a block has no actions; another kind of block stays in the text")
    func noBlock() {
        let text = "Her şey yolunda.\n\n```json\n{\"action\": \"approve\", \"terminal\": \"T1\"}\n```"
        #expect(AutopilotReply.parse(text) == AutopilotReply(text: text))
        #expect(AutopilotReply.parse("") == AutopilotReply(text: ""))
    }

    @Test("a single object, an object with an actions array and a block left open are read too")
    func shapes() {
        #expect(
            AutopilotReply.parse(block(#"{"action":"approve","terminal":"T1"}"#)).actions == [.approve(terminal: "T1")])
        #expect(
            AutopilotReply.parse(block(#"{"actions":[{"type":"allow","ref":"T2"}]}"#)).actions
                == [.approve(terminal: "T2")])
        let open = AutopilotReply.parse("Tamam.\n```kovan-actions\n[{\"action\":\"deny\",\"terminal\":\"T1\"}]")
        #expect(open == AutopilotReply(text: "Tamam.", actions: [.deny(terminal: "T1")]))
    }

    @Test("what is not understood is counted, not run")
    func rejected() {
        let reply = AutopilotReply.parse(
            block(
                #"""
                [{"action": "close", "terminal": "T1"}, {"action": "approve"}, {"action": "send", "terminal": "T1"},
                 "approve T1", {"action": "approve", "terminal": "api"}, {"action": "approve", "terminal": "T1"}]
                """#))
        #expect(reply.actions == [.approve(terminal: "T1")])
        #expect(reply.rejected == 5)
        #expect(AutopilotReply.parse(block("approve T1")) == AutopilotReply(text: "", rejected: 1))
    }

    @Test("a read asks for 300 lines by default and for no fewer than 50 or more than 1000")
    func readLines() {
        let reply = AutopilotReply.parse(
            block(
                #"""
                [{"action":"read","terminal":"T1"}, {"action":"read","terminal":"T1","lines":5},
                 {"action":"read","terminal":"T1","lines":"90000"}]
                """#))
        #expect(
            reply.actions == [
                .read(terminal: "T1", lines: 300), .read(terminal: "T1", lines: 50), .read(terminal: "T1", lines: 1000),
            ])
    }

    @Test("no more than twelve actions of one answer are run")
    func limit() {
        let many = Array(repeating: #"{"action":"approve","terminal":"T1"}"#, count: 15).joined(separator: ",")
        let reply = AutopilotReply.parse(block("[\(many)]"))
        #expect(reply.actions.count == AutopilotReply.maxActions)
        #expect(reply.rejected == 3)
    }
}

/// The window an autopilot test works in: a Claude Code account for the assistant and for the agents, a
/// hook that takes decisions or not, and keys the CLI takes at its own prompt or not.
@MainActor
struct AutopilotFixture {
    let home = URL(fileURLWithPath: "/tmp/kovan-tests/autopilot")
    let service = FakeAssistantService()
    /// The decisions handed to the hook.
    let decisions = OSAllocatedUnfairLock(initialState: [ApprovalDecision]())
    let fixture: StoreFixture
    let work: AccountProfile
    /// The disk the autopilot's rules look at.
    let disk = FakePolicyDisk()
    /// The request each session's waiting hook belongs to, as the app's table keeps it.
    let hooks = FakeHookTable()

    /// - Parameters:
    ///   - hookDelivers: whether a waiting hook takes the decision.
    ///   - allowKeys: the keys that approve at the CLI's own prompt, or nil when it has none.
    init(hookDelivers: Bool = true, allowKeys: [UInt8]? = [0x0D]) {
        let decisions = decisions
        let hooks = hooks
        fixture = StoreFixture(
            sendDecision: { session, decision, request in
                // A hook that waits for another request is not answered, as in the app.
                if let waiting = hooks.waiting(for: session), waiting != request { return .wrongRequest }
                decisions.withLock { $0.append(decision) }
                return hookDelivers ? .delivered : .noWaitingHook
            },
            approvalKeystrokes: { _, decision in decision == .allowOnce ? allowKeys : [0x1B] })
        fixture.model.assistantService = service
        let profile = AccountProfile(
            id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal", provider: .anthropic,
            agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/Work"))
        fixture.model.accounts.save(profile)
        work = fixture.model.accounts.account(profile.id) ?? profile
        fixture.model.selectAssistantAccount(work.id)
        fixture.model.autopilot.gatherDelay = .zero
        fixture.model.policyFileSystem = disk.fileSystem
    }

    /// Gives the group of the tabs this rule set (ask only until a test says otherwise).
    func use(_ ruleSet: AutopilotRuleSet) {
        model.workspace.setAutopilotRules(
            AutopilotGroupRules(
                ruleSet: ruleSet, commands: model.workspace.group(group)?.autopilotRules.commands ?? []),
            for: group)
    }

    /// Lets the autopilot approve by typing into the terminal, as the profile's checkbox does.
    func allowKeystrokes(_ allowed: Bool = true) {
        var profile = model.accounts.account(work.id) ?? work
        profile.autopilotKeystrokeApproval = allowed
        model.accounts.save(profile)
    }

    var model: AppModel { fixture.model }
    var sessions: SessionStore { fixture.model.sessions }

    var group: GroupID {
        model.workspace.groups.first?.id ?? model.workspace.createGroup(name: "g")
    }

    /// Opens an agent tab that waits at its prompt; its title is `name`.
    func agent(_ name: String, buffer: [String] = [], in other: GroupID? = nil) async throws -> SessionID {
        let id = try await sessions.openAgent(
            profile: work, model: nil, in: other ?? group, cwd: home.appendingPathComponent(name))
        sessions.apply(.sessionStarted(agentSessionID: name, model: nil, source: .startup), from: .claudeCode, to: id)
        (sessions.sessions[id]?.engine as? FakeEngine)?.setBuffer(buffer)
        return id
    }

    /// Delivers a hook event the way the app's pump does: the adapter normalizes it, every approval request gets
    /// Kovan's own id, the hook that waits is bound to that id, the card's offer is withdrawn, the events are
    /// applied, and the card is offered the decision again.
    func deliver(
        _ event: String, _ payload: [String: Any], from agent: AgentKind = .claudeCode, to id: SessionID
    ) throws {
        let adapter: any AgentAdapter = agent == .codex ? CodexAdapter() : ClaudeCodeAdapter()
        let data = try JSONSerialization.data(withJSONObject: payload)
        let raw = RawHookEvent(agent: agent, event: event, payload: data, receivedAt: fixture.clock.now)
        let normalized = SessionStore.receiving(adapter.normalize(raw))
        let request = normalized.compactMap { event -> String? in
            if case .approvalRequested(let request) = event { request.id } else { nil }
        }.first
        if let request {
            hooks.register(request, for: id)
            sessions.withdrawDecisionOffer(id)
        }
        for event in normalized { sessions.apply(event, from: agent, to: id) }
        if request != nil {
            sessions.approvalAwaitsDecision(id, until: fixture.clock.now.addingTimeInterval(30), armedAfter: 0)
        }
    }

    func apply(_ events: AgentEvent..., to id: SessionID) {
        for event in events { sessions.apply(event, from: .claudeCode, to: id) }
    }

    func process(of id: SessionID) throws -> FakeProcess {
        try #require(sessions.sessions[id]?.process as? FakeProcess)
    }

    func typed(into id: SessionID) throws -> String {
        String(bytes: try process(of: id).written, encoding: .utf8) ?? ""
    }

    func status(of id: SessionID) -> SessionStatus? { sessions.sessions[id]?.status }

    /// Sends a message and waits for its answer.
    func ask(_ text: String) async {
        model.assistant.draft = text
        await model.sendToAssistant()?.value
    }

    /// Waits for the turns the autopilot starts by itself.
    func settle() async {
        for _ in 0..<20 {
            guard let pending = model.autopilot.wake ?? model.assistant.task else { return }
            await pending.value
        }
    }

    /// Waits until the service was asked `count` times.
    func asked(_ count: Int) async {
        for _ in 0..<500 where service.requests.count < count {
            try? await Task.sleep(for: .milliseconds(2))
        }
    }

    /// An answer that carries actions.
    func answer(_ json: String, saying text: String = "Tamam.") -> AssistantOutcome {
        .reply(AssistantReply(text: "\(text)\n\n```kovan-actions\n\(json)\n```", conversationID: "cli-1"))
    }

    /// The transcript with a letter for each role: User, Assistant, Error, Notice, K for an action.
    var transcript: [String] {
        model.assistant.messages.map { message in
            switch message.role {
            case .user: "U:" + message.text
            case .assistant: "A:" + message.text
            case .error: "E:" + message.text
            case .notice: "N:" + message.text
            case .action: "K:" + message.text
            }
        }
    }
}

@Suite("Autopilot: reading the terminals and acting in them", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotActionTests {
    private let request = ApprovalRequest(id: "r1", toolName: "Bash", command: "npm test")

    @Test("the autopilot is off until it is turned on; an ordinary turn carries no terminals")
    func offByDefault() async throws {
        let window = AutopilotFixture()
        _ = try await window.agent("api")
        #expect(!window.model.autopilot.isOn)

        await window.ask("merhaba")

        let sent = try #require(window.service.requests.first)
        #expect(sent.autopilot == nil)
        #expect(sent.turn.readableDirectories.isEmpty)
        #expect(window.model.autopilot.instruction == nil)
    }

    @Test("with the autopilot on a message is the instruction and every terminal goes along")
    func userTurn() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api", buffer: ["$ npm test", "Allow Bash: npm test?"])
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        let shell = try await window.sessions.openShell(
            in: window.group, cwd: window.home.appendingPathComponent("web"))
        (window.sessions.sessions[shell]?.engine as? FakeEngine)?.setBuffer(["$ ls", "README.md"])
        window.sessions.focus(shell)

        window.model.setAutopilot(true)
        await window.ask("onayları ver")

        let sent = try #require(window.service.requests.first)
        let brief = try #require(sent.autopilot)
        #expect(brief.instruction == nil, "the message itself is the instruction of the user's own turn")
        #expect(brief.terminals.map(\.ref) == ["T1", "T2"])
        let first = brief.terminals[0]
        #expect(first.title == "api" && first.kind == .agentTerminal && first.agent == .claudeCode)
        #expect(first.account == "Work" && first.group == "g" && first.status == .awaitingApproval)
        #expect(first.approval == request && !first.isFront)
        #expect(first.text == "$ npm test\nAllow Bash: npm test?")
        let second = brief.terminals[1]
        #expect(second.kind == .terminal && second.agent == nil && second.isFront && second.approval == nil)
        #expect(second.text == "$ ls\nREADME.md")
        #expect(sent.context == nil, "the terminal in front goes with the others, not twice")
        #expect(
            sent.turn.readableDirectories.map(\.path)
                == [window.home.appendingPathComponent("api").standardizedFileURL.path])
        #expect(window.model.autopilot.instruction == "onayları ver")
        #expect(
            window.model.assistant.messages.last { $0.role == .user }?.contextLabel
                == Strings.format("assistant.autopilot.allTerminals", 2))
    }

    @Test("an approval goes through the waiting hook, as from the card")
    func approveThroughHook() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        // The arming delay of the card does not hold back an answer that names its request.
        window.sessions.approvalAwaitsDecision(api, until: window.fixture.clock.now.addingTimeInterval(30))
        window.use(.unrestricted)  // the rules let nothing through here: this test is about the hook path
        window.model.setAutopilot(true)
        window.service.queue(window.answer(#"[{"action":"approve","terminal":"T1"}]"#))

        await window.ask("onayları ver")

        #expect(window.decisions.withLock { $0 } == [.allowOnce])
        #expect(window.status(of: api) == .running)
        #expect(try window.process(of: api).written.isEmpty, "nothing is typed when the hook answers")
        #expect(
            window.transcript.suffix(2) == [
                "A:Tamam.",
                "K:" + Strings.format("assistant.autopilot.result.approvedFree", "api", "Bash · npm test"),
            ])
    }

    @Test("without a waiting hook the decision is typed at the CLI's own prompt")
    func approveByKeys() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        window.use(.unrestricted)
        window.allowKeystrokes()
        window.model.setAutopilot(true)
        window.service.queue(window.answer(#"[{"action":"approve","terminal":"T1"}]"#, saying: ""))

        await window.ask("onayları ver")

        #expect(try window.process(of: api).written == [0x0D])
        #expect(window.decisions.withLock { $0.isEmpty })
        #expect(window.status(of: api) == .running, "as after a decision on the card")
        #expect(window.transcript.last?.hasPrefix("K:") == true)
        #expect(
            !window.transcript.contains { $0.hasPrefix("A:") }, "an answer that is only actions shows no empty line")
    }

    @Test("a refusal is typed too; a hook that gave up falls back to the keys")
    func denyAndFallback() async throws {
        let window = AutopilotFixture(hookDelivers: false)
        let api = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        window.sessions.approvalAwaitsDecision(api, until: window.fixture.clock.now.addingTimeInterval(30))
        window.model.setAutopilot(true)
        window.service.queue(window.answer(#"[{"action":"deny","terminal":"T1"}]"#))

        await window.ask("tehlikeli olanları reddet")

        #expect(window.decisions.withLock { $0 } == [.deny], "the hook was tried first")
        #expect(try window.process(of: api).written == [0x1B])
        #expect(
            window.transcript.last == "K:"
                + Strings.format("assistant.autopilot.result.denied", "api", "Bash · npm test"))
    }

    @Test("an approval that can reach the CLI in no way stays with the user, and the model is told")
    func unavailable() async throws {
        let window = AutopilotFixture(allowKeys: nil)
        let api = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        window.use(.unrestricted)
        window.allowKeystrokes()
        window.model.setAutopilot(true)
        window.service.queue(window.answer(#"[{"action":"approve","terminal":"T1"}]"#))

        await window.ask("onayları ver")
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(window.transcript.last == "E:" + Strings.format("assistant.autopilot.result.unavailable", "api"))

        await window.ask("ne oldu?")
        let results = try #require(window.service.requests.last?.autopilot?.results)
        #expect(results.count == 1 && results[0].hasPrefix("approve T1: failed"))
    }

    @Test("an answer is only given to the request the assistant saw")
    func superseded() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        let idle = try await window.agent("web")
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        window.model.setAutopilot(true)
        window.service.hold()
        window.service.queue(
            window.answer(
                #"""
                [{"action":"approve","terminal":"T1"}, {"action":"approve","terminal":"T2"},
                 {"action":"deny","terminal":"T9"}]
                """#
            ))
        window.model.assistant.draft = "onayları ver"
        let turn = window.model.sendToAssistant()
        await window.asked(1)

        // A newer request takes the place of the one in the assistant's input.
        window.apply(.approvalRequested(ApprovalRequest(id: "r2", toolName: "Bash", command: "rm -rf build")), to: api)
        window.service.release()
        await turn?.value

        #expect(try window.process(of: api).written.isEmpty)
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(
            window.transcript.suffix(3) == [
                "E:" + Strings.format("assistant.autopilot.result.superseded", "api"),
                "E:" + Strings.format("assistant.autopilot.result.notWaiting", "web"),
                "E:" + Strings.format("assistant.autopilot.result.noTerminal", "T9"),
            ])
        #expect(window.sessions.answerApproval(idle, .allowOnce, request: "r1", allowsKeystrokes: true) == .notWaiting)
        #expect(window.sessions.answerApproval(api, .allowOnce, request: "r2", allowsKeystrokes: true) == .typed)
    }

    @Test("a prompt is typed into an agent at its prompt, and waits for one in a turn")
    func send() async throws {
        let window = AutopilotFixture()
        let api = try await window.agent("api")
        let web = try await window.agent("web")
        window.apply(.promptSubmitted(text: "x"), to: web)
        let shell = try await window.sessions.openShell(in: window.group, cwd: window.home)
        let shellTitle = try #require(window.sessions.sessions[shell]?.meta.title)
        window.model.setAutopilot(true)
        window.service.queue(
            window.answer(
                #"""
                [{"action":"send","terminal":"T1","text":"F4-UI-01 paketine başla"},
                 {"action":"send","terminal":"T2","text":"Planı onaylıyorum, devam et"},
                 {"action":"send","terminal":"T3","text":"ls"},
                 {"action":"send","terminal":"T1","text":"   "}]
                """#))

        await window.ask("yol haritasına göre sıradaki işi başlat")

        #expect(try window.typed(into: api) == "\u{1b}[200~F4-UI-01 paketine başla\u{1b}[201~")
        #expect(try window.typed(into: web).isEmpty)
        #expect(window.sessions.sessions[web]?.pendingAutopilotPrompt == "Planı onaylıyorum, devam et")
        #expect(try window.process(of: shell).written.isEmpty, "a plain shell gets no prompt")
        #expect(
            window.transcript.suffix(4) == [
                "K:" + Strings.format("assistant.autopilot.result.sent", "api", "F4-UI-01 paketine başla"),
                "K:" + Strings.format("assistant.autopilot.result.queued", "web", "Planı onaylıyorum, devam et"),
                "E:" + Strings.format("assistant.autopilot.result.noAgent", shellTitle),
                "E:" + Strings.format("assistant.autopilot.result.badPrompt", "api"),
            ])

        window.service.queue(.reply(AssistantReply(text: "Bekliyorum.")))
        window.apply(.turnCompleted, to: web)
        #expect(try window.typed(into: web).contains("Planı onaylıyorum, devam et"), "typed when the turn ended")
        await window.settle()
    }

    @Test("a prompt of the autopilot leaves the comments on the session's changes alone")
    func commentsStay() async throws {
        let window = AutopilotFixture()
        window.model.workingTrees = FakeWorkingTrees()
        let api = try await window.agent("api")
        window.model.toggleChanges()
        let line = ChangeLine(kind: .added, oldNumber: nil, newNumber: 3, text: "added()")
        let file = ChangedFile(
            path: "a.swift", status: .modified,
            hunks: [ChangeHunk(oldStart: 3, oldCount: 0, newStart: 3, newCount: 1, lines: [line])])
        window.model.changes.beginComment(on: line, of: file, in: api)
        window.model.changes.setDraftText("Neden burada?", in: api)
        window.model.changes.commitDraft(in: api)
        window.model.setAutopilot(true)
        window.service.queue(window.answer(#"[{"action":"send","terminal":"T1","text":"devam et"}]"#))

        await window.ask("sürdür")

        #expect(try window.typed(into: api).contains("devam et"))
        #expect(window.model.changes.panes[api]?.comments.map(\.text) == ["Neden burada?"])
        #expect(window.sessions.sessions[api]?.pendingPrompt == nil)
    }
}
