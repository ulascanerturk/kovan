import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Pane layout across launches", .timeLimit(.minutes(1)))
@MainActor
struct PaneLayoutPersistenceTests {
    private let directory = FileManager.default.temporaryDirectory

    /// A model over the storage with one group of shells, the first in front.
    private func launch(_ storage: MemoryStorage, shells count: Int) async throws -> (AppModel, GroupID, [SessionID]) {
        let (model, _) = makeModel(storage)
        await model.restore()
        let group = model.newGroup(named: "proje")
        var ids: [SessionID] = []
        for _ in 0..<count { ids.append(try await model.sessions.openShell(in: group, cwd: directory)) }
        if let first = ids.first { model.sessions.focus(first) }
        return (model, group, ids)
    }

    private func stored(_ storage: MemoryStorage) async -> StoredPaneLayout? {
        await storage.paneLayout.flatMap(StoredPaneLayout.decode)
    }

    @Test("a relaunch brings back the tree, the dividers and the focused pane; the shells on screen start again")
    func relaunch() async throws {
        let storage = MemoryStorage()
        let (first, _, shells) = try await launch(storage, shells: 3)
        let (one, two, three) = (shells[0], shells[1], shells[2])
        first.splitPane(.sideBySide)
        first.splitPane(.stacked)
        first.setPaneRatio(0.3, at: [])
        first.sessions.focus(two)
        let tree = try #require(first.visibleLayout?.root)
        await first.shutdown()

        let (second, host) = makeModel(storage)
        #expect(await second.restore())
        let layout = try #require(second.visibleLayout)
        #expect(layout.root == tree)
        #expect(layout.tabs == [.session(one), .session(three), .session(two)])
        #expect(layout.focused == .session(two))
        #expect(!layout.isZoomed)
        #expect(await eventually { host.specs.count == 3 }, "every shell on screen gets a process")
    }

    @Test("the layout is written when it changes, once, and removed when the split ends")
    func writes() async throws {
        let storage = MemoryStorage()
        let (model, group, shells) = try await launch(storage, shells: 2)
        model.layout.flush()
        await model.writer.drain()
        #expect(await storage.paneLayoutSaves == 0, "no panes, nothing to write")

        model.splitPane(.sideBySide)
        model.layout.flush()
        await model.writer.drain()
        #expect(await storage.paneLayoutSaves == 1)
        let written = try #require(await stored(storage))
        #expect(written.groups[group]?.root.leaves.map(\.sessionID) == [shells[0], shells[1]])
        #expect(written.groups[group]?.focus?.sessionID == shells[0])

        // Zoom is not kept; a zoomed layout is the same document.
        model.togglePaneZoom()
        model.layout.flush()
        await model.writer.drain()
        #expect(await storage.paneLayoutSaves == 1)
        model.togglePaneZoom()

        model.closePane()
        await model.shutdown()
        #expect(await storage.paneLayoutSaves == 2)
        #expect(await storage.paneLayout == nil)
    }

