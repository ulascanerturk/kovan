import Darwin
import Dispatch
import Foundation
import KovanCore
import KovanIPCWire
import os

/// The listening socket and its connections, driven by Dispatch sources on one serial queue.
///
/// `@unchecked Sendable`: after ``start()`` every mutable property is only touched on ``queue``
/// (sources, connections, the read buffer); the immutable collaborators are Sendable.
final class SocketServer: @unchecked Sendable {
    let path: String
    let queue = DispatchQueue(label: "app.kovan.ipc.io")
    private let configuration: EventBridgeConfiguration
    private let sessions: SessionRegistry
    private let hub: EventHub
    private let controls: AsyncStream<ControlEvent>.Continuation
    private let stats: BridgeStats
    private var listenSource: DispatchSourceRead?
    private var sweeper: DispatchSourceTimer?
    private var connections: [Int32: BridgeConnection] = [:]
    private var readBuffer = [UInt8](repeating: 0, count: 65_536)

    init(
        path: String,
        configuration: EventBridgeConfiguration,
        sessions: SessionRegistry,
        hub: EventHub,
        controls: AsyncStream<ControlEvent>.Continuation,
        stats: BridgeStats
    ) {
        self.path = path
        self.configuration = configuration
        self.sessions = sessions
        self.hub = hub
        self.controls = controls
        self.stats = stats
    }

