import AppKit
import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

// Regression tests of the third adversarial review of the rules screen (F7-UI-03, ADR-0036 "üçüncü saldırı
// incelemesi"): each one was a demonstration of a finding and now asserts the repaired behaviour.

@Suite("Rules screen regressions: lines, additions and approval", .timeLimit(.minutes(1)))
@MainActor
struct RulesScreenRegressionTests: RulesScreenHarness {
    let window = AutopilotFixture()
    let screen: AutopilotRulesScreenModel
    let group: GroupID

    init() {
        screen = AutopilotRulesScreenModel(app: window.model)
        group = window.group
    }

    private func store(_ commands: [ApprovedCommand]) {
        app.workspace.setAutopilotRules(
            AutopilotGroupRules(ruleSet: .safeDevelopment, commands: commands), for: group)
    }

    // MARK: Canonically equivalent lines

    @Test("a line canonically equivalent to a listed one cannot be added")
    func equivalentLineRefused() async throws {
        _ = try await project()
        let first = ApprovedCommand(text: "sh caf\u{00E9}.sh")
        store([first])
        await open()
        #expect(AutopilotRulesEditing.commandIssue("sh cafe\u{0301}.sh", existing: [first]) == .duplicate)
        screen.commandDraft = "sh cafe\u{0301}.sh"
        #expect(await screen.addCommand() == false)
        #expect(screen.commandRefusal == .line(.duplicate))
        #expect(rules.commands == [first])
    }

