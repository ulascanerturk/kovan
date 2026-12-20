import Foundation
import KovanCore

/// A decision log that remembers every call, can fail, and can be asked what it was asked.
final class RecordingDecisionLog: AutopilotDecisionLog, @unchecked Sendable {
    // Safe: every field is guarded by `lock`.
    private let lock = NSLock()
    private var stored: [AutopilotDecisionRecord] = []
    private var calls: [String] = []
    private var purges: [Date] = []
    private var failing = false
    private var extraRows = 0

    /// The rows written, oldest first.
    var rows: [AutopilotDecisionRecord] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    /// Every call, by name (`append`, `records`, `count`, `deleteAll`, `purge`).
    var allCalls: [String] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    /// The cutoffs of the purges.
    var cutoffs: [Date] {
        lock.lock()
        defer { lock.unlock() }
        return purges
    }

    /// Every call from now on throws.
    func fail(_ failing: Bool = true) {
        lock.lock()
        self.failing = failing
        lock.unlock()
    }

    /// `count()` reports this many rows more than `records()` returns (rows of a newer version).
    func pretendUnreadable(_ rows: Int) {
        lock.lock()
        extraRows = rows
        lock.unlock()
    }

    /// Puts rows into the store without it being a call of the app.
    func seed(_ records: [AutopilotDecisionRecord]) {
        lock.lock()
        stored.append(contentsOf: records)
        lock.unlock()
    }

    struct Failure: Error {}

    private func locked<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }

    private func note(_ name: String) throws {
        let fails = locked {
            calls.append(name)
            return failing
        }
        if fails { throw Failure() }
    }

    func append(_ record: AutopilotDecisionRecord) async throws {
        try note("append")
        locked { stored.append(record) }
    }

    func records() async throws -> [AutopilotDecisionRecord] {
        try note("records")
        return locked { Array(stored.reversed()) }
    }

    func count() async throws -> Int {
        try note("count")
        return locked { stored.count + extraRows }
    }

    func deleteAll() async throws {
        try note("deleteAll")
        locked {
            stored = []
            extraRows = 0
        }
    }

    func purge(olderThan cutoff: Date) async throws -> Int {
        try note("purge")
        locked { purges.append(cutoff) }
        return 0
    }
}
