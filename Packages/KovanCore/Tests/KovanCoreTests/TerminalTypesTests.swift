import Foundation
import Testing

@testable import KovanCore

@Suite("Shared terminal types")
struct TerminalTypesTests {
    @Test("the standard grid is 80 by 24 with unknown pixel size")
    func standardSize() {
        #expect(TerminalSize.standard == TerminalSize(cols: 80, rows: 24, pixelWidth: 0, pixelHeight: 0))
    }

    @Test("a terminal size survives a JSON round trip")
    func sizeRoundTrip() throws {
        let size = TerminalSize(cols: 125, rows: 40, pixelWidth: 1000, pixelHeight: 640)
        let decoded = try JSONDecoder().decode(TerminalSize.self, from: JSONEncoder().encode(size))
        #expect(decoded == size)
    }

    @Test("a spawn spec defaults to the executable as argv[0] and the standard grid")
    func spawnSpecDefaults() {
        let spec = SpawnSpec(
            executable: "/bin/zsh",
            workingDirectory: URL(fileURLWithPath: "/tmp"),
            environment: ["TERM": "xterm-256color"]
        )
        #expect(spec.argv0 == nil)
        #expect(spec.arguments.isEmpty)
        #expect(spec.initialSize == .standard)
    }

    @Test("command-finished signals compare by exit code")
    func signalEquality() {
        #expect(TerminalSignal.commandFinished(exitCode: 0) == .commandFinished(exitCode: 0))
        #expect(TerminalSignal.commandFinished(exitCode: 0) != .commandFinished(exitCode: nil))
    }
}