    @Test("stored lines that are equivalent anyway are told apart by their scalars: no action reaches the other")
    func storedEquivalentLines() async throws {
        _ = try await project()
        let digest = old("a")
        let first = ApprovedCommand(text: "sh caf\u{00E9}.sh", scriptDigests: ["caf\u{00E9}.sh": digest])
        let second = ApprovedCommand(text: "sh cafe\u{0301}.sh")
        window.disk.setDigest(digest, for: "\(root)/api/caf\u{00E9}.sh")
        store([first, second])
        await open()

        // Each row shows its own files: the first is as approved, the second has none recorded.
        #expect(
            screen.filesState(of: first) == .files([.init(path: "caf\u{00E9}.sh", approved: digest, state: .unchanged)])
        )
        let own = try #require(
            AutopilotRulesEditing.fileStates(
                of: second, sessionDirectory: "\(root)/api", fileSystem: window.disk.fileSystem))
        #expect(screen.filesState(of: second) == .files(own))
        #expect(screen.canReapprove(second))
        #expect(!screen.canReapprove(first))

        screen.setSandboxEscape(true, for: second.text)
        #expect(rules.commands.map(\.allowsSandboxEscape) == [false, true])

        screen.removeCommand(second.text)
        #expect(
            rules.commands == [
                {
                    var kept = first
                    kept.allowsSandboxEscape = false
                    return kept
                }()
            ])
    }

    // MARK: What a line is stored as

    @Test("a padded line without quotes is stored and shown collapsed")
    func collapsedLine() async throws {
        _ = try await project()
        await open()
        screen.commandDraft = "  sh   scripts/test.sh  "
        #expect(await screen.addCommand())
        let command = try #require(rules.commands.first)
        #expect(command.text == "sh scripts/test.sh")
        #expect(command.scriptDigests.keys.sorted() == ["scripts/test.sh"])
    }

    @Test("a line with quotes cannot hold two blanks in a row or a tab; an expansion or a cd is refused")
    func newIssues() async throws {
        _ = try await project()
        await open()
        let cases: [(String, AutopilotRulesEditing.CommandIssue)] = [
            ("echo 'a  b'", .repeatedBlank), ("echo \"a\tb\"", .repeatedBlank), ("echo $HOME", .shellExpansion),
            ("sh scripts/*.sh", .shellExpansion), ("cd scripts && sh test.sh", .shellExpansion),
            ("echo `date`", .shellExpansion),
        ]
        for (text, issue) in cases {
            screen.commandDraft = text
            #expect(await screen.addCommand() == false, "\(text)")
            #expect(screen.commandRefusal == .line(issue), "\(text)")
            #expect(Strings.text(issue.messageKey) != issue.messageKey)
        }
        #expect(rules.commands.isEmpty)
    }

    @Test("a word that cannot be resolved to a path refuses the line and is named")
    func unresolvableWord() async throws {
        _ = try await project()
        window.disk.setUnresolvable("\(root)/api/scripts/test.sh")
        await open()
        screen.commandDraft = "sh scripts/test.sh"
        #expect(await screen.addCommand() == false)
        guard case .unusableFiles(let words)? = screen.commandRefusal else {
            Issue.record("expected a refusal naming the word, got \(String(describing: screen.commandRefusal))")
            return
        }
        #expect(words.contains("scripts/test.sh"))
        #expect(screen.commandRefusal?.message.contains("scripts/test.sh") == true)
        #expect(rules.commands.isEmpty)
    }

    // MARK: Approving the new content

    private func listed(approved: String = "0") -> ApprovedCommand {
        ApprovedCommand(text: "sh scripts/test.sh", scriptDigests: ["scripts/test.sh": old(Character(approved))])
    }

    @Test("approving what is still on disk records it, off the main thread")
    func approveFresh() async throws {
        _ = try await project()
        let path = "\(root)/api/scripts/test.sh"
        window.disk.setDigest(old("1"), for: path)
        store([listed()])
        await open()
        let command = try #require(rules.commands.first)

        #expect(await screen.reapprove(command.text))
        #expect(rules.commands.first?.scriptDigests == ["scripts/test.sh": old("1")])
        #expect(!screen.hasStaleNotice(command))
        #expect(!screen.isApproving(command))
        #expect(window.disk.counts.onMain == 0)
    }

    @Test("bait and switch: the screen showed the evil content, the disk was put back, the click records nothing")
    func baitAndSwitch() async throws {
        _ = try await project()
        let path = "\(root)/api/scripts/test.sh"
        window.disk.setDigest(old("e"), for: path)  // the evil content
        store([listed(approved: "0")])
        await open()
        let command = try #require(rules.commands.first)
        #expect(files(of: command.text)?.map(\.state) == [.changed(current: old("e"))])
        #expect(AutopilotCommandRow.shortDigest(of: try #require(files(of: command.text)?.first)) != nil)

        window.disk.setDigest(old("0"), for: path)  // the agent restores the approved content
        #expect(await screen.reapprove(command.text) == false)

        #expect(rules.commands.first?.scriptDigests == ["scripts/test.sh": old("0")], "the evil digest is not recorded")
        #expect(screen.hasStaleNotice(command))
        #expect(await eventually { files(of: command.text)?.map(\.state) == [.unchanged] })
    }

    @Test("the refresh button reads the disk again and forgets the notice")
    func refreshByUser() async throws {
        _ = try await project()
        let path = "\(root)/api/scripts/test.sh"
        window.disk.setDigest(old("1"), for: path)
        store([listed()])
        await open()
        let command = try #require(rules.commands.first)
        window.disk.setDigest(old("2"), for: path)
        #expect(await screen.reapprove(command.text) == false)
        #expect(screen.hasStaleNotice(command))

        window.disk.setDigest(old("3"), for: path)
        await screen.refreshByUser().value
        #expect(!screen.hasStaleNotice(command))
        #expect(files(of: command.text)?.map(\.state) == [.changed(current: old("3"))])
    }

    @Test("rules or directory that change while the files are read again: nothing is written")
    func changedDuringReread() async throws {
        _ = try await project()
        _ = try await window.agent("web")
        let path = "\(root)/api/scripts/test.sh"
        window.disk.setDigest(old("1"), for: path)
        store([listed()])
        await open()
        await screen.selectDirectory(URL(fileURLWithPath: "\(root)/api")).value
        let command = try #require(rules.commands.first)

        // The rules change.
        window.disk.hold()
        let first = Task { await screen.reapprove(command.text) }
        #expect(await eventually { window.disk.isBlocked })
        #expect(screen.isApproving(command))
        store([listed(), ApprovedCommand(text: "make test")])
        window.disk.release()
        #expect(await first.value == false)
        #expect(rules.commands.first?.scriptDigests == ["scripts/test.sh": old("0")])

        // The directory changes.
        #expect(await eventually { files(of: command.text) != nil })
        window.disk.hold()
        let second = Task { await screen.reapprove(command.text) }
        #expect(await eventually { window.disk.isBlocked })
        screen.selectDirectory(URL(fileURLWithPath: "\(root)/web"))
        window.disk.release()
        #expect(await second.value == false)
        #expect(rules.commands.first?.scriptDigests == ["scripts/test.sh": old("0")])
    }
}

