import AppKit
import Foundation
import KovanCore
import Testing

@testable import KovanUI

/// Stands in for the Monaco page: records the calls and answers `requestSave` like the page does.
@MainActor
final class FakeEditorDisplay: EditorDisplaying {
    enum Call: Equatable {
        case open(EditorID, path: String, text: String)
        case show(EditorID)
        case focus
        case close(EditorID)
        case replace(EditorID, text: String)
        case requestSave(EditorID)
        case markSaved(EditorID, version: Int)
        case setPreview(EditorID, EditorPreviewMode)
        case find(FindCommand)
    }

    let view = NSView()
    var onEvent: (@MainActor (EditorDisplayEvent) -> Void)?
    private(set) var calls: [Call] = []
    /// The text each model holds, and its version.
    var texts: [EditorID: String] = [:]
    var versions: [EditorID: Int] = [:]

    func open(_ id: EditorID, path: String, text: String) {
        calls.append(.open(id, path: path, text: text))
        texts[id] = text
        versions[id] = 1
    }

    func show(_ id: EditorID) { calls.append(.show(id)) }
    func focus() { calls.append(.focus) }
    func close(_ id: EditorID) { calls.append(.close(id)) }

    func replace(_ id: EditorID, text: String) {
        calls.append(.replace(id, text: text))
        texts[id] = text
        versions[id, default: 1] += 1
        onEvent?(.dirty(id, false))
    }

    func requestSave(_ id: EditorID) {
        calls.append(.requestSave(id))
        onEvent?(.save(id, text: texts[id] ?? "", version: versions[id] ?? 1))
    }

    func markSaved(_ id: EditorID, version: Int) {
        calls.append(.markSaved(id, version: version))
        if versions[id] == version { onEvent?(.dirty(id, false)) }
    }

    func setPreview(_ id: EditorID, mode: EditorPreviewMode) { calls.append(.setPreview(id, mode)) }

    func find(_ command: FindCommand) { calls.append(.find(command)) }

    func text(of id: EditorID) async -> String? { texts[id] }

    /// The user types: the text changes and the page reports unsaved changes.
    func type(_ text: String, in id: EditorID) {
        texts[id] = text
        versions[id, default: 1] += 1
        onEvent?(.dirty(id, true))
    }
}

/// Files in memory with stamps that change on every write.
actor FakeTextFiles: TextFileStoring {
    private var files: [String: (text: String, stamp: TextFileStamp)] = [:]
    private var tick = 0.0
    private(set) var writes: [(path: String, text: String)] = []
    var failure: TextFileError?

    func put(_ text: String, at path: String) {
        tick += 1
        files[path] = (text, TextFileStamp(modified: Date(timeIntervalSince1970: tick), size: text.utf8.count))
    }

    func contents(of path: String) -> String? { files[path]?.text }

    func fail(with error: TextFileError?) { failure = error }

    func read(_ url: URL) throws(TextFileError) -> TextFileContents {
        if let failure { throw failure }
        guard let file = files[url.path] else { throw .notFound }
        return TextFileContents(text: file.text, stamp: file.stamp)
    }

    func stamp(of url: URL) -> TextFileStamp? { files[url.path]?.stamp }

    func write(_ text: String, to url: URL, byteOrderMark: Bool, expecting expected: TextFileStamp?)
        throws(TextFileError) -> TextFileStamp
    {
        if let expected, files[url.path]?.stamp != expected { throw .changedOnDisk }
        put(text, at: url.path)
        writes.append((url.path, text))
        return files[url.path]!.stamp
    }
}

@Suite("Editor tabs")
@MainActor
struct EditorStoreTests {
    private let home = FileManager.default.temporaryDirectory
    private let root = "/kovan-editor-tests"

    /// What every test starts from.
    struct Workspace {
        let fixture: StoreFixture
        let group: GroupID
        let sessions: [SessionID]
        let files: FakeTextFiles
        let display: FakeEditorDisplay
    }

