import AppKit
import Testing
import os

@testable import KovanTerminal

/// Option composes the keyboard layout's character, stays Meta on keys without text, and the surface
/// has a scroll bar that can be grabbed (sdd 15.3).
@Suite("Surface keyboard and scroll bar")
@MainActor
struct SurfaceKeyboardTests {
    private let escape: UInt8 = 0x1B

    /// A surface in a window, its view the first responder, and what it sends to the PTY.
    private func makeSurface() throws -> (
        surface: any TerminalSurface, window: NSWindow, sent: OSAllocatedUnfairLock<[UInt8]>
    ) {
        let engine = TerminalEngines.makeDefault(forCapture: true)
        let sent = OSAllocatedUnfairLock(initialState: [UInt8]())
        engine.setInputHandler { bytes in sent.withLock { $0.append(contentsOf: bytes) } }
        let surface = engine.makeSurface()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled], backing: .buffered,
            defer: false)
        let content = try #require(window.contentView)
        surface.view.frame = content.bounds
        content.addSubview(surface.view)
        window.makeFirstResponder(surface.view)
        return (surface, window, sent)
    }

    private func optionKey(_ characters: String, ignoring: String, keyCode: UInt16, in window: NSWindow) throws
        -> NSEvent
    {
        try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: .option, timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: characters,
                charactersIgnoringModifiers: ignoring, isARepeat: false, keyCode: keyCode))
    }

    @Test("Option+4 types the character the layout composes ($ on a Turkish layout), not ESC 4")
    func optionComposesCharacter() throws {
        let (surface, window, sent) = try makeSurface()
        surface.view.keyDown(with: try optionKey("$", ignoring: "4", keyCode: 21, in: window))
        #expect(sent.withLock { $0 } == Array("$".utf8))

        sent.withLock { $0.removeAll() }
        surface.view.keyDown(with: try optionKey("@", ignoring: "q", keyCode: 12, in: window))
        #expect(sent.withLock { $0 } == Array("@".utf8))
    }

    @Test("Option stays Meta on keys without text: Option+Left moves a word, Option+Backspace deletes one")
    func optionIsMetaOnFunctionalKeys() throws {
        let (surface, window, sent) = try makeSurface()
        let left = String(UnicodeScalar(UInt16(NSLeftArrowFunctionKey))!)
        surface.view.keyDown(with: try optionKey(left, ignoring: left, keyCode: 123, in: window))
        let word = sent.withLock { $0 }
        #expect(word.first == escape)
        #expect(word != [escape, 0x5B, 0x44])  // not a plain Left arrow (ESC [ D)

        sent.withLock { $0.removeAll() }
        surface.view.keyDown(with: try optionKey("\u{7F}", ignoring: "\u{7F}", keyCode: 51, in: window))
        #expect(sent.withLock { $0 } == [escape, 0x7F])
    }

    @Test("a scroll bar is always shown at the right edge and can be grabbed")
    func scrollBarIsVisible() throws {
        let (surface, _, _) = try makeSurface()
        surface.view.layoutSubtreeIfNeeded()
        let scroller = try #require(surface.view.subviews.compactMap { $0 as? NSScroller }.first)
        #expect(scroller.scrollerStyle == .legacy)
        #expect(!scroller.isHidden)
        #expect(scroller.alphaValue == 1)
        #expect(scroller.frame.maxX == surface.view.bounds.maxX)
        #expect(scroller.frame.width > 0)
    }
}