@Suite("Rules screen: the budget of the group", .timeLimit(.minutes(1)))
@MainActor
struct RulesScreenBudgetTests: RulesScreenHarness {
    let window = AutopilotFixture()
    let screen: AutopilotRulesScreenModel
    let group: GroupID

    init() {
        screen = AutopilotRulesScreenModel(app: window.model)
        group = window.group
    }

    @Test("the fields show the stored budget; a valid number is stored through the workspace at once")
    func validValues() async throws {
        _ = try await project()
        await open()
        #expect(screen.budgetTurnsDraft == "30" && screen.budgetMinutesDraft == "60", "the defaults")

        screen.budgetTurnsDraft = "12"
        screen.budgetMinutesDraft = " 0 "
        #expect(rules.budget == AutopilotBudget(automaticTurns: 12, minutes: 0))
        #expect(!screen.turnsBudgetIsInvalid && !screen.minutesBudgetIsInvalid)
        screen.budgetTurnsDraft = "1000"
        screen.budgetMinutesDraft = "1440"
        #expect(rules.budget == AutopilotBudget(automaticTurns: 1000, minutes: 1440))

        // Opening again shows what is stored, and writes nothing by doing so.
        let before = rules
        await open()
        #expect(screen.budgetTurnsDraft == "1000" && screen.budgetMinutesDraft == "1440")
        #expect(rules == before)
    }

    @Test("anything that is not a whole number in range is flagged and stores nothing")
    func invalidValues() async throws {
        _ = try await project()
        await open()
        let stored = rules.budget
        for text in ["", "abc", "-1", "1.5", "1,5", "1001", "99999999999999999999", "１２", "+3", "1e2"] {
            screen.budgetTurnsDraft = text
            #expect(screen.turnsBudgetIsInvalid, "\"\(text)\" turns")
            #expect(rules.budget == stored)
        }
        for text in ["", "x", "1441", "-5", "2.5"] {
            screen.budgetMinutesDraft = text
            #expect(screen.minutesBudgetIsInvalid, "\"\(text)\" minutes")
            #expect(rules.budget == stored)
        }
        screen.budgetTurnsDraft = "5"
        #expect(!screen.turnsBudgetIsInvalid)
        #expect(rules.budget.automaticTurns == 5)
        #expect(rules.budget.minutes == stored.minutes)
        for key in [
            "autopilot.rules.budget", "autopilot.rules.budget.turns", "autopilot.rules.budget.minutes",
            "autopilot.rules.budget.note", "autopilot.rules.budget.issue.turns",
            "autopilot.rules.budget.issue.minutes",
        ] {
            for language in ["tr", "en"] { #expect(Strings.text(key, language: language) != key) }
        }
    }

    @Test("a budget edit keeps the rest of the rules")
    func keepsRules() async throws {
        _ = try await project()
        app.workspace.setAutopilotRules(
            AutopilotGroupRules(
                ruleSet: .safeDevelopment, commands: [ApprovedCommand(text: "make test")],
                extraProtectedPaths: ["x"]), for: group)
        await open()
        screen.budgetTurnsDraft = "7"
        #expect(rules.ruleSet == .safeDevelopment)
        #expect(rules.commands.map(\.text) == ["make test"])
        #expect(rules.extraProtectedPaths == ["x"])
        #expect(rules.budget.automaticTurns == 7)
    }
}

@Suite("Rules screen regressions: the project of a tab opened through the control API", .timeLimit(.minutes(1)))
@MainActor
struct RulesScreenControlProjectTests {
    private let root: URL
    private let project: URL
    private let outside: URL

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-redteam3-ui-\(UUID().uuidString)")
        project = root.appendingPathComponent("api")
        outside = root.appendingPathComponent("outside")
        let inner = project.appendingPathComponent("sub")
        for directory in [project, outside, inner] {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        try Data("private\n".utf8).write(to: outside.appendingPathComponent("notes.txt"))
        // What an agent can do inside its own project: a link that leaves it, and one that stays.
        try FileManager.default.createSymbolicLink(
            atPath: project.appendingPathComponent("link").path, withDestinationPath: "../outside")
        try FileManager.default.createSymbolicLink(
            atPath: project.appendingPathComponent("inlink").path, withDestinationPath: "sub")
    }

