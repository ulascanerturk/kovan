import Foundation
import KovanCore
import Testing
import os

@testable import KovanTerminal

/// The foreground facts through the `TerminalProcess` protocol, on a real interactive `/bin/sh`.
@Suite("TerminalProcess foreground", .serialized)
struct TerminalProcessForegroundTests {
    private func shellSpec() -> SpawnSpec {
        var environment = PTYFixture.environment
        environment["HOME"] = FileManager.default.temporaryDirectory.path
        environment["PS1"] = "kovan$ "
        return PTYFixture.spec("/bin/sh", ["-i"], environment: environment)
    }

    private func waitFor(_ timeout: Duration = .seconds(30), _ condition: @Sendable () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    @Test("one-shot query: nil at the prompt, sleep while it runs, nil again afterwards")
    func oneShot() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let handle = try await PTYFixture.spawn(host, shellSpec(), recorder)
        let process: any TerminalProcess = handle
        #expect(await recorder.wait { $0.text.contains("kovan$") })
        #expect(process.foregroundProcess() == nil)
        #expect(!process.hasRunningChildren)

        process.write(Array("sleep 60\n".utf8))
        #expect(await waitFor { process.foregroundProcess()?.name == "sleep" })
        #expect(process.hasRunningChildren)
        let foreground = try #require(process.foregroundProcess())
        #expect(foreground.parentPID == process.processID)

        // Interrupt the command; the shell is in the foreground again.
        process.write([0x03])
        #expect(await waitFor { process.foregroundProcess() == nil && !process.hasRunningChildren })
        await host.terminate(handle, grace: .milliseconds(500))
        #expect(process.foregroundProcess() == nil)
        #expect(!process.hasRunningChildren)
    }

    @Test("the watcher through the protocol reports the command, then nil, and ends when stopped")
    func stream() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let handle = try await PTYFixture.spawn(host, shellSpec(), recorder)
        let process: any TerminalProcess = handle
        let watcher = process.watchForeground(mode: .active)
        let names = OSAllocatedUnfairLock(initialState: [String]())
        let finished = OSAllocatedUnfairLock(initialState: false)
        Task {
            for await item in watcher.changes { names.withLock { $0.append(item?.name ?? "-") } }
            finished.withLock { $0 = true }
        }
        #expect(await recorder.wait { $0.text.contains("kovan$") })
        await watcher.noteActivity()
        #expect(await waitFor { names.withLock { $0 } == ["-"] })

        process.write(Array("sleep 30\n".utf8))
        #expect(
            await waitFor {
                Task { await watcher.noteActivity() }
                return names.withLock { $0.contains("sleep") }
            })
        process.write([0x03])
        #expect(
            await waitFor {
                Task { await watcher.noteActivity() }
                return names.withLock { $0.last == "-" && $0.count >= 3 }
            })
        await watcher.stop()
        #expect(await waitFor { finished.withLock { $0 } })
        await host.terminate(handle, grace: .milliseconds(500))
    }
}
