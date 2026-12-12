import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Account filter", .timeLimit(.minutes(1)))
@MainActor
struct AccountFilterTests {
    private let home = URL(fileURLWithPath: "/tmp/kovan-tests/filter")

    private func profile(_ name: String, _ letter: String) -> AccountProfile {
        AccountProfile(
            id: AccountID(), displayName: name, badgeLetter: letter, colorToken: "account.teal", provider: .anthropic,
            agent: .claudeCode, configDirectory: URL(fileURLWithPath: "/tmp/kovan-tests/\(name)"))
    }

    /// Two groups: "a" with a Work, a Personal and a shell tab; "b" with a Personal tab only; "c" empty.
    private struct Setup {
        let fixture: StoreFixture
        let work: AccountProfile
        let personal: AccountProfile
        let groups: [GroupID]
        let workTab: SessionID
        let personalTab: SessionID
        let shellTab: SessionID
        let otherPersonal: SessionID
        var model: AppModel { fixture.model }
    }

    private func setUp() async throws -> Setup {
        let fixture = StoreFixture()
        let model = fixture.model
        let work = profile("Work", "W")
        let personal = profile("Personal", "P")
        model.accounts.replaceAll([work, personal])
        let first = model.workspace.createGroup(name: "a")
        let second = model.workspace.createGroup(name: "b")
        let third = model.workspace.createGroup(name: "c")
        let workTab = try await model.sessions.openAgent(profile: work, model: nil, in: first, cwd: home)
        let personalTab = try await model.sessions.openAgent(profile: personal, model: nil, in: first, cwd: home)
        let shellTab = try await model.sessions.openShell(in: first, cwd: home)
        let otherPersonal = try await model.sessions.openAgent(profile: personal, model: nil, in: second, cwd: home)
        model.sessions.focus(workTab)
        return Setup(
            fixture: fixture, work: work, personal: personal, groups: [first, second, third], workTab: workTab,
            personalTab: personalTab, shellTab: shellTab, otherPersonal: otherPersonal)
    }

    private func wait(_ id: SessionID, _ setup: Setup) {
        setup.model.sessions.apply(
            .sessionStarted(agentSessionID: "s", model: nil, source: .startup), from: .claudeCode, to: id)
        setup.model.sessions.apply(
            .approvalRequested(ApprovalRequest(id: "r", toolName: "Bash", command: "rm -rf build")), from: .claudeCode,
            to: id)
    }

    @Test("the sidebar's order, ⌘n and the groups follow the filter; an empty group stays")
    func ordering() async throws {
        let setup = try await setUp()
        let model = setup.model
        #expect(
            model.visibleOrderedSessions.map(\.id) == [
                setup.workTab, setup.personalTab, setup.shellTab, setup.otherPersonal,
            ])

        model.setAccountFilter(setup.personal.id)
        #expect(model.visibleOrderedSessions.map(\.id) == [setup.personalTab, setup.otherPersonal])
        #expect(model.shortcutIndex(of: setup.otherPersonal) == 2)
        #expect(model.shortcutIndex(of: setup.workTab) == nil)
        model.focusSession(at: 2)
        #expect(model.sessions.activeSessionID == setup.otherPersonal)

