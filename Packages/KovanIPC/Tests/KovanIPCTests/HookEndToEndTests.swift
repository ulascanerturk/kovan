import Foundation
import KovanCore
import KovanIPCWire
import Testing

@testable import KovanIPC

@Suite("kovan-hook end to end", .serialized)
struct HookEndToEndTests {
    private let basePath = "/usr/bin:/bin"

    private func environment(_ rig: TestBridge, _ session: (id: SessionID, token: String)) -> [String: String] {
        [
            "PATH": basePath,
            Wire.Environment.sessionID: session.id.raw.uuidString,
            Wire.Environment.token: session.token,
            Wire.Environment.socket: rig.socketPath,
        ]
    }

    @Test("the release binary builds")
    func builds() throws {
        _ = try HookBinary.location.get()
    }

    @Test("an event arrives intact with the CLI's own bytes as payload")
    func eventArrives() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let payload = #"{"tool_name":"Bash","tool_input":{"command":"echo \"hi\" é 😀"},"n":[1,2.5,null]}"#
        let result = try await runHook(
            ["claude", "PreToolUse"],
            environment: environment(rig, session),
            stdin: Data(payload.utf8),
            directory: rig.directory
        )
        #expect(result.status == 0 && result.stdout.isEmpty && result.stderr.isEmpty)
        #expect(await rig.collector.waitForCount(1))
        let event = try #require(await rig.collector.events.first)
        #expect(event.session == session.id)
        #expect(event.raw.agent == .claudeCode && event.raw.event == "PreToolUse")
        #expect(text(event.raw.payload) == payload)
        #expect(event.peerPID == result.pid)
        #expect(event.responder == nil)
        await rig.stop()
    }

    @Test("pretty-printed JSON stays one line and non-JSON stdin becomes a JSON string")
    func payloadShapes() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let env = environment(rig, session)
        _ = try await runHook(
            ["codex", "Pretty"], environment: env, stdin: Data("{\n  \"a\": 1\n}\n".utf8), directory: rig.directory)
        _ = try await runHook(
            ["gemini", "Text"], environment: env, stdin: Data("plain \"text\"\n".utf8), directory: rig.directory)
        _ = try await runHook(["generic", "Empty"], environment: env, directory: rig.directory)
        #expect(await rig.collector.waitForCount(3))
        let byName = Dictionary(
            uniqueKeysWithValues: await rig.collector.events.map {
                ($0.raw.event, text($0.raw.payload))
            })
        #expect(byName["Pretty"] == "{   \"a\": 1 }")
        #expect(byName["Text"] == #""plain \"text\"\n""#)
        #expect(byName["Empty"] == #""""#)
        let agents = await rig.collector.events.map(\.raw.agent)
        #expect(agents == [.codex, .geminiCLI, .generic])
        await rig.stop()
    }

    @Test("stdin beyond 1 MiB is cut: the event still arrives, as a string, and the hook exits 0")
    func oversizedStdin() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let big = #"{"blob":""# + String(repeating: "x", count: 1_500_000) + #""}"#
        let result = try await runHook(
            ["claude", "Big"], environment: environment(rig, session), stdin: Data(big.utf8), directory: rig.directory)
        #expect(result.status == 0 && result.stdout.isEmpty)
        #expect(await rig.collector.waitForCount(1))
        let payload = try #require(await rig.collector.events.first?.raw.payload)
        #expect(payload.first == UInt8(ascii: "\"") && payload.count <= Wire.maxPayloadBytes + 2)
        await rig.stop()
    }

    @Test("without the environment: exit 0, no output, even with garbage arguments")
    func noEnvironment() async throws {
        let directory = TempDirectory()
        for arguments in [
            [], ["claude"], ["claude", "PreToolUse"], ["--%%", "--decision-timeout", "abc", "----", "x"],
            ["--chain"], ["--decision-timeout"], ["a", "b", "--decision-timeout=-5", "--unknown", "c", "d"],
        ] {
            let result = try await runHook(
                arguments, environment: ["PATH": basePath], stdin: Data("{}".utf8), directory: directory)
            #expect(result.status == 0, "arguments \(arguments)")
            #expect(result.stdout.isEmpty && result.stderr.isEmpty, "arguments \(arguments)")
        }
        // No stdin at all (closed to /dev/null equivalent: empty file).
        let result = try await runHook(["claude", "X"], environment: [:], directory: directory)
        #expect(result.status == 0 && result.stdout.isEmpty)
    }

    @Test("an unreachable socket never fails the hook and costs far less than a second")
    func unreachable() async throws {
        let directory = TempDirectory()
        let session = (id: SessionID(), token: "t")
        let missing = [
            Wire.Environment.sessionID: session.id.raw.uuidString, Wire.Environment.token: session.token,
            Wire.Environment.socket: directory.file("nobody-home"), "PATH": basePath,
        ]
        let missingResult = try await runHook(
            ["claude", "PreToolUse"], environment: missing, stdin: Data("{}".utf8), directory: directory)
        #expect(missingResult.status == 0 && missingResult.stdout.isEmpty && missingResult.stderr.isEmpty)
        #expect(missingResult.seconds < 0.5)

        var tooLong = missing
        tooLong[Wire.Environment.socket] = "/tmp/" + String(repeating: "z", count: 150)
        let longResult = try await runHook(
            ["claude", "PreToolUse"], environment: tooLong, stdin: Data("{}".utf8), directory: directory)
        #expect(longResult.status == 0 && longResult.stdout.isEmpty)

        var debugging = missing
        debugging[Wire.Environment.debug] = "1"
        let debugResult = try await runHook(
            ["claude", "PreToolUse"], environment: debugging, stdin: Data("{}".utf8), directory: directory)
        #expect(debugResult.status == 0 && debugResult.stdout.isEmpty)
        #expect(text(debugResult.stderr).contains("kovan-hook:"))
    }

    @Test("a wrong token is silently dropped by the bridge and the hook still exits 0")
    func wrongToken() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        var env = environment(rig, session)
        env[Wire.Environment.token] = "not-the-token"
        let result = try await runHook(
            ["claude", "PreToolUse"], environment: env, stdin: Data("{}".utf8), directory: rig.directory)
        #expect(result.status == 0 && result.stdout.isEmpty && result.stderr.isEmpty)
        #expect(await eventually { rig.diagnostics.rejected[.badToken] == 1 })
        await rig.stop()
    }

    @Test("--chain gets the same stdin, its stdout passes through byte for byte, its exit status is not propagated")
    func chain() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let env = environment(rig, session)
        let input = Data("{\"statusline\":\"é\"}\n".utf8)

        let echoed = try await runHook(
            ["claude", "StatusLine", "--chain", "cat; printf '|tail'"], environment: env, stdin: input,
            directory: rig.directory)
        #expect(echoed.status == 0)
        #expect(echoed.stdout == input + Data("|tail".utf8))
        #expect(await rig.collector.waitForCount(1))

        let binary = try await runHook(
            ["claude", "StatusLine", "--chain", "printf '\\377\\376abc\\000z'; exit 7"], environment: env, stdin: input,
            directory: rig.directory)
        #expect(binary.status == 0)
        #expect(binary.stdout == Data([0xFF, 0xFE, 0x61, 0x62, 0x63, 0x00, 0x7A]))

        // Outside a session the chain still runs.
        let bare = try await runHook(
            ["claude", "StatusLine", "--chain=cat"], environment: ["PATH": basePath], stdin: input,
            directory: rig.directory)
        #expect(bare.status == 0 && bare.stdout == input)

        // A chained command that ignores stdin must not hang the hook on a large input.
        let large = Data(repeating: UInt8(ascii: "a"), count: 900_000)
        let ignoring = try await runHook(
            ["claude", "StatusLine", "--chain", "printf done"], environment: env, stdin: large, directory: rig.directory
        )
        #expect(ignoring.status == 0 && ignoring.stdout == Data("done".utf8))
        await rig.stop()
    }

    @Test("with --decision-timeout the hook prints exactly the decision's stdout text")
    func decisionPrinted() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let env = environment(rig, session)
        let expected = "{\"hookSpecificOutput\":{\"decision\":\"allow\"}}\n\u{e9}\u{1F600}"

        async let result = runHook(
            ["claude", "PermissionRequest", "--decision-timeout", "5000"], environment: env,
            stdin: Data(#"{"tool_name":"Bash"}"#.utf8), directory: rig.directory)
        #expect(await rig.collector.waitForCount(1))
        let responder = try #require(await rig.collector.events.first?.responder)
        #expect(responder.respond(DecisionMessage(decision: .allow, reason: "r", stdout: expected)))
        let finished = try await result
        #expect(finished.status == 0)
        #expect(text(finished.stdout) == expected)
        #expect(finished.stderr.isEmpty)
        await rig.stop()
    }

    @Test("a decision without stdout, or the bridge's own ask on timeout, prints nothing")
    func decisionWithoutText() async throws {
        let rig = TestBridge { $0.decisionTimeout = .milliseconds(200) }
        try await rig.start()
        let session = rig.newSession()
        let env = environment(rig, session)
        let timedOut = try await runHook(
            ["claude", "PermissionRequest", "--decision-timeout", "5000"], environment: env,
            stdin: Data("{}".utf8), directory: rig.directory)
        #expect(timedOut.status == 0 && timedOut.stdout.isEmpty)
        #expect(await eventually { rig.diagnostics.decisionsTimedOut == 1 })
        await rig.stop()
    }

    @Test("the hook gives up on its own timeout and prints nothing")
    func hookTimeout() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let result = try await runHook(
            ["claude", "PermissionRequest", "--decision-timeout", "200"], environment: environment(rig, session),
            stdin: Data("{}".utf8), directory: rig.directory)
        #expect(result.status == 0 && result.stdout.isEmpty)
        #expect(result.seconds >= 0.2 && result.seconds < 3)
        await rig.stop()
    }

    @Test("without the flag the hook does not wait for anything")
    func doesNotWait() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let result = try await runHook(
            ["claude", "PermissionRequest"], environment: environment(rig, session), stdin: Data("{}".utf8),
            directory: rig.directory)
        #expect(result.status == 0 && result.stdout.isEmpty)
        #expect(result.seconds < 0.5)
        #expect(await rig.collector.waitForCount(1))
        #expect(await rig.collector.events.first?.responder == nil)
        await rig.stop()
    }
}
