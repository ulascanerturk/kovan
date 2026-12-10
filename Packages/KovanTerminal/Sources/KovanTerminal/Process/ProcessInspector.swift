import Darwin
import Foundation
import KovanCore

/// Reads the processes that live under a PTY: the foreground process and the process tree.
///
/// All functions are stateless and cheap (a few system calls per process), so they can be called from any
/// thread. A process that exits between two calls yields nil rather than an error. Arguments are read only
/// so that an agent can be recognised; they are never logged or stored by this package.
public struct ProcessInspector: Sendable {
    /// Upper bound on the processes returned by ``tree(root:)``.
    public static let maximumTreeSize = 512
    /// Upper bound on the depth walked by ``tree(root:)`` and ``isDescendant(_:of:)``.
    public static let maximumDepth = 32

    /// Creates an inspector.
    public init() {}

    // MARK: Snapshots

    /// Describes one process, or nil when it does not exist (any more).
    ///
    /// Fields that cannot be read (another user's process, hardened runtime) are left empty; the snapshot is
    /// still returned as long as the process basics are known.
    public static func snapshot(pid: Int32) -> ProcessInfoSnapshot? {
        guard let info = basics(pid: pid) else { return nil }
        return ProcessInfoSnapshot(
            pid: pid,
            parentPID: info.parent,
            name: info.name,
            executablePath: executablePath(pid: pid),
            arguments: ProcessArguments.read(pid: pid) ?? [],
            workingDirectory: workingDirectory(pid: pid)
        )
    }

    /// The process in the foreground of the PTY, or nil when the PTY is closed or the process is gone.
    ///
    /// The foreground process group id normally equals the pid of the group leader. When the leader has
    /// exited while other members live on, the first member found under the PTY's root is returned instead.
    public static func foreground(of handle: PTYHandle) -> ProcessInfoSnapshot? {
        foreground(group: handle.foregroundProcessGroup, root: handle.processID)
    }

    /// Like ``foreground(of:)``, but nil while the root process itself (the shell) is in the foreground,
    /// so a result always means "a command is running".
    public static func foregroundBelowRoot(of handle: PTYHandle) -> ProcessInfoSnapshot? {
        guard let info = foreground(of: handle), info.pid != handle.processID else { return nil }
        return info
    }

    /// Whether `root` has at least one child process.
    public static func hasChildren(of root: Int32) -> Bool {
        !childPIDs(of: root).isEmpty
    }

    /// Resolves a foreground process group below `root`; see ``foreground(of:)``.
    static func foreground(group: Int32?, root: Int32) -> ProcessInfoSnapshot? {
        guard let group, group > 0 else { return nil }
        if let info = basics(pid: group), info.group == group,
            let leader = snapshot(pid: group)
        {
            return leader
        }
        // Leader gone (or its pid reused by an unrelated process): look for a live member of the group.
        for pid in descendantPIDs(of: root, limit: maximumTreeSize) {
            if let info = basics(pid: pid), info.group == group {
                return snapshot(pid: pid)
            }
        }
        return nil
    }

    /// The process `root` and everything below it, breadth first, root first.
    ///
    /// Processes that vanish while the tree is read are skipped. The result is bounded by
    /// ``maximumTreeSize`` and ``maximumDepth``.
    public static func tree(root: Int32) -> [ProcessInfoSnapshot] {
        guard let first = snapshot(pid: root) else { return [] }
        var result = [first]
        for pid in descendantPIDs(of: root, limit: maximumTreeSize - 1) {
            if let item = snapshot(pid: pid) { result.append(item) }
        }
        return result
    }

    // MARK: Ancestry

    /// Whether `pid` is a strict descendant of `root`.
    ///
    /// The check walks the live parent links from `pid` upwards, at most ``maximumDepth`` steps, and it
    /// requires every step to be consistent in time: a process cannot have started before its parent. A pid
    /// that was reused by an unrelated process therefore never matches, and neither does `root` itself, a
    /// dead pid, or a process whose parent chain ended at `launchd`.
    public static func isDescendant(_ pid: Int32, of root: Int32) -> Bool {
        guard pid > 1, root > 1, pid != root, let rootInfo = basics(pid: root) else { return false }
        var child = basics(pid: pid)
        for _ in 0..<maximumDepth {
            guard let info = child else { return false }
            let parent = info.parent
            guard parent > 1, let parentInfo = basics(pid: parent), info.started >= parentInfo.started else {
                return false
            }
            if parent == root { return parentInfo.started >= rootInfo.started }
            child = parentInfo
        }
        return false
    }

