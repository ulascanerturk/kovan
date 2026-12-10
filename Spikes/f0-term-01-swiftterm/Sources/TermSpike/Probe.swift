import Foundation

/// Timestamps shared between the main thread, the PTY IO queue and the Metal
/// completion thread.
///
/// `@unchecked Sendable`: every stored property is read and written under `lock`.
final class Probe: @unchecked Sendable {
    private let lock = NSLock()
    private var lastPresent: UInt64 = 0
    private var presentCount = 0
    private var byteCount = 0
    private var batches = 0
    private var presentTimes: [UInt64] = []
    private var awaitingEcho = false
    private var awaitingPresent = false
    private var readAt: UInt64 = 0
    private var presentAt: UInt64 = 0

    /// Called when a frame has been completed by the GPU (or drawn by Core Graphics).
    func notePresent() {
        let time = nowNanos()
        lock.lock()
        lastPresent = time
        presentCount += 1
        if presentTimes.count < 100_000 { presentTimes.append(time) }
        if awaitingPresent {
            presentAt = time
            awaitingPresent = false
        }
        lock.unlock()
    }

    /// Called on the IO queue before a batch is handed to the engine.
    func noteData(_ count: Int) {
        let time = nowNanos()
        lock.lock()
        byteCount += count
        batches += 1
        if awaitingEcho {
            readAt = time
            awaitingEcho = false
            awaitingPresent = true
        }
        lock.unlock()
    }

    func armKey() {
        lock.lock()
        awaitingEcho = true
        awaitingPresent = false
        readAt = 0
        presentAt = 0
        lock.unlock()
    }

    func keyTimes() -> (read: UInt64, present: UInt64) {
        lock.lock()
        defer { lock.unlock() }
        return (readAt, presentAt)
    }

    func snapshot() -> (lastPresent: UInt64, presentCount: Int, bytes: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (lastPresent, presentCount, byteCount)
    }

    /// The first frame completed at or after `time`, or nil when none was.
    func firstPresent(after time: UInt64) -> UInt64? {
        lock.lock()
        defer { lock.unlock() }
        return presentTimes.first { $0 >= time }
    }

    func batchCount() -> Int {
        lock.lock()
        defer { lock.unlock() }
        return batches
    }

    func reset() {
        lock.lock()
        byteCount = 0
        batches = 0
        presentCount = 0
        presentTimes.removeAll(keepingCapacity: true)
        lock.unlock()
    }
}
