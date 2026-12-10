import Foundation
import KovanCore
import Testing

@testable import KovanUI

@Suite("Palette open files")
@MainActor
struct PaletteEditorTests {
    private let root = "/kovan-palette-files"

    /// Two groups with a shell each, three files open in editors, and the first group's terminal in front.
    struct Workspace {
        let fixture: StoreFixture
        let groups: (api: GroupID, web: GroupID)
        let terminal: SessionID
        let editors: (swift: EditorID, readme: EditorID, page: EditorID)
        let display: FakeEditorDisplay
    }

    private func workspace() async throws -> Workspace {
        let fixture = StoreFixture()
        let model = fixture.model
        let files = FakeTextFiles()
        let display = FakeEditorDisplay()
        model.textFiles = files
        model.editors.makeDisplay = { display }
        let api = model.newGroup(named: "ödeme-servisi")
        let web = model.newGroup(named: "web")
        let home = FileManager.default.temporaryDirectory
        let terminal = try await model.sessions.openShell(in: api, cwd: home)
        _ = try await model.sessions.openShell(in: web, cwd: home)
        await files.put("let a = 1\n", at: "\(root)/api/Sources/Ödeme.swift")
        await files.put("# Başlık\n", at: "\(root)/api/README.md")
        await files.put("<p></p>\n", at: "\(root)/web/index.html")
        let swift = model.editors.open(URL(fileURLWithPath: "\(root)/api/Sources/Ödeme.swift"), in: api)
        let readme = model.editors.open(URL(fileURLWithPath: "\(root)/api/README.md"), in: api)
        let page = model.editors.open(URL(fileURLWithPath: "\(root)/web/index.html"), in: web)
        for id in [swift, readme, page] {
            #expect(await eventually { model.editors.documents[id]?.phase == .ready })
        }
        display.onEvent?(.opened(swift, language: "Swift"))
        model.sessions.focus(terminal)
        return Workspace(
            fixture: fixture, groups: (api, web), terminal: terminal, editors: (swift, readme, page),
            display: display)
    }

    private func rows(_ palette: PaletteModel) -> [PaletteItem] {
        palette.sections.filter { $0.section == .files }.flatMap(\.rows).map(\.item)
    }

    @Test("every open file is listed with its folder, its group and whether it has unsaved changes")
    func lists() async throws {
        let setup = try await workspace()
        setup.display.onEvent?(.dirty(setup.editors.readme, true))
        let palette = PaletteModel(app: setup.fixture.model)
        palette.present()
        #expect(palette.sections.map(\.section).prefix(2) == [.terminals, .files])

        let items = rows(palette)
        #expect(items.map(\.title) == ["Ödeme.swift", "README.md", "index.html"])
        #expect(items[0].subtitle == "\(root)/api/Sources")
        #expect(items[0].detail == "ödeme-servisi")
        #expect(items[0].icon == .code)
        #expect(items[0].action == .openEditor(setup.editors.swift))
        let unsaved = Strings.text("editor.unsaved")
        #expect(items[1].detail == "ödeme-servisi · \(unsaved)")
        #expect(items[1].accessibilityLabel == "README.md, \(root)/api, ödeme-servisi, \(unsaved)")
        #expect(items[2].detail == "web")
    }

    @Test("files are found by name, folder, group and language, folded for Turkish")
    func searches() async throws {
        let setup = try await workspace()
        let palette = PaletteModel(app: setup.fixture.model)
        palette.present(scope: .files)
        palette.setQuery("odeme")
        #expect(rows(palette).first?.title == "Ödeme.swift")
        palette.setQuery("index")
        #expect(rows(palette).map(\.title) == ["index.html"])
        palette.setQuery("web")
        #expect(rows(palette).map(\.title) == ["index.html"])
        palette.setQuery("swift")
        #expect(rows(palette).first?.title == "Ödeme.swift")
        #expect(palette.sections.map(\.section) == [.files])
    }

    @Test("running a file closes the palette and brings its tab to the front with the keyboard, in its group")
    func runs() async throws {
        let setup = try await workspace()
        let model = setup.fixture.model
        let palette = PaletteModel(app: model)
        var dismissed = false
        palette.onDismiss = { dismissed = true }
        palette.present(scope: .files, query: "index")
        palette.runSelected()

        #expect(dismissed)
        #expect(model.editors.activeEditorID == setup.editors.page)
        #expect(model.activeGroup?.id == setup.groups.web)
        #expect(model.frontTab == .editor(setup.editors.page))
        #expect(setup.display.calls.suffix(2) == [.show(setup.editors.page), .focus])
        // The terminal of the other group is not taken as seen.
        #expect(model.sessions.activeSessionID == setup.terminal)

        // The file just run, in the group in front, comes first next time.
        palette.present(scope: .files)
        #expect(rows(palette).first?.title == "index.html")
    }

    @Test("with no file open the files scope says so")
    func empty() {
        let fixture = StoreFixture()
        let palette = PaletteModel(app: fixture.model)
        palette.present(scope: .files)
        #expect(palette.emptyState == .nothingOpen(.files))
        #expect(PaletteView.emptyStateKeys(.nothingOpen(.files)).title == "palette.empty.files.title")
        palette.setScope(.all)
        #expect(!palette.sections.contains { $0.section == .files })
    }
}
