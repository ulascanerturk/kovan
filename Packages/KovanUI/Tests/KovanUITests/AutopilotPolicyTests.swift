import Foundation
import KovanAgents
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

/// The autopilot's approvals measured against the group's rules (ADR-0036): `approve` is applied only when
/// the rule allows it; everything else stays with the user.
@Suite("Autopilot: the rules hold approvals back", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotPolicyTests {
    private let approveT1 = #"[{"action":"approve","terminal":"T1"}]"#

    /// A read of a file inside the project `api` of the fixture.
    private func read(_ file: String = "README.md", id: String = "r1") -> ApprovalRequest {
        let path = "/tmp/kovan-tests/autopilot/api/\(file)"
        return ApprovalRequest(
            id: id, toolName: "Read", command: "Read \(file)", call: .make(kind: .read, command: nil, paths: [path]))
    }

    private func waiting(_ window: AutopilotFixture, _ request: ApprovalRequest) async throws -> SessionID {
        let api = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(request), to: api)
        return api
    }

    private func results(_ window: AutopilotFixture) async throws -> [String] {
        await window.ask("ne oldu?")
        return try #require(window.service.requests.last?.autopilot?.results)
    }

    // MARK: The verdict decides

    @Test("a rule that asks: not applied, the request keeps waiting, the transcript and the model say which rule")
    func askIsNotApplied() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        window.allowKeystrokes()
        window.sessions.approvalAwaitsDecision(api, until: window.fixture.clock.now.addingTimeInterval(30))
        window.model.setAutopilot(true)
        window.service.queue(window.answer(approveT1))

        await window.ask("onayları ver")

        #expect(window.decisions.withLock { $0.isEmpty })
        #expect(try window.process(of: api).written.isEmpty)
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(window.sessions.sessions[api]?.state.pendingApproval?.id == "r1")
        let rule = PolicyRule.ruleSet
        #expect(
            window.transcript.last == "N:"
                + Strings.format(
                    "assistant.autopilot.result.heldByRule", "api", "Read · Read README.md", rule.reason, rule.rawValue)
        )
        let results = try await results(window)
        #expect(results == ["approve T1: not applied — the rule leaves this to the user (ask.rule-set)"])
    }

    @Test("a rule that allows, through the waiting hook: applied as from the card")
    func allowThroughHook() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        window.use(.read)
        window.sessions.approvalAwaitsDecision(api, until: window.fixture.clock.now.addingTimeInterval(30))
        window.model.setAutopilot(true)
        window.service.queue(window.answer(approveT1))

        await window.ask("onayları ver")

        #expect(window.decisions.withLock { $0 } == [.allowOnce])
        #expect(try window.process(of: api).written.isEmpty)
        #expect(window.status(of: api) == .running)
        #expect(
            window.transcript.last == "K:"
                + Strings.format("assistant.autopilot.result.approved", "api", "Read · Read README.md"))
    }

    @Test("an allow that could only be typed is not applied while the profile does not allow keystrokes")
    func keystrokePathRefused() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        window.use(.read)
        window.model.setAutopilot(true)
        window.service.queue(window.answer(approveT1))

        await window.ask("onayları ver")

        #expect(try window.process(of: api).written.isEmpty, "nothing was typed")
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(window.transcript.last?.hasPrefix("N:") == true)
        #expect(window.transcript.last?.contains("ask.keystroke-path") == true)
        let results = try await results(window)
        #expect(results == ["approve T1: not applied — the rule leaves this to the user (ask.keystroke-path)"])
    }

    @Test("the same allow is typed when the profile allows keystrokes")
    func keystrokePathAllowed() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        window.use(.read)
        window.allowKeystrokes()
        window.model.setAutopilot(true)
        window.service.queue(window.answer(approveT1))

        await window.ask("onayları ver")

        #expect(try window.process(of: api).written == [0x0D])
        #expect(window.status(of: api) == .running)
    }

    @Test("a refusal is typed whatever the rule set and the profile say")
    func denyByKeystroke() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        window.model.setAutopilot(true)
        window.service.queue(window.answer(#"[{"action":"deny","terminal":"T1"}]"#))

        await window.ask("reddet")

        #expect(try window.process(of: api).written == [0x1B])
        #expect(window.status(of: api) == .running)
    }

    @Test("an unrestricted group applies the model's approval as before, with the keystroke restriction")
    func unrestricted() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, ApprovalRequest(id: "r1", toolName: "Bash", command: "rm -rf build"))
        window.use(.unrestricted)
        window.model.setAutopilot(true)
        window.service.queue(window.answer(approveT1))
        window.service.queue(window.answer(approveT1))

        await window.ask("onayları ver")
        #expect(try window.process(of: api).written.isEmpty, "the keystroke flag is off")
        #expect(window.transcript.last?.contains("ask.keystroke-path") == true)

        window.allowKeystrokes()
        await window.ask("tekrar dene")
        #expect(try window.process(of: api).written == [0x0D])
        #expect(
            window.transcript.last == "K:"
                + Strings.format("assistant.autopilot.result.approvedFree", "api", "Bash · rm -rf build"))
    }

    @Test("without a file system every approval stays with the user")
    func noFileSystem() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        window.use(.read)
        window.allowKeystrokes()
        window.model.policyFileSystem = nil
        window.model.setAutopilot(true)
        window.service.queue(window.answer(approveT1))

        await window.ask("onayları ver")

        #expect(try window.process(of: api).written.isEmpty)
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(window.transcript.last?.contains("ask.unstructured") == true)
    }

    @Test("what the assistant is shown: the verdict of the request, and none without one")
    func shownToTheAssistant() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        _ = try await window.agent("web")
        window.use(.read)
        window.model.setAutopilot(true)

        await window.ask("onayları ver")

        let terminals = try #require(window.service.requests.first?.autopilot?.terminals)
        #expect(terminals[0].policy == .allow(.readInProject))
        #expect(terminals[1].policy == nil && terminals[1].approval == nil)
        _ = api
    }

    // MARK: Things that change while the verdict is computed

    private func holdingEvaluation(_ window: AutopilotFixture) async -> Task<Void, Never>? {
        await window.holdingApproveEvaluation()
    }

    @Test("a request that arrives while the verdict is computed is not answered")
    func supersededWhileComputing() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        window.use(.read)
        window.allowKeystrokes()
        window.model.setAutopilot(true)

        let turn = await holdingEvaluation(window)
        #expect(window.disk.isBlocked)
        window.apply(.approvalRequested(read("secret.txt", id: "r2")), to: api)
        window.disk.release()
        await turn?.value

        #expect(try window.process(of: api).written.isEmpty)
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(window.sessions.sessions[api]?.state.pendingApproval?.id == "r2")
        #expect(window.transcript.last == "E:" + Strings.format("assistant.autopilot.result.superseded", "api"))
    }

    @Test("the autopilot turned off while the verdict is computed: nothing is applied")
    func turnedOffWhileComputing() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        window.use(.read)
        window.allowKeystrokes()
        window.model.setAutopilot(true)

        let turn = await holdingEvaluation(window)
        window.model.setAutopilot(false)
        window.disk.release()
        await turn?.value

        #expect(try window.process(of: api).written.isEmpty)
        #expect(window.status(of: api) == .awaitingApproval)
        #expect(window.transcript.last == "N:" + Strings.format("assistant.autopilot.notice.skipped", 1))
        #expect(window.model.autopilot.results.isEmpty)
    }

    @Test("the verdict is evaluated off the main thread")
    func offMain() async throws {
        let window = AutopilotFixture()
        _ = try await waiting(window, read())
        window.use(.read)
        window.model.setAutopilot(true)
        window.service.queue(window.answer(approveT1))

        await window.ask("onayları ver")

        let counts = window.disk.counts
        #expect(counts.all > 0, "the disk was asked")
        #expect(counts.onMain == 0, "never on the main thread")
    }

    @Test("a verdict that takes too long counts as ask, and neither the brief nor the approval waits for it")
    func slowDisk() async throws {
        let window = AutopilotFixture()
        let api = try await waiting(window, read())
        window.use(.read)
        window.allowKeystrokes()
        window.model.autopilotVerdictDeadline = .milliseconds(100)

        window.disk.hold()
        let verdict = await window.model.autopilotVerdict(for: api)
        #expect(verdict?.verdict == .ask(.unstructured))
        window.disk.release()
        try await Task.sleep(for: .milliseconds(100))  // the late evaluation finishes, its answer is discarded

        // The same while the brief is built: the turn goes on, the assistant sees `ask`.
        window.disk.hold()
        window.model.setAutopilot(true)
        window.service.queue(window.answer(approveT1))
        await window.ask("onayları ver")
        window.disk.release()

        let terminals = try #require(window.service.requests.first?.autopilot?.terminals)
        #expect(terminals[0].policy == .ask(.unstructured))
    }

    @Test("the brief's verdicts are computed together: no evaluation waits for the one before it")
    func concurrentVerdicts() async throws {
        let window = AutopilotFixture()
        var ids: [SessionID] = []
        for name in ["api", "web", "db"] {
            let id = try await window.agent(name)
            window.apply(
                .promptSubmitted(text: "x"),
                .approvalRequested(
                    ApprovalRequest(
                        id: name, toolName: "Read", command: "Read",
                        call: .make(kind: .read, command: nil, paths: ["/tmp/kovan-tests/autopilot/\(name)/a"]))),
                to: id)
            ids.append(id)
        }
        window.use(.read)
        // No clock is read here (a loaded CI runner made a time limit fail): the disk answers its first two
        // questions only once both were asked, which evaluations run one after another never manage — the
        // first would wait alone until the fake gives up. The deadline is far away so that it plays no part.
        window.model.autopilotVerdictDeadline = .seconds(60)
        window.disk.answerOnlyTogether(2)
        window.model.setAutopilot(true)

        await window.ask("bak")

        let terminals = try #require(window.service.requests.first?.autopilot?.terminals)
        #expect(terminals.map(\.ref) == ["T1", "T2", "T3"], "the order is kept")
        #expect(window.disk.askedTogether, "two evaluations were in flight at the same time")
        #expect(terminals.allSatisfy { $0.policy != .ask(.unstructured) }, "no evaluation ran into the deadline")
    }

    // MARK: Codex, order

    @Test("a Codex request is evaluated as running outside the sandbox")
    func codexEscapesSandbox() async throws {
        let window = AutopilotFixture()
        let codexProfile = AccountProfile(
            id: AccountID(), displayName: "Codex", badgeLetter: "C", colorToken: "violet", provider: .openai,
            agent: .codex, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/Codex"))
        window.model.accounts.save(codexProfile)
        window.model.workspace.setAutopilotRules(
            AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [ApprovedCommand(text: "swift test")]),
            for: window.group)
        let shell = ApprovalRequest(
            id: "r1", toolName: "Bash", command: "swift test", call: .make(kind: .shell, command: "swift test"))
        let claude = try await window.agent("api")
        window.apply(.promptSubmitted(text: "x"), .approvalRequested(shell), to: claude)
        let codex = try await window.sessions.openAgent(
            profile: codexProfile, model: nil, in: window.group, cwd: window.home.appendingPathComponent("web"))
        window.sessions.apply(
            .sessionStarted(agentSessionID: "web", model: nil, source: .startup), from: .codex, to: codex)
        window.sessions.apply(.promptSubmitted(text: "x"), from: .codex, to: codex)
        window.sessions.apply(.approvalRequested(shell), from: .codex, to: codex)
        window.model.setAutopilot(true)

        await window.ask("bak")

        let terminals = try #require(window.service.requests.first?.autopilot?.terminals)
        #expect(terminals[0].policy == .allow(.listedCommand), "Claude Code: an ordinary run permission")
        #expect(terminals[1].policy == .ask(.sandboxEscape), "Codex: approving leaves the sandbox")
    }

    @Test("several actions of one reply run in order")
    func order() async throws {
        let window = AutopilotFixture()
        let first = try await waiting(window, read())
        let second = try await window.agent("web")
        window.apply(
            .promptSubmitted(text: "x"),
            .approvalRequested(
                ApprovalRequest(
                    id: "w1", toolName: "Read", command: "Read a",
                    call: .make(kind: .read, command: nil, paths: ["/tmp/kovan-tests/autopilot/web/a"]))),
            to: second)
        window.use(.read)
        window.allowKeystrokes()
        window.model.setAutopilot(true)
        let actions = [
            #"{"action":"approve","terminal":"T2"}"#, #"{"action":"deny","terminal":"T1"}"#,
            #"{"action":"approve","terminal":"T1"}"#,
        ]
        window.service.queue(window.answer("[" + actions.joined(separator: ",") + "]"))

        await window.ask("sırayla")

        let lines = window.transcript.filter { $0.hasPrefix("K:") || $0.hasPrefix("E:") }
        #expect(
            lines == [
                "K:" + Strings.format("assistant.autopilot.result.approved", "web", "Read · Read a"),
                "K:" + Strings.format("assistant.autopilot.result.denied", "api", "Read · Read README.md"),
                "E:" + Strings.format("assistant.autopilot.result.notWaiting", "api"),
            ])
        #expect(try window.process(of: second).written == [0x0D])
        #expect(try window.process(of: first).written == [0x1B])
    }
}

