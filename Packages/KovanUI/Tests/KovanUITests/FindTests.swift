import Foundation
import KovanCore
import KovanTerminal
import Testing

@testable import KovanUI

/// Find in the tab in front, wherever the keyboard is (sdd 15.8).
@Suite("Find in the front tab")
@MainActor
struct FindTests {
    private let root = "/kovan-find-tests"

    /// A group with a shell and two files open in editors; the terminal is in front.
    struct Workspace {
        let fixture: StoreFixture
        let group: GroupID
        let terminal: SessionID
        let editors: (code: EditorID, readme: EditorID)
        let display: FakeEditorDisplay

        var model: AppModel { fixture.model }

        /// The find commands the terminal's surface was given.
        @MainActor var surfaceFinds: [TerminalFindAction] {
            (model.sessions.sessions[terminal]?.surface as? FakeSurface)?.findActions ?? []
        }

        /// The find commands the editor page was given.
        @MainActor var editorFinds: [FindCommand] {
            display.calls.compactMap { if case .find(let command) = $0 { command } else { nil } }
        }
    }

    private func workspace() async throws -> Workspace {
        let fixture = StoreFixture()
        let model = fixture.model
        let files = FakeTextFiles()
        let display = FakeEditorDisplay()
        model.textFiles = files
        model.editors.makeDisplay = { display }
        let group = model.newGroup(named: "api")
        let terminal = try await model.sessions.openShell(in: group, cwd: FileManager.default.temporaryDirectory)
        await files.put("let a = 1\n", at: "\(root)/a.swift")
        await files.put("# Başlık\n", at: "\(root)/README.md")
        let code = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        let readme = model.editors.open(URL(fileURLWithPath: "\(root)/README.md"), in: group)
        for id in [code, readme] {
            #expect(await eventually { model.editors.documents[id]?.phase == .ready })
        }
        model.sessions.focus(terminal)
        return Workspace(
            fixture: fixture, group: group, terminal: terminal, editors: (code, readme), display: display)
    }

    @Test("with a terminal in front every find command goes to its surface")
    func terminalInFront() async throws {
        let setup = try await workspace()
        #expect(setup.model.frontTab == .session(setup.terminal))
        #expect(setup.model.canFind)

        for command in FindCommand.allCases { setup.model.find(command) }

        #expect(setup.surfaceFinds == [.show, .next, .previous, .useSelection])
        #expect(setup.editorFinds.isEmpty)
    }

    @Test("a file opened by a single click in the explorer is searched although it was not given the keyboard")
    func editorOpenedWithoutFocus() async throws {
        let setup = try await workspace()
        // What a single click in the explorer does: the tab comes to the front, the keyboard stays.
        setup.model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: setup.group, focus: false)
        #expect(setup.model.frontTab == .editor(setup.editors.code))
        #expect(!setup.display.calls.contains(.focus))
        #expect(setup.model.canFind)

        setup.model.find(.show)
        setup.model.find(.next)

        #expect(setup.editorFinds == [.show, .next])
        #expect(setup.surfaceFinds.isEmpty, "the terminal behind the editor is not searched")
    }

    @Test("a Markdown file that shows its preview only gets its text beside it, then the search")
    func previewOnly() async throws {
        let setup = try await workspace()
        let readme = setup.editors.readme
        setup.model.focus(.editor(readme))
        setup.model.editors.setPreviewMode(readme, .preview)

        setup.model.find(.show)

        #expect(setup.model.editors.documents[readme]?.previewMode == .split)
        let tail = Array(setup.display.calls.suffix(2))
        #expect(tail == [.setPreview(readme, .split), .find(.show)])
        #expect(
            setup.model.editors.lastPreviewMode == .preview,
            "searching does not change the mode the next Markdown file opens in")

        // Side by side already: the mode stays.
        setup.model.find(.next)
        #expect(setup.display.calls.last == .find(.next))
        #expect(setup.model.editors.documents[readme]?.previewMode == .split)
    }

    @Test("a find key pressed in the page outside the editor comes back as the same command")
    func requestedByThePage() async throws {
        let setup = try await workspace()
        let readme = setup.editors.readme
        setup.model.focus(.editor(readme))
        setup.model.editors.setPreviewMode(readme, .preview)

        setup.display.onEvent?(.findRequested(.show))

        #expect(setup.model.editors.documents[readme]?.previewMode == .split)
        #expect(setup.editorFinds == [.show])
    }

    @Test("tabs without a search — the changes — and an empty window do not take find")
    func nothingToSearch() async throws {
        let setup = try await workspace()
        setup.model.changes.open(for: setup.terminal)
        setup.model.focus(.changes(setup.terminal))
        #expect(setup.model.frontTab == .changes(setup.terminal))
        #expect(!setup.model.canFind)

        setup.model.find(.show)
        #expect(setup.surfaceFinds.isEmpty)
        #expect(setup.editorFinds.isEmpty)

        let empty = StoreFixture().model
        #expect(!empty.canFind)
        empty.find(.show)
    }

    @Test("a file that is still loading is not searched")
    func loadingEditor() async throws {
        let setup = try await workspace()
        // Never put into the fake file store: the read fails and the editor shows the error.
        let missing = setup.model.editors.open(URL(fileURLWithPath: "\(root)/missing.swift"), in: setup.group)
        #expect(await eventually { setup.model.editors.documents[missing]?.phase != .loading })
        #expect(setup.model.frontTab == .editor(missing))
        #expect(!setup.model.canFind)
        setup.model.find(.show)
        #expect(setup.editorFinds.isEmpty)
    }
}
