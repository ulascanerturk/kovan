import AppKit
import Testing
import os

@testable import KovanTerminal

/// What the terminal sent to the program, collected from any thread.
private final class SentBytes: Sendable {
    private let bytes = OSAllocatedUnfairLock(initialState: [UInt8]())

    func append(_ new: [UInt8]) { bytes.withLock { $0 += new } }

    /// Waits up to thirty seconds for the text.
    func contains(_ text: String) async -> Bool {
        for _ in 0..<1500 {
            if String(bytes: bytes.withLock { $0 }, encoding: .utf8)?.contains(text) == true { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return false
    }
}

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

    @Test("a program that asks learns the colour scheme, and a subscriber hears of a change")
    func colorScheme() async throws {
        let engine = TerminalEngines.makeDefault(forCapture: true)
        let sent = SentBytes()
        engine.setInputHandler { sent.append($0) }
        let surface = engine.makeSurface()
        surface.apply(appearance)
        engine.feed(Array("\u{1B}[?996n".utf8))
        #expect(await sent.contains("\u{1B}[?997;1n"))

        engine.feed(Array("\u{1B}[?2031h".utf8))
        try await Task.sleep(for: .milliseconds(100))
        var light = appearance
        light.background = TerminalColor(hex: 0xFAF8F3)
        light.foreground = TerminalColor(hex: 0x1A1814)
        light.isDark = false
        surface.apply(light)
        #expect(await sent.contains("\u{1B}[?997;2n"))
        // The colours were there before the notification: a follow-up query reads the new ground.
        engine.feed(Array("\u{1B}]11;?\u{07}".utf8))
        #expect(await sent.contains("fafa/f8f8/f3f3"))
    }
}
