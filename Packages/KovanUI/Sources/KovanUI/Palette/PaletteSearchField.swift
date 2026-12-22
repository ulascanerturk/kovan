import AppKit
import SwiftUI

/// The palette's text field. AppKit, not SwiftUI, because the keys the palette needs (↑ ↓ ⏎ ⇥ esc
/// and backspace in an empty field) must reach it before the field editor uses them, and IME
/// composition must keep working; `NSTextFieldDelegate.control(_:textView:doCommandBy:)` gives both.
struct PaletteSearchField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    /// ↑ (-1) and ↓ (+1).
    let onMove: (Int) -> Void
    let onSubmit: () -> Void
    /// `⌥⏎`: apply the highlighted choice to a new tab.
    var onSubmitInNewTab: () -> Void = {}
    let onCancel: () -> Void
    /// ⇥ (true) and ⇧⇥ (false).
    let onTab: (Bool) -> Void
    /// Backspace in an empty field; returns true when it was used.
    let onBackspaceEmpty: () -> Bool

    func makeNSView(context: Context) -> SearchTextField {
        let field = SearchTextField()
        field.delegate = context.coordinator
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.font = NSFont(name: "Inter-Regular", size: 16) ?? .systemFont(ofSize: 16)
        field.textColor = NSColor(KovanColor.inkStrong)
        field.setAccessibilityLabel(Strings.text("palette.search.label"))
        field.placeholderAttributedString = NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: NSColor(KovanColor.inkMuted),
                .font: field.font ?? NSFont.systemFont(ofSize: 16),
            ])
        field.stringValue = text
        return field
    }

    func updateNSView(_ field: SearchTextField, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: PaletteSearchField

        init(_ parent: PaletteSearchField) {
            self.parent = parent
        }

        func controlTextDidChange(_ notification: Notification) {
            guard let field = notification.object as? NSTextField else { return }
            parent.text = field.stringValue
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
            switch selector {
            case #selector(NSResponder.moveUp(_:)): parent.onMove(-1)
            case #selector(NSResponder.moveDown(_:)): parent.onMove(1)
            case #selector(NSResponder.insertNewline(_:)): parent.onSubmit()
            case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): parent.onSubmitInNewTab()
            case #selector(NSResponder.cancelOperation(_:)): parent.onCancel()
            case #selector(NSResponder.insertTab(_:)): parent.onTab(true)
            case #selector(NSResponder.insertBacktab(_:)): parent.onTab(false)
            case #selector(NSResponder.deleteBackward(_:)):
                return textView.string.isEmpty && parent.onBackspaceEmpty()
            default: return false
            }
            return true
        }
    }
}

/// A text field that takes the keyboard focus when it enters a window and draws a honey caret.
final class SearchTextField: NSTextField {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        guard window != nil else { return }
        // After the view is in place; making a view the first responder while it is being added fails.
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window else { return }
            window.makeFirstResponder(self)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted, let editor = currentEditor() as? NSTextView {
            editor.insertionPointColor = NSColor(KovanColor.honeyInk)
            // Keep what is typed; the default would select it all, and the next key would replace it.
            editor.selectedRange = NSRange(location: editor.string.utf16.count, length: 0)
        }
        return accepted
    }
}
