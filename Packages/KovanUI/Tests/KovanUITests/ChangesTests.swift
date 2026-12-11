import Foundation
import KovanCore
import Testing
import os

@testable import KovanUI

/// `WorkingTreeDiffing` over memory: answers with what the test set and remembers what was asked.
final class FakeWorkingTrees: WorkingTreeDiffing {
    private struct State {
        var result: Result<WorkingTreeSnapshot, WorkingTreeDiffError>
        var requests: [URL] = []
    }

    private let state: OSAllocatedUnfairLock<State>

    init(_ result: Result<WorkingTreeSnapshot, WorkingTreeDiffError> = .success(FakeWorkingTrees.sample)) {
        state = OSAllocatedUnfairLock(initialState: State(result: result))
    }

    var requests: [URL] { state.withLock { $0.requests } }

    func answer(_ result: Result<WorkingTreeSnapshot, WorkingTreeDiffError>) {
        state.withLock { $0.result = result }
    }

    func snapshot(of directory: URL) async -> Result<WorkingTreeSnapshot, WorkingTreeDiffError> {
        state.withLock { state in
            state.requests.append(directory)
            return state.result
        }
    }

    static let root = URL(fileURLWithPath: "/kovan-changes-tests/repo")

    /// Two files: one changed, one new.
    static let sample = WorkingTreeSnapshot(
        root: root,
        files: [
            ChangedFile(
                path: "src/app.swift", status: .modified,
                hunks: [
                    ChangeHunk(
                        oldStart: 1, oldCount: 2, newStart: 1, newCount: 2, header: "func run()",
                        lines: [
                            ChangeLine(kind: .context, oldNumber: 1, newNumber: 1, text: "keep"),
                            ChangeLine(kind: .removed, oldNumber: 2, newNumber: nil, text: "old"),
                            ChangeLine(kind: .added, oldNumber: nil, newNumber: 2, text: "new"),
                        ])
                ]),
            ChangedFile(path: "docs/notes.md", status: .untracked),
        ])
}

@Suite("Changes tab", .timeLimit(.minutes(1)))
@MainActor
struct ChangesTests {
    private let home = FileManager.default.temporaryDirectory

    private struct Setup {
        let fixture: StoreFixture
        let trees: FakeWorkingTrees
        let group: GroupID
        let shells: [SessionID]
        var model: AppModel { fixture.model }
    }

    private func setup(shells count: Int = 2) async throws -> Setup {
        let fixture = StoreFixture()
        let trees = FakeWorkingTrees()
        fixture.model.workingTrees = trees
        fixture.model.changes.quietPeriod = .milliseconds(10)
        let group = fixture.model.newGroup(named: "proje")
        var ids: [SessionID] = []
        for _ in 0..<count { ids.append(try await fixture.model.sessions.openShell(in: group, cwd: home)) }
        if let first = ids.first { fixture.model.sessions.focus(first) }
        return Setup(fixture: fixture, trees: trees, group: group, shells: ids)
    }

    private func isOnScreen(_ id: SessionID, _ model: AppModel) -> Bool {
        guard let session = model.sessions.sessions[id] else { return false }
        return session.isVisible && !session.surface.isRenderingPaused
    }

    // MARK: Opening and closing