@Suite("Autopilot: choosing the rule set of a group")
@MainActor
struct AutopilotRuleSetTests {
    @Test("setting a rule set keeps the command list and the protected paths, and is written")
    func persists() async throws {
        let storage = MemoryStorage()
        let (model, _) = makeModel(storage)
        await model.restore()
        let group = model.newGroup(named: "g")
        let rules = AutopilotGroupRules(
            ruleSet: .askOnly, commands: [ApprovedCommand(text: "swift test")], extraProtectedPaths: ["Release/"])
        model.workspace.setAutopilotRules(rules, for: group)

        #expect(await model.setAutopilotRuleSet(.safeDevelopment, for: group))
        await model.shutdown()

        let stored = try #require(await storage.groups[group])
        #expect(stored.autopilotRules.ruleSet == .safeDevelopment)
        #expect(stored.autopilotRules.commands == rules.commands)
        #expect(stored.autopilotRules.extraProtectedPaths == ["Release/"])
    }

    @Test("a new group asks only")
    func defaultIsAskOnly() {
        let model = StoreFixture().model
        let group = model.workspace.createGroup(name: "g")
        #expect(model.autopilotRuleSet(of: group) == .askOnly)
    }

    @Test("unrestricted needs the user's answer: no way to ask, or a no, leaves the group as it was")
    func unrestrictedAsks() async {
        let model = StoreFixture().model
        let group = model.workspace.createGroup(name: "g")
        var asked: [String] = []

        #expect(await model.setAutopilotRuleSet(.unrestricted, for: group) == false, "nobody to ask")
        model.confirmUnrestrictedRules = { name in
            asked.append(name)
            return false
        }
        #expect(await model.setAutopilotRuleSet(.unrestricted, for: group) == false)
        #expect(model.autopilotRuleSet(of: group) == .askOnly)

        model.confirmUnrestrictedRules = { name in
            asked.append(name)
            return true
        }
        #expect(await model.setAutopilotRuleSet(.unrestricted, for: group))
        #expect(model.autopilotRuleSet(of: group) == .unrestricted)
        #expect(asked == ["g", "g"])

        // Leaving it asks nothing.
        model.confirmUnrestrictedRules = nil
        #expect(await model.setAutopilotRuleSet(.read, for: group))
        #expect(model.autopilotRuleSet(of: group) == .read)
    }

