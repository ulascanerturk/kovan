import Darwin
import Foundation
import KovanCore
import KovanIPCWire
import Testing

@testable import KovanIPC

@Suite("EventBridge decisions")
struct DecisionTests {
    @Test("a decision round trip reaches the connection that asked, exactly once")
    func roundTrip() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let client = try #require(RawClient(path: rig.socketPath))
        client.send(rig.message(session, event: "PermissionRequest", wantsDecision: true).encodedLine())
        #expect(await rig.collector.waitForCount(1))
        let responder = try #require(await rig.collector.events.first?.responder)
        #expect(responder.isPending)

        let answer = DecisionMessage(approval: .allowForSession, reason: "Kovan: ok", stdout: "{\"x\":1}")
        #expect(responder.respond(answer))
        let line = try #require(client.readLine())
        #expect(try DecisionMessage.decode(line: line) == answer)
        #expect(!responder.respond(.ask()))  // at most once
        #expect(!responder.isPending)
        #expect(await eventually { rig.diagnostics.decisionsSent == 1 })
        #expect(rig.diagnostics.decisionsTimedOut == 0)
        await rig.stop()
    }

    @Test("without an answer the bridge says ask when the wait expires, and a late responder is a no-op")
    func timeoutIsAsk() async throws {
        let rig = TestBridge { $0.decisionTimeout = .milliseconds(150) }
        try await rig.start()
        let session = rig.newSession()
        let client = try #require(RawClient(path: rig.socketPath))
        client.send(rig.message(session, event: "PermissionRequest", wantsDecision: true).encodedLine())
        #expect(await rig.collector.waitForCount(1))
        let responder = try #require(await rig.collector.events.first?.responder)

        let line = try #require(client.readLine(timeoutMillis: 3_000))
        let decision = try DecisionMessage.decode(line: line)
        #expect(decision.decision == .ask && decision.stdout == nil)
        #expect(!responder.respond(DecisionMessage(decision: .allow)))
        #expect(await eventually { rig.diagnostics.decisionsTimedOut == 1 })
        #expect(rig.diagnostics.decisionsSent == 1)
        await rig.stop()
    }

    @Test("a responder used after the client disconnected does nothing")
    func afterDisconnect() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let client = try #require(RawClient(path: rig.socketPath))
        client.send(rig.message(session, wantsDecision: true).encodedLine())
        #expect(await rig.collector.waitForCount(1))
        let responder = try #require(await rig.collector.events.first?.responder)
        client.close()
        #expect(await eventually { !responder.isPending })
        #expect(!responder.respond(DecisionMessage(decision: .allow)))
        #expect(rig.diagnostics.decisionsSent == 0)
        #expect(rig.diagnostics.decisionsUndeliverable == 1)
        await rig.stop()
    }

    @Test("a client that never reads its decision does not affect other clients")
    func clientThatNeverReads() async throws {
        let rig = TestBridge { $0.decisionTimeout = .milliseconds(100) }
        try await rig.start()
        let session = rig.newSession()
        let silent = try #require(RawClient(path: rig.socketPath))
        silent.send(rig.message(session, wantsDecision: true).encodedLine())
        let healthy = try #require(RawClient(path: rig.socketPath))
        healthy.send(rig.message(session, event: "Other").encodedLine())
        #expect(await rig.collector.waitForCount(2))
        #expect(await eventually { rig.diagnostics.decisionsTimedOut == 1 })
        silent.close()
        await rig.stop()
    }

    @Test("a client cannot supply a decision of its own")
    func clientCannotDecide() async throws {
        let rig = TestBridge()
        try await rig.start()
        let client = try #require(RawClient(path: rig.socketPath))
        client.send(try DecisionMessage(decision: .allow).encodedLine())
        #expect(client.isClosedByPeer())
        #expect(await eventually { rig.diagnostics.rejected[.unsupportedType] == 1 })
        await rig.stop()
    }
}