        model.setAccountFilter(setup.work.id)
        #expect(model.isGroupShown(setup.groups[0]))
        #expect(!model.isGroupShown(setup.groups[1]), "only other accounts' sessions")
        #expect(model.isGroupShown(setup.groups[2]), "a group without sessions stays in sight")
        model.setAccountFilter(nil)
        #expect(setup.groups.allSatisfy(model.isGroupShown))
    }

    @Test("⌘K lists the filtered sessions and offers the filter")
    func palette() async throws {
        let setup = try await setUp()
        let model = setup.model
        model.setAccountFilter(setup.personal.id)

        let sessions = SessionItemSource(app: model).items()
        #expect(sessions.map(\.action) == [.focus(setup.personalTab), .focus(setup.otherPersonal)])

        let commands = CommandItemSource(app: model).items()
        let filters = commands.compactMap { item -> AccountID?? in
            if case .command(.filterAccount(let id)) = item.action { return id }
            return nil
        }
        #expect(filters == [nil, setup.work.id], "lift the filter, or filter by the other account")
        let goTo = commands.filter { $0.id.hasPrefix("command:goToTab.") }
        #expect(goTo.count == 2)

        model.setAccountFilter(nil)
        let unfiltered = CommandItemSource(app: model).items().compactMap { item -> AccountID?? in
            if case .command(.filterAccount(let id)) = item.action { return id }
            return nil
        }
        #expect(unfiltered == [setup.work.id, setup.personal.id], "nothing to lift")
    }

    @Test("a chip shows a waiting mark for its account; All, for a waiting session the filter hides")
    func waitingMarks() async throws {
        let setup = try await setUp()
        let model = setup.model
        #expect(model.waitingMark(of: setup.personal.id) == nil)
        wait(setup.otherPersonal, setup)
        #expect(model.waitingMark(of: setup.personal.id) == .awaitingApproval)
        #expect(model.waitingMark(of: setup.work.id) == nil)
        #expect(model.hiddenWaitingMark == nil, "no filter, nothing hidden")

        model.setAccountFilter(setup.work.id)
        #expect(model.hiddenWaitingMark == .awaitingApproval)
        model.setAccountFilter(setup.personal.id)
        #expect(model.hiddenWaitingMark == nil, "the waiting session is in sight")
    }

    @Test("⌘⇧U to a hidden waiting session lifts the filter; one in sight keeps it")
    func nextWaiting() async throws {
        let setup = try await setUp()
        let model = setup.model
        wait(setup.otherPersonal, setup)
        model.setAccountFilter(setup.work.id)

        #expect(model.focusNextWaiting())
        #expect(model.sessions.activeSessionID == setup.otherPersonal)
        #expect(model.workspace.accountFilter == nil)

        model.sessions.focus(setup.workTab)
        model.setAccountFilter(setup.personal.id)
        model.reveal(setup.personalTab)
        #expect(model.workspace.accountFilter == setup.personal.id)
    }

    @Test("a tab opened under the filter lifts it when it would be hidden; a matching one keeps it")
    func newTabs() async throws {
        let setup = try await setUp()
        let model = setup.model
        model.setAccountFilter(setup.work.id)
        _ = try await model.sessions.openAgent(profile: setup.work, model: nil, in: setup.groups[0], cwd: home)
        #expect(model.workspace.accountFilter == setup.work.id)

        _ = try await model.sessions.openShell(in: setup.groups[0], cwd: home)
        #expect(model.workspace.accountFilter == nil)
    }

    @Test("a tab in front that the filter hides stays in front")
    func frontStays() async throws {
        let setup = try await setUp()
        let model = setup.model
        model.sessions.focus(setup.shellTab)
        model.setAccountFilter(setup.work.id)
        #expect(model.sessions.activeSessionID == setup.shellTab)
        #expect(model.workspace.accountFilter == setup.work.id)
    }

    @Test("removing the filtered account lifts the filter")
    func removedAccount() async throws {
        let setup = try await setUp()
        let model = setup.model
        model.setAccountFilter(setup.personal.id)
        model.accounts.remove(setup.personal.id)
        #expect(model.workspace.accountFilter == nil)
    }

    @Test("a group dropped among the shown groups lands there; the hidden ones keep their places")
    func groupDrop() async throws {
        let setup = try await setUp()
        let model = setup.model
        let (first, second, third) = (setup.groups[0], setup.groups[1], setup.groups[2])
        model.setAccountFilter(setup.work.id)
        // Shown: a, c. Dropping a after c (shown index 1 after its removal) puts it after c, b stays first.
        model.apply(.moveGroup(first, to: 1))
        #expect(model.workspace.groups.map(\.id) == [second, third, first])
        // Back in front of c (shown index 0): before c, after the hidden b.
        model.apply(.moveGroup(first, to: 0))
        #expect(model.workspace.groups.map(\.id) == [second, first, third])
        model.setAccountFilter(nil)
        model.apply(.moveGroup(first, to: 0))
        #expect(model.workspace.groups.map(\.id) == [first, second, third])
    }

    @Test("the filter is kept across launches; one of an account that is gone is dropped")
    func persistence() async throws {
        let storage = MemoryStorage()
        let work = profile("Work", "W")
        await storage.upsert(work)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kovan-filter-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }

        let (first, _) = makeModel(storage)
        first.layout.preferences = FileWindowPreferences(fileURL: file)
        await first.restore()
        first.setAccountFilter(work.id)
        first.layout.flush()
        #expect(FileWindowPreferences(fileURL: file).load()?.accountFilterID == work.id)

        let (second, _) = makeModel(storage)
        second.layout.preferences = FileWindowPreferences(fileURL: file)
        await second.restore()
        #expect(second.workspace.accountFilter == work.id)

        await storage.delete(work.id)
        let (third, _) = makeModel(storage)
        third.layout.preferences = FileWindowPreferences(fileURL: file)
        await third.restore()
        #expect(third.workspace.accountFilter == nil)
    }
}
