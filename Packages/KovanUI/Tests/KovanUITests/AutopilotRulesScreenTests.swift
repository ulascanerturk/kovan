import AppKit
import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// What the suites of the autopilot's rules screen share: a window with a fake disk, the screen model and a few
/// helpers to open it and to read what it shows.
@MainActor
protocol RulesScreenHarness {
    var window: AutopilotFixture { get }
    var screen: AutopilotRulesScreenModel { get }
    var group: GroupID { get }
}

extension RulesScreenHarness {
    var app: AppModel { window.model }
    var root: String { "/tmp/kovan-tests/autopilot" }
    var rules: AutopilotGroupRules { app.workspace.group(group)?.autopilotRules ?? .default }

    /// Opens the screen for the group and waits for the first answers of the disk.
    func open() async {
        await screen.present(group: group).value
    }

    /// A project with an agent tab and a script whose digest is known.
    func project(_ name: String = "api") async throws -> SessionID {
        let id = try await window.agent(name)
        window.disk.setDigest("sha256:" + String(repeating: "a", count: 64), for: "\(root)/\(name)/scripts/test.sh")
        return id
    }

    /// The file states the screen shows for a listed line, or nil while they are not known.
    func files(of text: String) -> [AutopilotRulesEditing.FileStatus]? {
        guard let command = rules.commands.first(where: { $0.text == text }),
            case .files(let files) = screen.filesState(of: command)
        else { return nil }
        return files
    }

    /// A digest made of one repeated hex digit.
    func old(_ character: Character = "0") -> String { "sha256:" + String(repeating: character, count: 64) }
}

/// The autopilot's rules screen (F7-UI-03, ADR-0036 "kurallar ekranı"): which projects it offers and what it refuses or
/// records when a command line is added.
@Suite("Autopilot rules screen: directories and additions", .timeLimit(.minutes(1)))
@MainActor
struct AutopilotRulesScreenTests: RulesScreenHarness {
    let window = AutopilotFixture()
    let screen: AutopilotRulesScreenModel
    let group: GroupID

    init() {
        screen = AutopilotRulesScreenModel(app: window.model)
        group = window.group
    }

    // MARK: Directories

    @Test("the directories are the local agent projects of the group, once each; the tab in front is the default")
    func directories() async throws {
        let api = try await window.agent("api")
        let web = try await window.agent("web")
        _ = try await window.agent("api")
        _ = try await window.sessions.openShell(in: group, cwd: URL(fileURLWithPath: "\(root)/shell"))
        let far = try await window.agent("far")
        app.sessions.sessions[far]?.meta.remoteHostID = RemoteHostID()
        let none = try await window.agent("none")
        app.sessions.sessions[none]?.meta.launchDirectory = nil
        app.sessions.sessions[none]?.meta.hasNoProject = true

        app.sessions.focus(web)
        await open()
        #expect(screen.directories.map(\.path) == ["\(root)/api", "\(root)/web"])
        #expect(screen.selectedDirectory?.path == "\(root)/web", "the tab in front")

        app.sessions.focus(api)
        await open()
        #expect(screen.selectedDirectory?.path == "\(root)/api")

        await screen.selectDirectory(URL(fileURLWithPath: "\(root)/web")).value
        #expect(screen.selectedDirectory?.path == "\(root)/web", "the choice holds")
        app.sessions.focus(api)
        #expect(screen.selectedDirectory?.path == "\(root)/web", "…and is not the tab's")
    }

    @Test("a tab that is not an agent tab in front gives way to the first directory; none at all gives nil")
    func defaultFallsBack() async throws {
        await open()
        #expect(screen.directories.isEmpty)
        #expect(screen.selectedDirectory == nil)

        _ = try await window.agent("api")
        _ = try await window.agent("web")
        let shell = try await window.sessions.openShell(in: group, cwd: URL(fileURLWithPath: "\(root)/shell"))
        app.sessions.focus(shell)
        await open()
        #expect(screen.selectedDirectory?.path == "\(root)/api")
    }

