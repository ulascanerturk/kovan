import Darwin
import Foundation
import KovanCore
import KovanIPCWire
import Testing

@testable import KovanIPC

/// UTF-8 text of some bytes, invalid sequences repaired (tests compare payloads as text).
func text(_ bytes: some Sequence<UInt8>) -> String {
    // swiftlint:disable:next optional_data_string_conversion
    String(decoding: Array(bytes), as: UTF8.self)
}

/// A fresh short directory under /tmp (the 104-byte `sun_path` limit rules out long paths).
final class TempDirectory: @unchecked Sendable {  // immutable after init
    let path: String

    init() {
        var template = Array("/tmp/kvn-ipc-XXXXXX".utf8CString)
        _ = mkdtemp(&template)
        path = String(cString: template)
    }

    deinit { try? FileManager.default.removeItem(atPath: path) }

    func file(_ name: String) -> String { path + "/" + name }
    var socketPath: String { file("s") }
}

/// Runs blocking work (socket reads and writes) on its own thread and awaits the result. A test that
/// blocks a cooperative thread while another task must answer it deadlocks on a machine with few
/// cores (CI runners); check with `LIBDISPATCH_COOPERATIVE_POOL_STRICT=1`, which leaves one thread.
func offPool<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
    await withCheckedContinuation { continuation in
        Thread { continuation.resume(returning: work()) }.start()
    }
}

/// Polls `condition` until it holds or `timeout` passes.
func eventually(timeout: Duration = .seconds(5), _ condition: () -> Bool) async -> Bool {
    let clock = ContinuousClock()
    let deadline = clock.now + timeout
    while clock.now < deadline {
        if condition() { return true }
        try? await Task.sleep(for: .milliseconds(5))
    }
    return condition()
}

/// Collects everything a bridge delivers.
actor EventCollector {
    private(set) var events: [BridgeEvent] = []
    private var task: Task<Void, Never>?

    func start(_ stream: AsyncStream<BridgeEvent>) {
        task = Task { [weak self] in
            for await event in stream { await self?.append(event) }
        }
    }

    private func append(_ event: BridgeEvent) { events.append(event) }

    func waitForCount(_ count: Int, timeout: Duration = .seconds(10)) async -> Bool {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while clock.now < deadline {
            if events.count >= count { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return events.count >= count
    }

    func stop() { task?.cancel() }
}

/// A bridge on a temp socket with one registered session helper.
struct TestBridge {
    let directory = TempDirectory()
    let registry = SessionRegistry()
    let bridge: EventBridge
    let collector = EventCollector()

    init(_ configure: (inout EventBridgeConfiguration) -> Void = { _ in }) {
        var configuration = EventBridgeConfiguration()
        configure(&configuration)
        bridge = EventBridge(
            socketURL: URL(fileURLWithPath: directory.socketPath),
            sessions: registry,
            configuration: configuration
        )
    }

    var socketPath: String { directory.socketPath }
    var diagnostics: BridgeDiagnostics { bridge.diagnostics }

    /// Starts the bridge and, unless asked not to, the collector.
    func start(collect: Bool = true) async throws {
        try await bridge.start()
        if collect { await collector.start(bridge.events) }
    }

    func stop() async {
        await collector.stop()
        await bridge.stop()
    }

    /// Registers a new session and returns it with its token.
    func newSession(token: String = "token-\(UUID().uuidString)") -> (id: SessionID, token: String) {
        let id = SessionID()
        registry.register(session: id, token: token)
        return (id, token)
    }

    func message(
        _ session: (id: SessionID, token: String),
        event: String = "PreToolUse",
        payload: String = #"{"k":"v"}"#,
        wantsDecision: Bool = false
    ) -> HookEventMessage {
        HookEventMessage(
            session: session.id,
            token: session.token,
            agent: "claude",
            event: event,
            wantsDecision: wantsDecision,
            payload: Data(payload.utf8)
        )
    }
}

extension TestBridge {
    /// Sends one request the way a hook does (one connection per request) and waits until the bridge has read it.
    func deliver(_ message: HookEventMessage) {
        guard let client = RawClient(path: socketPath) else { return }
        client.send(message.encodedLine())
        _ = client.isClosedByPeer()
        client.close()
    }
}

/// A blocking raw socket client with timeouts, for talking to the bridge byte by byte.
struct RawClient {
    let fd: Int32

    /// Connects, retrying while the listen backlog is momentarily full (a hook would drop instead).
    init?(path: String) {
        guard let address = try? SocketSupport.makeAddress(path: path) else { return nil }
        for _ in 0..<5_000 {
            let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
            guard descriptor >= 0 else { return nil }
            var one: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
            let result = withUnsafePointer(to: address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                }
            }
            if result == 0 {
                fd = descriptor
                return
            }
            let code = errno
            Darwin.close(descriptor)
            guard code == ECONNREFUSED || code == EAGAIN else { return nil }
            usleep(1_000)
        }
        return nil
    }

    @discardableResult
    func send(_ data: Data) -> Bool {
        var offset = 0
        let bytes = [UInt8](data)
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { write(fd, $0.baseAddress, $0.count) }
            if written <= 0 { if errno == EINTR { continue } else { return false } }
            offset += max(written, 0)
        }
        return true
    }

    /// Reads one line (terminator removed). `nil` on EOF or timeout.
    func readLine(timeoutMillis: Int32 = 5_000) -> Data? {
        var line = Data()
        var byte: UInt8 = 0
        while true {
            var entry = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&entry, 1, timeoutMillis) > 0 else { return nil }
            let count = read(fd, &byte, 1)
            if count <= 0 { return nil }
            if byte == 0x0A { return line }
            line.append(byte)
        }
    }

    /// Whether the server has closed its end (reads EOF) within the timeout.
    func isClosedByPeer(timeoutMillis: Int32 = 5_000) -> Bool {
        var entry = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&entry, 1, timeoutMillis) > 0 else { return false }
        var byte: UInt8 = 0
        return read(fd, &byte, 1) <= 0
    }

    func close() { Darwin.close(fd) }
}
