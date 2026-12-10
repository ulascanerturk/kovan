import Darwin
import Foundation
import KovanCore
import KovanIPCWire
import Testing

@testable import KovanIPC

@Suite("EventBridge validation and lifecycle")
struct BridgeTests {
    @Test("a valid event is delivered with session, agent, event name, payload and peer pid")
    func delivers() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let client = try #require(RawClient(path: rig.socketPath))
        client.send(rig.message(session, event: "PostToolUse", payload: #"{ "a" : [1, 2] }"#).encodedLine())
        #expect(await rig.collector.waitForCount(1))
        let event = try #require(await rig.collector.events.first)
        #expect(event.session == session.id)
        #expect(event.raw.agent == .claudeCode)
        #expect(event.raw.event == "PostToolUse")
        #expect(text(event.raw.payload) == #"{ "a" : [1, 2] }"#)
        #expect(event.peerPID == getpid())
        #expect(event.responder == nil)
        #expect(rig.diagnostics.accepted == 1 && rig.diagnostics.rejectedTotal == 0)
        client.close()
        await rig.stop()
    }

    @Test("unknown session, wrong token and a foreign peer are rejected and counted, nothing is delivered")
    func rejects() async throws {
        let seen = PeerLog()
        let rig = TestBridge { configuration in
            configuration.peerValidator = { peer, session in
                seen.record(peer, session)
                return !seen.refuse
            }
        }
        try await rig.start()
        let session = rig.newSession()

        let unknown = (id: SessionID(), token: "x")
        let bad = (id: session.id, token: "wrong")
        for message in [rig.message(unknown), rig.message(bad)] {
            let client = try #require(RawClient(path: rig.socketPath))
            client.send(message.encodedLine())
            #expect(client.isClosedByPeer())
            client.close()
        }
        seen.refuse = true
        let foreign = try #require(RawClient(path: rig.socketPath))
        foreign.send(rig.message(session).encodedLine())
        #expect(foreign.isClosedByPeer())
        foreign.close()

        let wrongType = try #require(RawClient(path: rig.socketPath))
        wrongType.send(Data((#"{"v":1,"type":"decision","decision":"allow","scope":"once"}"# + "\n").utf8))
        #expect(wrongType.isClosedByPeer())
        let wrongVersion = try #require(RawClient(path: rig.socketPath))
        wrongVersion.send(Data((#"{"v":2,"type":"hook_event"}"# + "\n").utf8))
        #expect(wrongVersion.isClosedByPeer())

        let rejected = rig.diagnostics.rejected
        #expect(rejected[.unknownSession] == 1)
        #expect(rejected[.badToken] == 1)
        #expect(rejected[.foreignPeer] == 1)
        #expect(rejected[.unsupportedType] == 1)
        #expect(rejected[.unsupportedVersion] == 1)
        #expect(rig.diagnostics.accepted == 0)
        #expect(seen.peers == [getpid()] && seen.sessions == [session.id])
        #expect(await rig.collector.events.isEmpty)
        await rig.stop()
    }

    @Test("a connection carries one request: the bridge closes it after reading the line")
    func oneRequestPerConnection() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        let client = try #require(RawClient(path: rig.socketPath))
        var twice = rig.message(session, event: "First").encodedLine()
        twice.append(rig.message(session, event: "Second").encodedLine())
        client.send(twice)
        #expect(client.isClosedByPeer())
        #expect(await rig.collector.waitForCount(1))
        #expect(await rig.collector.events.map(\.raw.event) == ["First"])
        await rig.stop()
    }

    @Test("an unregistered session stops being accepted")
    func unregister() async throws {
        let rig = TestBridge()
        try await rig.start()
        let session = rig.newSession()
        rig.registry.unregister(session.id)
        let client = try #require(RawClient(path: rig.socketPath))
        client.send(rig.message(session).encodedLine())
        #expect(client.isClosedByPeer())
        #expect(await eventually { rig.diagnostics.rejected[.unknownSession] == 1 })
        await rig.stop()
    }

    @Test("the socket file has mode 0600 and stop() removes it and ends the stream")
    func modeAndStop() async throws {
        let rig = TestBridge()
        try await rig.start(collect: false)
        var info = stat()
        #expect(lstat(rig.socketPath, &info) == 0)
        #expect(info.st_mode & 0o777 == 0o600)
        #expect(info.st_mode & S_IFMT == S_IFSOCK)
        let drained = Task { () -> Int in
            var count = 0
            for await _ in rig.bridge.events { count += 1 }
            return count
        }
        await rig.bridge.stop()
        #expect(access(rig.socketPath, F_OK) != 0)
        #expect(await drained.value == 0)
        await #expect(throws: BridgeError.stopped) { try await rig.bridge.start() }
        #expect(RawClient(path: rig.socketPath) == nil)
    }

    @Test("a stale socket file is replaced, a live one is not")
    func staleSocket() async throws {
        let rig = TestBridge()
        // Leave a socket file behind with nobody listening.
        let stale = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = try SocketSupport.makeAddress(path: rig.socketPath)
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(stale, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        Darwin.close(stale)
        #expect(access(rig.socketPath, F_OK) == 0)
        try await rig.start()

        let intruder = EventBridge(
            socketURL: URL(fileURLWithPath: rig.socketPath),
            sessions: SessionRegistry()
        )
        await #expect(throws: BridgeError.addressInUse) { try await intruder.start() }
        // The live bridge still works after the failed second start.
        let session = rig.newSession()
        let client = try #require(RawClient(path: rig.socketPath))
        client.send(rig.message(session).encodedLine())
        #expect(await rig.collector.waitForCount(1))
        await rig.stop()
    }

    @Test("a path that is not a socket is never removed")
    func notASocket() async throws {
        let rig = TestBridge()
        try Data("precious".utf8).write(to: URL(fileURLWithPath: rig.socketPath))
        await #expect(throws: BridgeError.pathNotSocket) { try await rig.bridge.start() }
        #expect(try String(contentsOfFile: rig.socketPath, encoding: .utf8) == "precious")
    }

    @Test("a socket path longer than sun_path fails with a clear error")
    func pathTooLong() async {
        let long = "/tmp/" + String(repeating: "a", count: 120) + "/s"
        let bridge = EventBridge(socketURL: URL(fileURLWithPath: long), sessions: SessionRegistry())
        await #expect(throws: BridgeError.socketPathTooLong(length: long.utf8.count, limit: 103)) {
            try await bridge.start()
        }
    }

    @Test("starting twice is an error")
    func startTwice() async throws {
        let rig = TestBridge()
        try await rig.start(collect: false)
        await #expect(throws: BridgeError.alreadyStarted) { try await rig.bridge.start() }
        await rig.bridge.stop()
    }
}

/// Records what the injected peer validator was asked.
final class PeerLog: @unchecked Sendable {  // guarded by `lock`
    private let lock = NSLock()
    private var recordedPeers: [pid_t] = []
    private var recordedSessions: [SessionID] = []
    private var refusing = false

    var refuse: Bool {
        get { lock.withLock { refusing } }
        set { lock.withLock { refusing = newValue } }
    }
    var peers: [pid_t] { lock.withLock { recordedPeers } }
    var sessions: [SessionID] { lock.withLock { recordedSessions } }

    func record(_ peer: pid_t, _ session: SessionID) {
        lock.withLock {
            recordedPeers.append(peer)
            recordedSessions.append(session)
        }
    }
}