    @Test("the question before the autopilot is turned on lists the groups with agents and what ask only means")
    func confirmationLists() async throws {
        let window = AutopilotFixture()
        _ = try await window.agent("api")
        let other = window.model.workspace.createGroup(name: "boş")
        _ = other
        window.use(.askOnly)

        let message = window.model.autopilotConfirmationMessage()

        #expect(message.contains("• g: " + AutopilotRuleSet.askOnly.title))
        #expect(!message.contains("boş"), "a group without agents is not listed")
        #expect(message.contains(Strings.text("assistant.autopilot.confirm.askOnly")))
        #expect(!message.contains(Strings.text("assistant.autopilot.confirm.unrestricted")))
    }

    @Test("every rule set and every rule id has a name and a reason in Turkish and English")
    func strings() {
        var keys = AutopilotRuleSet.allCases.flatMap {
            ["autopilot.ruleSet.\($0.rawValue)", "autopilot.ruleSet.\($0.rawValue).summary"]
        }
        keys += PolicyRule.allCases.map(\.reasonKey)
        keys += [
            "autopilot.rule.menu", "autopilot.rule.hint", "palette.command.autopilotRule",
            "palette.command.autopilotRule.current", "autopilot.unrestricted.title", "autopilot.unrestricted.message",
            "autopilot.unrestricted.action", "assistant.autopilot.confirm.groups",
            "assistant.autopilot.confirm.noGroups", "assistant.autopilot.confirm.askOnly",
            "assistant.autopilot.confirm.unrestricted", "assistant.autopilot.result.heldByRule",
            "assistant.autopilot.result.approvedFree", "accounts.form.autopilotKeystroke",
            "accounts.form.autopilotKeystroke.hint",
        ]
        #expect(PolicyRule.allCases.count == 19)
        for key in keys {
            for language in ["tr", "en"] {
                #expect(Strings.text(key, language: language) != key, "\(key) in \(language)")
            }
            #expect(Strings.text(key, language: "tr") != Strings.text(key, language: "en"))
        }
    }

