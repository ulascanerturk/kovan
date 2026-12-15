import Foundation
import KovanCore
import os

/// Measures how long a new tab takes from the request to the running process (NFR-03): an
/// `os_signpost` interval named `spawn`, and — when `KOVAN_TIMING=<file>` is set — one line per
/// session in that file (`spawn <milliseconds>`), for the measurement script.
final class SpawnTiming: Sendable {
    private let signposter = OSSignposter(subsystem: "app.kovan", category: "session")
    private let pending = OSAllocatedUnfairLock(
        initialState: [SessionID: (ContinuousClock.Instant, OSSignpostIntervalState)]())
    private let logFile: URL?
    /// How long the last sessions took to start, in milliseconds, oldest first (the diagnostic bundle).
    private let durations = OSAllocatedUnfairLock(initialState: [Double]())
    /// How many of them are kept.
    static let kept = 12

    /// The start times of the last sessions, in milliseconds, oldest first.
    var recent: [Double] { durations.withLock { $0 } }

    init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        logFile = environment["KOVAN_TIMING"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0) }
    }

    /// The session's process specification is being built.
    func begin(_ session: SessionID) {
        let state = signposter.beginInterval("spawn")
        pending.withLock { $0[session] = (ContinuousClock.now, state) }
    }

    /// The session's process is running.
    func end(_ session: SessionID) {
        guard let (start, state) = pending.withLock({ $0.removeValue(forKey: session) }) else { return }
        signposter.endInterval("spawn", state)
        let elapsed = ContinuousClock.now - start
        let milliseconds = Double(elapsed.components.seconds) * 1000 + Double(elapsed.components.attoseconds) / 1e15
        durations.withLock {
            $0.append(milliseconds)
            if $0.count > Self.kept { $0.removeFirst($0.count - Self.kept) }
        }
        guard let logFile else { return }
        let line = String(format: "spawn %.2f\n", milliseconds)
        if let handle = try? FileHandle(forWritingTo: logFile) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(line.utf8))
        } else {
            try? Data(line.utf8).write(to: logFile)
        }
    }
}
