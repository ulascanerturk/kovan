import Foundation
import KovanCore

/// A fake disk for the autopilot's rules: every path is an existing file that canonicalises to itself
/// (`..` resolved), unless the test says otherwise. It records whether its questions were asked on the main
/// thread, and can hold one question until the test lets it go — to change the window while a verdict is
/// being computed.
final class FakePolicyDisk: @unchecked Sendable {
    // Safe: every mutable field is guarded by `lock`.
    private let lock = NSLock()
    private var mainThreadCalls = 0
    private var calls = 0
    private var armed = false
    private var blocked = false
    private let gate = DispatchSemaphore(value: 0)
    private var digests: [String: String] = [:]
    private var delay: TimeInterval = 0
    let home = "/Users/nobody"

    /// How many questions were asked, and how many of them on the main thread.
    var counts: (all: Int, onMain: Int) {
        lock.lock()
        defer { lock.unlock() }
        return (calls, mainThreadCalls)
    }

    /// Whether a held question waits for ``release()``.
    var isBlocked: Bool {
        lock.lock()
        defer { lock.unlock() }
        return blocked
    }

    /// The next question is held until ``release()``.
    func hold() {
        lock.lock()
        armed = true
        lock.unlock()
    }

    /// Every question from now on takes this long to answer (a slow disk).
    func slowDown(by seconds: TimeInterval) {
        lock.lock()
        delay = seconds
        lock.unlock()
    }

    /// Lets the held question go.
    func release() { gate.signal() }

    func setDigest(_ digest: String, for path: String) {
        lock.lock()
        digests[path] = digest
        lock.unlock()
    }

    var fileSystem: PolicyFileSystem {
        PolicyFileSystem(
            canonicalPath: { self.canonical($0) }, digest: { self.digest($0) }, homeDirectory: home,
            isDirectory: { _ in false })
    }

    private func note() -> Bool {
        lock.lock()
        calls += 1
        if Thread.isMainThread { mainThreadCalls += 1 }
        let hold = armed
        if hold {
            armed = false
            blocked = true
        }
        lock.unlock()
        return hold
    }

    private func canonical(_ path: String) -> String {
        if note() {
            gate.wait()
            lock.lock()
            blocked = false
            lock.unlock()
        }
        lock.lock()
        let wait = delay
        lock.unlock()
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        return URL(fileURLWithPath: path).standardized.path
    }

    private func digest(_ path: String) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return digests[path]
    }
}

/// The request each session's waiting hook belongs to, as the app's table keeps it (`PendingDecisions`).
final class FakeHookTable: @unchecked Sendable {
    // Safe: guarded by `lock`.
    private let lock = NSLock()
    private var table: [SessionID: String] = [:]

    func register(_ request: String, for session: SessionID) {
        lock.lock()
        table[session] = request
        lock.unlock()
    }

    func waiting(for session: SessionID) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return table[session]
    }
}