    @Test("a chosen directory that is no longer offered falls back")
    func chosenGoesAway() async throws {
        _ = try await window.agent("api")
        let web = try await window.agent("web")
        await open()
        await screen.selectDirectory(URL(fileURLWithPath: "\(root)/api")).value
        app.sessions.sessions[web]?.meta.remoteHostID = RemoteHostID()
        app.sessions.sessions[try #require(app.sessions.sessions(in: group).first).id]?.meta.hasNoProject = true
        app.sessions.sessions[try #require(app.sessions.sessions(in: group).first).id]?.meta.launchDirectory = nil
        #expect(screen.selectedDirectory == nil)
    }

    // MARK: Adding a command

    @Test("every reason a line is refused, and the draft stays for the user to fix")
    func commandIssues() async throws {
        _ = try await project()
        await open()
        let cases: [(String, AutopilotRulesEditing.CommandIssue)] = [
            ("   ", .empty), (String(repeating: "a", count: 4097), .tooLong), ("make\ntest", .controlCharacter),
            ("make\u{200B}test", .invisibleCharacter),
        ]
        for (text, issue) in cases {
            screen.commandDraft = text
            #expect(await screen.addCommand() == false)
            #expect(screen.commandRefusal == .line(issue), "\(issue)")
            #expect(screen.commandDraft == text)
        }
        screen.commandDraft = "make test"
        #expect(await screen.addCommand())
        screen.commandDraft = "make   test"
        #expect(await screen.addCommand() == false)
        #expect(screen.commandRefusal == .line(.duplicate))
        #expect(rules.commands.map(\.text) == ["make test"])
        screen.commandDraft = "make lint"
        #expect(screen.commandRefusal == nil, "editing the draft clears the message")
    }

    @Test("without a project the line cannot be added, and the screen says so")
    func noProject() async {
        await open()
        screen.commandDraft = "make test"
        #expect(await screen.addCommand() == false)
        #expect(screen.commandRefusal == .noProject)
        #expect(rules.commands.isEmpty)
        #expect(Strings.format("autopilot.rules.refusal.noProject") != "autopilot.rules.refusal.noProject")
    }

    @Test("without a file system nothing can be added either")
    func noFileSystem() async throws {
        _ = try await project()
        app.policyFileSystem = nil
        await open()
        screen.commandDraft = "make test"
        #expect(await screen.addCommand() == false)
        #expect(screen.commandRefusal == .noProject)
        #expect(screen.filesState(of: ApprovedCommand(text: "x")) == .loading)
    }

    @Test("a file of the line that cannot be recorded refuses the line and names the word")
    func unusableFile() async throws {
        _ = try await project()
        window.disk.setUnreadable("\(root)/api/scripts/big.sh")
        await open()
        screen.commandDraft = "sh ./scripts/big.sh"
        #expect(await screen.addCommand() == false)
        #expect(screen.commandRefusal == .unusableFiles(["./scripts/big.sh"]))
        #expect(screen.commandRefusal?.message.contains("./scripts/big.sh") == true)
        #expect(rules.commands.isEmpty)
    }

    @Test("a project the evaluator cannot use is no project")
    func homeIsNoProject() async throws {
        _ = try await project()
        app.policyFileSystem = PolicyFileSystem(
            canonicalPath: { URL(fileURLWithPath: $0).standardized.path }, digest: { _ in nil },
            homeDirectory: "\(root)/api", isDirectory: { _ in false })
        await open()
        screen.commandDraft = "make test"
        #expect(await screen.addCommand() == false)
        #expect(screen.commandRefusal == .notAProject)
    }

    @Test("the evaluator is asked before the line is saved: what it would not approve is refused with its rule")
    func preflightRefuses() async throws {
        _ = try await project()
        // A script that changes between the moment its digest is read for the line and the evaluator's own look.
        let reads = DigestReads()
        app.policyFileSystem = PolicyFileSystem(
            canonicalPath: { URL(fileURLWithPath: $0).standardized.path },
            digest: { _ in reads.next() }, homeDirectory: window.disk.home,
            isDirectory: { $0.hasSuffix(".sh") ? false : nil })
        await open()
        screen.commandDraft = "sh scripts/test.sh"
        #expect(await screen.addCommand() == false)
        #expect(screen.commandRefusal == .preflight(.scriptChanged))
        let message = try #require(screen.commandRefusal?.message)
        #expect(
            message.contains(PolicyRule.scriptChanged.rawValue) && message.contains(PolicyRule.scriptChanged.reason))
        #expect(rules.commands.isEmpty)
        #expect(screen.commandDraft == "sh scripts/test.sh")
    }

    @Test("a line is added with the digest of every file it points at; the sandbox option starts off")
    func addRecordsDigests() async throws {
        _ = try await project()
        let other = "sha256:" + String(repeating: "c", count: 64)
        window.disk.setDigest(other, for: "\(root)/api/scripts/lint.sh")
        await open()
        screen.commandDraft = "  sh scripts/test.sh scripts/lint.sh  "

        #expect(await screen.addCommand())

        let command = try #require(rules.commands.first)
        #expect(command.text == "sh scripts/test.sh scripts/lint.sh", "trimmed, nothing else changed")
        #expect(
            command.scriptDigests == [
                "scripts/test.sh": "sha256:" + String(repeating: "a", count: 64), "scripts/lint.sh": other,
            ])
        #expect(command.allowsSandboxEscape == false)
        #expect(screen.commandDraft.isEmpty)
        #expect(screen.commandRefusal == nil)
        #expect(await eventually { files(of: command.text)?.map(\.state) == [.unchanged, .unchanged] })
    }

