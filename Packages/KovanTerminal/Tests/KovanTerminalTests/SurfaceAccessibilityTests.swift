import AppKit
import Testing

@testable import KovanTerminal

@Suite("Terminal text for assistive programs")
struct TerminalAccessibilityTextTests {
    @Test("rows are joined without padding and without the empty rows at the end")
    func joins() {
        let text = TerminalAccessibilityText(lines: ["ls  ", "", "İğne 🐝\u{0}\u{0}", "", ""])
        #expect(text.text == "ls\n\nİğne 🐝")
        #expect(text.count == "ls\n\nİğne 🐝".utf16.count)
        #expect(TerminalAccessibilityText(lines: ["", ""]).text.isEmpty)
        #expect(TerminalAccessibilityText(lines: ["a", "", ""], keeping: 2).text == "a\n")
    }

    @Test("a row's range and the row at an offset belong together")
    func rows() {
        let text = TerminalAccessibilityText(lines: ["ab", "", "🐝c"])
        #expect(text.range(ofRow: 0) == NSRange(location: 0, length: 3))
        #expect(text.range(ofRow: 1) == NSRange(location: 3, length: 1))
        #expect(text.range(ofRow: 2) == NSRange(location: 4, length: 3))
        #expect(text.range(ofRow: 9) == NSRange(location: 7, length: 0))
        #expect([0, 2, 3, 4, 6, 99, -1].map(text.row(at:)) == [0, 0, 1, 2, 2, 2, 0])
        #expect(text.string(in: text.range(ofRow: 2)) == "🐝c")
    }

    @Test("a range outside the text is clamped or refused, never a crash")
    func ranges() {
        let text = TerminalAccessibilityText(lines: ["abc"])
        #expect(text.string(in: NSRange(location: 1, length: 50)) == "bc")
        #expect(text.string(in: NSRange(location: 3, length: 1))?.isEmpty == true)
        #expect(text.string(in: NSRange(location: 4, length: 1)) == nil)
        #expect(text.string(in: NSRange(location: NSNotFound, length: 0)) == nil)
    }
}

@Suite("Terminal surface accessibility")
@MainActor
struct SurfaceAccessibilityTests {
    @Test("the surface is a text area whose value is what is on screen")
    func value() async throws {
        let engine = TerminalEngines.makeDefault(forCapture: true)
        let view = engine.makeSurface().view
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.contentView?.addSubview(view)
        engine.feed(Array("merhaba dünya\r\nikinci satır\r\n$ ".utf8))
        for _ in 0..<100 where (view.accessibilityValue() as? String)?.contains("$") != true {
            try await Task.sleep(for: .milliseconds(20))
        }

        #expect(view.isAccessibilityElement())
        #expect(view.accessibilityRole() == .textArea)
        let value = try #require(view.accessibilityValue() as? String)
        #expect(value.hasPrefix("merhaba dünya\nikinci satır\n$"))
        #expect(view.accessibilityNumberOfCharacters() == value.utf16.count)
        let second = view.accessibilityRange(forLine: 1)
        #expect(view.accessibilityString(for: second) == "ikinci satır\n")
        #expect(view.accessibilityLine(for: second.location) == 1)
        #expect(view.accessibilityFrame(for: second).height > 0)
        #expect(view.accessibilitySelectedText()?.isEmpty == true)
    }

    @Test("the cursor's line is the row it is on")
    func cursorLine() async throws {
        let engine = TerminalEngines.makeDefault(forCapture: true)
        let view = engine.makeSurface().view
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.contentView?.addSubview(view)
        engine.feed(Array("a\r\nb\r\nc".utf8))
        for _ in 0..<100 where view.accessibilityInsertionPointLineNumber() != 2 {
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(view.accessibilityInsertionPointLineNumber() == 2)
    }
}
