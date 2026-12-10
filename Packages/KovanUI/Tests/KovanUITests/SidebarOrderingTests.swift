import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// Opens `count` shell tabs in a group and returns their identifiers in order.
@MainActor
private func open(_ count: Int, in group: GroupID, on model: AppModel) async throws -> [SessionID] {
    var ids: [SessionID] = []
    for _ in 0..<count {
        ids.append(try await model.sessions.openShell(in: group, cwd: FileManager.default.temporaryDirectory))
    }
    return ids
}

@MainActor
private func order(_ model: AppModel, _ group: GroupID) -> [SessionID] {
    model.sessions.sessions(in: group).map(\.id)
}

@MainActor
private func indices(_ model: AppModel, _ group: GroupID) -> [Int] {
    model.sessions.sessions(in: group).map(\.meta.sortIndex)
}

@Suite("Sidebar ordering: store intents")
@MainActor
struct SidebarOrderingTests {
    @Test("moving within a group reorders it and keeps the sort indices dense")
    func withinGroup() async throws {
        let model = StoreFixture().model
        let group = model.newGroup(named: "g")
        let ids = try await open(3, in: group, on: model)

        #expect(model.sessions.move(ids[0], to: group, at: 2))
        #expect(order(model, group) == [ids[1], ids[2], ids[0]])
        #expect(indices(model, group) == [0, 1, 2])

        model.sessions.move(ids[0], to: group, at: 0)
        #expect(order(model, group) == ids)
        #expect(indices(model, group) == [0, 1, 2])
    }

    @Test("moving across groups renumbers both and honours a clamped index")
    func acrossGroups() async throws {
        let model = StoreFixture().model
        let one = model.newGroup(named: "one")
        let two = model.newGroup(named: "two")
        let empty = model.newGroup(named: "empty")
        let first = try await open(3, in: one, on: model)
        let second = try await open(2, in: two, on: model)

        model.sessions.move(first[1], to: two, at: 1)
        #expect(order(model, one) == [first[0], first[2]])
        #expect(indices(model, one) == [0, 1])
        #expect(order(model, two) == [second[0], first[1], second[1]])
        #expect(indices(model, two) == [0, 1, 2])
        #expect(model.sessions.sessions[first[1]]?.meta.groupID == two)

        model.sessions.move(first[0], to: empty, at: Int.max)
        #expect(order(model, empty) == [first[0]])
        #expect(indices(model, empty) == [0])
        #expect(indices(model, one) == [0])

        model.sessions.move(second[0], to: one, at: -5)
        #expect(order(model, one) == [second[0], first[2]])
        #expect(!model.sessions.move(SessionID(raw: UUID()), to: one, at: 0))
    }

    @Test("groups are reordered with dense sort indices")
    func groups() {
        let store = WorkspaceStore()
        let ids = ["a", "b", "c", "d"].map { store.createGroup(name: $0) }

        store.moveGroup(ids[0], to: 2)
        #expect(store.groups.map(\.name) == ["b", "c", "a", "d"])
        #expect(store.groups.map(\.sortIndex) == [0, 1, 2, 3])
        store.moveGroup(ids[3], to: 0)
        #expect(store.groups.map(\.name) == ["d", "b", "c", "a"])
        store.moveGroup(ids[1], to: 99)
        #expect(store.groups.map(\.name) == ["d", "c", "a", "b"])
        #expect(!store.moveGroup(GroupID(raw: UUID()), to: 0))
    }

    @Test("the active session and the active group follow a moved session")
    func activeFollows() async throws {
        let model = StoreFixture().model
        let one = model.newGroup(named: "one")
        let two = model.newGroup(named: "two")
        let ids = try await open(2, in: one, on: model)
        model.sessions.focus(ids[1])
        #expect(model.activeGroup?.id == one)

        model.sessions.move(ids[1], to: two, at: 0)
        #expect(model.sessions.activeSessionID == ids[1])
        #expect(model.activeGroup?.id == two)
    }

    @Test("⌘n positions follow the new order of sessions and groups")
    func shortcuts() async throws {
        let model = StoreFixture().model
        let one = model.newGroup(named: "one")
        let two = model.newGroup(named: "two")
        let first = try await open(2, in: one, on: model)
        let second = try await open(2, in: two, on: model)
        #expect(model.shortcutIndex(of: second[0]) == 3)

        model.sessions.move(second[1], to: one, at: 0)
        #expect(model.orderedSessions.map(\.id) == [second[1], first[0], first[1], second[0]])
        #expect(model.shortcutIndex(of: second[1]) == 1)
        #expect(model.shortcutIndex(of: second[0]) == 4)

        model.workspace.moveGroup(two, to: 0)
        #expect(model.orderedSessions.map(\.id) == [second[0], second[1], first[0], first[1]])
        #expect(model.shortcutIndex(of: first[0]) == 3)
        model.focusSession(at: 1)
        #expect(model.sessions.activeSessionID == second[0])
    }

