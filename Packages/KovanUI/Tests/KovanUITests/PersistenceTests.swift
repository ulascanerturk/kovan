import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

/// In-memory repositories shared by two models, standing in for the database across a relaunch.
actor MemoryStorage: WorkspaceRepository, SessionRepository, AccountRepository {
    var record = WorkspaceRecord()
    var groups: [GroupID: TabGroup] = [:]
    var sessions: [SessionID: SessionMeta] = [:]
    var accounts: [AccountID: AccountProfile] = [:]
    var usage: [AccountID: AccountUsage] = [:]
    var flushCount = 0
    /// The pane layout document and how often it was written.
    var paneLayout: Data?
    var paneLayoutSaves = 0

    func loadDefaultWorkspace() -> WorkspaceRecord { record }
    func saveWorkspace(_ workspace: WorkspaceRecord) { record = workspace }
    func loadGroups(in workspace: WorkspaceID) -> [TabGroup] { groups.values.sorted { $0.sortIndex < $1.sortIndex } }
    func saveGroup(_ group: TabGroup, in workspace: WorkspaceID) { groups[group.id] = group }
    func deleteGroup(_ id: GroupID) { groups[id] = nil }
    func reorderGroups(_ ids: [GroupID], in workspace: WorkspaceID) {
        for (index, id) in ids.enumerated() { groups[id]?.sortIndex = index }
    }
    func loadPaneLayout(for workspace: WorkspaceID) -> Data? { paneLayout }
    func savePaneLayout(_ treeJSON: Data?, for workspace: WorkspaceID) {
        paneLayout = treeJSON
        paneLayoutSaves += 1
    }
    func setPaneLayout(_ data: Data?) { paneLayout = data }

    func loadSessions() -> [SessionMeta] { sessions.values.sorted { $0.sortIndex < $1.sortIndex } }
    func upsert(_ session: SessionMeta) { sessions[session.id] = session }
    func delete(_ id: SessionID) { sessions[id] = nil }
    func reorder(_ ids: [SessionID], in group: GroupID) {
        for (index, id) in ids.enumerated() where sessions[id]?.groupID == group { sessions[id]?.sortIndex = index }
    }

    /// Like the SQLite repository: removes the session from its group, inserts it into the target and
    /// renumbers both groups.
    func move(_ id: SessionID, to group: GroupID, at index: Int) {
        guard let source = sessions[id]?.groupID else { return }
        func ordered(_ group: GroupID) -> [SessionID] {
            sessions.values.filter { $0.groupID == group }.sorted {
                ($0.sortIndex, $0.createdAt) < ($1.sortIndex, $1.createdAt)
            }.map(\.id)
        }
        var target = ordered(group).filter { $0 != id }
        target.insert(id, at: min(max(index, 0), target.count))
        sessions[id]?.groupID = group
        for (position, member) in target.enumerated() { sessions[member]?.sortIndex = position }
        if source != group {
            for (position, member) in ordered(source).enumerated() { sessions[member]?.sortIndex = position }
        }
    }
    func flush() { flushCount += 1 }

    func loadAccounts() -> [AccountProfile] { accounts.values.sorted { $0.sortIndex < $1.sortIndex } }
    func upsert(_ account: AccountProfile) { accounts[account.id] = account }
    func delete(_ id: AccountID) {
        accounts[id] = nil
        usage[id] = nil
    }
    func loadUsage() -> [AccountID: AccountUsage] { usage }
    func saveUsage(_ usage: AccountUsage?, for id: AccountID) { self.usage[id] = usage }
}

@MainActor
func makeModel(_ storage: MemoryStorage, host: FakeHost = FakeHost()) -> (AppModel, FakeHost) {
    let dependencies = SessionDependencies(
        host: host,
        makeEngine: { FakeEngine() },
        shellSpec: { SpawnSpec(executable: "/bin/zsh", workingDirectory: $1, environment: [:]) },
        appearance: TerminalTheme.dark
    )
    let model = AppModel(
        workspace: WorkspaceStore(),
        sessions: SessionStore(dependencies: dependencies),
        accounts: AccountStore(),
        persistence: PersistencePorts(workspace: storage, sessions: storage, accounts: storage)
    )
    return (model, host)
}

