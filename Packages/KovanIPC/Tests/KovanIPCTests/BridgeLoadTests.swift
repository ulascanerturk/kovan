import Darwin
import Foundation
import KovanCore
import KovanIPCWire
import Testing

@testable import KovanIPC

@Suite("EventBridge back-pressure and hostile clients")
struct BridgeLoadTests {
    @Test("overflow drops the oldest coalescable event first, then the oldest event")
    func overflowRule() async throws {
        let rig = TestBridge { configuration in
            configuration.maxEventsPerSession = 4
            configuration.coalescableEvents = ["PostToolUse"]
        }
        try await rig.start(collect: false)
        let session = rig.newSession()
        // A, P1, B, P2 fill the queue; C evicts P1, D evicts P2, E finds nothing coalescable and evicts A.
        for name in ["A", "PostToolUse", "B", "PostToolUse", "C", "D", "E"] {
            rig.deliver(rig.message(session, event: name))
        }
        #expect(await eventually { rig.diagnostics.accepted == 7 })
        #expect(rig.diagnostics.droppedByOverflow == 3)
        #expect(rig.diagnostics.droppedNonCoalescable == 1)

        await rig.collector.start(rig.bridge.events)
        #expect(await rig.collector.waitForCount(4))
        let names = await rig.collector.events.map(\.raw.event)
        #expect(names == ["B", "C", "D", "E"])
        await rig.stop()
    }

    @Test("a dropped event that waited for a decision is answered ask")
    func droppedDecisionIsAnswered() async throws {
        let rig = TestBridge { $0.maxEventsPerSession = 1 }
        try await rig.start(collect: false)
        let session = rig.newSession()
        let waiting = try #require(RawClient(path: rig.socketPath))
        waiting.send(rig.message(session, event: "PermissionRequest", wantsDecision: true).encodedLine())
        #expect(await eventually { rig.diagnostics.accepted == 1 })
        let other = try #require(RawClient(path: rig.socketPath))
        other.send(rig.message(session, event: "Next").encodedLine())
        let reply = try #require(waiting.readLine())
        #expect(try DecisionMessage.decode(line: reply).decision == .ask)
        #expect(rig.diagnostics.droppedByOverflow == 1)
        await rig.stop()
    }

    @Test("50 concurrent sessions each send bursts and every event is accounted for, in order per session")
    func fiftySessions() async throws {
        let rig = TestBridge()
        try await rig.start()
        let sessions = (0..<50).map { _ in rig.newSession() }
        let path = rig.socketPath
        let perSession = 20
        await withTaskGroup(of: Void.self) { group in
            for (index, session) in sessions.enumerated() {
                group.addTask {
                    for sequence in 0..<perSession {
                        let message = HookEventMessage(
                            session: session.id,
                            token: session.token,
                            agent: "codex",
                            event: "e\(index)",
                            payload: Data(#"{"i":\#(sequence)}"#.utf8)
                        )
                        guard let client = RawClient(path: path) else { continue }
                        client.send(message.encodedLine())
                        client.close()
                    }
                }
            }
        }
        let all = await rig.collector.waitForCount(50 * perSession)
        if !all { Issue.record("delivered \(await rig.collector.events.count), diagnostics \(rig.diagnostics)") }
        let diagnostics = rig.diagnostics
        #expect(diagnostics.accepted == 1_000 && diagnostics.droppedByOverflow == 0 && diagnostics.rejectedTotal == 0)
        let events = await rig.collector.events
        for session in sessions {
            let numbers = events.filter { $0.session == session.id }.map {
                text($0.raw.payload)
            }
            #expect(numbers == (0..<perSession).map { #"{"i":\#($0)}"# })
        }
        await rig.stop()
    }

    @Test("a burst larger than the per-session bound is fully accounted for as delivered plus dropped")
    func burstAccounting() async throws {
        let rig = TestBridge()
        try await rig.start(collect: false)
        let session = rig.newSession()
        let total = 600
        for index in 0..<total { rig.deliver(rig.message(session, payload: #"{"i":\#(index)}"#)) }
        #expect(await eventually { rig.diagnostics.accepted == total })
        #expect(rig.diagnostics.droppedByOverflow == total - 256)
        await rig.collector.start(rig.bridge.events)
        #expect(await rig.collector.waitForCount(256))
        let first = await rig.collector.events.first.map { text($0.raw.payload) }
        #expect(first == #"{"i":344}"#)  // the oldest 344 were dropped
        await rig.stop()
    }

    @Test("a malformed line is counted and the connection is closed")
    func malformed() async throws {
        let rig = TestBridge()
        try await rig.start()
        let client = try #require(RawClient(path: rig.socketPath))
        client.send(Data("this is not json\n".utf8))
        #expect(client.isClosedByPeer())
        #expect(await eventually { rig.diagnostics.rejected[.malformed] == 1 })
        await rig.stop()
    }

    @Test("an oversized line is rejected without buffering it forever")
    func oversized() async throws {
        let rig = TestBridge()
        try await rig.start()
        let client = try #require(RawClient(path: rig.socketPath))
        client.send(Data(repeating: UInt8(ascii: "a"), count: Wire.maxLineBytes + 100_000))
        #expect(client.isClosedByPeer())
        #expect(await eventually { rig.diagnostics.rejected[.oversizedLine] == 1 })
        await rig.stop()
    }

    @Test("a half-open client times out and does not stall others")
    func halfOpen() async throws {
        let rig = TestBridge { $0.lineTimeout = .milliseconds(400) }
        try await rig.start()
        let session = rig.newSession()
        let stalled = try #require(RawClient(path: rig.socketPath))
        stalled.send(Data(#"{"v":1,"type":"hook_ev"#.utf8))
        let silent = try #require(RawClient(path: rig.socketPath))

        let healthy = try #require(RawClient(path: rig.socketPath))
        healthy.send(rig.message(session).encodedLine())
        #expect(await rig.collector.waitForCount(1, timeout: .seconds(2)))

        #expect(stalled.isClosedByPeer(timeoutMillis: 3_000))
        #expect(silent.isClosedByPeer(timeoutMillis: 3_000))
        // The client sees the close before the bridge has counted it: wait for the counter.
        #expect(await eventually { rig.diagnostics.rejected[.timedOut] == 2 })
        await rig.stop()
    }

    @Test("connections beyond the limit are refused")
    func connectionLimit() async throws {
        let rig = TestBridge { $0.maxConnections = 2 }
        try await rig.start()
        let first = try #require(RawClient(path: rig.socketPath))
        let second = try #require(RawClient(path: rig.socketPath))
        let third = try #require(RawClient(path: rig.socketPath))
        #expect(third.isClosedByPeer())
        // The client sees the close before the bridge has counted it: wait for the counter.
        #expect(await eventually { rig.diagnostics.rejected[.connectionLimit] == 1 })
        first.close()
        second.close()
        await rig.stop()
    }

    @Test("stop() closes open connections")
    func stopClosesConnections() async throws {
        let rig = TestBridge()
        try await rig.start()
        let client = try #require(RawClient(path: rig.socketPath))
        #expect(await eventually { rig.directory.socketPath.isEmpty == false })
        try await Task.sleep(for: .milliseconds(50))
        await rig.stop()
        #expect(client.isClosedByPeer())
    }
}