    /// A model with one group holding two shell tabs, in-memory files and a fake editor page.
    private func workspace() async throws -> Workspace {
        let fixture = StoreFixture()
        let model = fixture.model
        let files = FakeTextFiles()
        let display = FakeEditorDisplay()
        model.textFiles = files
        model.editors.makeDisplay = { display }
        let group = model.newGroup(named: "proje")
        var ids: [SessionID] = []
        for _ in 0..<2 {
            ids.append(try await model.sessions.openShell(in: group, cwd: home))
            fixture.clock.advance(1)
        }
        await files.put("let a = 1\n", at: "\(root)/a.swift")
        await files.put("# Başlık\n", at: "\(root)/README.md")
        return Workspace(fixture: fixture, group: group, sessions: ids, files: files, display: display)
    }

    private func ready(_ model: AppModel, _ id: EditorID) async -> Bool {
        await eventually { model.editors.documents[id]?.phase == .ready }
    }

    @Test("opening a file puts it in front, hides the terminal, and loads it into the page")
    func opens() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let sessions = setup.sessions
        let display = setup.display
        let model = fixture.model
        let id = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group, focus: true)

        #expect(model.editors.activeEditorID == id)
        #expect(model.activeGroup?.id == group)
        #expect(model.sessions.activeSessionID == sessions[1])
        #expect(model.sessions.sessions[sessions[1]]?.isVisible == false)
        #expect(model.sessions.sessions[sessions[1]]?.surface.isRenderingPaused == true)
        #expect(await ready(model, id))
        #expect(display.calls == [.open(id, path: "\(root)/a.swift", text: "let a = 1\n"), .show(id), .focus])
        #expect(model.editors.documents[id]?.title == "a.swift")
        #expect(model.tabs(in: group) == [.session(sessions[0]), .session(sessions[1]), .editor(id)])
    }

    @Test("a file already open in the group comes to the front instead of opening twice")
    func opensOnce() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let model = fixture.model
        let first = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        let other = model.editors.open(URL(fileURLWithPath: "\(root)/README.md"), in: group)
        let again = model.editors.open(URL(fileURLWithPath: "\(root)/./a.swift"), in: group)
        #expect(again == first)
        #expect(model.editors.activeEditorID == first)
        #expect(model.editors.documents(in: group).map(\.id) == [first, other])
    }

    @Test("focusing a terminal takes the content area back and shows it again")
    func terminalTakesFront() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let sessions = setup.sessions
        let model = fixture.model
        model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        model.sessions.focus(sessions[0])
        #expect(model.editors.activeEditorID == nil)
        #expect(model.sessions.sessions[sessions[0]]?.isVisible == true)
        #expect(model.editors.documents(in: group).count == 1)
    }

    @Test("⌘] and ⌘[ walk terminals and editors of the group alike")
    func navigation() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let sessions = setup.sessions
        let model = fixture.model
        let editor = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        #expect(await ready(model, editor))

        model.focusAdjacentTab(1)
        #expect(model.editors.activeEditorID == nil)
        #expect(model.sessions.activeSessionID == sessions[0])
        model.focusAdjacentTab(-1)
        #expect(model.editors.activeEditorID == editor)
        model.focusAdjacentTab(-1)
        #expect(model.editors.activeEditorID == nil)
        #expect(model.sessions.activeSessionID == sessions[1])
    }

    @Test("⌘W closes the editor in front; the terminal comes back when no editor of the group is left")
    func closes() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let sessions = setup.sessions
        let display = setup.display
        let model = fixture.model
        let first = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        let second = model.editors.open(URL(fileURLWithPath: "\(root)/README.md"), in: group)
        #expect(await ready(model, second))

        model.closeActiveSession()
        #expect(model.editors.activeEditorID == first)
        #expect(display.calls.contains(.close(second)))
        model.closeActiveSession()
        #expect(model.editors.activeEditorID == nil)
        #expect(model.sessions.activeSessionID == sessions[1])
        #expect(model.sessions.sessions[sessions[1]]?.isVisible == true)
        #expect(model.sessions.sessions.count == 2)
    }

    @Test("unsaved changes are asked about before closing; saving then closes")
    func confirmsClose() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let files = setup.files
        let display = setup.display
        let model = fixture.model
        var asked: [EditorID] = []
        model.editors.onConfirmClose = { asked.append($0) }
        let id = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        #expect(await ready(model, id))
        display.type("let a = 2\n", in: id)
        #expect(model.editors.documents[id]?.isDirty == true)
        #expect(model.editors.unsavedDocuments.map(\.id) == [id])
        #expect(model.busySessionCount(in: group) == 1)

        model.closeActiveSession()
        #expect(asked == [id])
        #expect(model.editors.documents[id] != nil)

        model.editors.saveAndClose(id)
        #expect(await eventually { model.editors.documents[id] == nil })
        #expect(await files.contents(of: "\(root)/a.swift") == "let a = 2\n")
    }

    @Test("saving writes the page's text and clears the unsaved mark")
    func saves() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let files = setup.files
        let display = setup.display
        let model = fixture.model
        let id = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        #expect(await ready(model, id))
        display.type("let a = 3\n", in: id)
        model.saveActiveEditor()
        #expect(await eventually { model.editors.documents[id]?.isDirty == false })
        #expect(await files.contents(of: "\(root)/a.swift") == "let a = 3\n")
        #expect(display.calls.contains(.markSaved(id, version: 2)))
        #expect(model.editors.documents[id]?.notice == nil)
    }

    @Test("a file changed on disk is not overwritten; overwrite and reload resolve it")
    func conflict() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let files = setup.files
        let display = setup.display
        let model = fixture.model
        let id = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        #expect(await ready(model, id))
        display.type("mine\n", in: id)
        await files.put("theirs\n", at: "\(root)/a.swift")

        model.editors.save(id)
        #expect(await eventually { model.editors.documents[id]?.notice == .changedOnDisk })
        #expect(await files.contents(of: "\(root)/a.swift") == "theirs\n")

        model.editors.overwrite(id)
        #expect(await eventually { model.editors.documents[id]?.notice == nil })
        #expect(await files.contents(of: "\(root)/a.swift") == "mine\n")

        await files.put("theirs again\n", at: "\(root)/a.swift")
        display.type("mine again\n", in: id)
        model.editors.save(id)
        #expect(await eventually { model.editors.documents[id]?.notice == .changedOnDisk })
        model.editors.reload(id)
        #expect(await eventually { model.editors.documents[id]?.notice == nil })
        #expect(display.calls.contains(.replace(id, text: "theirs again\n")))
        #expect(model.editors.documents[id]?.isDirty == false)
    }

    @Test("an editor without unsaved changes reads its file again when shown after it changed on disk")
    func refreshesOnShow() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let sessions = setup.sessions
        let files = setup.files
        let display = setup.display
        let model = fixture.model
        let id = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        #expect(await ready(model, id))
        model.sessions.focus(sessions[0])
        await files.put("let a = 9\n", at: "\(root)/a.swift")
        model.editors.activate(id)
        #expect(await eventually { display.calls.contains(.replace(id, text: "let a = 9\n")) })
    }

    @Test("a file that cannot be read shows why; it never reaches the page")
    func failure() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let files = setup.files
        let display = setup.display
        let model = fixture.model
        await files.fail(with: .notText)
        let id = model.editors.open(URL(fileURLWithPath: "\(root)/image.png"), in: group)
        #expect(await eventually { model.editors.documents[id]?.phase == .failed(.notText) })
        #expect(display.calls.isEmpty)
        let missing = model.editors.open(URL(fileURLWithPath: "\(root)/missing.txt"), in: group)
        await files.fail(with: nil)
        #expect(await eventually { model.editors.documents[missing]?.phase != .loading })
    }

    @Test("files open from a local explorer only, in the session's group")
    func fromExplorer() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let sessions = setup.sessions
        let model = fixture.model
        model.openInEditor("\(root)/a.swift", from: sessions[0])
        #expect(model.editors.activeDocument?.groupID == group)
        model.sessions.focus(sessions[0])
        fixture.host.processes[0].watcher.setForeground(
            ProcessInfoSnapshot(pid: 90, parentPID: 4242, name: "ssh", arguments: ["ssh", "dev@box"]))
        await fixture.settle()
        #expect(model.sessions.sessions[sessions[0]]?.explorerLocation.isRemote == true)
        model.openInEditor("\(root)/README.md", from: sessions[0])
        #expect(model.editors.activeEditorID == nil)
    }

    @Test("removing a group closes its editors")
    func removeGroup() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let model = fixture.model
        model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        await model.removeGroup(group)
        #expect(model.editors.documents.isEmpty)
        #expect(model.editors.activeEditorID == nil)
    }

    @Test("the page restarting opens every file again and says when unsaved changes were lost")
    func restarted() async throws {
        let setup = try await workspace()
        let fixture = setup.fixture
        let group = setup.group
        let display = setup.display
        let model = fixture.model
        let id = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        #expect(await ready(model, id))
        display.type("lost\n", in: id)
        display.onEvent?(.restarted)
        #expect(await ready(model, id))
        #expect(model.editors.documents[id]?.notice == .editorRestarted)
        #expect(model.editors.documents[id]?.isDirty == false)
        #expect(display.calls.filter { if case .open = $0 { true } else { false } }.count == 2)
    }
}

