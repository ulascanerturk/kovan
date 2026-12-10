import Foundation
import Testing

@testable import KovanCore

@Suite("Purpose classifier")
struct PurposeClassifierTests {
    /// A tool call that carries no signal but counts as an event.
    static let neutralTool = AgentEvent.toolWillRun(name: "TodoWrite", input: ToolInputSummary())

    static func prompt(_ text: String) -> AgentEvent { .promptSubmitted(text: text) }

    static func tool(_ name: String, command: String? = nil, ext: String? = nil) -> AgentEvent {
        .toolWillRun(name: name, input: ToolInputSummary(commandPrefix: command, fileExtension: ext))
    }

    /// Feeds events and returns every change, in order.
    static func changes(_ classifier: inout PurposeClassifier, _ events: [AgentEvent]) -> [Purpose] {
        events.compactMap { classifier.ingest($0) }
    }

    // MARK: Initial state

    @Test("a session with an agent starts as code, a plain shell as certain shell")
    func initialPurpose() {
        let withAgent = PurposeClassifier(agent: .claudeCode)
        #expect(withAgent.current == .code && withAgent.source == .automatic && !withAgent.isCertain)
        let shell = PurposeClassifier(agent: .none)
        #expect(shell.current == .shell && shell.isCertain)
        #expect(PurposeClassifier(agent: .generic).current == .code)
    }

    @Test("the numbers are those of sdd 13.3")
    func parameters() {
        #expect(PurposeClassifier.decay == 0.85)
        #expect(PurposeClassifier.margin == 1.5)
        #expect(PurposeClassifier.minEvents == 2)
    }

    // MARK: Prompts

    @Test("the first clear prompt decides at once, before any tool call", arguments: PurposeSignalsTests.prompts)
    func firstPromptDecides(_ item: (text: String, purpose: Purpose)) {
        var classifier = PurposeClassifier(agent: .claudeCode)
        #expect(classifier.ingest(Self.prompt(item.text)) == item.purpose)
        #expect(classifier.current == item.purpose)
        #expect(classifier.eventsSinceChange == 0)
    }

