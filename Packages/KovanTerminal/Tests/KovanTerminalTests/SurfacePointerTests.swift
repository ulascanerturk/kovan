import AppKit
import Testing

@testable import KovanTerminal

/// A view that the UI stacks over the terminal (palette, overlay screen, banner) owns the pointer there:
/// the surface does not claim those points, so its I-beam does not show over the overlay's buttons.
@Suite("Surface pointer")
@MainActor
struct SurfacePointerTests {
    @Test("a point covered by a sibling view is not the surface's; an uncovered point is")
    func coveredPointsAreNotTheSurfaces() throws {
        let engine = TerminalEngines.makeDefault(forCapture: true)
        let surface = engine.makeSurface()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        let content = try #require(window.contentView)
        surface.view.frame = content.bounds
        content.addSubview(surface.view)
        let cover = NSView(frame: NSRect(x: 0, y: 0, width: 200, height: 300))
        content.addSubview(cover)

        let uncovered = NSPoint(x: 300, y: 150)
        let covered = NSPoint(x: 100, y: 150)
        #expect(surface.view.hitTest(uncovered) != nil)
        #expect(surface.view.hitTest(covered) == nil)
        // The window still delivers clicks: the cover where it lies, the surface elsewhere.
        #expect(content.hitTest(covered) === cover)
        #expect(content.hitTest(uncovered).map { $0 === surface.view || $0.isDescendant(of: surface.view) } == true)

        cover.removeFromSuperview()
        #expect(surface.view.hitTest(covered) != nil)
    }
}