@Suite("Markdown preview")
@MainActor
struct MarkdownPreviewTests {
    private let root = "/kovan-preview-tests"

    private func model() async -> (AppModel, GroupID, FakeEditorDisplay) {
        let fixture = StoreFixture()
        let model = fixture.model
        let files = FakeTextFiles()
        let display = FakeEditorDisplay()
        model.textFiles = files
        model.editors.makeDisplay = { display }
        let group = model.newGroup(named: "proje")
        await files.put("# Başlık\n", at: "\(root)/docs/README.md")
        await files.put("# Mimari\n", at: "\(root)/docs/architecture.md")
        await files.put("let a = 1\n", at: "\(root)/a.swift")
        return (model, group, display)
    }

    @Test("only Markdown files have a preview")
    func supports() {
        let group = GroupID()
        for name in ["README.md", "notes.MARKDOWN", "page.mdx", "x.mdown", "y.mkd"] {
            #expect(EditorDocument(url: URL(fileURLWithPath: "/p/\(name)"), groupID: group).supportsPreview, "\(name)")
        }
        for name in ["a.swift", "md", "README.txt", "readme.md.bak"] {
            #expect(!EditorDocument(url: URL(fileURLWithPath: "/p/\(name)"), groupID: group).supportsPreview, "\(name)")
        }
    }

