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
}
