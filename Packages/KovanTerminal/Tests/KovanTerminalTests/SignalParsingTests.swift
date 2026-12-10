import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

@Suite("Signal parsing")
struct SignalParsingTests {
    @Test(
        "OSC 133 payloads map to shell integration signals",
        arguments: [
            ("A", TerminalSignal.promptStart),
            ("A;cl=m", .promptStart),
            ("B", .commandStart),
            ("C", .commandExecuted),
            ("D", .commandFinished(exitCode: nil)),
            ("D;0", .commandFinished(exitCode: 0)),
            ("D;130", .commandFinished(exitCode: 130)),
            ("D;1;aid=42", .commandFinished(exitCode: 1)),
            ("D;oops", .commandFinished(exitCode: nil)),
        ] as [(String, TerminalSignal)]
    )
    func shellIntegration(payload: String, expected: TerminalSignal) {
        #expect(SignalParsing.shellIntegration(payload: Array(payload.utf8)) == expected)
    }

    @Test("unknown or empty OSC 133 payloads produce no signal", arguments: ["", "Z", "P;k=i"])
    func unknownShellIntegration(payload: String) {
        #expect(SignalParsing.shellIntegration(payload: Array(payload.utf8)) == nil)
    }

    @Test("OSC 7 reports are accepted as file URLs or absolute paths")
    func workingDirectory() {
        let local: (String) -> Bool = { LocalHost.matches($0, localName: "mac.local") }
        func parse(_ report: String) -> TerminalSignal? { SignalParsing.workingDirectory(report, isLocalHost: local) }
        #expect(
            parse("file://mac.local/Users/dev/proje") == .workingDirectory(URL(fileURLWithPath: "/Users/dev/proje")))
        #expect(parse("file:///tmp/a%20b") == .workingDirectory(URL(fileURLWithPath: "/tmp/a b")))
        #expect(parse("/var/log") == .workingDirectory(URL(fileURLWithPath: "/var/log")))
        #expect(parse("relative/path") == nil)
        #expect(parse("https://example.com/x") == nil)
        #expect(parse("/" + String(repeating: "a", count: 5000)) == nil)
    }

    @Test("OSC 7 naming another machine is a remote directory, never a local one")
    func remoteWorkingDirectory() {
        let local: (String) -> Bool = { LocalHost.matches($0, localName: "mac.local") }
        #expect(
            SignalParsing.workingDirectory("file://build-01/home/dev/my%20app", isLocalHost: local)
                == .remoteWorkingDirectory(host: "build-01", path: "/home/dev/my app"))
        #expect(
            SignalParsing.workingDirectory("file://localhost/tmp", isLocalHost: local)
                == .workingDirectory(URL(fileURLWithPath: "/tmp")))
    }

    @Test("this Mac is recognised by its full name, its first label, localhost and loopback")
    func localHostNames() {
        for host in ["", "localhost", "127.0.0.1", "::1", "MAC.local", "mac", "mac.lan"] {
            #expect(LocalHost.matches(host, localName: "mac.local"), "\(host)")
        }
        for host in ["build-01", "macmini.local", "example.com"] {
            #expect(!LocalHost.matches(host, localName: "mac.local"), "\(host)")
        }
    }

    @Test("text from the program is cut to the maximum length")
    func bounded() {
        let long = String(repeating: "ş", count: SignalParsing.maximumTextLength + 10)
        #expect(SignalParsing.bounded(long).count == SignalParsing.maximumTextLength)
        #expect(SignalParsing.bounded("kısa") == "kısa")
    }
}