    @Test("with an account filter, hidden sessions keep their place around the moved one")
    func filterAndMove() async throws {
        let model = StoreFixture().model
        let group = model.newGroup(named: "g")
        let ids = try await open(5, in: group, on: model)
        let account = AccountID(raw: UUID())
        for id in [ids[0], ids[2], ids[4]] { model.sessions.sessions[id]?.meta.accountID = account }
        model.workspace.accountFilter = account

        let layout = SidebarLayout(
            groups: [group], sessions: [group: ids],
            visible: [group: model.visibleSessions(in: group).map(\.id)])
        #expect(layout.visible[group] == [ids[0], ids[2], ids[4]])

        // Drag the last shown row in front of the second shown row (the hidden session before it stays put).
        let target = try #require(
            SidebarDropResolver.resolve(dragged: .session(ids[4]), parent: group, childIndex: 1, layout: layout))
        model.apply(target.intent)
        #expect(order(model, group) == [ids[0], ids[1], ids[4], ids[2], ids[3]])
        #expect(indices(model, group) == [0, 1, 2, 3, 4])
        #expect(model.visibleSessions(in: group).map(\.id) == [ids[0], ids[4], ids[2]])
    }

    @Test("removing a group closes its sessions, the active one last")
    func removeGroup() async throws {
        let fixture = StoreFixture()
        let model = fixture.model
        let doomed = model.newGroup(named: "doomed")
        let kept = model.newGroup(named: "kept")
        let inside = try await open(2, in: doomed, on: model)
        let outside = try await open(1, in: kept, on: model)
        model.sessions.focus(inside[0])
        // A shell at its prompt needs no confirmation; one that runs a command does.
        #expect(model.busySessionCount(in: doomed) == 0)
        fixture.host.processes[0].watcher.setForeground(
            ProcessInfoSnapshot(pid: 7, parentPID: 4242, name: "vim", executablePath: nil, arguments: []))
        #expect(model.busySessionCount(in: doomed) == 1)
        #expect(model.sessions.needsCloseConfirmation(inside[0]))
        #expect(!model.sessions.needsCloseConfirmation(inside[1]))

        await model.removeGroup(doomed)
        #expect(model.workspace.groups.map(\.id) == [kept])
        #expect(Set(model.sessions.sessions.keys) == [outside[0]])
        #expect(model.sessions.activeSessionID == outside[0])
    }
}

@Suite("Sidebar ordering: persistence")
@MainActor
struct SidebarOrderingPersistenceTests {
    @Test("the order of groups and sessions survives a restart")
    func restore() async throws {
        let storage = MemoryStorage()
        let (first, _) = makeModel(storage)
        await first.restore()
        let one = first.newGroup(named: "one")
        let two = first.newGroup(named: "two")
        let ids = try await open(3, in: one, on: first)
        let other = try await open(1, in: two, on: first)

        first.sessions.move(ids[0], to: one, at: 2)  // within a group
        first.sessions.move(ids[1], to: two, at: 0)  // across groups
        first.workspace.moveGroup(two, to: 0)
        await first.shutdown()

        let (second, _) = makeModel(storage)
        #expect(await second.restore())
        #expect(second.workspace.groups.map(\.name) == ["two", "one"])
        #expect(order(second, two) == [ids[1], other[0]])
        #expect(order(second, one) == [ids[2], ids[0]])
        #expect(indices(second, one) == [0, 1])
        #expect(second.orderedSessions.map(\.id) == [ids[1], other[0], ids[2], ids[0]])
        #expect(second.sessions.sessions[ids[1]]?.meta.groupID == two)
    }
}

@Suite("Sidebar drop resolution")
struct SidebarDropResolverTests {
    private let one = GroupID(raw: UUID())
    private let two = GroupID(raw: UUID())
    private let three = GroupID(raw: UUID())
    private let sa = SessionID(raw: UUID())
    private let sb = SessionID(raw: UUID())
    private let sc = SessionID(raw: UUID())
    private let sd = SessionID(raw: UUID())

    private var layout: SidebarLayout {
        SidebarLayout(
            groups: [one, two, three],
            sessions: [one: [sa, sb, sc], two: [sd], three: []],
            visible: [one: [sa, sb, sc], two: [sd], three: []])
    }