    @Test("two additions that race: the second sees the first one's line")
    func duplicateRace() async throws {
        _ = try await project()
        await open()
        window.disk.hold()
        screen.commandDraft = "make test"
        let adding = Task { await screen.addCommand() }
        #expect(await eventually { window.disk.isBlocked })
        #expect(screen.isAdding)
        // The same line lands in the list while the disk is being asked.
        app.workspace.setAutopilotRules(
            AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [ApprovedCommand(text: "make  test")]), for: group)
        window.disk.release()

        #expect(await adding.value == false)
        #expect(screen.commandRefusal == .line(.duplicate))
        #expect(rules.commands.map(\.text) == ["make  test"])
        #expect(rules.ruleSet == .safeDevelopment, "nothing else was rewritten")
        #expect(!screen.isAdding)
    }

    @Test("an answer that arrives after the directory changed is thrown away")
    func discardedAfterDirectoryChange() async throws {
        _ = try await project()
        _ = try await window.agent("web")
        await open()
        await screen.selectDirectory(URL(fileURLWithPath: "\(root)/api")).value
        window.disk.hold()
        screen.commandDraft = "make test"
        let adding = Task { await screen.addCommand() }
        #expect(await eventually { window.disk.isBlocked })

        screen.selectDirectory(URL(fileURLWithPath: "\(root)/web"))
        window.disk.release()

        #expect(await adding.value == false)
        #expect(rules.commands.isEmpty)
        #expect(screen.commandDraft == "make test", "the draft is kept")
    }

    @Test("an answer that arrives after the group went away is thrown away")
    func discardedAfterGroupRemoved() async throws {
        _ = try await project()
        await open()
        window.disk.hold()
        screen.commandDraft = "make test"
        let adding = Task { await screen.addCommand() }
        #expect(await eventually { window.disk.isBlocked })

        app.workspace.removeGroup(group)
        window.disk.release()

        #expect(await adding.value == false)
        #expect(app.workspace.group(group) == nil)
    }

    @Test("the disk is never asked on the main thread")
    func offMainActor() async throws {
        _ = try await project()
        await open()
        screen.commandDraft = "sh scripts/test.sh"
        #expect(await screen.addCommand())
        app.workspace.setAutopilotRules(
            AutopilotGroupRules(
                ruleSet: .safeDevelopment,
                commands: [ApprovedCommand(text: "sh scripts/gone.sh", scriptDigests: ["scripts/gone.sh": old("x")])]),
            for: group)
        screen.refresh()
        #expect(await eventually { files(of: "sh scripts/gone.sh")?.first?.state != nil })
        let counts = window.disk.counts
        #expect(counts.all > 0)
        #expect(counts.onMain == 0)
    }
}

/// A file whose content changes after the first time it is read.
private final class DigestReads: @unchecked Sendable {
    // Safe: guarded by `lock`.
    private let lock = NSLock()
    private var count = 0

    func next() -> String {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return "sha256:" + String(repeating: count == 1 ? "a" : "b", count: 64)
    }
}
