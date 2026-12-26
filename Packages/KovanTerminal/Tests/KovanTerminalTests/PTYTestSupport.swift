import Foundation
import KovanCore
import os

@testable import KovanTerminal

/// Collects the output and the exit of one PTY child for assertions.
final class PTYRecorder: Sendable {
    private struct State {
        var output: [UInt8] = []
        var exit: PTYExit?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    var text: String {
        String(bytes: state.withLock { $0.output }, encoding: .utf8) ?? ""
    }

    var exit: PTYExit? {
        state.withLock { $0.exit }
    }

    func record(_ bytes: [UInt8]) {
        state.withLock { $0.output.append(contentsOf: bytes) }
    }

    func record(_ exit: PTYExit) {
        state.withLock { $0.exit = exit }
    }

    /// Waits until `condition` holds or the timeout passes; returns whether it held. It returns as soon as the
    /// condition holds, so the limit is far above what a loaded CI runner needs.
    func wait(timeout: Duration = .seconds(30), until condition: @Sendable (PTYRecorder) -> Bool) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition(self) {
            if ContinuousClock.now >= deadline { return false }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return true
    }

    func waitForExit(timeout: Duration = .seconds(30)) async -> PTYExit? {
        _ = await wait(timeout: timeout) { $0.exit != nil }
        return exit
    }
}

enum PTYFixture {
    /// A minimal environment: tests never inherit the developer's environment or home directory.
    static let environment = ["PATH": "/usr/bin:/bin", "TERM": "xterm-256color", "LANG": "en_US.UTF-8"]

    static func spec(
        _ executable: String,
        _ arguments: [String] = [],
        argv0: String? = nil,
        environment: [String: String] = PTYFixture.environment,
        size: TerminalSize = .standard
    ) -> SpawnSpec {
        SpawnSpec(
            executable: executable,
            argv0: argv0,
            arguments: arguments,
            workingDirectory: FileManager.default.temporaryDirectory,
            environment: environment,
            initialSize: size
        )
    }

    static func spawn(_ host: PTYHost, _ spec: SpawnSpec, _ recorder: PTYRecorder) async throws -> PTYHandle {
        try await host.spawn(spec, onOutput: { recorder.record($0) }, onExit: { recorder.record($0) })
    }
}