    private let account = AccountProfile(
        id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal", provider: .anthropic,
        agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/Work"))

    private func newTab(asking directory: String, fileSystem: PolicyFileSystem?) async throws
        -> (model: AppModel, group: GroupID, tab: SessionRuntime)
    {
        let fixture = StoreFixture()
        let model = fixture.model
        model.policyFileSystem = fileSystem
        model.accounts.save(account)
        let group = model.workspace.createGroup(name: "g")
        let caller = try await model.sessions.openAgent(profile: account, model: nil, in: group, cwd: project)
        let outcome = await model.perform(
            .newTab(NewTabRequest(profile: "Work", workingDirectory: directory)), from: caller)
        guard case .done(let values) = outcome, case .text(let raw)? = values["session"],
            let uuid = UUID(uuidString: raw), let tab = model.sessions.sessions[SessionID(raw: uuid)]
        else {
            Issue.record("\(outcome)")
            throw CancellationError()
        }
        return (model, group, tab)
    }

    @Test("`kovan new --cwd <project>/link` opens a project-less tab when the link leaves the project")
    func linkedDirectory() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fileSystem = LocalPolicyFileSystem.make(homeDirectory: "/Users/nobody")
        let asked = project.appendingPathComponent("link").path
        let (model, group, tab) = try await newTab(asking: asked, fileSystem: fileSystem)

        #expect(tab.launchDirectory == nil, "no project")
        #expect(tab.meta.hasNoProject)
        #expect(tab.meta.workingDirectory.path == asked, "it still opens where it was asked to")
        #expect(tab.meta.groupID == group)

        // A read in that tab asks; the rules screen does not offer its directory as a project.
        model.workspace.setAutopilotRules(AutopilotGroupRules(ruleSet: .read), for: group)
        let real = try #require(outside.resourceValues(forKeys: [.canonicalPathKey]).canonicalPath)
        let read = ApprovalRequest(
            id: "r1", toolName: "Read", command: "Read notes.txt",
            call: ToolCall(kind: .read, paths: [real + "/notes.txt"], workingDirectory: real))
        model.sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: tab.id)
        model.sessions.apply(.approvalRequested(read), from: .claudeCode, to: tab.id)
        #expect(await model.autopilotVerdict(for: tab.id)?.verdict == .ask(.outsideProject))
        let screen = AutopilotRulesScreenModel(app: model)
        await screen.present(group: group).value
        #expect(!screen.directories.map(\.path).contains(asked))
        #expect(!screen.directories.map(\.standardizedFileURL.path).contains(real))
    }

    @Test("a link that leads to another directory inside the project keeps the project")
    func linkInside() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let fileSystem = LocalPolicyFileSystem.make(homeDirectory: "/Users/nobody")
        let asked = project.appendingPathComponent("inlink").path
        let (_, _, tab) = try await newTab(asking: asked, fileSystem: fileSystem)
        #expect(tab.launchDirectory?.path == asked)
        #expect(!tab.meta.hasNoProject)
    }

    @Test("without a file system, or when a path cannot be resolved, the tab has no project")
    func noFileSystem() async throws {
        defer { try? FileManager.default.removeItem(at: root) }
        let asked = project.appendingPathComponent("sub").path
        let (_, _, withoutSystem) = try await newTab(asking: asked, fileSystem: nil)
        #expect(withoutSystem.launchDirectory == nil)
        #expect(withoutSystem.meta.workingDirectory.path == asked)

        let broken = PolicyFileSystem(
            canonicalPath: { _ in "" }, digest: { _ in nil }, homeDirectory: "/Users/nobody", isDirectory: { _ in nil })
        let (_, _, unresolved) = try await newTab(asking: asked, fileSystem: broken)
        #expect(unresolved.launchDirectory == nil)
    }
}
