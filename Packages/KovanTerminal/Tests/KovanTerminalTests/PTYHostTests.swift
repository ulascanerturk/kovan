import Darwin
import Foundation
import KovanCore
import Testing
import os

@testable import KovanTerminal

@Suite("PTYHost", .serialized)
struct PTYHostTests {
    @Test("output of the child is delivered and a clean exit is reported")
    func outputAndExit() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        _ = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/echo", ["merhaba kovan"]), recorder)

        #expect(await recorder.waitForExit() == .exited(code: 0))
        #expect(recorder.text.contains("merhaba kovan"))
    }

    /// Regression: an exiting child waits in the kernel until its output has been read. The exit path
    /// must keep reading instead of blocking on the child, or both wait for each other.
    @Test("a child that writes and exits at once is reaped promptly with all its output", arguments: [1, 200, 4000])
    func writeAndExit(lines: Int) async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let script =
            "i=0; while [ $i -lt \(lines) ]; do echo 0123456789012345678901234567890123456789; i=$((i+1)); done"
        let started = ContinuousClock.now
        _ = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/sh", ["-c", script]), recorder)

        #expect(await recorder.waitForExit(timeout: .seconds(10)) == .exited(code: 0))
        #expect(ContinuousClock.now - started < .seconds(4))
        let received = recorder.text.split(separator: "\r\n", omittingEmptySubsequences: true)
        #expect(received.count == lines)
        #expect(received.allSatisfy { $0 == "0123456789012345678901234567890123456789" })
    }

    @Test("a non-zero exit status is reported", arguments: [1, 3, 42] as [Int32])
    func exitStatus(code: Int32) async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        _ = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/sh", ["-c", "exit \(code)"]), recorder)

        #expect(await recorder.waitForExit() == .exited(code: code))
    }

    @Test("bytes written to the handle reach the child and are echoed by the terminal")
    func writeIsEchoed() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let handle = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/cat"), recorder)

        handle.write(Array("kovan\n".utf8))
        // Once from the terminal's echo, once from cat itself.
        let echoed = await recorder.wait { $0.text.components(separatedBy: "kovan").count >= 3 }
        #expect(echoed)

        await host.terminate(handle, grace: .milliseconds(500))
        #expect(handle.exit != nil)
    }

    @Test("the initial grid size and a later resize are visible to the child")
    func sizes() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let size = TerminalSize(cols: 132, rows: 43)
        let script = "stty size; read line; stty size"
        let handle = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/sh", ["-c", script], size: size), recorder)

        #expect(await recorder.wait { $0.text.contains("43 132") })
        handle.resize(TerminalSize(cols: 90, rows: 30))
        handle.write(Array("\n".utf8))

        #expect(await recorder.waitForExit() == .exited(code: 0))
        #expect(recorder.text.contains("30 90"))
    }

    @Test("the child gets exactly the given environment and nothing from this process")
    func exactEnvironment() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        var environment = PTYFixture.environment
        environment["KOVAN_TEST_MARKER"] = "bal"
        _ = try await PTYFixture.spawn(host, PTYFixture.spec("/usr/bin/env", environment: environment), recorder)

        #expect(await recorder.waitForExit() == .exited(code: 0))
        let lines = Set(recorder.text.split(whereSeparator: \.isNewline).map(String.init))
        #expect(lines == Set(environment.map { "\($0.key)=\($0.value)" }))
    }

    /// Regression: the child side was opened only after the fork; a child that was done before that left no
    /// descriptor of it open, and macOS threw its output away.
    @Test("the output of children that end at once is never lost")
    func shortLived() async throws {
        let host = PTYHost()
        for number in 0..<20 {
            let recorder = PTYRecorder()
            _ = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/echo", ["kovan \(number)"]), recorder)
            #expect(await recorder.waitForExit(timeout: .seconds(30)) == .exited(code: 0))
            #expect(recorder.text.contains("kovan \(number)"))
        }
    }

    @Test("the child starts in the given working directory with the given argv[0]")
    func directoryAndArgv0() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let spec = PTYFixture.spec("/bin/sh", ["-c", "echo \"argv0=$0\"; pwd -P"], argv0: "kovan-sh")
        _ = try await PTYFixture.spawn(host, spec, recorder)

        #expect(await recorder.waitForExit() == .exited(code: 0))
        #expect(recorder.text.contains("argv0=kovan-sh"))
        #expect(recorder.text.contains(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path))
    }

    @Test("a missing executable ends the child with status 127")
    func missingExecutable() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        _ = try await PTYFixture.spawn(host, PTYFixture.spec("/nonexistent/kovan-binary"), recorder)

        #expect(await recorder.waitForExit() == .exited(code: 127))
    }

    @Test("terminate escalates to SIGKILL when the child ignores SIGHUP and SIGTERM, and leaves no zombie")
    func terminateEscalates() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let script = "trap '' HUP TERM; echo ready; while :; do sleep 1; done"
        let handle = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/sh", ["-c", script]), recorder)
        #expect(await recorder.wait { $0.text.contains("ready") })

        await host.terminate(handle, grace: .milliseconds(200))

        #expect(handle.exit == .signaled(signal: SIGKILL))
        #expect(await recorder.waitForExit() == .signaled(signal: SIGKILL))
        // A reaped process no longer exists; a zombie would still answer signal 0.
        #expect(kill(handle.processID, 0) == -1)
        #expect(errno == ESRCH)
    }

    @Test("terminate ends a cooperative child with the first signal")
    func terminateWithHangup() async throws {
        let host = PTYHost()
        let recorder = PTYRecorder()
        let handle = try await PTYFixture.spawn(host, PTYFixture.spec("/bin/cat"), recorder)

        await host.terminate(handle, grace: .seconds(2))

        #expect(handle.exit == .signaled(signal: SIGHUP))
    }

    @Test("a megabyte of output arrives complete and in far fewer batches than kernel reads")
    func floodIsBatched() async throws {
        let host = PTYHost()
        let batches = BatchCounter()
        let recorder = PTYRecorder()
        // 16384 lines of 64 bytes; the terminal turns each "\n" into "\r\n".
        let script =
            "i=0; while [ $i -lt 128 ]; do yes 0123456789012345678901234567890123456789012345678901234567890"
            + "12 | head -n 128; i=$((i+1)); done"
        _ = try await host.spawn(
            PTYFixture.spec("/bin/sh", ["-c", script]),
            onOutput: {
                batches.increment()
                recorder.record($0)
            },
            onExit: { recorder.record($0) }
        )

        #expect(await recorder.waitForExit(timeout: .seconds(20)) == .exited(code: 0))
        let lines = recorder.text.split(separator: "\r\n", omittingEmptySubsequences: true)
        #expect(lines.count == 128 * 128)
        #expect(lines.allSatisfy { $0.count == 63 })
        // Unbatched, about 1 KiB per read would mean more than a thousand deliveries.
        #expect(batches.value < 600)
    }
}

final class BatchCounter: Sendable {
    private let count = OSAllocatedUnfairLock(initialState: 0)

    var value: Int { count.withLock { $0 } }

    func increment() {
        count.withLock { $0 += 1 }
    }
}
