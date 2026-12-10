import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

@Suite("SwiftTerm engine alternate screen", .serialized)
@MainActor
struct AlternateScreenSignalTests {
    private let escape = "\u{1b}"

    /// Feeds `sequence` followed by a title marker and returns the signals that came before the marker.
    private func run(_ engine: any TerminalEngine, _ sequence: String) async -> [TerminalSignal] {
        let collector = Task {
            var received: [TerminalSignal] = []
            for await signal in engine.signals {
                if signal == .title("end") { break }
                received.append(signal)
            }
            return received
        }
        let watchdog = Task {
            try? await Task.sleep(for: .seconds(5))
            collector.cancel()
        }
        engine.feed(Array((sequence + "\(escape)]2;end\u{07}").utf8))
        let result = await collector.value
        watchdog.cancel()
        return result
    }

    @Test("entering and leaving the alternate screen is reported once each")
    func enterAndLeave() async {
        let engine = TerminalEngines.makeDefault()
        #expect(await run(engine, "\(escape)[?1049h") == [.alternateScreen(true)])
        #expect(await run(engine, "\(escape)[?1049l") == [.alternateScreen(false)])
    }

    @Test("a repeated enable reports nothing")
    func repeatedEnable() async {
        let engine = TerminalEngines.makeDefault()
        #expect(await run(engine, "\(escape)[?1049h") == [.alternateScreen(true)])
        #expect(await run(engine, "\(escape)[?1049h").isEmpty)
    }

    @Test("leaving without having entered reports nothing")
    func leaveWithoutEnter() async {
        let engine = TerminalEngines.makeDefault()
        #expect(await run(engine, "\(escape)[?1049l").isEmpty)
    }
}
