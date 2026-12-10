import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Split of two tabs", .timeLimit(.minutes(1)))
@MainActor
struct SplitTests {
    private let home = FileManager.default.temporaryDirectory
    private let root = "/kovan-split-tests"

    /// One group with three shells (A, B, C, A in front), in-memory files and a fake editor page.
    private struct Setup {
        let fixture: StoreFixture
        let group: GroupID
        let shells: [SessionID]
        let display: FakeEditorDisplay
        var model: AppModel { fixture.model }
    }

    private func setup(shells count: Int = 3) async throws -> Setup {
        let fixture = StoreFixture()
        let model = fixture.model
        let files = FakeTextFiles()
        let display = FakeEditorDisplay()
        model.textFiles = files
        model.editors.makeDisplay = { display }
        let group = model.newGroup(named: "proje")
        var ids: [SessionID] = []
        for _ in 0..<count {
            ids.append(try await model.sessions.openShell(in: group, cwd: home))
            fixture.clock.advance(1)
        }
        for name in ["a.swift", "b.md"] { await files.put("// \(name)\n", at: "\(root)/\(name)") }
        if let first = ids.first { model.sessions.focus(first) }
        return Setup(fixture: fixture, group: group, shells: ids, display: display)
    }

    private func openFile(_ name: String, _ setup: Setup) async -> EditorID {
        let id = setup.model.editors.open(URL(fileURLWithPath: "\(root)/\(name)"), in: setup.group, focus: true)
        _ = await eventually { setup.model.editors.documents[id]?.phase == .ready }
        return id
    }

    private func isOnScreen(_ id: SessionID, _ model: AppModel) -> Bool {
        guard let session = model.sessions.sessions[id] else { return false }
        return session.isVisible && !session.surface.isRenderingPaused
    }

