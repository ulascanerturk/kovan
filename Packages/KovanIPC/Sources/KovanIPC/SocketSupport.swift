import Darwin
import Foundation
import KovanIPCWire

/// Low-level helpers for the unix socket: addresses, stale-file handling, descriptor setup.
enum SocketSupport {
    /// Builds a `sockaddr_un`, failing clearly when the path does not fit.
    static func makeAddress(path: String) throws(BridgeError) -> sockaddr_un {
        let bytes = Array(path.utf8)
        guard bytes.count <= Wire.maxSocketPathBytes else {
            throw .socketPathTooLong(length: bytes.count, limit: Wire.maxSocketPathBytes)
        }
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { destination in
            for (index, byte) in bytes.enumerated() { destination[index] = byte }
            destination[bytes.count] = 0
        }
        return address
    }

    /// Makes `path` free for binding: creates the parent directory (mode 0700), and removes a stale
    /// socket file only when nothing answers on it. Anything that is not a socket is left alone.
    static func prepareSocketPath(_ path: String) throws(BridgeError) {
        let parent = (path as NSString).deletingLastPathComponent
        if !FileManager.default.fileExists(atPath: parent) {
            do {
                try FileManager.default.createDirectory(
                    atPath: parent,
                    withIntermediateDirectories: true,
                    attributes: [.posixPermissions: 0o700]
                )
            } catch {
                throw .system(operation: "createDirectory", errno: errno)
            }
        }
        var info = stat()
        guard lstat(path, &info) == 0 else { return }
        guard info.st_mode & S_IFMT == S_IFSOCK else { throw .pathNotSocket }
        let address = try makeAddress(path: path)
        let probe = socket(AF_UNIX, SOCK_STREAM, 0)
        guard probe >= 0 else { throw .system(operation: "socket", errno: errno) }
        defer { Darwin.close(probe) }
        _ = fcntl(probe, F_SETFL, O_NONBLOCK)
        let result = connectSocket(probe, address)
        if result == 0 { throw .addressInUse }
        switch errno {
        case ECONNREFUSED, ENOENT:
            unlink(path)
        default:
            throw .addressInUse
        }
    }

    /// Binds and listens; the socket is created with mode 0600 right after `bind`.
    static func listenSocket(path: String) throws(BridgeError) -> Int32 {
        let address = try makeAddress(path: path)
        let descriptor = socket(AF_UNIX, SOCK_STREAM, 0)
        guard descriptor >= 0 else { throw .system(operation: "socket", errno: errno) }
        configure(descriptor)
        let bound = withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bound == 0 else {
            let code = errno
            Darwin.close(descriptor)
            throw code == EADDRINUSE ? .addressInUse : .system(operation: "bind", errno: code)
        }
        guard chmod(path, 0o600) == 0, listen(descriptor, SOMAXCONN) == 0 else {
            let code = errno
            Darwin.close(descriptor)
            unlink(path)
            throw .system(operation: "chmod/listen", errno: code)
        }
        return descriptor
    }

    /// Non-blocking, close-on-exec, no SIGPIPE.
    static func configure(_ descriptor: Int32) {
        _ = fcntl(descriptor, F_SETFL, fcntl(descriptor, F_GETFL) | O_NONBLOCK)
        _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
        var one: Int32 = 1
        _ = setsockopt(descriptor, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
    }

    /// The PID of the process on the other end, or `-1`.
    static func peerPID(of descriptor: Int32) -> pid_t {
        var pid: pid_t = -1
        var length = socklen_t(MemoryLayout<pid_t>.size)
        guard getsockopt(descriptor, SOL_LOCAL, LOCAL_PEERPID, &pid, &length) == 0 else { return -1 }
        return pid
    }

    private static func connectSocket(_ descriptor: Int32, _ address: sockaddr_un) -> Int32 {
        withUnsafePointer(to: address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(descriptor, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}
