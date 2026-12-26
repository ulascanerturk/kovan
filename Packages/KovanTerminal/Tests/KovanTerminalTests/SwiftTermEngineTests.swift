import Foundation
import KovanCore
import Testing
import os

@testable import KovanTerminal

/// Collects signals of an engine until an expected one arrives.
@MainActor
private func signals(
    from engine: any TerminalEngine,
    feeding sequence: String,
    count: Int,
    timeout: Duration = .seconds(30)
) async -> [TerminalSignal] {
    let collector = Task {
        var received: [TerminalSignal] = []
        for await signal in engine.signals {
            received.append(signal)
            if received.count == count { break }
        }
        return received
    }
    let watchdog = Task {
        try? await Task.sleep(for: timeout)
        collector.cancel()
    }
    engine.feed(Array(sequence.utf8))
    let result = await collector.value
    watchdog.cancel()
    return result
}

@Suite("SwiftTerm engine adapter", .serialized)
@MainActor
struct SwiftTermEngineTests {
    private let escape = "\u{1b}"
    private let bell = "\u{07}"

    @Test("a title sequence becomes a title signal")
    func title() async {
        let engine = TerminalEngines.makeDefault()
        let received = await signals(from: engine, feeding: "\(escape)]2;ödeme-servisi\(bell)", count: 1)
        #expect(received == [.title("ödeme-servisi")])
    }

    @Test("shell integration marks arrive in order with the exit code")
    func shellIntegration() async {
        let engine = TerminalEngines.makeDefault()
        let sequence =
            "\(escape)]133;A\(bell)$ \(escape)]133;B\(bell)ls\r\n\(escape)]133;C\(bell)out\r\n\(escape)]133;D;2\(bell)"
        let received = await signals(from: engine, feeding: sequence, count: 4)
        #expect(received == [.promptStart, .commandStart, .commandExecuted, .commandFinished(exitCode: 2)])
    }

    @Test("a working directory report becomes a file URL")
    func workingDirectory() async {
        let engine = TerminalEngines.makeDefault()
        let received = await signals(from: engine, feeding: "\(escape)]7;file://localhost/tmp/kovan\(bell)", count: 1)
        #expect(received == [.workingDirectory(URL(fileURLWithPath: "/tmp/kovan"))])
    }

    @Test("a working directory report from another machine stays remote")
    func remoteWorkingDirectory() async {
        let engine = TerminalEngines.makeDefault()
        let report = "\(escape)]7;file://kovan-remote-test.invalid/srv/app\(bell)"
        let received = await signals(from: engine, feeding: report, count: 1)
        #expect(received == [.remoteWorkingDirectory(host: "kovan-remote-test.invalid", path: "/srv/app")])
    }

    @Test("the bell, a notification and a progress report become signals")
    func bellNotificationProgress() async {
        let engine = TerminalEngines.makeDefault()
        let sequence = "\(bell)\(escape)]9;derleme bitti\(bell)\(escape)]9;4;1;40\(bell)"
        let received = await signals(from: engine, feeding: sequence, count: 3)
        #expect(received.contains(.bell))
        #expect(received.contains(.notification(title: nil, body: "derleme bitti")))
        #expect(received.contains(.progress(state: .normal, percent: 40)))
    }

    @Test("a clipboard write is only reported, never performed")
    func clipboardWrite() async {
        let engine = TerminalEngines.makeDefault()
        let payload = Data("gizli".utf8).base64EncodedString()
        let received = await signals(from: engine, feeding: "\(escape)]52;c;\(payload)\(bell)", count: 1)
        #expect(received == [.clipboardWrite("gizli")])
    }

    @Test("fed text can be read back from the grid")
    func snapshot() async {
        let engine = TerminalEngines.makeDefault()
        // The title marks the end of parsing; the grid is read after it arrived.
        _ = await signals(from: engine, feeding: "birinci satır\r\nikinci satır\(escape)]2;done\(bell)", count: 1)
        let snapshot = await engine.snapshot(rows: 0..<2)
        #expect(snapshot.firstRow == 0)
        #expect(snapshot.lines.map { $0.trimmingCharacters(in: .whitespaces) } == ["birinci satır", "ikinci satır"])
        #expect(await engine.snapshot(rows: 500..<600).lines.isEmpty)
    }