    @Test("⌘D pairs the tab in front with the next one; both stay on screen as the focus moves between them")
    func pairs() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])

        model.toggleSplit(.sideBySide)
        let split = try #require(model.visibleSplit)
        #expect(split.first == .session(one))
        #expect(split.second == .session(two))
        #expect(!split.focusesSecond)
        #expect(model.visibleSplitAxis == .sideBySide)
        #expect(isOnScreen(one, model) && isOnScreen(two, model))

        model.sessions.focus(two)
        #expect(model.visibleSplit?.focusesSecond == true)
        #expect(isOnScreen(one, model), "the other pane keeps drawing")
        #expect(model.sessions.activeSessionID == two)
    }

    @Test("another tab of the group takes the focused pane; the tab it replaces goes to the background")
    func replaces() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two, three) = (setup.shells[0], setup.shells[1], setup.shells[2])
        model.toggleSplit(.sideBySide)

        model.sessions.focus(three)
        let split = try #require(model.visibleSplit)
        #expect(split.first == .session(three))
        #expect(split.second == .session(two))
        #expect(!isOnScreen(one, model))
        #expect(isOnScreen(two, model) && isOnScreen(three, model))
    }

    @Test("the same shortcut again ends the split; the other one turns it")
    func toggles() async throws {
        let setup = try await setup()
        let model = setup.model
        let two = setup.shells[1]
        model.toggleSplit(.sideBySide)
        model.toggleSplit(.stacked)
        #expect(model.visibleSplitAxis == .stacked)

        model.toggleSplit(.stacked)
        #expect(model.visibleSplit == nil)
        #expect(!isOnScreen(two, model), "the tab that is not in front leaves the screen")
    }

    @Test("a terminal and an editor share the content area; the terminal keeps drawing while the editor has the focus")
    func terminalAndEditor() async throws {
        let setup = try await setup(shells: 1)
        let model = setup.model
        let one = setup.shells[0]
        let editor = await openFile("a.swift", setup)
        model.sessions.focus(one)

        model.toggleSplit(.sideBySide)
        #expect(model.visibleSplit?.second == .editor(editor))

        model.editors.activate(editor, focus: true)
        #expect(model.visibleSplit?.focusesSecond == true)
        #expect(isOnScreen(one, model), "not concealed by the editor beside it")

        // Back in the terminal: the editor stays in its pane and on the surface.
        model.sessions.focus(one)
        #expect(model.editors.activeEditorID == nil)
        #expect(model.visibleSplit?.second == .editor(editor))
    }

    @Test("two editors never share a split: the partner is a terminal, or a new shell opens beside")
    func noTwoEditors() async throws {
        let setup = try await setup(shells: 0)
        let model = setup.model
        let first = await openFile("a.swift", setup)
        let second = await openFile("b.md", setup)
        #expect(!model.canOpenBeside(.editor(first)), "the editor in front is b.md; a.swift would be a second editor")

        model.toggleSplit(.sideBySide)
        #expect(await eventually { model.visibleSplit != nil })
        let split = try #require(model.visibleSplit)
        #expect(split.first == .editor(second))
        guard case .session(let opened) = split.second else {
            Issue.record("the new pane is not a terminal")
            return
        }
        #expect(model.sessions.sessions[opened]?.meta.groupID == setup.group)
        #expect(split.focusesSecond, "the new shell has the focus")

        // The other editor, chosen while the terminal has the focus, takes the editor's pane.
        model.editors.activate(first)
        let replaced = try #require(model.visibleSplit)
        #expect(replaced.first == .editor(first))
        #expect(replaced.second == .session(opened))
        #expect(!replaced.focusesSecond)
        #expect(isOnScreen(opened, model))
    }

    @Test("every group keeps its own split; another group's tab takes both panes off the screen")
    func perGroup() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])
        model.toggleSplit(.sideBySide)

        let other = model.newGroup(named: "öteki")
        let lone = try await model.sessions.openShell(in: other, cwd: home)
        #expect(model.visibleSplit == nil)
        #expect(!isOnScreen(one, model) && !isOnScreen(two, model))
        #expect(isOnScreen(lone, model))

        model.sessions.focus(one)
        #expect(model.visibleSplit?.second == .session(two))
        #expect(isOnScreen(two, model))
    }

    @Test("closing or moving away a tab of the split ends it")
    func membership() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two, three) = (setup.shells[0], setup.shells[1], setup.shells[2])
        model.toggleSplit(.sideBySide)
        await model.sessions.close(two)
        #expect(model.visibleSplit == nil)

        model.sessions.focus(one)
        model.toggleSplit(.sideBySide)
        #expect(model.visibleSplit?.second == .session(three))
        let other = model.newGroup(named: "öteki")
        model.sessions.move(three, to: other, at: 0)
        #expect(model.visibleSplit == nil)
        #expect(!isOnScreen(three, model))
    }

    @Test("open beside: the chosen tab joins the one in front and takes the focus")
    func openBeside() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, three) = (setup.shells[0], setup.shells[2])
        #expect(!model.canOpenBeside(.session(one)), "not beside itself")

        model.openBeside(.session(three))
        let split = try #require(model.visibleSplit)
        #expect(split.first == .session(one))
        #expect(split.second == .session(three))
        #expect(model.sessions.activeSessionID == three)
        #expect(isOnScreen(one, model))
    }

    @Test("the divider stays between a fifth and four fifths")
    func ratio() async throws {
        let setup = try await setup()
        let model = setup.model
        model.toggleSplit(.sideBySide)
        model.setSplitRatio(0.05)
        #expect(model.visibleSplit?.ratio == 0.2)
        model.setSplitRatio(0.65)
        #expect(model.visibleSplit?.ratio == 0.65)
        model.setSplitRatio(3)
        #expect(model.visibleSplit?.ratio == 0.8)
    }

    @Test("an editor pane is put on the surface without coming to the front")
    func present() async throws {
        let setup = try await setup(shells: 1)
        let model = setup.model
        let first = await openFile("a.swift", setup)
        let second = await openFile("b.md", setup)
        model.sessions.focus(setup.shells[0])
        let before = setup.display.calls.count

        model.editors.present(first)
        #expect(setup.display.calls.dropFirst(before).contains(.show(first)))
        #expect(model.editors.activeEditorID == nil)
        model.editors.present(first)
        #expect(setup.display.calls.dropFirst(before).filter { $0 == .show(first) }.count == 1, "once is enough")
        _ = second
    }
}
