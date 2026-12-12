import Foundation
import KovanCore
import Testing
import os

@testable import KovanUI

/// `PullRequestLookup` over memory: one answer for every repository, and the repositories asked.
final class FakePullRequests: PullRequestLookup {
    private let state = OSAllocatedUnfairLock(initialState: (answer: PullRequestInfo?.none, asked: [URL]()))

    var asked: [URL] { state.withLock { $0.asked } }

    func answer(_ info: PullRequestInfo?) { state.withLock { $0.answer = info } }

    func openPullRequest(in directory: URL) async -> PullRequestInfo? {
        state.withLock { state in
            state.asked.append(directory)
            return state.answer
        }
    }
}

/// The ports a scan would find, and the shells it was asked about.
final class FakePorts: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (ports: [UInt16](), roots: [Int32]()))

    var roots: [Int32] { state.withLock { $0.roots } }

    func set(_ ports: [UInt16]) { state.withLock { $0.ports = ports } }

    func scan(_ root: Int32) -> [UInt16] {
        state.withLock { state in
            state.roots.append(root)
            return state.ports
        }
    }
}

@Suite("Sidebar session context", .timeLimit(.minutes(1)))
@MainActor
struct SessionContextTests {
    private let home = FileManager.default.temporaryDirectory
    private let pr = PullRequestInfo(number: 482, title: "Ödeme doğrulaması", isDraft: false)

    private struct Setup {
        let fixture: StoreFixture
        let trees: FakeWorkingTrees
        let pulls: FakePullRequests
        let ports: FakePorts
        let shells: [SessionID]
        var model: AppModel { fixture.model }
        @MainActor func session(_ index: Int) -> SessionRuntime { fixture.model.sessions.sessions[shells[index]]! }
    }

    private func setup(shells count: Int = 1, branch: String? = "feature") async throws -> Setup {
        let fixture = StoreFixture(gitBranch: { _ in branch })
        let trees = FakeWorkingTrees()
        let pulls = FakePullRequests()
        let ports = FakePorts()
        fixture.model.workingTrees = trees
        fixture.model.pullRequests = pulls
        fixture.model.listeningPorts = { ports.scan($0) }
        fixture.model.contextQuietPeriod = .milliseconds(10)
        let group = fixture.model.newGroup(named: "g")
        var ids: [SessionID] = []
        for _ in 0..<count { ids.append(try await fixture.model.sessions.openShell(in: group, cwd: home)) }
        for id in ids { _ = await eventually { fixture.model.sessions.sessions[id]?.meta.gitBranch == branch } }
        return Setup(fixture: fixture, trees: trees, pulls: pulls, ports: ports, shells: ids)
    }

    // MARK: Changes

