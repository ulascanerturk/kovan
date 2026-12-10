import Foundation
import KovanUI
import Testing

@testable import Kovan

@Suite("CLI version probe")
struct VersionProbeTests {
    @Test("the last line of the output is the version; shell noise before it is ignored")
    func version() {
        let result = VersionProbe.interpret(status: 0, output: "welcome banner\n\n2.1.339 (Claude Code)\n", errors: "")
        #expect(result == .version("2.1.339 (Claude Code)"))
    }

    @Test("status 127 or a not-found message means the CLI is not installed")
    func notFound() {
        #expect(VersionProbe.interpret(status: 127, output: "", errors: "") == .notFound)
        #expect(
            VersionProbe.interpret(status: 1, output: "", errors: "zsh:1: command not found: claude") == .notFound)
    }

    @Test("another failure reports the last error line; success without output is a failure")
    func failures() {
        #expect(VersionProbe.interpret(status: 2, output: "", errors: "first\nboom\n") == .failed("boom"))
        #expect(VersionProbe.interpret(status: 3, output: "", errors: "") == .failed("exit 3"))
        #expect(VersionProbe.interpret(status: 0, output: "\n", errors: "") == .failed("no output"))
    }

    @Test("a real command is run through the shell and a missing one is reported, within the timeout")
    func run() async {
        // A temporary home: the login shell must not read the user's own startup files.
        let environment = ["PATH": "/usr/bin:/bin", "HOME": FileManager.default.temporaryDirectory.path]
        let echoed = await VersionProbe.run(
            shell: "/bin/sh", commandLine: "echo 1.2.3", environment: environment, timeout: 10)
        #expect(echoed == .version("1.2.3"))
        let missing = await VersionProbe.run(
            shell: "/bin/sh", commandLine: "exec kovan-no-such-cli --version", environment: environment, timeout: 10)
        #expect(missing == .notFound)
        let slow = await VersionProbe.run(
            shell: "/bin/sh", commandLine: "sleep 5", environment: environment, timeout: 0.3)
        #expect(slow == .timedOut)
    }
}