    @Test("an editor's pane is not stored: the tree closes over it")
    func editorPane() async throws {
        let storage = MemoryStorage()
        let (model, group, shells) = try await launch(storage, shells: 2)
        let files = FakeTextFiles()
        await files.put("// a\n", at: "/kovan-pane-tests/a.swift")
        model.textFiles = files
        model.editors.makeDisplay = { FakeEditorDisplay() }
        let editor = model.editors.open(URL(fileURLWithPath: "/kovan-pane-tests/a.swift"), in: group, focus: true)
        #expect(await eventually { model.editors.documents[editor]?.phase == .ready })

        model.splitPane(.sideBySide)
        model.splitPane(.stacked)
        #expect(model.visibleLayout?.tabs == [.editor(editor), .session(shells[0]), .session(shells[1])])
        await model.shutdown()

        let written = try #require(await stored(storage))
        #expect(
            written.groups[group]?.root
                == .split(
                    axis: .sideBySide, ratio: 0.5, first: .leaf(StoredPane(session: shells[0])),
                    second: .leaf(StoredPane(session: shells[1]))))
        #expect(written.groups[group]?.focus == nil, "the editor had the focus")
    }

    @Test("a group whose only other pane is an editor stores nothing")
    func editorOnly() async throws {
        let storage = MemoryStorage()
        let (model, group, _) = try await launch(storage, shells: 1)
        let files = FakeTextFiles()
        await files.put("// a\n", at: "/kovan-pane-tests/a.swift")
        model.textFiles = files
        model.editors.makeDisplay = { FakeEditorDisplay() }
        let editor = model.editors.open(URL(fileURLWithPath: "/kovan-pane-tests/a.swift"), in: group, focus: true)
        #expect(await eventually { model.editors.documents[editor]?.phase == .ready })
        model.splitPane(.sideBySide)
        #expect(model.visibleLayout?.tabs.count == 2)
        await model.shutdown()
        #expect(await storage.paneLayout == nil)
    }

    @Test("a pane whose session is gone, or of a kind this version does not know, is dropped")
    func prunes() async throws {
        let storage = MemoryStorage()
        let (first, group, shells) = try await launch(storage, shells: 3)
        let (one, two, three) = (shells[0], shells[1], shells[2])
        await first.shutdown()

        let unknown = StoredPane(kind: "browser", id: UUID())
        let gone = StoredPane(session: SessionID(raw: UUID()))
        let tree: PaneNode<StoredPane> = .split(
            axis: .stacked, ratio: 0.4,
            first: .split(
                axis: .sideBySide, ratio: 0.5, first: .leaf(StoredPane(session: one)), second: .leaf(unknown)),
            second: .split(
                axis: .sideBySide, ratio: 0.6, first: .leaf(gone),
                second: .split(
                    axis: .stacked, ratio: 0.5, first: .leaf(StoredPane(session: two)),
                    second: .leaf(StoredPane(session: three)))))
        let document = StoredPaneLayout(groups: [group: StoredGroupPanes(root: tree, focus: gone)])
        await storage.setPaneLayout(try document.encoded())

        let (second, _) = makeModel(storage)
        #expect(await second.restore())
        let layout = try #require(second.paneLayouts[group])
        #expect(
            layout.root
                == .split(
                    axis: .stacked, ratio: 0.4, first: .leaf(.session(one)),
                    second: .split(
                        axis: .stacked, ratio: 0.5, first: .leaf(.session(two)), second: .leaf(.session(three)))))
    }

    @Test("a layout with one pane left, or with a tab twice, is not applied")
    func refusesBrokenTrees() async throws {
        let storage = MemoryStorage()
        let (first, group, shells) = try await launch(storage, shells: 2)
        await first.shutdown()
        let one = StoredPane(session: shells[0])
        let gone = StoredPane(session: SessionID(raw: UUID()))

        for tree: PaneNode<StoredPane> in [
            .split(axis: .sideBySide, ratio: 0.5, first: .leaf(one), second: .leaf(gone)),
            .split(axis: .sideBySide, ratio: 0.5, first: .leaf(one), second: .leaf(one)),
        ] {
            await storage.setPaneLayout(try StoredPaneLayout(groups: [group: StoredGroupPanes(root: tree)]).encoded())
            let (second, _) = makeModel(storage)
            #expect(await second.restore())
            #expect(second.paneLayouts.isEmpty)
            #expect(second.visibleLayout == nil)
        }
    }

    @Test("a layout that cannot be read does not keep the workspace from coming back")
    func corrupt() async throws {
        let storage = MemoryStorage()
        let (first, _, shells) = try await launch(storage, shells: 2)
        first.splitPane(.sideBySide)
        await first.shutdown()
        await storage.setPaneLayout(Data("{ not a layout".utf8))

        let (second, _) = makeModel(storage)
        #expect(await second.restore())
        #expect(Set(second.sessions.sessions.keys) == Set(shells))
        #expect(second.visibleLayout == nil)
        #expect(second.lastError == nil)

        // The next split replaces the unreadable document.
        second.splitPane(.sideBySide)
        await second.shutdown()
        #expect(await stored(storage)?.groups.count == 1)
    }

    @Test("without a repository the panes stay in memory")
    func inMemory() async throws {
        let fixture = StoreFixture()
        let model = fixture.model
        let group = model.newGroup(named: "proje")
        let one = try await model.sessions.openShell(in: group, cwd: directory)
        _ = try await model.sessions.openShell(in: group, cwd: directory)
        model.sessions.focus(one)
        model.splitPane(.sideBySide)
        model.layout.flush()
        #expect(model.visibleLayout != nil)
        #expect(model.lastStoredPaneLayout == nil)
        #expect(model.lastError == nil)
    }
}
