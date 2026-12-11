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
}