    /// Binds, sets mode 0600, listens and starts accepting.
    func start() throws(BridgeError) {
        try SocketSupport.prepareSocketPath(path)
        let descriptor = try SocketSupport.listenSocket(path: path)
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self] in self?.acceptPending(on: descriptor) }
        source.setCancelHandler { Darwin.close(descriptor) }
        listenSource = source
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(250), repeating: .milliseconds(250))
        timer.setEventHandler { [weak self] in self?.sweepExpired() }
        sweeper = timer
        source.resume()
        timer.resume()
    }

    /// Closes the listener and every connection and removes the socket file.
    func stop() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            queue.async { [self] in
                listenSource?.cancel()
                listenSource = nil
                sweeper?.cancel()
                sweeper = nil
                for connection in Array(connections.values) { connection.close() }
                unlink(path)
                continuation.resume()
            }
        }
    }

    // MARK: - Accepting and reading (queue only)

    /// Accepts a bounded batch, so connections already open get their turn on the queue; the source is
    /// level-triggered and fires again while clients are still waiting.
    private func acceptPending(on listener: Int32) {
        for _ in 0..<16 {
            let descriptor = accept(listener, nil, nil)
            if descriptor < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return
            }
            SocketSupport.configure(descriptor)
            if connections.count >= configuration.maxConnections { drainFinishedClients() }
            guard connections.count < configuration.maxConnections else {
                Darwin.close(descriptor)
                stats.rejected(.connectionLimit)
                continue
            }
            adopt(descriptor)
        }
    }

    /// Clients that already sent their line and left still occupy a slot until their EOF is read.
    private func drainFinishedClients() {
        for _ in 0..<2 {
            for connection in Array(connections.values) { readable(connection) }
        }
    }

    private func adopt(_ descriptor: Int32) {
        let connection = BridgeConnection(
            fd: descriptor,
            peerPID: SocketSupport.peerPID(of: descriptor),
            queue: queue
        )
        connection.deadline = .now() + configuration.dispatchInterval(configuration.lineTimeout)
        connection.onClose = { [weak self] closed in self?.connections[closed.fd] = nil }
        let source = DispatchSource.makeReadSource(fileDescriptor: descriptor, queue: queue)
        source.setEventHandler { [weak self, weak connection] in
            guard let self, let connection else { return }
            readable(connection)
        }
        source.setCancelHandler { Darwin.close(descriptor) }
        connection.source = source
        connections[descriptor] = connection
        source.resume()
    }

    private func readable(_ connection: BridgeConnection) {
        guard connection.isOpen else { return }
        let count = readBuffer.withUnsafeMutableBytes { read(connection.fd, $0.baseAddress, $0.count) }
        if count > 0 {
            consume(readBuffer[0..<count], from: connection)
        } else if count == 0 {
            if connection.lines.hasPartial { stats.rejected(.malformed) }
            connection.close()
        } else if errno != EAGAIN && errno != EINTR {
            connection.close()
        }
    }

    private func consume(_ bytes: ArraySlice<UInt8>, from connection: BridgeConnection) {
        for event in connection.lines.append(bytes) {
            guard connection.isOpen else { return }
            switch event {
            case .oversized:
                return reject(.oversizedLine, connection)
            case .line(let line):
                process(line, from: connection)
            }
        }
    }

    // MARK: - Validation (queue only)

    /// parse, version, session registered, token, peer pid, deliver. A connection carries one request.
    private func process(_ line: Data, from connection: BridgeConnection) {
        if Self.isControl(line) { return processControl(line, from: connection) }
        let message: HookEventMessage
        do {
            message = try HookEventMessage.decode(line: line)
        } catch {
            switch error {
            case .malformed: return reject(.malformed, connection)
            case .unsupportedVersion: return reject(.unsupportedVersion, connection)
            case .unsupportedType: return reject(.unsupportedType, connection)
            }
        }
        switch sessions.authenticate(session: message.session, token: message.token) {
        case .unknownSession: return reject(.unknownSession, connection, event: message.event)
        case .badToken: return reject(.badToken, connection, event: message.event)
        case .accepted: break
        }
        guard configuration.peerValidator(connection.peerPID, message.session) else {
            return reject(.foreignPeer, connection, event: message.event)
        }
        deliver(message, from: connection)
    }

    private func deliver(_ message: HookEventMessage, from connection: BridgeConnection) {
        var responder: DecisionResponder?
        if message.wantsDecision {
            connection.deadline = nil  // the responder's own timer governs from here
            responder = DecisionResponder(
                connection: connection,
                stats: stats,
                timeout: configuration.dispatchInterval(configuration.decisionTimeout)
            )
        }
        let raw = RawHookEvent(
            agent: message.agentKind,
            event: message.event,
            payload: message.payload,
            receivedAt: Date()
        )
        stats.accepted()
        // The agent and the event's name only: never the payload, the token or the prompt.
        let agent = message.agentKind.rawValue
        let session = message.session.raw.uuidString.prefix(8)
        Self.log.info(
            "hook event \(agent, privacy: .public) \(message.event, privacy: .public) for \(session, privacy: .public)")
        hub.enqueue(BridgeEvent(session: message.session, raw: raw, peerPID: connection.peerPID, responder: responder))
        // One request per connection. Closing tells the hook the line was read, so it can leave; until then
        // the kernel can still tell us who the peer is (LOCAL_PEERPID fails once the client is gone).
        if responder == nil { connection.close() }
    }

    // MARK: - Control requests (queue only)

    /// Whether the line's top-level `type` is `control`; read without parsing the whole line.
    private static func isControl(_ line: Data) -> Bool {
        line.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            guard let range = WireJSON.valueRange(forTopLevelKey: "type", in: bytes),
                let type = WireJSON.decodeString(in: bytes, range: range)
            else { return false }
            return type.elementsEqual(Wire.controlType.utf8)
        }
    }

    /// parse, version, session, token, a known peer in the session's tree, command; then the app answers.
    /// Unlike a hook, a refused caller is told why: it waits for an answer and has nothing to learn from it.
    private func processControl(_ line: Data, from connection: BridgeConnection) {
        guard line.count <= Wire.maxControlLineBytes else {
            return refuse(.oversizedLine, .badRequest, "request too long", connection)
        }
        let request: ControlRequest
        do {
            request = try ControlRequest.decode(line: line)
        } catch {
            switch error {
            case .malformed: return refuse(.malformed, .badRequest, "malformed request", connection)
            case .unsupportedVersion: return refuse(.unsupportedVersion, .badRequest, "unsupported version", connection)
            case .unsupportedType: return refuse(.unsupportedType, .badRequest, "unsupported type", connection)
            }
        }
        switch sessions.authenticate(session: request.session, token: request.token) {
        case .unknownSession: return refuse(.unknownSession, .unauthorized, "not a Kovan session", connection)
        case .badToken: return refuse(.badToken, .unauthorized, "not a Kovan session", connection)
        case .accepted: break
        }
        guard connection.peerPID > 0 else {
            return refuse(.unknownPeer, .unauthorized, "the calling process could not be verified", connection)
        }
        guard configuration.controlPeerValidator(connection.peerPID, request.session) else {
            return refuse(.foreignPeer, .unauthorized, "the caller does not run in this session", connection)
        }
        let command: ControlCommand
        switch request.parsedCommand() {
        case .success(let parsed): command = parsed
        case .failure(let rejection): return answer(.failed(rejection.code, message: rejection.message), connection)
        }
        connection.deadline = nil  // the responder's own timer governs from here
        let responder = ControlResponder(
            connection: connection, stats: stats, timeout: configuration.dispatchInterval(configuration.controlTimeout))
        stats.controlAccepted()
        let session = request.session.raw.uuidString.prefix(8)
        Self.log.info("control \(command.name, privacy: .public) for \(session, privacy: .public)")
        controls.yield(
            ControlEvent(session: request.session, command: command, peerPID: connection.peerPID, responder: responder))
    }

    private func refuse(
        _ reason: RejectionReason, _ code: ControlError, _ message: String, _ connection: BridgeConnection
    ) {
        Self.log.notice("control request rejected: \(reason.rawValue, privacy: .public)")
        stats.rejected(reason)
        answer(.failed(code, message: message), connection)
    }

    private func answer(_ outcome: ControlOutcome, _ connection: BridgeConnection) {
        _ = connection.writeAndClose(Array(ControlResult.encodedLine(outcome)))
    }

    /// Where the bridge reports what reached it (`log show --info --predicate 'subsystem == "app.kovan"'`).
    private static let log = Logger(subsystem: "app.kovan", category: "bridge")

    private func reject(_ reason: RejectionReason, _ connection: BridgeConnection, event: String? = nil) {
        Self.log.notice(
            "hook event \(event ?? "?", privacy: .public) rejected: \(reason.rawValue, privacy: .public)")
        stats.rejected(reason)
        connection.close()
    }

    private func sweepExpired() {
        let now = DispatchTime.now()
        for connection in Array(connections.values) {
            if let deadline = connection.deadline, deadline < now { reject(.timedOut, connection) }
        }
    }
}
