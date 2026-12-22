import AppKit
import Foundation
import Testing

@testable import KovanUI

/// Loads the real editor page (Monaco through kovan-editor://) in a web view and drives the bridge.
@Suite("Editor page", .serialized)
@MainActor
struct EditorPageTests {
    @Test("the page is drawn in the theme of its window and follows a change")
    func themeChange() async throws {
        let host = EditorWebHost()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .aqua)
        window.contentView = host.view
        let id = EditorID()
        host.open(id, path: "/tmp/kovan/README.md", text: "# Kovan\n")
        host.show(id)

        // The body, the editor (Monaco's own style sheet) and the preview's text.
        let drawn = """
            const color = (selector, property) => getComputedStyle(document.querySelector(selector))[property];
            return [color("body", "backgroundColor"), color(".monaco-editor", "backgroundColor"),
                color("#preview", "color")].join(" ");
            """
        let light = "rgb(250, 248, 243) rgb(250, 248, 243) rgb(26, 24, 20)"
        let dark = "rgb(14, 15, 18) rgb(14, 15, 18) rgb(236, 234, 228)"
        #expect(await becomesTrue("return (() => { \(drawn) })() === '\(light)'", in: host))
        window.appearance = NSAppearance(named: .darkAqua)
        #expect(await becomesTrue("return (() => { \(drawn) })() === '\(dark)'", in: host))
        window.close()
    }

    @Test("the page loads Monaco, opens a file, reports its language and saves its text")
    func roundTrip() async throws {
        let host = EditorWebHost()
        var events: [EditorDisplayEvent] = []
        host.onEvent = { events.append($0) }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        // Closed by the test while Swift still holds it: AppKit must not release it a second time.
        window.isReleasedWhenClosed = false
        window.contentView = host.view
        let id = EditorID()
        let text = "import Foundation\n\nlet şehir = \"İstanbul\" // ığüşöç\n"
        host.open(id, path: "/tmp/kovan/Example.swift", text: text)
        host.show(id)

        let opened = await eventually(timeout: .seconds(30)) {
            events.contains { if case .opened(id, _) = $0 { true } else { false } }
        }
        #expect(opened)
        #expect(events.contains(.opened(id, language: "Swift")))

        host.requestSave(id)
        #expect(await eventually(timeout: .seconds(10)) { events.contains(.save(id, text: text, version: 1)) })

        host.replace(id, text: "let changed = 1\n")
        host.requestSave(id)
        #expect(
            await eventually(timeout: .seconds(10)) {
                events.contains { if case .save(id, "let changed = 1\n", _) = $0 { true } else { false } }
            })
        #expect(!events.contains(.dirty(id, true)))

        // The language comes from the file name; names Monaco does not know fall back to plain text.
        let files = ["README.md", "Makefile", "config.toml", "notes.unknownext", "package.json", "run.zsh"]
        let ids = files.map { _ in EditorID() }
        for (file, fileID) in zip(files, ids) { host.open(fileID, path: "/tmp/kovan/\(file)", text: "x\n") }
        let languages = await eventually(timeout: .seconds(10)) {
            ids.allSatisfy { fileID in events.contains { if case .opened(fileID, _) = $0 { true } else { false } } }
        }
        #expect(languages)
        let named = ids.map { fileID in
            events.compactMap { event -> String? in
                if case .opened(fileID, let language) = event { language } else { nil }
            }.first
        }
        #expect(named == ["Markdown", "Shell", "Ini", "Plain Text", "JSON", "Shell"])
        window.close()
    }

    /// A page in a window with one Markdown file open: three lines, the word "elma" on each.
    private func pageWithFile() async -> Page {
        let host = EditorWebHost()
        let events = EventLog()
        host.onEvent = { events.all.append($0) }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        // Closed by the test while Swift still holds it: AppKit must not release it a second time.
        window.isReleasedWhenClosed = false
        window.contentView = host.view
        let id = EditorID()
        host.open(id, path: "/tmp/kovan/notes.md", text: "elma armut\nkiraz elma\nelma\n")
        host.show(id)
        let opened = await eventually(timeout: .seconds(30)) {
            events.all.contains { if case .opened(id, _) = $0 { true } else { false } }
        }
        #expect(opened)
        return Page(host: host, window: window, id: id, events: events)
    }

    /// Asks the page until it answers `true`, for a few seconds.
    private func becomesTrue(_ script: String, in host: EditorWebHost) async -> Bool {
        for _ in 0..<100 {
            if await host.evaluateJSON(script) == "true" { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    @Test("find opens the editor's find box with its icons and moves between the matches")
    func find() async throws {
        let page = await pageWithFile()
        let (host, window) = (page.host, page.window)
        let visible = "return !!document.querySelector('.find-widget.visible')"
        #expect(await host.evaluateJSON(visible) == "false")

        host.find(.show)

        #expect(await becomesTrue(visible, in: host))
        let responder = window.firstResponder as? NSView
        #expect(responder === host.view || responder?.isDescendant(of: host.view) == true)
        // The buttons of the find box are glyphs of the editor's icon font, which its style sheet
        // carries as a data: address — the page's policy has to let it load.
        let iconFont = """
            return [...document.fonts].some((font) => /codicon/.test(font.family) && font.status === 'loaded')
            """
        #expect(await becomesTrue(iconFont, in: host))

        // Search for a word through the editor's own find state, then walk the matches.
        let search = """
            const editor = monaco.editor.getEditors()[0];
            editor.getContribution('editor.contrib.findController').setSearchString('elma');
            return true
            """
        #expect(await host.evaluateJSON(search) == "true")
        let place = """
            const selection = monaco.editor.getEditors()[0].getSelection();
            return selection.startLineNumber + ':' + selection.startColumn
            """
        var places: [String] = []
        for _ in 0..<3 {
            host.find(.next)
            try await Task.sleep(for: .milliseconds(150))
            places.append(await host.evaluateJSON(place) ?? "")
        }
        #expect(Set(places).count == 3, "three matches, three different places: \(places)")
        host.find(.previous)
        try await Task.sleep(for: .milliseconds(150))
        #expect(await host.evaluateJSON(place) == places[1])
        window.close()
    }

    @Test("a find key pressed in the preview is reported; in the editor it stays the editor's own")
    func findKeys() async throws {
        let page = await pageWithFile()
        let (host, window, id) = (page.host, page.window, page.id)
        let events = page.events

        host.setPreview(id, mode: .preview)
        let pressInPreview = """
            document.getElementById('preview').focus();
            const event = new KeyboardEvent('keydown', { key: 'f', metaKey: true, bubbles: true, cancelable: true });
            document.getElementById('preview').dispatchEvent(event);
            return event.defaultPrevented
            """
        #expect(await host.evaluateJSON(pressInPreview) == "true")
        #expect(await eventually(timeout: .seconds(5)) { events.all.contains(.findRequested(.show)) })

        host.setPreview(id, mode: .editor)
        events.all.removeAll()
        let pressInEditor = """
            const editor = monaco.editor.getEditors()[0];
            editor.focus();
            const event = new KeyboardEvent('keydown', { key: 'g', metaKey: true, bubbles: true, cancelable: true });
            editor.getDomNode().querySelector('textarea, .native-edit-context').dispatchEvent(event);
            return document.getElementById('editor').contains(document.activeElement)
            """
        #expect(await host.evaluateJSON(pressInEditor) == "true")
        try await Task.sleep(for: .milliseconds(200))
        #expect(!events.all.contains { if case .findRequested = $0 { true } else { false } })
        window.close()
    }

    @Test("the Markdown preview renders headings, tables and task lists, cleans HTML, keeps remote images out")
    func markdownPreview() async throws {
        let host = EditorWebHost()
        var events: [EditorDisplayEvent] = []
        host.onEvent = { events.append($0) }
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 600), styleMask: [.titled], backing: .buffered,
            defer: false)
        // Closed by the test while Swift still holds it: AppKit must not release it a second time.
        window.isReleasedWhenClosed = false
        window.contentView = host.view
        let id = EditorID()
        host.open(id, path: "/tmp/kovan-preview/README.md", text: Self.markdownSample)
        host.show(id)
        host.setPreview(id, mode: .preview)
        let opened = await eventually(timeout: .seconds(30)) {
            events.contains { if case .opened(id, _) = $0 { true } else { false } }
        }
        #expect(opened)

        let result = try await previewFacts(of: host)
        #expect(result["mode"] as? String == "mode-preview")
        #expect(result["heading"] as? String == "başlık-bir")
        #expect(result["cells"] as? Int == 2)
        #expect(result["boxes"] as? Int == 2)
        #expect(result["checked"] as? Int == 1)
        #expect(result["scripts"] as? Int == 0)
        #expect(result["handlers"] as? Int == 0)
        #expect(result["injected"] as? Bool == false)
        #expect((result["local"] as? String ?? "").contains("kovan-editor://local/tmp/kovan-preview/x.png"))
        #expect(result["blocked"] as? Int == 1)
        #expect((result["lines"] as? Int ?? 0) >= 5)
        #expect((result["colored"] as? Int ?? 0) > 0)
        window.close()
    }

    /// Markdown with every case the preview handles, and two that it must refuse (a script, a handler).
    private static let markdownSample = """
        # Başlık Bir

        | A | B |
        |---|---|
        | 1 | 2 |

        - [x] bitti
        - [ ] sırada

        <script>window.injected = true</script>
        <img src="x.png" onerror="window.injected = true">

        ![uzak](https://example.com/logo.png)

        ```swift
        let a = 1
        ```

        [git](#başlık-bir)
        """

    /// What the preview shows, once Monaco has coloured the code block (or after five seconds).
    private func previewFacts(of host: EditorWebHost) async throws -> [String: Any] {
        var result: [String: Any] = [:]
        for _ in 0..<100 {
            let json = await host.evaluateJSON(
                """
                const p = document.getElementById("preview");
                return {
                  mode: document.body.className,
                  heading: p.querySelector("h1")?.id ?? "",
                  cells: p.querySelectorAll("td").length,
                  checked: p.querySelectorAll("li.task-list-item input[checked]").length,
                  boxes: p.querySelectorAll("li.task-list-item input").length,
                  scripts: p.querySelectorAll("script").length,
                  handlers: p.querySelectorAll("[onerror]").length,
                  injected: window.injected === true,
                  local: Array.from(p.querySelectorAll("img")).map(i => i.getAttribute("src") ?? "").join(" "),
                  blocked: p.querySelectorAll("img.kovan-blocked").length,
                  lines: p.querySelectorAll("[data-line]").length,
                  colored: p.querySelectorAll("pre code span").length
                };
                """)
            let data = Data((json ?? "{}").utf8)
            result = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
            if (result["colored"] as? Int ?? 0) > 0 { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        return result
    }
}

/// A loaded editor page in its window, with one file open.
@MainActor
private struct Page {
    let host: EditorWebHost
    let window: NSWindow
    let id: EditorID
    let events: EventLog
}

/// What a page reported, kept where a test and the page's handler both reach it.
@MainActor
private final class EventLog {
    var all: [EditorDisplayEvent] = []
}
