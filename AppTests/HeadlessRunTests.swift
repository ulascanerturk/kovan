import Foundation
import KovanCore
import Testing
import os

@testable import Kovan

@Suite("Headless run")
struct HeadlessRunTests {
    @Test("standard output is reported line by line while the command runs, and kept whole")
    func lines() async {
        let spec = SpawnSpec(
            executable: "/bin/sh",
            arguments: [
                "-c", "read message; printf 'bir\\n'; sleep 0.2; printf 'iki\\n\\nüç'; printf ' %s\\n' \"$message\"",
            ],
            workingDirectory: FileManager.default.temporaryDirectory, environment: ["PATH": "/usr/bin:/bin"])
        let seen = OSAllocatedUnfairLock(initialState: [String]())
        let run = HeadlessRun(spec: spec, input: Data("merhaba\n".utf8), timeout: 10) { line in
            seen.withLock { $0.append(String(bytes: line, encoding: .utf8) ?? "?") }
        }
        guard case .finished(let status, let output, _) = await run.result() else {
            Issue.record("the run did not finish")
            return
        }
        #expect(status == 0)
        #expect(seen.withLock { $0 } == ["bir", "iki", "üç merhaba"], "empty lines are skipped")
        #expect(String(bytes: output, encoding: .utf8) == "bir\niki\n\nüç merhaba\n")
    }

    private func shell(_ script: String) -> SpawnSpec {
        SpawnSpec(
            executable: "/bin/sh", arguments: ["-c", script],
            workingDirectory: FileManager.default.temporaryDirectory, environment: ["PATH": "/usr/bin:/bin"])
    }

    @Test("a query keeps the input open until the answer, then closes it: a CLI that serves requests ends")
    func query() async {
        // `cat` ends when its input closes; it would never have printed the line had that happened first.
        let run = HeadlessRun(
            spec: shell("read request; sleep 0.2; echo noise; echo \"answer $request\"; cat >/dev/null; exit 3"),
            input: Data("one\n".utf8), timeout: 10, isAnswer: { $0.starts(with: Data("answer".utf8)) })
        guard case .finished(let status, let output, _) = await run.result() else {
            Issue.record("the run did not finish")
            return
        }
        #expect(status == 0, "answered: how the command ends afterwards does not matter")
        #expect(String(bytes: output, encoding: .utf8) == "noise\nanswer one\n")
    }

    @Test("a query without an answer goes by the exit status, or times out")
    func unanswered() async {
        let failing = HeadlessRun(spec: shell("echo no; exit 4"), input: Data(), timeout: 10, isAnswer: { _ in false })
        guard case .finished(4, _, _) = await failing.result() else {
            Issue.record("expected the exit status")
            return
        }
        let silent = HeadlessRun(spec: shell("cat >/dev/null"), input: Data(), timeout: 0.3, isAnswer: { _ in false })
        guard case .timedOut = await silent.result() else {
            Issue.record("expected a timeout")
            return
        }
    }
}
