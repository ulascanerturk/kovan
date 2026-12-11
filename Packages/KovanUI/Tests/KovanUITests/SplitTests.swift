import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Panes of a group", .timeLimit(.minutes(1)))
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

    /// The tabs of the panes on screen, in reading order.
    private func panes(_ model: AppModel) -> [TabRef] {
        model.visibleLayout?.tabs ?? []
    }

    /// The share of the first part of the split a path leads to.
    private func ratio(_ model: AppModel, at path: [PaneSide] = []) -> Double? {
        var node = model.visibleLayout?.root
        for side in path {
            guard case .split(_, _, let first, let second) = node else { return nil }
            node = side == .first ? first : second
        }
        guard case .split(_, let ratio, _, _) = node else { return nil }
        return ratio
    }

    @Test("⌘D gives the next tab a pane beside the one in front; both stay on screen as the focus moves")
    func pairs() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])

        model.splitPane(.sideBySide)
        let layout = try #require(model.visibleLayout)
        let pair: PaneNode<TabRef> = .split(
            axis: .sideBySide, ratio: 0.5, first: .leaf(.session(one)), second: .leaf(.session(two)))
        #expect(layout.root == pair)
        #expect(layout.focused == .session(one))
        #expect(model.isSplit)
        #expect(isOnScreen(one, model) && isOnScreen(two, model))

        model.sessions.focus(two)
        #expect(model.visibleLayout?.focused == .session(two))
        #expect(isOnScreen(one, model), "the other pane keeps drawing")
        #expect(model.sessions.activeSessionID == two)
    }

    @Test("splitting again splits the focused pane: three tabs on screen, in a tree")
    func tree() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two, three) = (setup.shells[0], setup.shells[1], setup.shells[2])

        model.splitPane(.sideBySide)
        model.splitPane(.stacked)
        let layout = try #require(model.visibleLayout)
        #expect(
            layout.root
                == .split(
                    axis: .sideBySide, ratio: 0.5,
                    first: .split(
                        axis: .stacked, ratio: 0.5, first: .leaf(.session(one)), second: .leaf(.session(three))),
                    second: .leaf(.session(two))))
        #expect(layout.focused == .session(one))
        #expect(isOnScreen(one, model) && isOnScreen(two, model) && isOnScreen(three, model))
    }

    @Test("with no tab left to show, the new pane gets a new shell, which takes the focus")
    func newShell() async throws {
        let setup = try await setup(shells: 2)
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])
        model.splitPane(.sideBySide)

        model.splitPane(.stacked)
        #expect(await eventually { panes(model).count == 3 })
        let tabs = panes(model)
        #expect(tabs.first == .session(one))
        #expect(tabs.last == .session(two))
        guard case .session(let opened) = tabs[1] else {
            Issue.record("the new pane is not a terminal")
            return
        }
        #expect(model.sessions.sessions[opened]?.meta.groupID == setup.group)
        #expect(model.visibleLayout?.focused == .session(opened))
        #expect(isOnScreen(one, model) && isOnScreen(two, model) && isOnScreen(opened, model))
        #expect(await eventually { model.pendingPane == nil })
    }

    @Test("a group shows six panes at most")
    func limit() async throws {
        let setup = try await setup(shells: 8)
        let model = setup.model
        for _ in 0..<5 { model.splitPane(.sideBySide) }
        #expect(panes(model).count == PaneLayout.maxPanes)
        #expect(!model.canSplit)
        #expect(!model.canOpenBeside(.session(setup.shells[7])))

        model.splitPane(.stacked)
        model.openBeside(.session(setup.shells[7]))
        #expect(panes(model).count == PaneLayout.maxPanes)
    }

    @Test("another tab of the group takes the focused pane; the tab it replaces goes to the background")
    func replaces() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two, three) = (setup.shells[0], setup.shells[1], setup.shells[2])
        model.splitPane(.sideBySide)

        model.sessions.focus(three)
        #expect(panes(model) == [.session(three), .session(two)])
        #expect(!isOnScreen(one, model))
        #expect(isOnScreen(two, model) && isOnScreen(three, model))
    }

    @Test("closing a pane keeps its tab; the pane beside it takes the space and the focus")
    func closePane() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two, three) = (setup.shells[0], setup.shells[1], setup.shells[2])
        model.splitPane(.sideBySide)
        model.splitPane(.stacked)
        #expect(panes(model) == [.session(one), .session(three), .session(two)])

        model.sessions.focus(three)
        model.closePane()
        #expect(panes(model) == [.session(one), .session(two)])
        #expect(model.sessions.activeSessionID == one, "the pane before it")
        #expect(model.sessions.sessions[three] != nil, "the tab stays in the strip")
        #expect(!isOnScreen(three, model))

        model.closePane()
        #expect(model.visibleLayout == nil, "one pane is no split")
        #expect(model.sessions.activeSessionID == two)
        #expect(!isOnScreen(one, model))
    }

    @Test("when the tab of the focused pane closes, a pane that is left takes the focus — no tab from outside")
    func closingFocusedTab() async throws {
        let setup = try await setup(shells: 4)
        let model = setup.model
        let (one, two, three, four) = (setup.shells[0], setup.shells[1], setup.shells[2], setup.shells[3])
        model.splitPane(.sideBySide)
        model.splitPane(.stacked)
        model.sessions.focus(three)

        await model.sessions.close(three)
        #expect(panes(model) == [.session(one), .session(two)])
        #expect(model.sessions.activeSessionID == one)
        #expect(!isOnScreen(four, model), "the last tab of the strip did not come in")

        model.sessions.focus(two)
        await model.sessions.close(two)
        #expect(model.visibleLayout == nil)
        #expect(model.sessions.activeSessionID == one, "the pane that was beside it, not the last tab")
        #expect(model.paneFocusAfterClose.isEmpty)
    }

    @Test("closing or moving away the tab of another pane ends that pane; the focus stays")
    func membership() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two, three) = (setup.shells[0], setup.shells[1], setup.shells[2])
        model.splitPane(.sideBySide)
        await model.sessions.close(two)
        #expect(model.visibleLayout == nil)
        #expect(model.sessions.activeSessionID == one)

        model.splitPane(.sideBySide)
        #expect(panes(model) == [.session(one), .session(three)])
        let other = model.newGroup(named: "öteki")
        model.sessions.move(three, to: other, at: 0)
        #expect(model.visibleLayout == nil)
        #expect(!isOnScreen(three, model))
        #expect(model.paneFocusAfterClose.isEmpty)
    }

    @Test("a terminal and an editor share the content area; the terminal keeps drawing while the editor has the focus")
    func terminalAndEditor() async throws {
        let setup = try await setup(shells: 1)
        let model = setup.model
        let one = setup.shells[0]
        let editor = await openFile("a.swift", setup)
        model.sessions.focus(one)

        model.splitPane(.sideBySide)
        #expect(panes(model) == [.session(one), .editor(editor)])

        model.editors.activate(editor, focus: true)
        #expect(model.visibleLayout?.focused == .editor(editor))
        #expect(isOnScreen(one, model), "not concealed by the editor beside it")

        // Back in the terminal: the editor stays in its pane and on the surface.
        model.sessions.focus(one)
        #expect(model.editors.activeEditorID == nil)
        #expect(panes(model) == [.session(one), .editor(editor)])
    }

    @Test("two editors never share the screen: the partner is a terminal, or a new shell opens beside")
    func noTwoEditors() async throws {
        let setup = try await setup(shells: 0)
        let model = setup.model
        let first = await openFile("a.swift", setup)
        let second = await openFile("b.md", setup)
        #expect(!model.canOpenBeside(.editor(first)), "the editor in front is b.md; a.swift would be a second editor")

        model.splitPane(.sideBySide)
        #expect(await eventually { model.visibleLayout != nil })
        let tabs = panes(model)
        #expect(tabs.first == .editor(second))
        guard tabs.count == 2, case .session(let opened) = tabs[1] else {
            Issue.record("the new pane is not a terminal")
            return
        }
        #expect(model.sessions.sessions[opened]?.meta.groupID == setup.group)
        #expect(model.visibleLayout?.focused == .session(opened), "the new shell has the focus")

        // The other editor, chosen while the terminal has the focus, takes the editor's pane.
        model.editors.activate(first)
        #expect(panes(model) == [.editor(first), .session(opened)])
        #expect(model.visibleLayout?.focused == .editor(first))
        #expect(isOnScreen(opened, model))
    }

    @Test("closing the editor of a pane gives the focus to the terminal beside it, not to another editor")
    func closingEditorPane() async throws {
        let setup = try await setup(shells: 1)
        let model = setup.model
        let one = setup.shells[0]
        let first = await openFile("a.swift", setup)
        let second = await openFile("b.md", setup)
        model.sessions.focus(one)
        model.splitPane(.sideBySide)
        #expect(panes(model) == [.session(one), .editor(first)])
        model.editors.activate(first, focus: true)

        model.editors.close(first)
        #expect(model.visibleLayout == nil)
        #expect(model.editors.activeEditorID == nil, "b.md stays a tab in the strip")
        #expect(model.editors.documents[second] != nil)
        #expect(model.sessions.activeSessionID == one)
        #expect(isOnScreen(one, model))
    }

    @Test("every group keeps its own panes; another group's tab takes them off the screen")
    func perGroup() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])
        model.splitPane(.sideBySide)

        let other = model.newGroup(named: "öteki")
        let lone = try await model.sessions.openShell(in: other, cwd: home)
        #expect(model.visibleLayout == nil)
        #expect(!isOnScreen(one, model) && !isOnScreen(two, model))
        #expect(isOnScreen(lone, model))

        model.sessions.focus(one)
        #expect(panes(model) == [.session(one), .session(two)])
        #expect(isOnScreen(two, model))
    }

    @Test("open beside: the chosen tab gets a pane beside the one in front and takes the focus")
    func openBeside() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two, three) = (setup.shells[0], setup.shells[1], setup.shells[2])
        #expect(!model.canOpenBeside(.session(one)), "not beside itself")

        model.openBeside(.session(three))
        #expect(panes(model) == [.session(one), .session(three)])
        #expect(model.sessions.activeSessionID == three)
        #expect(isOnScreen(one, model))
        #expect(!model.canOpenBeside(.session(three)), "it has a pane already")

        model.openBeside(.session(two))
        #expect(panes(model) == [.session(one), .session(three), .session(two)])
        #expect(model.sessions.activeSessionID == two)
    }

    @Test("a zoomed pane is alone on screen; the others stop drawing until the panes come back")
    func zoom() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])
        model.splitPane(.sideBySide)

        model.togglePaneZoom()
        #expect(model.isPaneZoomed)
        #expect(model.isSplit, "the panes are still there")
        #expect(isOnScreen(one, model) && !isOnScreen(two, model))
        #expect(model.isOnScreen(.session(one)) && !model.isOnScreen(.session(two)))

        // The tab of another pane: that pane is shown, still zoomed.
        model.sessions.focus(two)
        #expect(model.isPaneZoomed)
        #expect(isOnScreen(two, model) && !isOnScreen(one, model))

        model.togglePaneZoom()
        #expect(!model.isPaneZoomed)
        #expect(isOnScreen(one, model) && isOnScreen(two, model))
    }

    @Test("a new pane or a closed one ends the zoom")
    func zoomEnds() async throws {
        let setup = try await setup()
        let model = setup.model
        model.splitPane(.sideBySide)
        model.togglePaneZoom()
        model.splitPane(.stacked)
        #expect(!model.isPaneZoomed)
        #expect(panes(model).count == 3)

        model.togglePaneZoom()
        model.closePane()
        #expect(!model.isPaneZoomed)
        #expect(panes(model).count == 2)
    }

    @Test("zooming the editor's pane conceals the terminal beside it; it draws again when the panes come back")
    func zoomEditor() async throws {
        let setup = try await setup(shells: 1)
        let model = setup.model
        let one = setup.shells[0]
        let editor = await openFile("a.swift", setup)
        model.sessions.focus(one)
        model.splitPane(.sideBySide)
        model.editors.activate(editor, focus: true)
        #expect(isOnScreen(one, model))

        model.togglePaneZoom()
        #expect(!isOnScreen(one, model))
        model.togglePaneZoom()
        #expect(isOnScreen(one, model))
    }

    @Test("⌥⌘← / ⌥⌘→ walk the panes in reading order and wrap around")
    func adjacentPane() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two, three) = (setup.shells[0], setup.shells[1], setup.shells[2])
        model.splitPane(.sideBySide)
        model.splitPane(.stacked)

        model.focusAdjacentPane(1)
        #expect(model.sessions.activeSessionID == three)
        model.focusAdjacentPane(1)
        #expect(model.sessions.activeSessionID == two)
        model.focusAdjacentPane(1)
        #expect(model.sessions.activeSessionID == one)
        model.focusAdjacentPane(-1)
        #expect(model.sessions.activeSessionID == two)
        #expect(panes(model) == [.session(one), .session(three), .session(two)], "walking moves no pane")
    }

    @Test("each divider moves on its own and stays between a fifth and four fifths")
    func ratio() async throws {
        let setup = try await setup()
        let model = setup.model
        model.splitPane(.sideBySide)
        model.splitPane(.stacked)

        model.setPaneRatio(0.05, at: [])
        #expect(ratio(model) == 0.2)
        model.setPaneRatio(0.65, at: [.first])
        #expect(ratio(model, at: [.first]) == 0.65)
        #expect(ratio(model) == 0.2, "the other divider stays")
        model.setPaneRatio(3, at: [])
        #expect(ratio(model) == 0.8)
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
