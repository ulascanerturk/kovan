import Foundation
import KovanCore
import KovanIPCWire
import Testing

@testable import KovanIPC

@Suite("IPC message schema")
struct SchemaTests {
    private let session = SessionID(raw: UUID(uuidString: "7E0C1111-2222-3333-4444-555566667777")!)

    /// A `hook_event` line for the test session with `body` as the remaining members.
    private func eventLine(_ body: String) -> Data {
        Data(#"{"v":1,"type":"hook_event","session":"\#(session.raw.uuidString)","token":"t",\#(body)}"#.utf8)
    }

    @Test("hook_event round trips through the wire encoder and decoder")
    func roundTrip() throws {
        let message = HookEventMessage(
            session: session,
            token: "tok_-3",
            agent: "claude",
            event: "PreToolUse",
            pid: 48_211,
            ppid: 48_190,
            timestamp: 1_765_196_400.123,
            wantsDecision: true,
            payload: Data(#"{"tool_name":"Bash","n":[1,2]}"#.utf8)
        )
        var line = message.encodedLine()
        #expect(line.last == 0x0A)
        line.removeLast()
        let decoded = try HookEventMessage.decode(line: line)
        #expect(decoded == message)
        #expect(decoded.agentKind == .claudeCode)
    }

    @Test("payload bytes are preserved exactly, including odd spacing and escapes")
    func rawPayload() throws {
        let payload = #"{ "a" :  "x\"y\\zé", "b":[ 1 , {"c":null} ],  "d":1.50e+3 }"#
        let decoded = try HookEventMessage.decode(
            line: eventLine(#""agent":"codex","event":"e","payload":\#(payload)"#))
        #expect(text(decoded.payload) == payload)
        #expect(decoded.agentKind == .codex)
    }

    @Test("unknown fields are ignored and optional fields default")
    func unknownFields() throws {
        let decoded = try HookEventMessage.decode(
            line: eventLine(#""future":{"x":1},"agent":"???","event":"e","extra":[1,2,3]"#))
        #expect(decoded.wantsDecision == false)
        #expect(decoded.pid == nil)
        #expect(decoded.agentKind == .generic)
        #expect(text(decoded.payload) == "null")
    }

    @Test("wrong version, wrong type and malformed lines are rejected with distinct errors")
    func rejections() {
        #expect(throws: MessageError.unsupportedVersion(2)) {
            try HookEventMessage.decode(line: Data(#"{"v":2,"type":"hook_event"}"#.utf8))
        }
        #expect(throws: MessageError.unsupportedVersion(nil)) {
            try HookEventMessage.decode(line: Data(#"{"type":"hook_event"}"#.utf8))
        }
        #expect(throws: MessageError.unsupportedType("decision")) {
            try HookEventMessage.decode(line: Data(#"{"v":1,"type":"decision"}"#.utf8))
        }
        #expect(throws: MessageError.malformed) { try HookEventMessage.decode(line: Data("not json".utf8)) }
        #expect(throws: MessageError.malformed) {
            try HookEventMessage.decode(
                line: Data(#"{"v":1,"type":"hook_event","session":"nope","token":"t","agent":"a","event":"e"}"#.utf8))
        }
        #expect(throws: MessageError.malformed) {
            try HookEventMessage.decode(line: eventLine(#""agent":"a","event":"e","payload":{"x":}"#))
        }
    }

    @Test("decision encodes to one line with the schema fields and decodes back")
    func decisionRoundTrip() throws {
        let message = DecisionMessage(
            decision: .allow, scope: .session, reason: "Kovan: ok", stdout: "{\"a\":\"b\"}\n")
        var line = try message.encodedLine()
        #expect(line.filter { $0 == 0x0A }.count == 1)
        line.removeLast()
        let encoded = text(line)
        #expect(encoded.contains(#""decision":"allow""#) && encoded.contains(#""scope":"session""#))
        #expect(encoded.contains(#""v":1"#) && encoded.contains(#""type":"decision""#))
        #expect(try DecisionMessage.decode(line: line) == message)
        #expect(throws: MessageError.unsupportedVersion(9)) {
            try DecisionMessage.decode(line: Data(#"{"v":9,"type":"decision","decision":"ask","scope":"once"}"#.utf8))
        }
    }

    @Test("approval answers map to decision and scope")
    func approvalMapping() {
        #expect(DecisionMessage(approval: .allowOnce) == DecisionMessage(decision: .allow, scope: .once))
        #expect(DecisionMessage(approval: .allowForSession).scope == .session)
        #expect(DecisionMessage(approval: .deny).decision == .deny)
    }

    @Test("the hook-side stdout extraction understands escapes and surrogate pairs")
    func decisionStdoutExtraction() throws {
        let message = DecisionMessage(decision: .allow, stdout: "line1\nq\"uote\\ é 😀 \u{1}")
        let line = Array(try message.encodedLine())
        let extracted = try #require(WireEnvelope.decisionStdout(fromLine: line))
        #expect(text(extracted) == message.stdout)
        #expect(WireEnvelope.decisionStdout(fromLine: Array(#"{"type":"decision","decision":"ask"}"#.utf8)) == nil)
        #expect(WireEnvelope.decisionStdout(fromLine: Array(#"{"type":"other","stdout":"x"}"#.utf8)) == nil)
        #expect(WireEnvelope.decisionStdout(fromLine: Array("garbage".utf8)) == nil)
        let pair = Array(#"{"type":"decision","stdout":"😀"}"#.utf8)
        #expect(WireEnvelope.decisionStdout(fromLine: pair).map { text($0) } == "😀")
    }

    @Test("payload preparation: JSON stays as is on one line, anything else becomes a string")
    func payloadValue() {
        let pretty = Array("{\n  \"a\": 1\n}\n".utf8)
        #expect(
            text(WireEnvelope.payloadValue(stdin: pretty, truncated: false))
                == "{   \"a\": 1 } ")
        #expect(
            text(WireEnvelope.payloadValue(stdin: Array("[1]".utf8), truncated: false))
                == "[1]")
        #expect(
            text(WireEnvelope.payloadValue(stdin: Array("hello \"x\"\n".utf8), truncated: false))
                == #""hello \"x\"\n""#)
        #expect(text(WireEnvelope.payloadValue(stdin: [], truncated: false)) == #""""#)
        #expect(
            text(WireEnvelope.payloadValue(stdin: Array("{}".utf8), truncated: true))
                == #""{}""#)
    }

    @Test("the registry compares tokens in constant time and forgets unregistered sessions")
    func registry() {
        let registry = SessionRegistry()
        registry.register(session: session, token: "secret")
        #expect(registry.authenticate(session: session, token: "secret") == .accepted)
        #expect(registry.authenticate(session: session, token: "secreT") == .badToken)
        #expect(registry.authenticate(session: session, token: "secret2") == .badToken)
        #expect(registry.authenticate(session: SessionID(), token: "secret") == .unknownSession)
        registry.unregister(session)
        #expect(registry.authenticate(session: session, token: "secret") == .unknownSession)
        #expect(SessionRegistry.constantTimeEqual([], []))
        #expect(!SessionRegistry.constantTimeEqual([1], []))
    }
}