    @Test("the mode reaches the page; ⇧⌘V switches between text and preview; the last mode carries over")
    func modes() async throws {
        let (model, group, display) = await model()
        let readme = model.editors.open(URL(fileURLWithPath: "\(root)/docs/README.md"), in: group)
        #expect(await eventually { model.editors.documents[readme]?.phase == .ready })
        #expect(model.editors.documents[readme]?.previewMode == .editor)
        #expect(!display.calls.contains { if case .setPreview = $0 { true } else { false } })

        model.togglePreviewOfActiveEditor()
        #expect(model.editors.documents[readme]?.previewMode == .preview)
        #expect(display.calls.last == .setPreview(readme, .preview))
        model.editors.setPreviewMode(readme, .split)
        #expect(display.calls.last == .setPreview(readme, .split))
        model.togglePreviewOfActiveEditor()
        #expect(model.editors.documents[readme]?.previewMode == .preview)

        let other = model.editors.open(URL(fileURLWithPath: "\(root)/docs/architecture.md"), in: group)
        #expect(await eventually { model.editors.documents[other]?.phase == .ready })
        #expect(model.editors.documents[other]?.previewMode == .preview)
        #expect(display.calls.contains(.setPreview(other, .preview)))
        #expect(model.canTogglePreview)

        let code = model.editors.open(URL(fileURLWithPath: "\(root)/a.swift"), in: group)
        #expect(await eventually { model.editors.documents[code]?.phase == .ready })
        #expect(!model.canTogglePreview)
        model.togglePreviewOfActiveEditor()
        #expect(model.editors.documents[code]?.previewMode == .editor)
    }

