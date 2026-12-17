import AppKit
import Testing

@testable import KovanTerminal

/// The find commands sent to a surface while the keyboard is elsewhere in the window (sdd 15.8).
@Suite("Surface find commands")
@MainActor
struct SurfaceFindTests {
    /// A surface in a window whose keyboard is in another view, as when the explorer has it.
    private func makeSurface() throws -> (surface: any TerminalSurface, window: NSWindow) {
        let engine = TerminalEngines.makeDefault(forCapture: true)
        let surface = engine.makeSurface()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 640, height: 400), styleMask: [.titled], backing: .buffered,
            defer: false)
        let content = try #require(window.contentView)
        surface.view.frame = NSRect(x: 0, y: 0, width: 480, height: 400)
        content.addSubview(surface.view)
        let elsewhere = KeyView(frame: NSRect(x: 480, y: 0, width: 160, height: 400))
        content.addSubview(elsewhere)
        #expect(window.makeFirstResponder(elsewhere))
        return (surface, window)
    }

    /// Whether the keyboard is on the surface or on one of its subviews (the find bar's field).
    private func hasKeyboard(_ surface: any TerminalSurface, in window: NSWindow) -> Bool {
        var view = window.firstResponder as? NSView
        // A field's editor is not in the hierarchy by itself: start at the field it edits.
        if let editor = view as? NSText, let field = editor.delegate as? NSView { view = field }
        return view === surface.view || view?.isDescendant(of: surface.view) == true
    }

    @Test("show opens the find bar on the surface and gives it the keyboard")
    func showOpensTheFindBar() throws {
        let (surface, window) = try makeSurface()
        let before = Set(surface.view.subviews.map(ObjectIdentifier.init))

        surface.performFind(.show)

        let added = surface.view.subviews.filter { !before.contains(ObjectIdentifier($0)) }
        #expect(added.contains { !$0.isHidden }, "the find bar is a new, visible subview of the surface")
        #expect(hasKeyboard(surface, in: window))
    }

    @Test("next and previous without a search leave the keyboard on the surface")
    func nextAndPreviousTakeTheKeyboard() throws {
        for action in [TerminalFindAction.next, .previous, .useSelection] {
            let (surface, window) = try makeSurface()
            surface.performFind(action)
            #expect(hasKeyboard(surface, in: window), "\(action)")
        }
    }

    @Test("each command stands for its standard find panel action")
    func panelActions() {
        #expect(TerminalFindAction.show.panelAction == .showFindPanel)
        #expect(TerminalFindAction.next.panelAction == .next)
        #expect(TerminalFindAction.previous.panelAction == .previous)
        #expect(TerminalFindAction.useSelection.panelAction == .setFindString)
    }
}

/// A view that takes the keyboard.
private final class KeyView: NSView {
    override var acceptsFirstResponder: Bool { true }
}
