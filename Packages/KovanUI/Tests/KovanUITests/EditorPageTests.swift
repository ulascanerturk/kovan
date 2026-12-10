import AppKit
import Foundation
import Testing

@testable import KovanUI

/// Loads the real editor page (Monaco through kovan-editor://) in a web view and drives the bridge.
@Suite("Editor page", .serialized)
@MainActor
struct EditorPageTests {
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
