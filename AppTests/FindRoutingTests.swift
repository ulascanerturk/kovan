import AppKit
import KovanTerminal
import KovanUI
import Testing

@testable import Kovan

/// Where the Edit menu's find commands go (sdd 15.8).
@Suite("Find routing")
@MainActor
struct FindRoutingTests {
    /// A view that answers the standard find action, as a terminal surface does.
    private final class SearchingView: NSView, NSUserInterfaceValidations {
        var accepts = true
        private(set) var received: [Int] = []

        override var acceptsFirstResponder: Bool { true }

        @objc func performFindPanelAction(_ sender: Any?) {
            received.append((sender as? NSMenuItem)?.tag ?? -1)
        }

        /// Like AppKit's own views: only the standard action is known, anything else is refused.
        func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
            item.action == #selector(performFindPanelAction(_:)) && accepts
        }
    }

    /// A view that takes the keyboard and knows nothing about find: the explorer, the sidebar.
    private final class PlainView: NSView {
        override var acceptsFirstResponder: Bool { true }
    }

    private func window() -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        // Closed by the test while Swift still holds it: AppKit must not release it a second time.
        window.isReleasedWhenClosed = false
        return window
    }

    @Test("the four menu items stand for the four commands and target the app's find")
    func commands() {
        let items = [
            MainMenu.findItem("menu.edit.find", .showFindPanel, "f"),
            MainMenu.findItem("menu.edit.findNext", .next, "g"),
            MainMenu.findItem("menu.edit.findPrevious", .previous, "g", modifiers: [.command, .shift]),
            MainMenu.findItem("menu.edit.useSelectionForFind", .setFindString, "e"),
        ]
        #expect(items.map { FindRouting.command(for: $0) } == [.show, .next, .previous, .useSelection])
        #expect(items.allSatisfy { $0.action == #selector(AppCommands.find(_:)) })

        let other = NSMenuItem()
        other.tag = Int(NSFindPanelAction.replaceAll.rawValue)
        #expect(FindRouting.command(for: other) == nil)
        other.tag = -1
        #expect(FindRouting.command(for: other) == nil)
    }

    @Test("a view with the keyboard that searches itself keeps the command")
    func keyboardOnASearchingView() throws {
        let window = window()
        let content = try #require(window.contentView)
        let terminal = SearchingView(frame: content.bounds)
        content.addSubview(terminal)
        #expect(window.makeFirstResponder(terminal))

        let item = MainMenu.findItem("menu.edit.find", .showFindPanel, "f")
        #expect(FindRouting.nativeTarget(for: item, from: window.firstResponder) === terminal)
        window.close()
    }

    @Test("with the keyboard in a view that does not search, nothing takes it: the front tab is searched")
    func keyboardElsewhere() throws {
        let window = window()
        let content = try #require(window.contentView)
        let explorer = PlainView(frame: content.bounds)
        content.addSubview(explorer)
        #expect(window.makeFirstResponder(explorer))

        let item = MainMenu.findItem("menu.edit.find", .showFindPanel, "f")
        #expect(FindRouting.nativeTarget(for: item, from: window.firstResponder) == nil)
        #expect(FindRouting.nativeTarget(for: item, from: nil) == nil)
        window.close()
    }

    @Test("a responder that answers but refuses is passed over for the one above it")
    func refusingResponderIsPassedOver() throws {
        let window = window()
        let content = try #require(window.contentView)
        let terminal = SearchingView(frame: content.bounds)
        content.addSubview(terminal)
        // Stands for the field of the terminal's find bar: its editor answers find and refuses it.
        let field = SearchingView(frame: NSRect(x: 0, y: 0, width: 100, height: 20))
        field.accepts = false
        terminal.addSubview(field)
        #expect(window.makeFirstResponder(field))

        let item = MainMenu.findItem("menu.edit.findNext", .next, "g")
        #expect(FindRouting.nativeTarget(for: item, from: window.firstResponder) === terminal)

        terminal.accepts = false
        #expect(FindRouting.nativeTarget(for: item, from: window.firstResponder) == nil)
        window.close()
    }

    @Test("the real terminal surface keeps find while it has the keyboard, and while its find bar's field has it")
    func terminalSurface() throws {
        let window = window()
        let content = try #require(window.contentView)
        let surface = TerminalEngines.makeDefault(forCapture: true).makeSurface()
        surface.view.frame = content.bounds
        content.addSubview(surface.view)
        #expect(window.makeFirstResponder(surface.view))

        let show = MainMenu.findItem("menu.edit.find", .showFindPanel, "f")
        let next = MainMenu.findItem("menu.edit.findNext", .next, "g")
        #expect(FindRouting.nativeTarget(for: show, from: window.firstResponder) === surface.view)
        #expect(FindRouting.nativeTarget(for: next, from: window.firstResponder) === surface.view)

        // The find bar is open and its field has the keyboard: ⌘G still goes to the terminal, which
        // moves to the next match without taking the keyboard out of the field.
        surface.performFind(.show)
        #expect(window.firstResponder !== surface.view)
        #expect(FindRouting.nativeTarget(for: next, from: window.firstResponder) === surface.view)
        window.close()
    }

    @Test("a text field's editor has no find bar: typing in a field does not swallow find")
    func fieldEditor() throws {
        let window = window()
        let content = try #require(window.contentView)
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        content.addSubview(field)
        #expect(window.makeFirstResponder(field))

        let item = MainMenu.findItem("menu.edit.find", .showFindPanel, "f")
        #expect(FindRouting.nativeTarget(for: item, from: window.firstResponder) == nil)
        window.close()
    }
}