    @Test("links: web and mail open outside, paths open in an editor tab, anchors and other schemes stay")
    func links() async throws {
        let group = GroupID()
        let document = EditorDocument(url: URL(fileURLWithPath: "\(root)/docs/README.md"), groupID: group)
        func target(_ href: String) -> EditorStore.LinkTarget? { EditorStore.linkTarget(href, from: document) }

        #expect(target("https://example.com/a?b=1") == .external(URL(string: "https://example.com/a?b=1")!))
        #expect(target("mailto:dev@example.com") == .external(URL(string: "mailto:dev@example.com")!))
        #expect(target("architecture.md#katmanlar") == .file(URL(fileURLWithPath: "\(root)/docs/architecture.md")))
        #expect(target("../a.swift") == .file(URL(fileURLWithPath: "\(root)/a.swift")))
        #expect(target("/etc/hosts") == .file(URL(fileURLWithPath: "/etc/hosts")))
        #expect(target("%C3%B6rnek%20dosya.md") == .file(URL(fileURLWithPath: "\(root)/docs/örnek dosya.md")))
        for ignored in [
            "#yapılacaklar", "", "javascript:alert(1)", "file:///etc/passwd", "ftp://x/y", "//evil.example/x",
        ] {
            #expect(target(ignored) == nil, "\(ignored)")
        }
    }

    @Test("a clicked link is followed from the page's event")
    func followsFromPage() async throws {
        let (model, group, display) = await model()
        var opened: [URL] = []
        model.editors.openExternally = { opened.append($0) }
        let readme = model.editors.open(URL(fileURLWithPath: "\(root)/docs/README.md"), in: group)
        #expect(await eventually { model.editors.documents[readme]?.phase == .ready })

        display.onEvent?(.openLink(readme, href: "https://example.com"))
        #expect(opened == [URL(string: "https://example.com")!])
        display.onEvent?(.openLink(readme, href: "architecture.md"))
        #expect(model.editors.activeDocument?.title == "architecture.md")
        #expect(model.editors.activeDocument?.groupID == group)
    }
}

@Suite("Editor key policy")
struct EditorKeyPolicyTests {
    @Test("editing keys stay with the editor")
    func editorKeys() {
        for key in ["z", "c", "v", "x", "a", "f", "g", "s", "/", "d"] {
            #expect(EditorKeyPolicy.editorOwns(key: key, modifiers: .command), "⌘\(key)")
        }
        #expect(EditorKeyPolicy.editorOwns(key: "z", modifiers: [.command, .shift]))
        #expect(EditorKeyPolicy.editorOwns(key: "f", modifiers: [.command, .option]))
        let up = String(UnicodeScalar(UInt16(NSUpArrowFunctionKey))!)
        #expect(EditorKeyPolicy.editorOwns(key: up, modifiers: .command))
        #expect(EditorKeyPolicy.editorOwns(key: up, modifiers: [.command, .shift]))
    }

    @Test("Kovan's shortcuts go to the menu first")
    func appKeys() {
        for key in ["k", "t", "w", "1", "9", "[", "]", "0", ","] {
            #expect(!EditorKeyPolicy.editorOwns(key: key, modifiers: .command), "⌘\(key)")
        }
        #expect(!EditorKeyPolicy.editorOwns(key: "t", modifiers: [.command, .shift]))
        #expect(!EditorKeyPolicy.editorOwns(key: "i", modifiers: [.command, .option]))
        let down = String(UnicodeScalar(UInt16(NSDownArrowFunctionKey))!)
        #expect(!EditorKeyPolicy.editorOwns(key: down, modifiers: [.command, .option]))
        #expect(!EditorKeyPolicy.editorOwns(key: "z", modifiers: []))
        #expect(!EditorKeyPolicy.editorOwns(key: "c", modifiers: [.command, .control]))
    }
}

@Suite("Editor page files")
struct EditorSchemeHandlerTests {
    @Test("the page, Monaco and the bundled fonts are served")
    func serves() throws {
        let page = try #require(EditorSchemeHandler.file(for: EditorSchemeHandler.pageURL, root: editorRoot))
        #expect(page.lastPathComponent == "index.html")
        let loader = URL(string: "kovan-editor://app/monaco/vs/loader.js")!
        #expect(EditorSchemeHandler.file(for: loader, root: editorRoot) != nil)
        let font = URL(string: "kovan-editor://app/fonts/JetBrainsMono-Regular.ttf")!
        #expect(EditorSchemeHandler.file(for: font, root: editorRoot) != nil)
    }