    @Test("a palette command per rule set sets the active group's")
    func palette() async throws {
        let window = AutopilotFixture()
        _ = try await window.agent("api")
        let items = CommandItemSource(app: window.model).autopilotRuleItems()
        #expect(
            items.map(\.id)
                == AutopilotRuleSet.allCases.map { "command:autopilotRule.\($0.rawValue)" }
                + ["command:autopilotRules.edit"])
        #expect(
            items.map(\.action)
                == AutopilotRuleSet.allCases.map { .command(.setAutopilotRules($0)) } + [.command(.editAutopilotRules)])
        let group = try #require(window.model.activeGroup)
        #expect(items[0].subtitle == Strings.format("palette.command.autopilotRule.current", group.name))
        #expect(items[1].subtitle == group.name)
    }
}

extension AutopilotFixture {
    /// Starts a turn whose answer approves T1 and holds the evaluation of that approval's verdict at the disk;
    /// returns the turn. The window can be changed while the verdict is computed; `disk.release()` goes on.
    func holdingApproveEvaluation() async -> Task<Void, Never>? {
        service.hold()
        service.queue(answer(#"[{"action":"approve","terminal":"T1"}]"#))
        model.assistant.draft = "onayları ver"
        let turn = model.sendToAssistant()
        await asked(1)  // the brief — and its own verdict — is done
        disk.hold()
        service.release()
        for _ in 0..<500 where !disk.isBlocked { try? await Task.sleep(for: .milliseconds(2)) }
        return turn
    }
}