    @Test("a look at the sessions reads the size of each one's changes once")
    func readsDiff() async throws {
        let setup = try await setup()
        setup.model.tickSessionContext()
        #expect(await eventually { setup.session(0).context.diff != nil })
        let diff = try #require(setup.session(0).context.diff)
        #expect(
            diff == WorkingTreeSummary(root: FakeWorkingTrees.root, files: 2, additions: 1, deletions: 1, untracked: 1))
        let asked = setup.trees.requests.count
        setup.model.tickSessionContext()
        try? await Task.sleep(for: .milliseconds(40))
        #expect(setup.trees.requests.count == asked, "nothing moved, nothing is read")
    }

    @Test("reports of a changed tree are read once the tree is quiet; a moved directory is read again")
    func staleness() async throws {
        let setup = try await setup()
        setup.model.tickSessionContext()
        #expect(await eventually { setup.session(0).context.diff != nil })
        let asked = setup.trees.requests.count

        for _ in 0..<3 { setup.model.sessionContextMayHaveChanged(setup.shells[0]) }
        #expect(await eventually { setup.trees.requests.count == asked + 1 })
        try? await Task.sleep(for: .milliseconds(40))
        #expect(setup.trees.requests.count == asked + 1, "three reports, one read")

        let other = URL(fileURLWithPath: "/kovan-context-tests/other")
        setup.session(0).meta.workingDirectory = other
        setup.model.tickSessionContext()
        #expect(await eventually { setup.trees.requests.last == other })
    }

    @Test("a tree that is not a repository shows no changes")
    func notARepository() async throws {
        let setup = try await setup()
        setup.trees.answer(.failure(.notARepository))
        setup.model.tickSessionContext()
        #expect(await eventually { !setup.trees.requests.isEmpty })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.session(0).context.diff == nil)
    }

    // MARK: Ports

    @Test("ports are looked for only under a shell that runs something, and only with the app in front")
    func ports() async throws {
        let setup = try await setup()
        setup.ports.set([5173, 3000])
        let process = setup.fixture.host.processes[0]

        setup.model.tickSessionContext()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.ports.roots.isEmpty, "the shell runs nothing")

        process.watcher.setForeground(ProcessInfoSnapshot(pid: 77, parentPID: process.processID, name: "node"))
        setup.model.tickSessionContext()
        #expect(await eventually { setup.session(0).context.ports == [5173, 3000] })
        #expect(setup.ports.roots == [process.processID])

        setup.fixture.appActivity.isActive = false
        setup.model.tickSessionContext()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.ports.roots.count == 1, "nothing is scanned behind other apps")

        setup.fixture.appActivity.isActive = true
        process.watcher.setForeground(nil)
        setup.model.tickSessionContext()
        #expect(setup.session(0).context.ports.isEmpty, "the server stopped")
    }

    // MARK: Pull requests

    @Test("while pull requests are off, gh is never asked")
    func offByDefault() async throws {
        let setup = try await setup()
        setup.pulls.answer(pr)
        #expect(!setup.model.showsPullRequests)
        setup.model.tickSessionContext()
        #expect(await eventually { setup.session(0).context.diff != nil })
        setup.model.tickSessionContext()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.pulls.asked.isEmpty)
        #expect(setup.session(0).context.pullRequest == nil)
    }

    @Test("turned on, one question per repository and branch is shared by its sessions and kept five minutes")
    func asksOncePerBranch() async throws {
        let setup = try await setup(shells: 2)
        setup.pulls.answer(pr)
        setup.model.tickSessionContext()
        #expect(await eventually { setup.session(0).context.diff != nil && setup.session(1).context.diff != nil })

        setup.model.togglePullRequests()
        #expect(setup.model.showsPullRequests)
        #expect(
            await eventually {
                setup.session(0).context.pullRequest == pr && setup.session(1).context.pullRequest == pr
            })
        #expect(setup.pulls.asked == [FakeWorkingTrees.root])

        setup.model.tickSessionContext()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.pulls.asked.count == 1, "answered from what was kept")

        setup.fixture.clock.advance(AppModel.pullRequestLifetime + 1)
        setup.model.tickSessionContext()
        #expect(await eventually { setup.pulls.asked.count == 2 })
    }

    @Test("turned off, the pull requests go and nothing more is asked")
    func turnsOff() async throws {
        let setup = try await setup()
        setup.pulls.answer(pr)
        setup.model.tickSessionContext()
        #expect(await eventually { setup.session(0).context.diff != nil })
        setup.model.togglePullRequests()
        #expect(await eventually { setup.session(0).context.pullRequest == pr })

        setup.model.togglePullRequests()
        #expect(setup.session(0).context.pullRequest == nil)
        #expect(setup.model.pullRequestCache.isEmpty)
        setup.fixture.clock.advance(AppModel.pullRequestLifetime + 1)
        setup.model.tickSessionContext()
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.pulls.asked.count == 1)
    }

    @Test("a session without a branch has no pull request")
    func noBranch() async throws {
        let setup = try await setup(branch: nil)
        setup.model.togglePullRequests()
        setup.model.tickSessionContext()
        #expect(await eventually { setup.session(0).context.diff != nil })
        try? await Task.sleep(for: .milliseconds(30))
        #expect(setup.pulls.asked.isEmpty)
    }

    @Test("the choice is kept in the window preferences; an older file means off")
    func preference() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kovan-prefs-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = FileWindowPreferences(fileURL: file)
        store.save(WindowPreferences(inspectorWidth: 300))
        #expect(store.load()?.showsPullRequests == false)
        store.save(WindowPreferences(inspectorWidth: 300, showsPullRequests: true))
        #expect(store.load()?.showsPullRequests == true)
        try Data(#"{"inspectorWidth":320}"#.utf8).write(to: file)
        #expect(store.load()?.showsPullRequests == false)
    }

    // MARK: What the row shows

    @Test("the badges: lines added and removed, a side that is zero left out, files when no lines; ports")
    func presentation() {
        let root = URL(fileURLWithPath: "/r")
        #expect(
            SessionContextPresentation.diffText(WorkingTreeSummary(root: root, files: 3, additions: 14, deletions: 4))
                == "+14 −4")
        #expect(
            SessionContextPresentation.diffText(WorkingTreeSummary(root: root, files: 1, additions: 63, deletions: 0))
                == "+63")
        #expect(
            SessionContextPresentation.diffText(WorkingTreeSummary(root: root, files: 1, additions: 0, deletions: 9))
                == "−9")
        #expect(
            SessionContextPresentation.diffText(WorkingTreeSummary(root: root, files: 0, additions: 0, deletions: 0))
                == nil)
        #expect(SessionContextPresentation.diffText(nil) == nil)
        #expect(
            SessionContextPresentation.diffParts(WorkingTreeSummary(root: root, files: 2, additions: 0, deletions: 0))?
                .files != nil)
        #expect(SessionContextPresentation.portsText([]) == nil)
        #expect(SessionContextPresentation.portsText([3000]) == ":3000")
        #expect(SessionContextPresentation.portsText([3000, 5173, 9229]) == ":3000 +2")

        #expect(SessionContextPresentation.help(SessionContext()) == nil)
        let full = SessionContext(
            diff: WorkingTreeSummary(root: root, files: 3, additions: 14, deletions: 4, untracked: 1),
            ports: [3000, 9229],
            pullRequest: pr)
        let help = SessionContextPresentation.help(full)
        #expect(help?.contains("3000, 9229") == true)
        #expect(help?.contains("482") == true)
        #expect(help?.split(separator: "\n").count == 4)
        #expect(SessionContextPresentation.accessibility(full).count == 3)
    }
}
