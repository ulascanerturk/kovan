import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Sidebar outline controller")
@MainActor
struct SidebarOutlineControllerTests {
    @Test("the outline shows groups and the sessions of expanded groups, and follows the stores")
    func followsStores() async throws {
        let model = StoreFixture().model
        let one = model.newGroup(named: "one")
        let two = model.newGroup(named: "two")
        var ids: [SessionID] = []
        for group in [one, one, two] {
            ids.append(try await model.sessions.openShell(in: group, cwd: FileManager.default.temporaryDirectory))
        }
        model.sessions.focus(ids[1])

        let controller = SidebarOutlineController(model: model)
        controller.start()
        #expect(controller.outline.numberOfRows == 5)
        #expect(controller.outline.selectedRow == 2)

        model.workspace.toggleCollapsed(one)
        try await Task.sleep(for: .milliseconds(50))
        #expect(controller.outline.numberOfRows == 3)

        model.workspace.toggleCollapsed(one)
        model.sessions.move(ids[1], to: two, at: 0)
        try await Task.sleep(for: .milliseconds(50))
        #expect(controller.outline.numberOfRows == 5)
        // The selection stays on the active session, now the first child of the second group.
        let selected = controller.outline.item(atRow: controller.outline.selectedRow) as? SidebarNode
        #expect(selected?.item == .session(ids[1]))
        #expect(controller.outline.selectedRow == 3)
    }
}
