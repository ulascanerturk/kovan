import Darwin
import KovanIPCWire

/// Deadline-bounded unix socket client. Every call gives up at its deadline; nothing blocks.
enum HookSocket {
    /// Connects to `path`, or returns `nil` when that does not work before `deadline`.
    static func connect(path: String, deadline: UInt64) -> Int32? {
        let bytes = Array(path.utf8)
        guard !bytes.isEmpty, bytes.count <= Wire.maxSocketPathBytes else { return nil }
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { return nil }
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        var one: Int32 = 1
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        var buffer = Int32(Wire.maxLineBytes + 65_536)
        _ = setsockopt(descriptor, SOL_SOCKET, SO_SNDBUF, &buffer, socklen_t(MemoryLayout<Int32>.size))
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
        if errno == EINPROGRESS, wait(descriptor, events: Int16(POLLOUT), deadline: deadline),
            pendingError(descriptor) == 0
        {
            return descriptor
        }
        Darwin.close(descriptor)
        return nil
    }

    /// Writes all of `bytes`; `false` on error or when `deadline` passes first.
    static func sendAll(_ descriptor: Int32, _ bytes: [UInt8], deadline: UInt64) -> Bool {
        var offset = 0
        while offset < bytes.count {
            let written = bytes[offset...].withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
            if written > 0 {
                offset += written
            } else if written < 0 && errno == EINTR {
                continue
            } else if written < 0 && errno == EAGAIN {
                if !wait(descriptor, events: Int16(POLLOUT), deadline: deadline) { return false }
            } else {
                return false
            }
        }
        return true
    }

    /// Waits until the server closes the connection, which it does once it has read the request.
    /// Leaving earlier would let the kernel forget who the peer was before the server could ask.
    static func waitForPeerClose(_ descriptor: Int32, deadline: UInt64) {
        var byte: UInt8 = 0
        while wait(descriptor, events: Int16(POLLIN), deadline: deadline) {
            if Darwin.read(descriptor, &byte, 1) <= 0 && errno != EINTR && errno != EAGAIN { return }
        }
    }

    /// Reads one line (without the terminator); `nil` when none arrives before `deadline`.
    static func readLine(_ descriptor: Int32, deadline: UInt64) -> [UInt8]? {
        var line: [UInt8] = []
        var chunk = [UInt8](repeating: 0, count: 4_096)
        while line.count <= Wire.maxLineBytes {
            guard wait(descriptor, events: Int16(POLLIN), deadline: deadline) else { return nil }
            let count = chunk.withUnsafeMutableBytes { read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 {
                line.append(contentsOf: chunk[0..<count])
                if let end = line.firstIndex(of: Wire.lineTerminator) { return Array(line[..<end]) }
            } else if count == 0 {
                return nil
            } else if errno != EINTR && errno != EAGAIN {
                return nil
            }
        }
        return nil
    }

    private static func wait(_ descriptor: Int32, events: Int16, deadline: UInt64) -> Bool {
        while true {
            let remaining = Clock.remainingMillis(until: deadline)
            var entry = pollfd(fd: descriptor, events: events, revents: 0)
            let ready = poll(&entry, 1, remaining)
            if ready > 0 { return true }
            if ready == 0 || errno != EINTR { return false }
        }
    }

    private static func pendingError(_ descriptor: Int32) -> Int32 {
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        guard getsockopt(descriptor, SOL_SOCKET, SO_ERROR, &error, &length) == 0 else { return -1 }
        return error
    }
}
