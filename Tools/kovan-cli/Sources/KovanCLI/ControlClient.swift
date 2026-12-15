import Darwin
import Foundation
import KovanCore
import KovanIPC
import KovanIPCWire

/// Why a request did not get an answer.
public enum ClientError: Error, Equatable, Sendable {
    /// The socket path does not fit or is empty.
    case badSocketPath
    /// Nothing answers on the socket (Kovan is not running, or the session is from another run).
    case cannotConnect
    /// The system refused the connection itself: the command runs in a sandbox that does not let it reach
    /// a socket — an agent CLI's own sandbox, such as Codex's.
    case blockedBySandbox
    /// Kovan did not answer in time.
    case timedOut
    /// The answer was not a control result.
    case badReply
}

/// Sends one control request over the event bridge's socket and reads the one answer (design §11.5).
public enum ControlClient {
    /// Longest answer read, in bytes.
    static let maxReplyBytes = 1_048_576

    /// - Parameters:
    ///   - connectTimeout: how long connecting may take, in milliseconds.
    ///   - replyTimeout: how long Kovan may take to answer, in milliseconds.
    public static func send(
        _ request: ControlRequest, socketPath: String, connectTimeout: Int = 1000, replyTimeout: Int = 15_000
    ) throws(ClientError) -> ControlOutcome {
        let descriptor = try connect(socketPath, timeout: connectTimeout)
        defer { close(descriptor) }
        let deadline = Date().addingTimeInterval(Double(replyTimeout) / 1000)
        try write(Array(request.encodedLine()), to: descriptor, until: deadline)
        let line = try readLine(from: descriptor, until: deadline)
        guard let outcome = ControlResult.decode(line: line) else { throw .badReply }
        return outcome
    }

    private static func connect(_ path: String, timeout: Int) throws(ClientError) -> Int32 {
        let bytes = Array(path.utf8)
        guard !bytes.isEmpty, bytes.count <= Wire.maxSocketPathBytes else { throw .badSocketPath }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .cannotConnect }
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        var one: Int32 = 1
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            for (index, byte) in bytes.enumerated() { destination[index] = byte }
        }
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        if result == 0 { return descriptor }
        let failure = errno
        if failure == EINPROGRESS || failure == EAGAIN, wait(descriptor, Int16(POLLOUT), milliseconds: timeout) {
            var error: Int32 = 0
            var length = socklen_t(MemoryLayout<Int32>.size)
            if getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &length) == 0, error == 0 { return descriptor }
        }
        close(descriptor)
        throw connectFailure(errno: failure)
    }

    /// What a failed `connect` means. A missing or dead socket is a session of an earlier run; a refusal
    /// by the system (`EPERM`, `EACCES`) is a sandbox around the caller — the socket is the user's own
    /// and its directory lets the user in.
    static func connectFailure(errno code: Int32) -> ClientError {
        code == EPERM || code == EACCES ? .blockedBySandbox : .cannotConnect
    }

    private static func write(_ bytes: [UInt8], to descriptor: Int32, until deadline: Date) throws(ClientError) {
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { Darwin.write(descriptor, $0.baseAddress, $0.count) }
            if written > 0 {
                offset += written
            } else if written < 0, errno == EINTR {
                continue
            } else if written < 0, errno == EAGAIN {
                guard wait(descriptor, Int16(POLLOUT), milliseconds: remaining(deadline)) else { throw .timedOut }
            } else {
                throw .cannotConnect
            }
        }
    }

    private static func readLine(from descriptor: Int32, until deadline: Date) throws(ClientError) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 16_384)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                data.append(contentsOf: buffer[0..<count])
                if let end = data.firstIndex(of: Wire.lineTerminator) { return data[..<end] }
                guard data.count <= maxReplyBytes else { throw .badReply }
            } else if count == 0 {
                guard !data.isEmpty else { throw .badReply }
                return data
            } else if errno == EINTR {
                continue
            } else if errno == EAGAIN {
                guard wait(descriptor, Int16(POLLIN), milliseconds: remaining(deadline)) else { throw .timedOut }
            } else {
                throw .badReply
            }
        }
    }

    private static func remaining(_ deadline: Date) -> Int {
        max(0, Int(deadline.timeIntervalSinceNow * 1000))
    }

    private static func wait(_ descriptor: Int32, _ events: Int16, milliseconds: Int) -> Bool {
        var entry = pollfd(fd: descriptor, events: events, revents: 0)
        let end = Date().addingTimeInterval(Double(milliseconds) / 1000)
        while true {
            let result = poll(&entry, 1, Int32(clamping: max(0, Int(end.timeIntervalSinceNow * 1000))))
            if result > 0 { return true }
            if result == 0 { return false }
            if errno != EINTR { return false }
        }
    }
}
