import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Keyboard navigation")
@MainActor
struct NavigationTests {
    private let home = FileManager.default.temporaryDirectory

    /// Two groups with three and two shell tabs, and an empty group between them.
    private func workspace() async throws -> (StoreFixture, [GroupID], [SessionID]) {
        let fixture = StoreFixture()
        let model = fixture.model
        let groups = ["one", "empty", "two"].map { model.newGroup(named: $0) }
        var ids: [SessionID] = []
        for group in [groups[0], groups[0], groups[0], groups[2], groups[2]] {
            ids.append(try await model.sessions.openShell(in: group, cwd: home))
            fixture.clock.advance(1)
        }
        return (fixture, groups, ids)
    }

    @Test("⌘] and ⌘[ walk the tabs of the active group and wrap around")
    func adjacentTab() async throws {
        let (fixture, _, ids) = try await workspace()
        let model = fixture.model
        model.sessions.focus(ids[1])

        model.focusAdjacentTab(1)
        #expect(model.sessions.activeSessionID == ids[2])
        model.focusAdjacentTab(1)
        #expect(model.sessions.activeSessionID == ids[0])
        model.focusAdjacentTab(-1)
        #expect(model.sessions.activeSessionID == ids[2])
    }

    @Test("⌥⌘↓ goes to the next group that has tabs, to the tab used last there, and opens the group")
    func adjacentGroup() async throws {
        let (fixture, groups, ids) = try await workspace()
        let model = fixture.model
        model.sessions.focus(ids[3])
        fixture.clock.advance(1)
        model.sessions.rename(ids[3], to: "used last")
        model.sessions.focus(ids[0])
        model.workspace.toggleCollapsed(groups[2])

        model.focusAdjacentGroup(1)

        #expect(model.sessions.activeSessionID == ids[3] || model.sessions.activeSessionID == ids[4])
        #expect(model.activeGroup?.id == groups[2])
        #expect(model.workspace.group(groups[2])?.isCollapsed == false)

        model.focusAdjacentGroup(1)
        #expect(model.activeGroup?.id == groups[0])
        model.focusAdjacentGroup(-1)
        #expect(model.activeGroup?.id == groups[2])
    }

    @Test("⌘⇧U goes to the next session that waits: approvals before questions, after the active one")
    func nextWaiting() async throws {
        let (fixture, groups, ids) = try await workspace()
        let model = fixture.model
        let sessions = model.sessions
        model.sessions.focus(ids[0])
        #expect(!model.focusNextWaiting())

        let request = ApprovalRequest(id: "r", toolName: "Bash", command: "ls", explanation: nil)
        sessions.apply(
            .sessionStarted(agentSessionID: "a", model: nil, source: .startup), from: .claudeCode, to: ids[1])
        sessions.apply(.promptSubmitted(text: "x"), from: .claudeCode, to: ids[1])
        sessions.apply(.awaitingInput(message: nil), from: .claudeCode, to: ids[1])
        sessions.apply(
            .sessionStarted(agentSessionID: "b", model: nil, source: .startup), from: .claudeCode, to: ids[4])
        sessions.apply(.approvalRequested(request), from: .claudeCode, to: ids[4])
        model.workspace.toggleCollapsed(groups[2])

        #expect(model.focusNextWaiting())
        #expect(sessions.activeSessionID == ids[4])
        #expect(model.workspace.group(groups[2])?.isCollapsed == false)

        #expect(model.focusNextWaiting())
        #expect(sessions.activeSessionID == ids[1])
    }
}
