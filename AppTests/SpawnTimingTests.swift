import Foundation
import KovanCore
import Testing

@testable import Kovan

@Suite("Spawn timing")
struct SpawnTimingTests {
    @Test("each finished spawn adds one line to the log; an end without a begin adds nothing")
    func log() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kovan-timing-\(UUID().uuidString).log")
        defer { try? FileManager.default.removeItem(at: file) }
        let timing = SpawnTiming(environment: ["KOVAN_TIMING": file.path])
        let one = SessionID(raw: UUID())
        let two = SessionID(raw: UUID())

        timing.end(one)
        timing.begin(one)
        timing.end(one)
        timing.begin(two)
        timing.end(two)
        timing.end(two)

        let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines.allSatisfy { $0.hasPrefix("spawn ") && Double($0.dropFirst(6)) != nil })
    }

    @Test("without the switch nothing is written")
    func silent() {
        let timing = SpawnTiming(environment: [:])
        let id = SessionID(raw: UUID())
        timing.begin(id)
        timing.end(id)
    }
}