    private func resolve(_ item: SidebarItem, _ parent: GroupID?, _ index: Int, _ layout: SidebarLayout? = nil)
        -> SidebarDropTarget?
    {
        SidebarDropResolver.resolve(dragged: item, parent: parent, childIndex: index, layout: layout ?? self.layout)
    }

    @Test("A session dropped lower in its own group lands one place earlier than proposed")
    func sameGroupDown() {
        // The outline counts the dragged row: dropping `sa` before `sc` is proposed as index 2.
        #expect(resolve(.session(sa), one, 2)?.intent == .moveSession(sa, to: one, at: 1))
        #expect(resolve(.session(sa), one, 3)?.intent == .moveSession(sa, to: one, at: 2))
        #expect(resolve(.session(sc), one, 0)?.intent == .moveSession(sc, to: one, at: 0))
        #expect(resolve(.session(sb), one, 1)?.intent == .moveSession(sb, to: one, at: 1))
    }

    @Test("dropping into another group inserts at the proposed gap")
    func otherGroup() {
        #expect(resolve(.session(sb), two, 0)?.intent == .moveSession(sb, to: two, at: 0))
        #expect(resolve(.session(sb), two, 1)?.intent == .moveSession(sb, to: two, at: 1))
        #expect(resolve(.session(sb), three, 0)?.intent == .moveSession(sb, to: three, at: 0))
    }

    @Test("dropping onto a group, collapsed or not, appends")
    func onGroup() {
        #expect(
            resolve(.session(sa), two, -1)
                == SidebarDropTarget(
                    parent: two, childIndex: -1, intent: .moveSession(sa, to: two, at: 1)))
        #expect(resolve(.session(sa), one, -1)?.intent == .moveSession(sa, to: one, at: 2))
    }

    @Test("A session cannot be dropped at the root")
    func sessionAtRoot() {
        #expect(resolve(.session(sa), nil, 1) == nil)
        #expect(resolve(.session(sa), nil, -1) == nil)
    }

    @Test("groups reorder at the root; a proposal over another group is moved to the root")
    func groups() {
        #expect(resolve(.group(one), nil, 3)?.intent == .moveGroup(one, to: 2))
        #expect(resolve(.group(three), nil, 0)?.intent == .moveGroup(three, to: 0))
        #expect(resolve(.group(two), nil, -1)?.intent == .moveGroup(two, to: 2))
        // On a group: before it. Between its children: after it.
        let onGroup = resolve(.group(three), one, -1)
        #expect(onGroup == SidebarDropTarget(parent: nil, childIndex: 0, intent: .moveGroup(three, to: 0)))
        let inside = resolve(.group(one), two, 1)
        #expect(inside == SidebarDropTarget(parent: nil, childIndex: 2, intent: .moveGroup(one, to: 1)))
    }

    @Test("the account filter maps shown positions to positions among all rows")
    func filtered() {
        var filtered = layout
        filtered.visible[one] = [sa, sc]  // sb is hidden between them
        // Before sc: right in front of it, so after the hidden sb.
        #expect(resolve(.session(sd), one, 1, filtered)?.intent == .moveSession(sd, to: one, at: 2))
        // After the last shown row: behind it.
        #expect(resolve(.session(sd), one, 2, filtered)?.intent == .moveSession(sd, to: one, at: 3))
        // Moving sc up before sa.
        #expect(resolve(.session(sc), one, 0, filtered)?.intent == .moveSession(sc, to: one, at: 0))
        // Into a group whose sessions are all hidden: append.
        filtered.visible[one] = []
        #expect(resolve(.session(sd), one, 0, filtered)?.intent == .moveSession(sd, to: one, at: 3))
    }

    @Test("pasteboard strings round-trip and reject garbage")
    func pasteboard() {
        for item in [SidebarItem.group(one), .session(sa)] {
            #expect(SidebarItem(pasteboardString: item.pasteboardString) == item)
        }
        #expect(SidebarItem(pasteboardString: "x:\(UUID().uuidString)") == nil)
        #expect(SidebarItem(pasteboardString: "s:not-sa-uuid") == nil)
        #expect(SidebarItem(pasteboardString: "") == nil)
    }

    @Test("A tab dropped onto another tab takes its place")
    func tabs() {
        #expect(SidebarDropResolver.tabIndex(dropOnto: sc, in: [sa, sb, sc]) == 2)
        #expect(SidebarDropResolver.tabIndex(dropOnto: sd, in: [sa, sb, sc]) == nil)
    }
}
