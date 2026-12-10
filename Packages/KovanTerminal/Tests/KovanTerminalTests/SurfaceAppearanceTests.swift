import AppKit
import Testing

@testable import KovanTerminal

@Suite("Surface appearance")
@MainActor
struct SurfaceAppearanceTests {
    private let appearance = TerminalAppearance(
        fontName: "Menlo-Regular",
        fontSize: 13,
        foreground: TerminalColor(hex: 0xC9C7C1),
        background: TerminalColor(hex: 0x0E0F12),
        cursor: TerminalColor(hex: 0xF2B544),
        selection: TerminalColor(hex: 0x33363D),
        ansiPalette: (0..<16).map { TerminalColor(hex: UInt32($0) * 0x101010) }
    )

    @Test("the surface paints the background of the applied appearance", arguments: [true, false])
    func background(forCapture: Bool) async throws {
        let engine = TerminalEngines.makeDefault(forCapture: forCapture)
        let surface = engine.makeSurface()
        surface.apply(appearance)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300), styleMask: [.titled], backing: .buffered,
            defer: false)
        window.contentView?.addSubview(surface.view)
        engine.feed(Array("kovan\r\n".utf8))
        try await Task.sleep(for: .milliseconds(200))

        let color = try #require(surface.view.layer?.backgroundColor)
        let components = try #require(
            color.converted(to: CGColorSpace(name: CGColorSpace.sRGB)!, intent: .defaultIntent, options: nil)?
                .components)
        #expect(abs(components[0] - 0x0E / 255.0) < 0.01)
        #expect(abs(components[1] - 0x0F / 255.0) < 0.01)
        #expect(abs(components[2] - 0x12 / 255.0) < 0.01)
    }
}