    @Test("a prompt without a keyword does not decide")
    func promptWithoutKeyword() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        #expect(classifier.ingest(Self.prompt("please continue")) == nil)
        #expect(classifier.current == .code)
    }

    @Test("after the first decision a change waits for minEvents")
    func laterChangeWaits() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        #expect(classifier.ingest(Self.prompt("write tests")) == .test)
        // Review leads by 3.0 - 2.55 = 0.45 only; two more review signals build a real lead.
        classifier.ingest(launchCommand: ["x", "review"])
        classifier.ingest(launchCommand: ["x", "review"])  // review 6.0 vs test 3.0, events still 0
        #expect(classifier.current == .test)
        #expect(classifier.ingest(Self.neutralTool) == nil)  // 1 event
        #expect(classifier.ingest(Self.neutralTool) == .review)  // 2 events
    }

    @Test("a restored non-default purpose counts as decided, a restored default does not")
    func resumedClassifier() {
        var restored = PurposeClassifier(agent: .claudeCode, purpose: .research)
        restored.ingest(launchCommand: ["x", "review"])
        #expect(restored.current == .research)  // lead 3.0, but a later change waits
        #expect(restored.ingest(Self.neutralTool) == nil)
        #expect(restored.ingest(Self.neutralTool) == .review)

        var restoredDefault = PurposeClassifier(agent: .claudeCode, purpose: .code)
        #expect(restoredDefault.ingest(launchCommand: ["x", "review"]) == .review)

        var fresh = PurposeClassifier(agent: .claudeCode)
        #expect(fresh.ingest(launchCommand: ["x", "review"]) == .review)
    }

    @Test("events without signal are ignored")
    func ignoredEvents() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        let ignored: [AgentEvent] = [
            .turnCompleted, .toolDidRun(name: "Edit", ok: true), .compacting, .awaitingInput(message: nil),
            .notification(title: nil, body: "write tests"), .sessionEnded(reason: "write tests"),
        ]
        for event in ignored { #expect(classifier.ingest(event) == nil) }
        #expect(classifier.scores.isEmpty && classifier.eventsSinceChange == 0)
    }

    @Test("equal scores resolve by declaration order, not by dictionary order")
    func deterministicTies() {
        for _ in 0..<20 {
            var classifier = PurposeClassifier(agent: .claudeCode)
            #expect(classifier.ingest(Self.prompt("test and review")) == .review)
        }
    }

    // MARK: Tool sequences

    @Test("read-only exploration becomes research")
    func readOnlySequence() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        let changed = Self.changes(&classifier, [Self.tool("Read"), Self.tool("Grep"), Self.tool("Glob")])
        #expect(changed == [.research])
        #expect(classifier.scores[.research] == 3.0)
    }

    @Test("only the first five tool calls count as read-only, and a write cancels them")
    func readOnlyWindow() {
        var late = PurposeClassifier(agent: .claudeCode)
        for _ in 0..<8 { late.ingest(Self.tool("Read")) }
        #expect(late.scores[.research] == 5.0)

        var wrote = PurposeClassifier(agent: .claudeCode)
        wrote.ingest(Self.tool("Edit", ext: "swift"))
        wrote.ingest(Self.tool("Read"))
        #expect(wrote.scores[.research] == nil)
        #expect(wrote.current == .code)
    }

    @Test(
        "running tests twice turns a code session into test",
        arguments: ["pytest -q", "go test ./...", "npx vitest run"])
    func testRunner(_ command: String) {
        var classifier = PurposeClassifier(agent: .codex)
        let changed = Self.changes(
            &classifier, [Self.tool("Bash", command: command), Self.tool("Bash", command: command)])
        #expect(changed == [.test])
    }

    @Test("reviewing a diff becomes review, kubectl becomes deploy")
    func reviewAndDeploy() {
        var review = PurposeClassifier(agent: .claudeCode)
        #expect(
            Self.changes(&review, [Self.tool("Bash", command: "gh pr diff 7"), Self.tool("Bash", command: "git diff")])
                == [.review])
        var deploy = PurposeClassifier(agent: .claudeCode)
        #expect(
            Self.changes(
                &deploy, [Self.tool("Bash", command: "kubectl get pods"), Self.tool("Bash", command: "helm list")]) == [
                    .deploy
                ])
    }

    @Test("editing source files keeps the session on code")
    func editsStayCode() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        let changed = Self.changes(&classifier, (0..<6).map { _ in Self.tool("Edit", ext: "swift") })
        #expect(changed.isEmpty)
        #expect(classifier.current == .code)
    }

    @Test("writing markdown files is docs once the evidence is clear")
    func markdownWrites() {
        var classifier = PurposeClassifier(agent: .geminiCLI)
        let changed = Self.changes(&classifier, (0..<3).map { _ in Self.tool("write_file", ext: "md") })
        #expect(changed == [.docs])
    }

    // MARK: Launch command and branch

    @Test("launch command words count, executable and flags do not")
    func launchCommand() {
        var plain = PurposeClassifier(agent: .claudeCode)
        plain.ingest(launchCommand: ["claude", "--model", "opus"])
        #expect(plain.scores.isEmpty)

        var withPrompt = PurposeClassifier(agent: .codex)
        // A clear request in the launch command decides at once (first decision is exempt from minEvents).
        #expect(withPrompt.ingest(launchCommand: ["codex", "-m", "gpt", "write tests for the parser"]) == .test)
        #expect(withPrompt.scores[.test] == 3.0)
        #expect(withPrompt.eventsSinceChange == 0)
    }

    @Test("a branch prefix adds 1.0 but is too weak to change the icon alone")
    func branchPrefix() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        #expect(classifier.ingest(gitBranch: "fix/login") == nil)
        for _ in 0..<5 { #expect(classifier.ingest(Self.neutralTool) == nil) }
        #expect(classifier.scores[.debug] == 1.0)
        #expect(classifier.current == .code)
    }

    @Test("a branch prefix adds to a matching prompt, decayed with it")
    func branchPlusPrompt() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        classifier.ingest(gitBranch: "fix/x")
        #expect(classifier.ingest(Self.prompt("look at this stack trace")) == .debug)
        #expect(abs((classifier.scores[.debug] ?? 0) - 3.85) < 1e-9)
    }

    // MARK: Decay and hysteresis

    @Test("every new prompt decays the scores by 0.85, tool calls do not")
    func decay() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        classifier.ingest(Self.prompt("write tests"))
        #expect(classifier.scores[.test] == 3.0)
        classifier.ingest(Self.neutralTool)
        #expect(classifier.scores[.test] == 3.0)
        classifier.ingest(Self.prompt("hello there"))
        #expect(abs((classifier.scores[.test] ?? 0) - 2.55) < 1e-9)
        classifier.ingest(Self.prompt("and again"))
        #expect(abs((classifier.scores[.test] ?? 0) - 2.1675) < 1e-9)
    }

    @Test("a challenger needs a lead of 1.5 over the current class")
    func margin() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        classifier.ingest(Self.prompt("write tests"))
        classifier.ingest(Self.neutralTool)
        #expect(classifier.current == .test)  // test 3.0
        // review 2.0 < 3.0: behind. review 4.0: ahead by 1.0 < 1.5, no change however many events pass.
        classifier.ingest(Self.tool("Bash", command: "git diff"))
        classifier.ingest(Self.tool("Bash", command: "git diff"))
        for _ in 0..<10 { #expect(classifier.ingest(Self.neutralTool) == nil) }
        #expect(classifier.current == .test)
        // review 6.0: ahead by 3.0, the icon changes.
        #expect(classifier.ingest(Self.tool("Bash", command: "git diff")) == .review)
    }

    @Test("the first decision is exempt from minEvents but not from the margin")
    func firstDecisionStillNeedsMargin() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        classifier.ingest(gitBranch: "fix/x")  // 1.0 < margin 1.5
        #expect(classifier.current == .code)
        #expect(classifier.ingest(launchCommand: ["codex", "review the diff"]) == .review)  // at once, 0 events
        #expect(classifier.eventsSinceChange == 0)
    }

    @Test("after a change the counter restarts, so the next change waits for two more events")
    func counterRestarts() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        #expect(classifier.ingest(launchCommand: ["codex", "review the diff"]) == .review)
        // Deploy reaches 6.0 against review's 3.0 through non-event signals; only the event count holds it back.
        classifier.ingest(launchCommand: ["x", "deploy"])
        #expect(classifier.ingest(launchCommand: ["x", "deploy"]) == nil)
        #expect(classifier.ingest(Self.neutralTool) == nil)
        #expect(classifier.ingest(Self.neutralTool) == .deploy)
    }

    @Test("one contrary prompt does not flip an established class")
    func singleContraryPrompt() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        let events: [AgentEvent] = [
            Self.prompt("write tests"), Self.neutralTool, Self.prompt("more tests please"), Self.neutralTool,
            Self.prompt("add tests"), Self.neutralTool,
        ]
        _ = Self.changes(&classifier, events)
        #expect(classifier.current == .test)
        _ = Self.changes(&classifier, [Self.prompt("review the diff"), Self.neutralTool, Self.neutralTool])
        #expect(classifier.current == .test)
    }

    /// Feeds `rounds` alternating prompts of two classes, each followed by a tool call, and returns the
    /// 1-based event indexes at which the icon changed.
    private static func alternate(rounds: Int) -> (changes: [Int], events: Int) {
        var classifier = PurposeClassifier(agent: .claudeCode)
        var eventIndex = 0
        var changeIndexes: [Int] = []
        for round in 0..<rounds {
            let text = round.isMultiple(of: 2) ? "write tests" : "review this PR"
            for event in [prompt(text), neutralTool] {
                eventIndex += 1
                if classifier.ingest(event) != nil { changeIndexes.append(eventIndex) }
            }
        }
        return (changeIndexes, eventIndex)
    }

    @Test("alternating two classes settles once and does not flip for the first 14 prompts")
    func alternatingClassesDoNotFlip() {
        // Test and review prompts alternate with equal weight. The icon settles on one class and stays,
        // because the decayed scores stay within the 1.5 margin of each other.
        let result = Self.alternate(rounds: 14)
        #expect(result.changes.count == 1)
    }

    @Test("however long the alternation, two changes are never closer than minEvents")
    func alternatingClassesAreRateLimited() {
        // With decay 0.85 and weight 3.0 the steady-state lead of the newest prompt is 1.62, just above the
        // margin of 1.5, so a very long strict alternation can still flip; the event counter rate-limits it.
        let result = Self.alternate(rounds: 40)
        let gaps = zip(result.changes, result.changes.dropFirst()).map { $1 - $0 }
        #expect(gaps.allSatisfy { $0 >= PurposeClassifier.minEvents })
    }

    @Test("two close classes alternate without the icon flipping")
    func closeClassesDoNotFlicker() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        // Branch signals of 1.0 for debug and test alternate: their scores never differ by the margin of 1.5,
        // so after the first settle the icon stays put.
        var changed: [Purpose] = []
        for _ in 0..<20 {
            changed += [classifier.ingest(gitBranch: "fix/a"), classifier.ingest(Self.neutralTool)].compactMap { $0 }
            changed += [classifier.ingest(gitBranch: "test/b"), classifier.ingest(Self.neutralTool)].compactMap { $0 }
        }
        #expect(changed.count == 1)
    }

    // MARK: Manual override

    @Test("a manual choice stops all automatic changes and keeps the scores")
    func manualOverride() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        classifier.ingest(Self.prompt("write tests"))
        classifier.ingest(Self.neutralTool)
        classifier.choose(.docs)
        #expect(classifier.source == .manual && classifier.current == .docs)
        let before = classifier.scores
        let changed = Self.changes(
            &classifier, [Self.prompt("review this PR"), Self.neutralTool, Self.neutralTool, Self.neutralTool])
        #expect(changed.isEmpty)
        #expect(classifier.current == .docs && classifier.source == .manual)
        #expect(classifier.scores == before)
    }

    @Test("returning to automatic re-evaluates the kept scores at once")
    func returnToAutomatic() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        classifier.ingest(Self.prompt("write tests"))
        classifier.ingest(Self.neutralTool)
        classifier.choose(.docs)
        #expect(classifier.returnToAutomatic() == .test)
        #expect(classifier.source == .automatic && classifier.current == .test)
        #expect(classifier.scores[.test] == 3.0)
    }

    @Test("returning to automatic without evidence falls back to the initial purpose")
    func returnToAutomaticWithoutScores() {
        var agent = PurposeClassifier(agent: .claudeCode)
        agent.choose(.deploy)
        #expect(agent.returnToAutomatic() == .code)
        var shell = PurposeClassifier(agent: .none)
        shell.choose(.test)
        #expect(shell.returnToAutomatic() == .shell)
        #expect(shell.returnToAutomatic() == nil)
    }

    @Test("a restored manual choice is respected")
    func restoredManual() {
        var classifier = PurposeClassifier(agent: .claudeCode, purpose: .research, source: .manual)
        #expect(classifier.ingest(Self.prompt("deploy to staging")) == nil)
        #expect(classifier.current == .research)
    }

    // MARK: Plain shell and agent changes

    @Test("a plain shell is never reclassified", arguments: PurposeSignalsTests.prompts.map(\.text))
    func plainShell(_ text: String) {
        var shell = PurposeClassifier(agent: .none)
        #expect(Self.changes(&shell, [Self.prompt(text), Self.neutralTool, Self.neutralTool]).isEmpty)
        #expect(shell.current == .shell && shell.scores.isEmpty)
    }

    @Test("starting an agent in a plain shell moves to code; leaving it moves back to shell")
    func agentChanged() {
        var classifier = PurposeClassifier(agent: .none)
        #expect(classifier.agentChanged(to: .claudeCode) == .code)
        #expect(classifier.agentChanged(to: .claudeCode) == nil)
        #expect(classifier.agentChanged(to: .none) == .shell)
        var manual = PurposeClassifier(agent: .none)
        manual.choose(.test)
        #expect(manual.agentChanged(to: .codex) == nil)
        #expect(manual.current == .test)
    }

    // MARK: Privacy

    @Test("the classifier holds scores and counters only, never text")
    func holdsNoText() {
        var classifier = PurposeClassifier(agent: .claudeCode)
        classifier.ingest(Self.prompt("my secret prompt sk-ABCDEF write tests"))
        classifier.ingest(Self.tool("Bash", command: "pytest secret-arg"))
        func containsText(_ value: Any) -> Bool {
            if value is String || value is [String] { return true }
            return Mirror(reflecting: value).children.contains { containsText($0.value) }
        }
        #expect(!containsText(classifier))
    }
}