    @Test("the buffer text reaches into the scrollback and ends at the last written line")
    func bufferText() async {
        let engine = TerminalEngines.makeDefault()
        let rows = (1...120).map { "satır \($0)" }.joined(separator: "\r\n")
        _ = await signals(from: engine, feeding: rows + "\(escape)]2;done\(bell)", count: 1)

        let all = await engine.bufferText(lastLines: 1000)
        #expect(all.first == "satır 1", "lines that scrolled out of view are included")
        #expect(all.last == "satır 120")
        #expect(all.count == 120)
        #expect(await engine.bufferText(lastLines: 3) == ["satır 118", "satır 119", "satır 120"])
        #expect(await engine.bufferText(lastLines: 0).isEmpty)
    }

    @Test("a buffer dump loses its padding, unwritten cells and the empty lines at its end")
    func bufferDump() {
        let dump = Data("bir  \nik\u{0}\u{0}i\n\n üç\n   \n\n".utf8)
        #expect(BufferText.lastLines(of: dump, count: 10) == ["bir", "ik  i", "", " üç"])
        #expect(BufferText.lastLines(of: dump, count: 1) == [" üç"])
        #expect(BufferText.lastLines(of: Data(), count: 5).isEmpty)
    }

    @Test("paste is wrapped only while the program has bracketed paste enabled")
    func encodePaste() async {
        let engine = TerminalEngines.makeDefault()
        #expect(engine.encodePaste("ls -la") == Array("ls -la".utf8))

        _ = await signals(from: engine, feeding: "\(escape)[?2004h\(escape)]2;on\(bell)", count: 1)
        #expect(engine.encodePaste("ls -la") == Array("\(escape)[200~ls -la\(escape)[201~".utf8))

        _ = await signals(from: engine, feeding: "\(escape)[?2004l\(escape)]2;off\(bell)", count: 1)
        #expect(engine.encodePaste("ls -la") == Array("ls -la".utf8))
    }

    @Test("replies to terminal queries are sent to the input handler")
    func queryReply() async {
        let engine = TerminalEngines.makeDefault()
        let reply = OSAllocatedUnfairLock(initialState: [UInt8]())
        engine.setInputHandler { bytes in reply.withLock { $0.append(contentsOf: bytes) } }

        // Device status report: the terminal answers "OK" (ESC [ 0 n).
        _ = await signals(from: engine, feeding: "\(escape)[5n\(escape)]2;asked\(bell)", count: 1)
        let deadline = ContinuousClock.now + .seconds(2)
        while reply.withLock({ $0.isEmpty }), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(5))
        }
        #expect(reply.withLock { $0 } == Array("\(escape)[0n".utf8))
    }

    @Test("the surface is stable, embeddable and can be paused")
    func surface() {
        let engine = TerminalEngines.makeDefault()
        let surface = engine.makeSurface()
        #expect(surface === engine.makeSurface())

        surface.apply(
            TerminalAppearance(
                fontName: "JetBrainsMono-Regular",
                fontSize: 13,
                foreground: TerminalColor(hex: 0xE6E1D6),
                background: TerminalColor(hex: 0x14120F),
                cursor: TerminalColor(hex: 0xF5B83D),
                selection: TerminalColor(hex: 0x3A3320)
            )
        )
        surface.isRenderingPaused = true
        #expect(!surface.view.isHidden)  // pausing must not hide: SwiftTerm would not resume drawing
        surface.requestImmediateFrame()  // paused and not in a window: a no-op, not a crash
        surface.isRenderingPaused = false
        surface.requestImmediateFrame()
    }

    @Test("colours are built from a hex value")
    func colour() {
        #expect(TerminalColor(hex: 0xF5B83D) == TerminalColor(red: 0xF5, green: 0xB8, blue: 0x3D))
    }
}
