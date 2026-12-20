import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

/// The project of a session — what the autopilot's rules measure paths against — is the directory it was started
/// in. It is stored with the session and never follows what the terminal prints (OSC 7).
@Suite("Autopilot: the launch directory is the project", .timeLimit(.minutes(1)))
@MainActor
struct LaunchDirectoryTests {
    private let root: URL
    private let project: URL
    private let wandered = URL(fileURLWithPath: "/usr", isDirectory: true)

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-launch-\(UUID().uuidString)")
        project = root.appendingPathComponent("api")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
    }

    private let account = AccountProfile(
        id: AccountID(), displayName: "Work", badgeLetter: "W", colorToken: "teal", provider: .anthropic,
        agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/profiles/Work"))

    private func profile(_ fixture: StoreFixture) -> AccountProfile {
        fixture.model.accounts.save(account)
        return account
    }

    /// An agent tab started in `project`, whose terminal then says it went to `/usr`, and whose process ended.
    private func endedAgent(_ fixture: StoreFixture) async throws -> SessionID {
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await fixture.model.sessions.openAgent(
            profile: profile(fixture), model: nil, in: group, cwd: project)
        fixture.model.sessions.handle(.workingDirectory(wandered), for: id)
        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()
        return id
    }

    @Test("a new tab, a worktree launch and a restart set it; the terminal's directory signal does not move it")
    func setAndStays() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let id = try await endedAgent(fixture)
        let runtime = try #require(sessions.sessions[id])

        #expect(runtime.meta.workingDirectory == wandered, "the visible directory follows the terminal as before")
        #expect(runtime.launchDirectory == project, "the project does not, and outlives the process")
        #expect(runtime.meta.launchDirectory == project, "and it is the stored one")

        let plan = WorktreePlan(
            repository: project, name: "feature", directory: root.appendingPathComponent("feature"),
            branchExists: false, runsSetup: false)
        let worktree = try await sessions.openAgent(
            profile: profile(fixture), model: nil, in: runtime.meta.groupID, cwd: project, worktree: plan)
        #expect(sessions.sessions[worktree]?.launchDirectory == plan.directory, "the worktree, not the repository")
    }

    @Test("an agent tab starts again in its project, not where the terminal wandered to")
    func agentRestart() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let id = try await endedAgent(fixture)

        try await sessions.restart(id, resume: false)

        #expect(fixture.agents.requests.last?.workingDirectory == project)
        #expect(sessions.sessions[id]?.launchDirectory == project)
        #expect(sessions.sessions[id]?.meta.workingDirectory == project)

        // Resuming the CLI's own conversation is the same start.
        fixture.host.exit(1, .exited(code: 0))
        await fixture.settle()
        sessions.handle(.workingDirectory(wandered), for: id)
        sessions.sessions[id]?.meta.agentSessionID = "a-1"
        try await sessions.restart(id, resume: true)
        #expect(fixture.agents.requests.last?.workingDirectory == project)
        #expect(fixture.agents.requests.last?.resume == "a-1")
    }

    @Test("a project that is gone leaves the session without one: every approval asks")
    func projectGone() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let id = try await endedAgent(fixture)
        try FileManager.default.removeItem(at: project)

        try await sessions.restart(id, resume: false)

        let runtime = try #require(sessions.sessions[id])
        #expect(runtime.launchDirectory == nil)
        #expect(runtime.meta.launchDirectory == project, "what was stored is kept")
        #expect(fixture.agents.requests.last?.workingDirectory == wandered, "it starts where today's rule says")
        #expect(runtime.newTabDirectory == wandered)
    }

    @Test("a plain shell starts where it did before, and its project is where it was actually started")
    func shellRestart() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openShell(in: group, cwd: project)
        sessions.handle(.workingDirectory(wandered), for: id)
        #expect(sessions.sessions[id]?.launchDirectory == project)
        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()

        try await sessions.restart(id, resume: false)

        #expect(fixture.host.specs.last?.workingDirectory == wandered, "the user's own cd is kept")
        #expect(sessions.sessions[id]?.launchDirectory == wandered)
    }

    @Test("a session stored without a launch directory gets it at its first start; one that has it keeps it")
    func legacySession() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let id = try await sessions.openAgent(profile: profile(fixture), model: nil, in: group, cwd: project)
        let runtime = try #require(sessions.sessions[id])
        runtime.meta.launchDirectory = nil  // what an older database leaves
        #expect(runtime.launchDirectory == nil && !runtime.meta.hasNoProject)
        fixture.host.exit(0, .exited(code: 0))
        await fixture.settle()

        try await sessions.restart(id, resume: false)
        #expect(runtime.launchDirectory == project)
    }

    @Test("a session that deliberately has no project never gets one: not at a restart, nor after a relaunch")
    func noProjectStays() async throws {
        let fixture = StoreFixture()
        let sessions = fixture.model.sessions
        let group = fixture.model.workspace.createGroup(name: "g")
        let agent = try await sessions.openAgent(
            profile: profile(fixture), model: nil, in: group, cwd: project, hasProject: false)
        let shell = try await sessions.openShell(in: group, cwd: project, hasProject: false)
        for id in [agent, shell] {
            #expect(sessions.sessions[id]?.meta.hasNoProject == true)
            #expect(sessions.sessions[id]?.launchDirectory == nil)
        }
        fixture.host.exit(0, .exited(code: 0))
        fixture.host.exit(1, .exited(code: 0))
        await fixture.settle()

        try await sessions.restart(agent, resume: false)
        try await sessions.restart(shell, resume: false)
        for id in [agent, shell] {
            #expect(sessions.sessions[id]?.meta.launchDirectory == nil, "nothing filled it in")
            #expect(sessions.sessions[id]?.meta.hasNoProject == true)
            #expect(sessions.sessions[id]?.launchDirectory == nil)
        }
    }

    @Test("the deliberate lack of a project is stored: after a relaunch the restored session still has none")
    func noProjectPersisted() async throws {
        let storage = MemoryStorage()
        let (first, _) = makeModel(storage)
        await first.restore()
        let group = first.newGroup(named: "g")
        let id = try await first.sessions.openShell(in: group, cwd: project, hasProject: false)
        let known = try await first.sessions.openShell(in: group, cwd: project)
        first.sessions.focus(id)
        await first.shutdown()

        let (second, host) = makeModel(storage)
        #expect(await second.restore())
        #expect(await eventually { host.specs.count == 1 })  // the shell in front starts again
        let runtime = try #require(second.sessions.sessions[id])
        #expect(runtime.meta.hasNoProject && runtime.meta.launchDirectory == nil && runtime.launchDirectory == nil)
        #expect(second.sessions.sessions[known]?.launchDirectory == project)
    }

    @Test("the launch directory is stored and comes back after a relaunch, wherever the terminal went")
    func persisted() async throws {
        let storage = MemoryStorage()
        let (first, _) = makeModel(storage)
        await first.restore()
        let group = first.newGroup(named: "g")
        let id = try await first.sessions.openShell(in: group, cwd: project)
        first.sessions.handle(.workingDirectory(wandered), for: id)
        await first.shutdown()

        let (second, host) = makeModel(storage)
        #expect(await second.restore())
        let runtime = try #require(second.sessions.sessions[id])
        #expect(runtime.meta.workingDirectory == wandered)
        #expect(runtime.launchDirectory == project)
        _ = host
    }

    // MARK: Where new tabs start

    @Test("a new tab opened from an agent tab starts in its project; from a shell, where the shell is")
    func newTabs() async throws {
        let fixture = StoreFixture()
        let model = fixture.model
        let agent = try await endedAgent(fixture)
        try await model.sessions.restart(agent, resume: false)
        model.sessions.handle(.workingDirectory(wandered), for: agent)
        model.sessions.focus(agent)

        #expect(model.defaultAgentDirectory == project)
        let tab = try await model.sessions.switchAccount(agent, to: profile(fixture))
        #expect(model.sessions.sessions[tab]?.meta.workingDirectory == project)
        #expect(fixture.agents.requests.last?.workingDirectory == project)

        let group = try #require(model.sessions.sessions[agent]?.meta.groupID)
        let shell = try await model.sessions.openShell(in: group, cwd: project)
        model.sessions.handle(.workingDirectory(wandered), for: shell)
        model.sessions.focus(shell)
        #expect(model.defaultAgentDirectory == wandered, "a shell's directory follows the user's own cd")
    }

    @Test("the directories the assistant's CLI may read are projects, never where a terminal wandered to")
    func readableDirectories() async throws {
        let fixture = StoreFixture()
        let id = try await endedAgent(fixture)
        try await fixture.model.sessions.restart(id, resume: false)
        fixture.model.sessions.handle(.workingDirectory(wandered), for: id)

        let directories = fixture.model.autopilotDirectories(besides: URL(fileURLWithPath: "/nowhere"))

        #expect(directories.map(\.path) == [project.standardizedFileURL.path])
    }

    // MARK: The control API

    @Test("a tab opened by `kovan new` has a project only inside its caller's")
    func controlTabs() async throws {
        let fixture = StoreFixture()
        let model = fixture.model
        // The new tab's project is checked with links resolved, which needs the rules' file system.
        model.policyFileSystem = LocalPolicyFileSystem.make(homeDirectory: "/Users/nobody")
        let group = model.workspace.createGroup(name: "g")
        let caller = try await model.sessions.openShell(in: group, cwd: project)
        let inside = project.appendingPathComponent("sub")
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)

        var outcome = await model.perform(.newTab(NewTabRequest(workingDirectory: inside.path)), from: caller)
        guard case .done(let values) = outcome, case .text(let insideID)? = values["session"] else {
            Issue.record("\(outcome)")
            return
        }
        let insideTab = try #require(UUID(uuidString: insideID).map { SessionID(raw: $0) })
        #expect(model.sessions.sessions[insideTab]?.launchDirectory?.path == inside.path)

        outcome = await model.perform(.newTab(NewTabRequest(workingDirectory: root.path)), from: caller)
        guard case .done(let outer) = outcome, case .text(let outerID)? = outer["session"] else {
            Issue.record("\(outcome)")
            return
        }
        let outerTab = try #require(UUID(uuidString: outerID).map { SessionID(raw: $0) })
        #expect(
            model.sessions.sessions[outerTab]?.meta.workingDirectory.path == root.path,
            "it still opens where it was asked")
        #expect(model.sessions.sessions[outerTab]?.launchDirectory == nil, "but it has no project")

        // A restart does not turn the directory it was asked to open in into its project.
        fixture.host.exit(2, .exited(code: 0))
        await fixture.settle()
        try await model.sessions.restart(outerTab, resume: false)
        #expect(model.sessions.sessions[outerTab]?.launchDirectory == nil)
        #expect(model.sessions.sessions[outerTab]?.meta.hasNoProject == true)
        #expect(model.sessions.sessions[insideTab]?.meta.hasNoProject == false)

        // `..` does not get out by the front door either.
        let sneaky = project.path + "/../../.."
        outcome = await model.perform(.newTab(NewTabRequest(workingDirectory: sneaky)), from: caller)
        guard case .done(let third) = outcome, case .text(let thirdID)? = third["session"] else {
            Issue.record("\(outcome)")
            return
        }
        let sneakyTab = try #require(UUID(uuidString: thirdID).map { SessionID(raw: $0) })
        #expect(model.sessions.sessions[sneakyTab]?.launchDirectory == nil)
    }
}