    @Test("nothing outside the editor folder, another host or scheme, or a missing file")
    func refuses() {
        for raw in [
            "kovan-editor://app/../Localizable.xcstrings", "kovan-editor://app/monaco/../../Info.plist",
            "kovan-editor://other/index.html", "https://example.com/index.html", "kovan-editor://app/missing.js",
            "kovan-editor://app/fonts/../Inter-Bold.ttf", "kovan-editor://app/fonts/x.otf", "kovan-editor://app/monaco",
        ] {
            #expect(EditorSchemeHandler.file(for: URL(string: raw)!, root: editorRoot) == nil, "\(raw)")
        }
    }

    @Test("preview images come only from the open Markdown files' folders, and only images")
    func localImages() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-images-\(UUID())")
        let fileManager = FileManager.default
        try fileManager.createDirectory(at: folder.appendingPathComponent("img"), withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: folder) }
        for name in ["img/logo.png", "secret.txt", "img/plan.SVG"] {
            try Data([0x89]).write(to: folder.appendingPathComponent(name))
        }
        try fileManager.createSymbolicLink(
            at: folder.appendingPathComponent("img/escape.png"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        let roots: Set<String> = [folder.path]
        func url(_ path: String) -> URL { URL(string: "kovan-editor://local" + path)! }

        #expect(EditorSchemeHandler.image(for: url(folder.path + "/img/logo.png"), roots: roots) != nil)
        #expect(EditorSchemeHandler.image(for: url(folder.path + "/img/plan.SVG"), roots: roots) != nil)
        #expect(EditorSchemeHandler.image(for: url(folder.path + "/secret.txt"), roots: roots) == nil)
        #expect(EditorSchemeHandler.image(for: url(folder.path + "/img/escape.png"), roots: roots) == nil)
        #expect(EditorSchemeHandler.image(for: url(folder.path + "/img/../img/logo.png"), roots: roots) == nil)
        #expect(EditorSchemeHandler.image(for: url(folder.path + "/img/logo.png"), roots: []) == nil)
        #expect(EditorSchemeHandler.image(for: url(folder.path + "/img/missing.png"), roots: roots) == nil)
        let other = URL(string: "kovan-editor://app" + folder.path + "/img/logo.png")!
        #expect(EditorSchemeHandler.image(for: other, roots: roots) == nil)
        #expect(EditorSchemeHandler.mimeType(of: "png") == "image/png")
    }

    @Test("served types")
    func mimeTypes() {
        #expect(EditorSchemeHandler.mimeType(of: "js").hasPrefix("text/javascript"))
        #expect(EditorSchemeHandler.mimeType(of: "HTML").hasPrefix("text/html"))
        #expect(EditorSchemeHandler.mimeType(of: "ttf") == "font/ttf")
    }

    @Test("theme colours are CSS hex")
    func theme() {
        #expect(EditorTheme.css(0x0E0F12) == "#0E0F12")
        #expect(EditorTheme.css(0xF2B544, alpha: 0x40) == "#F2B54440")
        #expect(EditorTheme.colors(isDark: true)["editor.background"] == "#0E0F12")
        #expect(EditorTheme.colors(isDark: false)["editor.background"] == "#FAF8F3")
    }

    @Test("the page's style sheets carry no colour of their own and use only tokens the app sends")
    func pageTokens() throws {
        let root = try #require(editorRoot)
        let sent = Set(EditorTheme.pageTokens(isDark: true).keys)
        #expect(Set(EditorTheme.pageTokens(isDark: false).keys) == sent)
        for name in ["editor.css", "preview.css"] {
            let css = try String(contentsOf: root.appendingPathComponent(name), encoding: .utf8)
            #expect(css.firstMatch(of: /#[0-9a-fA-F]{6}/) == nil, "\(name)")
            for match in css.matches(of: /var\(--([a-z-]+)\)/) {
                #expect(sent.contains(String(match.1)), "\(match.1)")
            }
        }
    }

    private var editorRoot: URL? { EditorSchemeHandler.bundledRoot }
}
