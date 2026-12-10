import AppKit
import SwiftUI
import Testing

@testable import KovanUI

@Suite("Palette search field")
@MainActor
struct PaletteSearchFieldTests {
    private final class Log {
        var events: [String] = []
        var backspaceUsed = false
    }

    private func makeCoordinator(_ log: Log) -> PaletteSearchField.Coordinator {
        let field = PaletteSearchField(
            text: .constant(""), placeholder: "",
            onMove: { log.events.append("move\($0)") },
            onSubmit: { log.events.append("submit") },
            onCancel: { log.events.append("cancel") },
            onTab: { log.events.append($0 ? "tab" : "backtab") },
            onBackspaceEmpty: { log.backspaceUsed }
        )
        return PaletteSearchField.Coordinator(field)
    }

    @Test("the palette's keys are taken from the field editor and everything else is left to it")
    func commands() {
        let log = Log()
        let coordinator = makeCoordinator(log)
        let control = NSTextField()
        let editor = NSTextView()
        func send(_ selector: Selector) -> Bool {
            coordinator.control(control, textView: editor, doCommandBy: selector)
        }

        #expect(send(#selector(NSResponder.moveUp(_:))))
        #expect(send(#selector(NSResponder.moveDown(_:))))
        #expect(send(#selector(NSResponder.insertNewline(_:))))
        #expect(send(#selector(NSResponder.cancelOperation(_:))))
        #expect(send(#selector(NSResponder.insertTab(_:))))
        #expect(send(#selector(NSResponder.insertBacktab(_:))))
        #expect(log.events == ["move-1", "move1", "submit", "cancel", "tab", "backtab"])

        // Caret movement inside the text is not the palette's.
        #expect(!send(#selector(NSResponder.moveLeft(_:))))
    }

    @Test("backspace is the palette's only in an empty field, and only when it has something to do")
    func backspace() {
        let log = Log()
        let coordinator = makeCoordinator(log)
        let control = NSTextField()
        let editor = NSTextView()
        let backspace = #selector(NSResponder.deleteBackward(_:))

        log.backspaceUsed = true
        editor.string = "a"
        #expect(!coordinator.control(control, textView: editor, doCommandBy: backspace))
        editor.string = ""
        #expect(coordinator.control(control, textView: editor, doCommandBy: backspace))
        log.backspaceUsed = false
        #expect(!coordinator.control(control, textView: editor, doCommandBy: backspace))
    }
}