    // MARK: libproc

    /// The process basics every other lookup needs.
    private struct Basics {
        var parent: Int32
        var group: Int32
        var name: String
        /// Start time as (seconds, microseconds); compares chronologically.
        var started: Started
    }

    private struct Started: Comparable {
        var seconds: Int64
        var microseconds: Int64

        static func < (lhs: Started, rhs: Started) -> Bool {
            (lhs.seconds, lhs.microseconds) < (rhs.seconds, rhs.microseconds)
        }
    }

    /// `PROC_PIDTBSDINFO`, falling back to `sysctl(KERN_PROC_PID)` for processes libproc refuses to describe
    /// (system daemons of another user), so that even those yield a partial snapshot.
    private static func basics(pid: Int32) -> Basics? {
        guard pid > 0 else { return nil }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        if proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size {
            let long = withUnsafeBytes(of: &info.pbi_name) { string(from: $0) }
            let short = withUnsafeBytes(of: &info.pbi_comm) { string(from: $0) }
            return Basics(
                parent: Int32(bitPattern: info.pbi_ppid),
                group: Int32(bitPattern: info.pbi_pgid),
                name: long.isEmpty ? short : long,
                started: Started(seconds: Int64(info.pbi_start_tvsec), microseconds: Int64(info.pbi_start_tvusec))
            )
        }
        var kernelInfo = kinfo_proc()
        var length = MemoryLayout<kinfo_proc>.stride
        var request = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&request, 4, &kernelInfo, &length, nil, 0) == 0, length > 0, kernelInfo.kp_proc.p_pid == pid else {
            return nil
        }
        let name = withUnsafeBytes(of: &kernelInfo.kp_proc.p_comm) { string(from: $0) }
        return Basics(
            parent: kernelInfo.kp_eproc.e_ppid,
            group: kernelInfo.kp_eproc.e_pgid,
            name: name,
            started: Started(
                seconds: Int64(kernelInfo.kp_proc.p_un.__p_starttime.tv_sec),
                microseconds: Int64(kernelInfo.kp_proc.p_un.__p_starttime.tv_usec))
        )
    }

    private static func string(from bytes: UnsafeRawBufferPointer) -> String {
        String(bytes: bytes.prefix { $0 != 0 }, encoding: .utf8) ?? ""
    }

    private static func executablePath(pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let count = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        return count > 0 ? String(bytes: buffer.prefix { $0 != 0 }, encoding: .utf8) ?? "" : nil
    }

    private static func workingDirectory(pid: Int32) -> URL? {
        var info = proc_vnodepathinfo()
        let size = Int32(MemoryLayout<proc_vnodepathinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDVNODEPATHINFO, 0, &info, size) == size else { return nil }
        let path = withUnsafeBytes(of: &info.pvi_cdir.vip_path) { string(from: $0) }
        return path.isEmpty ? nil : URL(fileURLWithPath: path)
    }

    private static func childPIDs(of pid: Int32) -> [Int32] {
        var capacity = 64
        while capacity <= 4096 {
            var buffer = [Int32](repeating: 0, count: capacity)
            let found = proc_listchildpids(pid, &buffer, Int32(capacity * MemoryLayout<Int32>.size))
            guard found > 0 else { return [] }
            // The return value is the number of pids; a completely filled buffer may have been truncated.
            let count = Int(found)
            if count < capacity { return Array(buffer.prefix(count).filter { $0 > 0 }) }
            capacity *= 4
        }
        return []
    }

    /// Descendants of `root`, breadth first, without `root`, bounded by `limit` and ``maximumDepth``.
    private static func descendantPIDs(of root: Int32, limit: Int) -> [Int32] {
        var result: [Int32] = []
        var seen: Set<Int32> = [root]
        var level = [root]
        for _ in 0..<maximumDepth {
            var next: [Int32] = []
            for parent in level {
                for child in childPIDs(of: parent) where seen.insert(child).inserted {
                    guard result.count < limit else { return result }
                    result.append(child)
                    next.append(child)
                }
            }
            if next.isEmpty { break }
            level = next
        }
        return result
    }
}
