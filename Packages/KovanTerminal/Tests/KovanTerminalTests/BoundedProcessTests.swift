import Darwin
import Foundation
import Testing

@testable import KovanTerminal

@Suite("Bounded process", .timeLimit(.minutes(1)))
struct BoundedProcessTests {
    private func run(
        _ path: String, _ arguments: [String] = [], input: String = "", timeout: Duration = .seconds(30),
        limit: Int = 1000, environment: [String: String]? = nil, directory: URL? = nil
    ) async throws -> BoundedProcess.Outcome {
        try await BoundedProcess.run(
            executable: URL(fileURLWithPath: path), arguments: arguments, input: Data(input.utf8), timeout: timeout,
            outputLimit: limit, environment: environment, workingDirectory: directory)
    }

    @Test("output beyond the limit stops the process and is reported as truncated")
    func outputLimit() async throws {
        let outcome = try await run("/usr/bin/yes")
        #expect(outcome.truncated)
        #expect(outcome.standardOutput.count == 1000)
        #expect(!outcome.timedOut)
    }

    @Test("a process that takes too long is stopped, even one that ignores SIGTERM")
    func timeout() async throws {
        // The signal shows that the process was stopped and did not end by itself.
        let start = Date()
        let outcome = try await run("/bin/sleep", ["30"], timeout: .milliseconds(200))
        #expect(outcome.timedOut)
        #expect(outcome.status == SIGTERM)
        // A second, so that a slow machine has run `trap` by then.
        let stubborn = try await run("/bin/sh", ["-c", "trap '' TERM; sleep 30"], timeout: .seconds(1))
        #expect(stubborn.timedOut)
        #expect(stubborn.status == SIGKILL)
        // Its `sleep` lives on and holds the pipes; the run does not wait for it. Far above a loaded CI runner.
        #expect(Date().timeIntervalSince(start) < 25)
    }

    @Test("input is delivered and output read to the end")
    func roundTrip() async throws {
        let outcome = try await run("/bin/cat", input: "merhaba")
        #expect(outcome.status == 0)
        #expect(String(bytes: outcome.standardOutput, encoding: .utf8) == "merhaba")
        let large = String(repeating: "x", count: 300_000)
        let echoed = try await run("/usr/bin/wc", ["-c"], input: large)
        #expect(
            String(bytes: echoed.standardOutput, encoding: .utf8)?.trimmingCharacters(in: .whitespaces) == "300000\n")
    }

    @Test("the exit status, standard error, the environment and the working directory")
    func statusAndSetting() async throws {
        let failed = try await run("/bin/sh", ["-c", "echo oops >&2; exit 3"])
        #expect(failed.status == 3)
        #expect(String(bytes: failed.standardError, encoding: .utf8) == "oops\n")

        let env = try await run("/usr/bin/env", environment: ["ONLY": "this"])
        #expect(String(bytes: env.standardOutput, encoding: .utf8) == "ONLY=this\n")

        let directory = URL(fileURLWithPath: "/private/tmp")
        let pwd = try await run("/bin/pwd", directory: directory)
        #expect(String(bytes: pwd.standardOutput, encoding: .utf8) == "/private/tmp\n")
    }

    @Test("the process gets only its three descriptors")
    func noInheritedDescriptors() async throws {
        let descriptor = open("/dev/null", O_RDONLY)
        defer { close(descriptor) }
        let outcome = try await run("/bin/sh", ["-c", "[ -e /dev/fd/\(descriptor) ] && echo leaked || echo clean"])
        #expect(String(bytes: outcome.standardOutput, encoding: .utf8) == "clean\n")
    }

    @Test("a program that cannot be started is an error")
    func missingProgram() async {
        await #expect(throws: BoundedProcess.SpawnError.self) {
            try await run("/nonexistent/kovan-tool")
        }
    }

    @Test("fifty concurrent runs all end, each with its own output")
    func concurrent() async throws {
        let outputs = try await withThrowingTaskGroup(of: String.self) { group in
            for index in 0..<50 {
                group.addTask {
                    let outcome = try await run("/bin/echo", ["\(index)"])
                    return String(bytes: outcome.standardOutput, encoding: .utf8) ?? ""
                }
            }
            return try await group.reduce(into: []) { $0.append($1) }
        }
        #expect(Set(outputs) == Set((0..<50).map { "\($0)\n" }))
    }
}