@Suite("Persistence wiring")
@MainActor
struct PersistenceTests {
    private let directory = FileManager.default.temporaryDirectory

    @Test("groups, sessions and the active session are written as they change")
    func writes() async throws {
        let storage = MemoryStorage()
        let (model, _) = makeModel(storage)
        await model.restore()

        let group = model.newGroup(named: "ödeme-servisi")
        let id = try await model.sessions.openShell(in: group, cwd: directory)
        model.sessions.rename(id, to: "Checkout")
        model.sessions.setPurpose(id, .refactor)
        model.workspace.toggleCollapsed(group)
        await model.shutdown()

        #expect(await storage.groups[group]?.name == "ödeme-servisi")
        #expect(await storage.groups[group]?.isCollapsed == true)
        let stored = try #require(await storage.sessions[id])
        #expect(stored.title == "Checkout")
        #expect(stored.titleIsUserSet)
        #expect(stored.purpose == .refactor)
        #expect(stored.purposeSource == .manual)
        #expect(await storage.record.activeSessionID == id)
        #expect(await storage.flushCount == 1)
    }

    @Test("closing a tab deletes it; quitting keeps it and ends its process")
    func closeVersusShutdown() async throws {
        let storage = MemoryStorage()
        let (model, host) = makeModel(storage)
        await model.restore()
        let group = model.newGroup(named: "g")
        let kept = try await model.sessions.openShell(in: group, cwd: directory)
        let closed = try await model.sessions.openShell(in: group, cwd: directory)

        await model.sessions.close(closed)
        await model.shutdown()

        #expect(await storage.sessions[closed] == nil)
        #expect(await storage.sessions[kept] != nil)
        #expect(host.stopCount == 2)
        #expect(host.processes.allSatisfy { $0.exit != nil })
    }

    @Test("a relaunch restores groups and sessions as exited and restarts only the shell that is shown")
    func restore() async throws {
        let storage = MemoryStorage()
        let (first, _) = makeModel(storage)
        await first.restore()
        let group = first.newGroup(named: "g")
        let one = try await first.sessions.openShell(in: group, cwd: directory)
        let two = try await first.sessions.openShell(in: group, cwd: directory)
        first.sessions.focus(one)
        await first.shutdown()

        let (second, host) = makeModel(storage)
        #expect(await second.restore())
        #expect(await eventually { host.specs.count == 1 })

        #expect(second.workspace.groups.map(\.name) == ["g"])
        #expect(Set(second.sessions.sessions.keys) == [one, two])
        #expect(second.sessions.activeSessionID == one)
        // Only the visible session got a process; the other waits until it is shown.
        #expect(host.specs.count == 1)
        #expect(second.sessions.sessions[one]?.status == .starting)
        #expect(second.sessions.sessions[two]?.status == .exited)
        #expect(second.sessions.sessions[two]?.process == nil)

        second.sessions.focus(two)
        #expect(await eventually { host.specs.count == 2 })

        // Showing it again does not start a second process.
        second.sessions.focus(one)
        second.sessions.focus(two)
        try await Task.sleep(for: .milliseconds(50))
        #expect(host.specs.count == 2)
    }

    @Test("a restored shell whose directory is gone starts in the home directory")
    func missingDirectory() async throws {
        let storage = MemoryStorage()
        let (first, _) = makeModel(storage)
        await first.restore()
        let group = first.newGroup(named: "g")
        let gone = URL(fileURLWithPath: "/nonexistent/kovan-\(UUID().uuidString)")
        try await first.sessions.openShell(in: group, cwd: gone)
        await first.shutdown()

        let (second, host) = makeModel(storage)
        await second.restore()
        #expect(await eventually { !host.specs.isEmpty })

        #expect(host.specs.map(\.workingDirectory) == [FileManager.default.homeDirectoryForCurrentUser])
    }

    @Test("without repositories nothing is restored and the model works in memory")
    func inMemory() async throws {
        let fixture = StoreFixture()
        #expect(await fixture.model.restore() == false)
        let group = fixture.model.newGroup(named: "g")
        try await fixture.model.sessions.openShell(in: group, cwd: directory)
        await fixture.model.shutdown()
        #expect(fixture.model.sessions.sessions.count == 1)
    }
}