    @Test("⌥⌘G opens the changes beside their terminal, reads the working tree and leaves the terminal in front")
    func opensBeside() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])
        #expect(model.canToggleChanges && !model.isChangesOnScreen)

        model.toggleChanges()
        let pair: PaneNode<TabRef> = .split(
            axis: .sideBySide, ratio: 0.5, first: .leaf(.session(one)), second: .leaf(.changes(one)))
        #expect(model.visibleLayout?.root == pair)
        #expect(model.frontTab == .session(one), "the keyboard stays in the terminal")
        #expect(model.isChangesOnScreen && model.isChangesVisible(one))
        #expect(model.tabs(in: setup.group) == [.session(one), .session(two), .changes(one)])
        #expect(model.groupID(of: .changes(one)) == setup.group)
        #expect(isOnScreen(one, model))

        #expect(await eventually { model.changes.panes[one]?.phase == .loaded })
        #expect(model.changes.panes[one]?.snapshot == FakeWorkingTrees.sample)
        #expect(setup.trees.requests == [home], "the session's directory, once")
    }

    @Test("the same command closes changes that are on screen")
    func togglesClosed() async throws {
        let setup = try await setup()
        let model = setup.model
        model.toggleChanges()
        model.toggleChanges()
        #expect(model.changes.panes.isEmpty)
        #expect(model.visibleLayout == nil)
        #expect(model.frontTab == .session(setup.shells[0]))
        #expect(!model.isChangesOnScreen)
    }

    @Test("a changes tab can be the tab in front: the terminal goes behind it, ⌘W closes it and the terminal is back")
    func inFront() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.toggleChanges()

        model.focus(.changes(one))
        #expect(model.frontTab == .changes(one))
        #expect(model.isTerminalBehind)
        #expect(model.visibleLayout?.focused == .changes(one))
        #expect(isOnScreen(one, model), "the terminal is a pane beside it")
        #expect(model.activeGroup?.id == setup.group)

        // ⌥⌘W: the pane goes, the tab stays; the terminal beside it takes the focus.
        model.closePane()
        #expect(model.visibleLayout == nil)
        #expect(model.changes.panes[one] != nil)
        #expect(model.frontTab == .session(one))

        // Alone in front, the changes hide their terminal.
        model.focus(.changes(one))
        #expect(model.frontTab == .changes(one))
        #expect(!isOnScreen(one, model))
        #expect(model.isChangesVisible(one))

        model.closeActiveSession()
        #expect(model.changes.panes.isEmpty)
        #expect(model.frontTab == .session(one))
        #expect(isOnScreen(one, model))
        #expect(model.sessions.sessions[one] != nil, "⌘W closed the changes, not the terminal")
    }

    @Test("an editor in front and changes in front take each other's place")
    func editorAndChanges() async throws {
        let setup = try await setup(shells: 1)
        let model = setup.model
        let one = setup.shells[0]
        let files = FakeTextFiles()
        await files.put("// a\n", at: "/kovan-changes-tests/a.swift")
        model.textFiles = files
        model.editors.makeDisplay = { FakeEditorDisplay() }
        model.changes.open(for: one)

        let editor = model.editors.open(URL(fileURLWithPath: "/kovan-changes-tests/a.swift"), in: setup.group)
        #expect(model.frontTab == .editor(editor))
        model.focus(.changes(one))
        #expect(model.frontTab == .changes(one))
        #expect(model.editors.activeEditorID == nil)
        model.focus(.editor(editor))
        #expect(model.frontTab == .editor(editor))
        #expect(model.changes.activeID == nil)
        model.sessions.focus(one)
        #expect(model.frontTab == .session(one))
        #expect(!model.isTerminalBehind)
    }

    @Test("the changes go with their session")
    func closesWithSession() async throws {
        let setup = try await setup()
        let model = setup.model
        let (one, two) = (setup.shells[0], setup.shells[1])
        model.toggleChanges()
        model.focus(.changes(one))

        await model.sessions.close(one)
        #expect(model.changes.panes.isEmpty)
        #expect(model.changes.activeID == nil)
        #expect(model.paneLayouts.isEmpty)
        #expect(model.frontTab == .session(two))
    }

    @Test("where the group has no room for another pane, the changes come to the front as a tab")
    func noRoom() async throws {
        let setup = try await setup(shells: 7)
        let model = setup.model
        let one = setup.shells[0]
        for _ in 0..<5 { model.splitPane(.sideBySide) }
        #expect(model.visibleLayout?.root.count == PaneLayout.maxPanes)

        model.toggleChanges()
        #expect(model.frontTab == .changes(one))
        #expect(model.visibleLayout?.root.count == PaneLayout.maxPanes)
        #expect(model.visibleLayout?.contains(.changes(one)) == true)
    }

    // MARK: Staying fresh

    @Test("changes on screen are read again once the tree has been quiet; off screen they wait until shown")
    func staleness() async throws {
        let setup = try await setup()
        let model = setup.model
        let one = setup.shells[0]
        model.toggleChanges()
        #expect(await eventually { setup.trees.requests.count == 1 })

        for _ in 0..<3 { model.changesMayBeStale(one) }
        #expect(await eventually { setup.trees.requests.count == 2 }, "three reports, one read")
        try? await Task.sleep(for: .milliseconds(40))
        #expect(setup.trees.requests.count == 2)

        // Another group's tab in front: the panes are off screen.
        let other = model.newGroup(named: "öteki")
        let lone = try await model.sessions.openShell(in: other, cwd: home)
        #expect(!model.isChangesVisible(one))
        model.changesMayBeStale(one)
        try? await Task.sleep(for: .milliseconds(40))
        #expect(setup.trees.requests.count == 2, "nothing is read off screen")

        model.sessions.focus(one)
        #expect(await eventually { setup.trees.requests.count == 3 }, "read when they are shown again")
        _ = lone
    }

    @Test("a tool that ran and a turn that ended report the tree; a tool about to write names its files")
    func agentEvents() async throws {
        let setup = try await setup(shells: 1)
        let model = setup.model
        let one = setup.shells[0]
        model.toggleChanges()
        #expect(await eventually { setup.trees.requests.count == 1 })

        let input = ToolInputSummary(fileExtension: "swift", writtenPaths: ["src/app.swift", "/abs/other.swift"])
        model.sessions.apply(.toolWillRun(name: "Edit", input: input), from: .claudeCode, to: one)
        let written = model.writtenFiles(of: one)
        #expect(written.contains(home.appendingPathComponent("src/app.swift").standardizedFileURL.path))
        #expect(written.contains("/abs/other.swift"))
        #expect(setup.trees.requests.count == 1, "nothing changed yet")

        model.sessions.apply(.toolDidRun(name: "Edit", ok: true), from: .claudeCode, to: one)
        #expect(await eventually { setup.trees.requests.count == 2 })
        model.sessions.apply(.turnCompleted, from: .claudeCode, to: one)
        #expect(await eventually { setup.trees.requests.count == 3 })
    }

    @Test("a session remembers a bounded number of written files")
    func writtenFilesAreBounded() async throws {
        let setup = try await setup(shells: 1)
        let session = try #require(setup.model.sessions.sessions[setup.shells[0]])
        setup.model.sessions.noteWrittenFiles((0..<3000).map { "/abs/f\($0).txt" }, in: session)
        #expect(session.writtenFiles.count <= SessionStore.writtenFilesLimit + 2)
        #expect(session.writtenFiles.contains("/abs/f0.txt"))
    }

    @Test("a failed read shows why; the next read can succeed")
    func failure() async throws {
        let setup = try await setup(shells: 1)
        let model = setup.model
        let one = setup.shells[0]
        setup.trees.answer(.failure(.notARepository))
        model.toggleChanges()
        #expect(await eventually { model.changes.panes[one]?.phase == .failed(.notARepository) })
        #expect(model.changes.panes[one]?.snapshot == nil)

        setup.trees.answer(.success(FakeWorkingTrees.sample))
        model.changes.refresh(one)
        #expect(await eventually { model.changes.panes[one]?.phase == .loaded })
        for error in [WorkingTreeDiffError.gitNotFound, .notARepository, .timedOut, .failed("x")] {
            #expect(!ChangesPaneView.text(for: error).isEmpty)
        }
    }

    @Test("without a service the pane says there is nothing to read")
    func noService() async throws {
        let fixture = StoreFixture()
        let group = fixture.model.newGroup(named: "g")
        let one = try await fixture.model.sessions.openShell(in: group, cwd: home)
        fixture.model.toggleChanges()
        #expect(fixture.model.changes.panes[one]?.phase == .failed(.notARepository))
    }

    // MARK: What is drawn

    @Test("files the session's agent wrote come first; a rename counts by its old name too")
    func attribution() {
        let root = URL(fileURLWithPath: "/kovan-changes-tests/repo")
        let files = [
            ChangedFile(path: "z-last.txt", status: .modified),
            ChangedFile(path: "b/renamed.txt", oldPath: "a/original.txt", status: .renamed),
            ChangedFile(path: "a/touched.txt", status: .modified),
            ChangedFile(path: "a/other.txt", status: .untracked),
        ]
        let snapshot = WorkingTreeSnapshot(root: root, files: files)
        let written: Set<String> = [
            "/kovan-changes-tests/repo/a/touched.txt", "/kovan-changes-tests/repo/a/original.txt",
        ]
        let sections = ChangesPresentation.sections(of: snapshot, writtenFiles: written)
        #expect(sections.own.map(\.path) == ["a/touched.txt", "b/renamed.txt"])
        #expect(sections.other.map(\.path) == ["a/other.txt", "z-last.txt"])

        let none = ChangesPresentation.sections(of: snapshot, writtenFiles: [])
        #expect(none.own.isEmpty && none.other.count == 4)
    }

    @Test("a file is the same file through a symbolic link in its path")
    func pathForms() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("kovan-forms-\(UUID().uuidString)")
        try FileManager.default.createDirectory(
            at: directory.appendingPathComponent("real"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createSymbolicLink(
            at: directory.appendingPathComponent("link"), withDestinationURL: directory.appendingPathComponent("real"))
        try Data().write(to: directory.appendingPathComponent("real/file.txt"))

        // The agent named the file through the link; git names it under the real directory.
        let written = Set(ChangesPresentation.pathForms(of: directory.appendingPathComponent("link/file.txt")))
        let file = ChangedFile(path: "file.txt", status: .modified)
        #expect(
            ChangesPresentation.isWritten(file, root: directory.appendingPathComponent("real"), writtenFiles: written))
        let stranger = ChangedFile(path: "no.txt", status: .modified)
        #expect(!ChangesPresentation.isWritten(stranger, root: directory, writtenFiles: written))
    }

    @Test("side by side pairs removed lines with the added ones that follow; the rest stands alone")
    func sideRows() {
        func line(_ kind: ChangeLine.Kind, _ old: Int?, _ new: Int?) -> ChangeLine {
            ChangeLine(kind: kind, oldNumber: old, newNumber: new, text: "\(old ?? 0)/\(new ?? 0)")
        }
        let hunk = ChangeHunk(
            oldStart: 1, oldCount: 5, newStart: 1, newCount: 5,
            lines: [
                line(.context, 1, 1), line(.removed, 2, nil), line(.removed, 3, nil), line(.added, nil, 2),
                line(.context, 4, 3), line(.added, nil, 4), line(.added, nil, 5), line(.removed, 5, nil),
            ])
        let rows = ChangesPresentation.sideRows(of: hunk)
        #expect(rows.map { $0.old?.oldNumber } == [1, 2, 3, 4, nil, nil, 5])
        #expect(rows.map { $0.new?.newNumber } == [1, 2, nil, 3, 4, 5, nil])
        #expect(Set(rows.map(\.id)).count == rows.count)
    }

    @Test("large and contentless files start folded; a click unfolds and folds")
    func folding() throws {
        let store = ChangesStore()
        let id = SessionID(raw: UUID())
        let pane = store.open(for: id)
        let small = try #require(FakeWorkingTrees.sample.files.first)
        let lines = (1...(ChangesPane.largeFileLines + 1)).map {
            ChangeLine(kind: .added, oldNumber: nil, newNumber: $0, text: "x")
        }
        let large = ChangedFile(
            path: "big.txt", status: .untracked,
            hunks: [ChangeHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: lines.count, lines: lines)])
        let binary = ChangedFile(path: "logo.png", status: .modified, isBinary: true)
        #expect(pane.isExpanded(small))
        #expect(!pane.isExpanded(large))
        #expect(!pane.isExpanded(binary))

        store.toggle(large, in: id)
        #expect(pane.isExpanded(large))
        store.toggle(small, in: id)
        #expect(!pane.isExpanded(small))
        store.toggle(small, in: id)
        #expect(pane.isExpanded(small))
        #expect(store.open(for: id) === pane, "one pane per session")
    }

    @Test("the side assistant reads the changes in front as text")
    func assistantContext() async throws {
        let setup = try await setup(shells: 1)
        let model = setup.model
        let one = setup.shells[0]
        model.toggleChanges()
        #expect(await eventually { model.changes.panes[one]?.phase == .loaded })
        model.focus(.changes(one))

        let source = try #require(model.assistantContextSource)
        #expect(source.kind == .changes)
        let context = try #require(await model.readAssistantContext(source))
        #expect(context.text.contains("=== src/app.swift (modified)"))
        #expect(context.text.contains("-old"))
        #expect(context.text.contains("+new"))
        #expect(ChangesPresentation.text(of: FakeWorkingTrees.sample, maxLines: 2).split(separator: "\n").count == 2)
    }

    // MARK: Across launches

    @Test("a changes pane is stored by its session and comes back beside its terminal")
    func persists() async throws {
        let storage = MemoryStorage()
        let (first, _) = makeModel(storage)
        first.workingTrees = FakeWorkingTrees()
        await first.restore()
        let group = first.newGroup(named: "proje")
        let one = try await first.sessions.openShell(in: group, cwd: home)
        _ = try await first.sessions.openShell(in: group, cwd: home)
        first.sessions.focus(one)
        first.toggleChanges()
        await first.shutdown()

        let stored = try #require(await storage.paneLayout.flatMap(StoredPaneLayout.decode))
        #expect(stored.groups[group]?.root.leaves == [StoredPane(session: one), StoredPane(changesOf: one)])

        let trees = FakeWorkingTrees()
        let (second, _) = makeModel(storage)
        second.workingTrees = trees
        #expect(await second.restore())
        #expect(second.changes.panes[one] != nil)
        #expect(second.visibleLayout?.tabs == [.session(one), .changes(one)])
        #expect(second.frontTab == .session(one))
        #expect(await eventually { trees.requests.count == 1 }, "read when it comes on screen")
    }

    @Test("a stored changes pane whose session is gone is dropped")
    func orphanIsDropped() async throws {
        let storage = MemoryStorage()
        let (first, _) = makeModel(storage)
        await first.restore()
        let group = first.newGroup(named: "proje")
        let one = try await first.sessions.openShell(in: group, cwd: home)
        let two = try await first.sessions.openShell(in: group, cwd: home)
        await first.shutdown()

        let gone = SessionID(raw: UUID())
        let tree: PaneNode<StoredPane> = .split(
            axis: .sideBySide, ratio: 0.5, first: .leaf(StoredPane(session: one)),
            second: .split(
                axis: .stacked, ratio: 0.5, first: .leaf(StoredPane(changesOf: gone)),
                second: .leaf(StoredPane(session: two))))
        await storage.setPaneLayout(try StoredPaneLayout(groups: [group: StoredGroupPanes(root: tree)]).encoded())

        let (second, _) = makeModel(storage)
        #expect(await second.restore())
        #expect(second.paneLayouts[group]?.tabs == [.session(one), .session(two)])
        #expect(second.changes.panes.isEmpty)
    }
}
