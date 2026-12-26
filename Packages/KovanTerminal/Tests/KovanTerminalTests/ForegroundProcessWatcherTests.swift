import Foundation
import KovanCore
import Testing
import os

@testable import KovanTerminal

@Suite("ForegroundProcessWatcher", .serialized)
struct ForegroundProcessWatcherTests {
    private static let fast = WatchIntervals(active: .milliseconds(10), background: .milliseconds(80))

    /// A scripted foreground: tests change it and count the lookups.
    private final class Script: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: (current: ProcessInfoSnapshot?.none, lookups: 0))
        var lookups: Int { state.withLock { $0.lookups } }

        func set(_ name: String?, pid: Int32 = 100) {
            state.withLock { $0.current = name.map { ProcessInfoSnapshot(pid: pid, parentPID: 1, name: $0) } }
        }

        func lookup() -> ProcessInfoSnapshot? {
            state.withLock {
                $0.lookups += 1
                return $0.current
            }
        }
    }

    /// Consumes the change stream in the background; names are `-` for "no foreground".
    private final class Collector: Sendable {
        private let state = OSAllocatedUnfairLock(initialState: (names: [String](), finished: false))
        var names: [String] { state.withLock { $0.names } }
        var finished: Bool { state.withLock { $0.finished } }

        init(_ stream: AsyncStream<ProcessInfoSnapshot?>) {
            let state = state
            Task {
                for await item in stream { state.withLock { $0.names.append(item?.name ?? "-") } }
                state.withLock { $0.finished = true }
            }
        }

        /// Waits until `condition` holds; `pump` runs between checks (to report PTY activity).
        func wait(
            timeout: Duration = .seconds(30),
            until condition: @Sendable (Collector) -> Bool,
            pump: (() async -> Void)? = nil
        ) async -> Bool {
            let deadline = ContinuousClock.now + timeout
            while !condition(self) {
                if ContinuousClock.now >= deadline { return false }
                await pump?()
                try? await Task.sleep(for: .milliseconds(pump == nil ? 5 : 20))
            }
            return true
        }
    }

    private func makeWatcher(
        _ script: Script,
        mode: ForegroundProcessWatcher.Mode = .active,
        intervals: WatchIntervals = fast,
        isAlive: @escaping @Sendable () -> Bool = { true }
    ) -> ForegroundProcessWatcher {
        ForegroundProcessWatcher(
            mode: mode, intervals: intervals, lookup: { script.lookup() }, isAlive: isAlive)
    }

    @Test("an idle watcher scans nothing and holds no task")
    func idleIsFree() async throws {
        let script = Script()
        let watcher = makeWatcher(script)
        let collector = Collector(watcher.changes)
        try await Task.sleep(for: .milliseconds(250))
        #expect(script.lookups == 0)
        #expect(collector.names.isEmpty)
        #expect(await !watcher.isScanning)
        await watcher.stop()
    }

    @Test("a burst of activity is folded into few scans and the task ends when quiet")
    func burstsAreFolded() async throws {
        let script = Script()
        script.set("zsh")
        let watcher = makeWatcher(script)
        let collector = Collector(watcher.changes)
        for _ in 0..<50 { await watcher.noteActivity() }

        #expect(await collector.wait { $0.names == ["zsh"] })
        #expect(await poll { await !watcher.isScanning })
        let settled = script.lookups
        #expect(settled >= 1 && settled <= 3)
        try await Task.sleep(for: .milliseconds(150))
        #expect(script.lookups == settled)
        await watcher.stop()
    }

    @Test("a change of the foreground is reported once; an unchanged one is not")
    func changesOnly() async throws {
        let script = Script()
        script.set("zsh", pid: 10)
        let watcher = makeWatcher(script)
        let collector = Collector(watcher.changes)

        await watcher.noteActivity()
        #expect(await collector.wait { $0.names == ["zsh"] })
        let before = script.lookups
        await watcher.noteActivity()  // same foreground: scanned, not reported
        #expect(await poll { script.lookups > before })

        script.set("vim", pid: 11)
        await watcher.noteActivity()
        #expect(await collector.wait { $0.names == ["zsh", "vim"] })

        script.set(nil)
        await watcher.noteActivity()
        #expect(await collector.wait { $0.names == ["zsh", "vim", "-"] })
        await watcher.stop()
    }

    @Test("the background interval delays the scan and a mode switch speeds it up")
    func backgroundIsSlower() async throws {
        let script = Script()
        script.set("zsh")
        let watcher = makeWatcher(
            script, mode: .background, intervals: WatchIntervals(active: .milliseconds(5), background: .seconds(3)))
        let collector = Collector(watcher.changes)
        await watcher.noteActivity()
        try await Task.sleep(for: .milliseconds(100))
        #expect(script.lookups == 0)

        await watcher.stop()
        let second = makeWatcher(script, mode: .background)
        let secondCollector = Collector(second.changes)
        await second.noteActivity()
        try await Task.sleep(for: .milliseconds(20))
        #expect(secondCollector.names.isEmpty)  // background interval (80 ms) has not elapsed
        #expect(await secondCollector.wait { $0.names == ["zsh"] })

        await second.setMode(.active)
        script.set("git")
        await second.noteActivity()
        #expect(await secondCollector.wait { $0.names == ["zsh", "git"] })
        await second.stop()
        _ = collector
    }

    @Test("stop cancels a scheduled scan and finishes the stream")
    func stopEndsEverything() async throws {
        let script = Script()
        script.set("zsh")
        let watcher = makeWatcher(script, intervals: WatchIntervals(active: .seconds(30), background: .seconds(30)))
        let collector = Collector(watcher.changes)
        await watcher.noteActivity()
        #expect(await watcher.isScanning)

        await watcher.stop()
        #expect(await !watcher.isScanning)
        await watcher.noteActivity()
        #expect(await !watcher.isScanning)
        #expect(await collector.wait { $0.finished })
        #expect(script.lookups == 0)
        #expect(collector.names.isEmpty)
    }

    @Test("the stream finishes once the child has ended")
    func finishesWhenChildEnds() async throws {
        let script = Script()
        script.set("zsh")
        let alive = OSAllocatedUnfairLock(initialState: true)
        let watcher = makeWatcher(script, isAlive: { alive.withLock { $0 } })
        let collector = Collector(watcher.changes)
        await watcher.noteActivity()
        #expect(await collector.wait { $0.names == ["zsh"] })

        alive.withLock { $0 = false }
        await watcher.noteActivity()
        #expect(await collector.wait { $0.finished })
        #expect(await !watcher.isScanning)
    }

    @Test("a real shell: running a command is reported as a foreground change, then the shell again")
    func realForegroundChange() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let handle = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/sh", ["-i"]), recorder)
        let watcher = ForegroundProcessWatcher(handle: handle, intervals: Self.fast)
        let collector = Collector(watcher.changes)

        await watcher.noteActivity()
        #expect(await collector.wait { $0.names.count == 1 })
        let shellName = try #require(collector.names.first)

        handle.write(Array("sleep 30\n".utf8))
        // The echo of the command is the PTY activity the app would report.
        let sawSleep = await collector.wait { watcherCollector in
            watcherCollector.names.contains("sleep")
        } pump: {
            await watcher.noteActivity()
        }
        #expect(sawSleep)

        handle.write([0x03])  // ^C ends sleep; the shell is in front again
        let back = await collector.wait {
            $0.names.last == shellName
        } pump: {
            await watcher.noteActivity()
        }
        #expect(back, "saw \(collector.names), expected to end with \(shellName)")

        await watcher.stop()
        await host.terminate(handle, grace: .milliseconds(300))
    }

    private func poll(timeout: Duration = .seconds(30), _ condition: @Sendable () async -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !(await condition()) {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }
}
