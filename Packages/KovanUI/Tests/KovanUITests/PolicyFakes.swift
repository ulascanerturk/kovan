import Foundation
import KovanCore

/// A fake disk for the autopilot's rules: every path canonicalises to itself (`..` resolved). A path exists as a
/// regular file unless it is named like a bare command word (`swift`, `test`, `make`, … — the words of a command
/// line resolve against the project, and such a project has no file of that name), a test took it away
/// (``remove(_:)``) or it is declared a directory (``addDirectory(_:)``). A file has a digest when a test gave it
/// one (``setDigest(_:for:)``); ``setUnreadable(_:)`` makes one that exists but cannot be digested. It records whether its questions were asked on the main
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
    private var directories: Set<String> = []
    private var unreadable: Set<String> = []
    private var gone: Set<String> = []
    private var unresolvable: Set<String> = []
    private var delay: TimeInterval = 0
    // Guarded by `together`.
    private let together = NSCondition()
    private var meetingSize = 0
    private var waiting = 0
    private var met = false
    private var missed = false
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

    /// The next `count` questions asked off the main thread wait for each other: none is answered before all
    /// of them were asked. A question that waits `timeout` seconds alone is answered anyway and
    /// ``askedTogether`` stays false. This shows that evaluations are in flight at the same time without
    /// measuring how long anything takes.
    func answerOnlyTogether(_ count: Int, timeout: TimeInterval = 10) {
        together.lock()
        meetingSize = count
        meetingTimeout = timeout
        waiting = 0
        met = false
        missed = false
        together.unlock()
    }

    /// Whether the questions of ``answerOnlyTogether(_:timeout:)`` were all waiting at the same time.
    var askedTogether: Bool {
        together.lock()
        defer { together.unlock() }
        return met && !missed
    }

    private var meetingTimeout: TimeInterval = 10

    private func meet() {
        guard !Thread.isMainThread else { return }
        together.lock()
        defer { together.unlock() }
        guard meetingSize > 0, !met, !missed else { return }
        waiting += 1
        if waiting >= meetingSize {
            met = true
            together.broadcast()
            return
        }
        let limit = Date().addingTimeInterval(meetingTimeout)
        while !met {
            if !together.wait(until: limit) {
                missed = !met
                return
            }
        }
    }

    func setDigest(_ digest: String, for path: String) {
        lock.lock()
        digests[path] = digest
        gone.remove(path)
        unreadable.remove(path)
        lock.unlock()
    }

    /// The path is a directory (it has no digest).
    func addDirectory(_ path: String) {
        lock.lock()
        directories.insert(path)
        lock.unlock()
    }

    /// The path is a file that exists but cannot be digested (too large, unreadable).
    func setUnreadable(_ path: String) {
        lock.lock()
        digests[path] = nil
        unreadable.insert(path)
        gone.remove(path)
        lock.unlock()
    }

    /// The path cannot be resolved to a real path: `canonicalPath` answers "" for it (a link loop, an unreadable
    /// parent, a pipe).
    func setUnresolvable(_ path: String) {
        lock.lock()
        unresolvable.insert(path)
        lock.unlock()
    }

    /// The path no longer exists.
    func remove(_ path: String) {
        lock.lock()
        digests[path] = nil
        unreadable.remove(path)
        gone.insert(path)
        lock.unlock()
    }

    var fileSystem: PolicyFileSystem {
        PolicyFileSystem(
            canonicalPath: { self.canonical($0) }, digest: { self.digest($0) }, homeDirectory: home,
            isDirectory: { self.isDirectory($0) })
    }

    private func isDirectory(_ path: String) -> Bool? {
        lock.lock()
        defer { lock.unlock() }
        if directories.contains(path) { return true }
        if gone.contains(path) { return nil }
        if digests[path] != nil || unreadable.contains(path) { return false }
        return Self.commandWords.contains(URL(fileURLWithPath: path).lastPathComponent) ? nil : false
    }

    /// Words of a command line that name no file of the fake's projects.
    private static let commandWords: Set<String> = [
        "swift", "test", "build", "make", "npm", "run", "git", "status", "lint", "staging", "install", "sh", "bash",
        "node", "cat",
    ]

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
        meet()
        lock.lock()
        let wait = delay
        lock.unlock()
        if wait > 0 { Thread.sleep(forTimeInterval: wait) }
        lock.lock()
        let broken = unresolvable.contains(path)
        lock.unlock()
        return broken ? "" : URL(fileURLWithPath: path).standardized.path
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
