import Darwin
import Foundation

/// Finds the TCP ports the processes under a terminal listen on (ADR-0024).
///
/// Reads the socket descriptors of every process of the tree with `libproc`; nothing is connected to and
/// nothing leaves the machine. A process that exits or refuses meanwhile is skipped.
public enum ListeningPortScanner {
    /// The local ports of the TCP sockets in the listen state held by `root` and the processes under it,
    /// in ascending order, each once.
    public static func ports(underRoot root: Int32) -> [UInt16] {
        var ports = Set<UInt16>()
        for process in ProcessInspector.tree(root: root) {
            ports.formUnion(listeningPorts(of: process.pid))
        }
        return ports.sorted()
    }

    /// The listening TCP ports of one process.
    static func listeningPorts(of pid: Int32) -> [UInt16] {
        let stride = MemoryLayout<proc_fdinfo>.stride
        let needed = proc_pidinfo(pid, PROC_PIDLISTFDS, 0, nil, 0)
        guard needed > 0 else { return [] }
        // Room for descriptors opened between the two calls.
        var descriptors = [proc_fdinfo](repeating: proc_fdinfo(), count: Int(needed) / stride + 16)
        let filled = descriptors.withUnsafeMutableBytes { buffer in
            proc_pidinfo(pid, PROC_PIDLISTFDS, 0, buffer.baseAddress, Int32(buffer.count))
        }
        guard filled > 0 else { return [] }
        var ports: [UInt16] = []
        for descriptor in descriptors.prefix(Int(filled) / stride)
        where descriptor.proc_fdtype == UInt32(PROX_FDTYPE_SOCKET) {
            if let port = listeningPort(of: pid, descriptor: descriptor.proc_fd) { ports.append(port) }
        }
        return ports
    }

    /// The local port of a socket descriptor when it is a TCP socket that listens.
    private static func listeningPort(of pid: Int32, descriptor: Int32) -> UInt16? {
        var info = socket_fdinfo()
        let size = Int32(MemoryLayout<socket_fdinfo>.size)
        guard proc_pidfdinfo(pid, descriptor, PROC_PIDFDSOCKETINFO, &info, size) == size,
            info.psi.soi_kind == Int32(SOCKINFO_TCP),
            info.psi.soi_proto.pri_tcp.tcpsi_state == Int32(TSI_S_LISTEN)
        else { return nil }
        // The port is kept in network byte order in the low 16 bits.
        let port = UInt16(bigEndian: UInt16(truncatingIfNeeded: info.psi.soi_proto.pri_tcp.tcpsi_ini.insi_lport))
        return port == 0 ? nil : port
    }
}
