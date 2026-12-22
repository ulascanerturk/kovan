import AppKit
import SwiftUI
import Testing

@testable import KovanUI

/// A view that takes the keyboard and remembers the keys it got, like the terminal.
private final class KeyView: NSView {
    private(set) var keys: [UInt16] = []
    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { keys.append(event.keyCode) }
}

@MainActor
private final class Handler: OverlayKeyHandling {
    var used: Set<OverlayKey> = []
    private(set) var seen: [OverlayKey] = []

    func handleKey(_ key: OverlayKey) -> Bool {
        seen.append(key)
        return used.contains(key)
    }
}

/// A form that wants the keyboard in its first field, like the account form.
private struct FieldForm: View {
    @State private var first = ""
    @State private var second = ""
    @FocusState private var isFirstFocused: Bool

    var body: some View {
        VStack {
            TextField("first", text: $first).focused($isFirstFocused)
            TextField("second", text: $second)
        }
        .onAppear { isFirstFocused = true }
    }
}

@Suite("Overlay screens: keyboard and accessibility")
@MainActor
struct OverlayFocusTests {
    private let window = NSWindow(
        contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
        defer: false)
    private let host = OverlayHostView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    private let terminal = KeyView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
    private let control = KeyView(frame: NSRect(x: 20, y: 20, width: 80, height: 30))
    private let overlay: OverlayContainerView
    private let handler = Handler()

    init() {
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.addSubview(terminal)
        window.makeFirstResponder(terminal)
        let content = NSView()
        content.addSubview(control)
        overlay = OverlayContainerView(content: content, label: "Accounts")
    }

    private func event(_ keyCode: UInt16, _ characters: String = "", _ flags: NSEvent.ModifierFlags = []) throws
        -> NSEvent
    {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: characters, isARepeat: false, keyCode: keyCode))
    }

    @Test("a screen takes the keyboard from the terminal and gives it back")
    func takesAndReturnsFocus() {
        overlay.install(in: host)
        #expect(window.firstResponder === overlay)
        overlay.dismiss()
        #expect(window.firstResponder === terminal)
        #expect(OverlayContainerView.frontmost(in: host) == nil)
    }

    @Test("a screen that replaces another returns the keyboard to what had it first")
    func replacing() {
        overlay.install(in: host)
        let second = OverlayContainerView(content: NSView(), label: "Launcher")
        second.install(in: host, replacing: overlay)
        #expect(overlay.superview == nil)
        #expect(window.firstResponder === second)
        second.dismiss()
        #expect(window.firstResponder === terminal)
    }

    @Test("a text field beneath gets the keyboard back, not the editor it had borrowed")
    func returnsToField() {
        let field = NSTextField(string: "https://kovan.dev")
        field.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        host.addSubview(field)
        window.makeFirstResponder(field)
        #expect((window.firstResponder as? NSTextView)?.isFieldEditor == true)
        overlay.install(in: host)
        #expect(window.firstResponder === overlay)
        overlay.dismiss()
        #expect(field.currentEditor() != nil && window.firstResponder === field.currentEditor())
    }

    @Test("while a screen is shown it is all there is for assistive programs; then the window is back")
    func hidesTheRest() {
        let before = host.accessibilityChildren()?.count
        overlay.install(in: host)
        #expect(host.accessibilityChildren()?.count == 1)
        #expect(host.accessibilityChildren()?.first as? NSView === overlay)
        #expect(overlay.isAccessibilityModal() && overlay.accessibilityLabel() == "Accounts")
        overlay.dismiss()
        #expect(host.accessibilityChildren()?.count == before)
    }

    @Test("keys the screen does not use reach its focused control; only ⇥ leaves the resting place")
    func passesOn() throws {
        overlay.install(in: host)
        let monitor = OverlayKeyMonitor(window: window, overlay: overlay, handler: handler)
        defer { monitor.stop() }
        // Nothing focused yet: ⇥ goes looking for a control, the others have nobody to go to.
        #expect(try !monitor.route(event(48, "\t")))
        #expect(try monitor.route(event(49, " ")))
        window.makeFirstResponder(control)
        for key: UInt16 in [48, 49, 36, 125] { #expect(try !monitor.route(event(key))) }
        #expect(handler.seen == [.tab, .space, .tab, .space, .return, .down])
        // What the screen uses is its own.
        handler.used = [.return, .escape]
        #expect(try monitor.route(event(36)))
        #expect(try monitor.route(event(53)))
    }

    @Test("no key reaches the terminal beneath, even when it has the keyboard again")
    func nothingLeaks() throws {
        overlay.install(in: host)
        let monitor = OverlayKeyMonitor(window: window, overlay: overlay, handler: handler)
        defer { monitor.stop() }
        for (key, text) in [(48, "\t"), (49, " "), (36, "\r"), (0, "a"), (125, ""), (8, "c")] as [(UInt16, String)] {
            window.makeFirstResponder(terminal)
            #expect(try monitor.route(event(key, text)), "key \(key)")
            #expect(try monitor.route(event(key, text, .control)), "⌃ key \(key)")
        }
        // A letter typed while a control of the screen has the keyboard goes nowhere either.
        window.makeFirstResponder(control)
        #expect(try monitor.route(event(0, "a")))
        #expect(terminal.keys.isEmpty)
    }

    @Test("typing does not reach a text field beneath the screen")
    func fieldBeneath() throws {
        overlay.install(in: host)
        let field = NSTextField(string: "")
        field.frame = NSRect(x: 0, y: 0, width: 200, height: 24)
        host.addSubview(field, positioned: .below, relativeTo: overlay)
        window.makeFirstResponder(field)
        let monitor = OverlayKeyMonitor(window: window, overlay: overlay, handler: handler)
        defer { monitor.stop() }
        #expect(try monitor.route(event(0, "a")))
    }

    @Test("focus that left the screen is taken back")
    func confines() {
        overlay.install(in: host)
        window.makeFirstResponder(terminal)
        overlay.confineFocus()
        #expect(window.firstResponder === overlay)
        window.makeFirstResponder(control)
        overlay.confineFocus()
        #expect(window.firstResponder === control)
    }

    @Test("a form gets the field it asks for, and ⇥ and ⇧⇥ go round inside the screen")
    func formFocus() async throws {
        let form = NSHostingView(rootView: FieldForm())
        let screen = OverlayContainerView(content: form, label: "Form")
        screen.install(in: host)
        #expect(await eventually { screen.hasFocusedControl })
        let monitor = OverlayKeyMonitor(window: window, overlay: screen, handler: handler)
        defer { monitor.stop() }

        func stops(_ flags: NSEvent.ModifierFlags) async throws -> [String] {
            var stops: [String] = []
            for _ in 0..<6 {
                let tab = try event(48, flags.contains(.shift) ? "\u{19}" : "\t", flags)
                if !monitor.route(tab) { window.sendEvent(tab) }
                try await Task.sleep(for: .milliseconds(20))
                #expect(screen.hasFocus)
                let field = (window.firstResponder as? NSTextView)?.delegate as? NSTextField
                stops.append(field?.placeholderString ?? "-")
            }
            return stops
        }
        // "-" is the container between the last field and the first.
        let forward = try await stops([])
        let backward = try await stops(.shift)
        #expect(forward == ["second", "-", "first", "second", "-", "first"], "\(forward)")
        #expect(backward == ["-", "second", "first", "-", "second", "first"], "\(backward)")
        #expect(terminal.keys.isEmpty)
    }
}
