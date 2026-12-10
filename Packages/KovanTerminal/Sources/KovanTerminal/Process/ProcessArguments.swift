import Darwin
import Foundation

/// Reads a process's argument vector through `sysctl(KERN_PROCARGS2)`.
///
/// The kernel returns the arguments followed by the whole environment, which may hold secrets. Only the
/// argument vector is ever copied out of the buffer; the environment part is never parsed.
enum ProcessArguments {
    /// Upper bound on the number of arguments that are kept.
    static let maximumCount = 256
    /// Upper bound on the length of one argument, in bytes.
    static let maximumLength = 4096

    /// The arguments of `pid`, or nil when they cannot be read (process gone, other user, hardened).
    static func read(pid: Int32) -> [String]? {
        var maximum: Int32 = 0
        var size = MemoryLayout<Int32>.size
        var query = [CTL_KERN, KERN_ARGMAX]
        guard sysctl(&query, 2, &maximum, &size, nil, 0) == 0, maximum > 0 else { return nil }

        var buffer = [UInt8](repeating: 0, count: Int(maximum))
        var length = buffer.count
        var request = [CTL_KERN, KERN_PROCARGS2, pid]
        guard sysctl(&request, 3, &buffer, &length, nil, 0) == 0 else { return nil }
        return parse(buffer, length: length)
    }

    /// Parses the `KERN_PROCARGS2` layout: `argc`, the executable path, padding NULs, then `argc` strings.
    static func parse(_ buffer: [UInt8], length: Int) -> [String]? {
        let length = min(length, buffer.count)
        guard length > MemoryLayout<Int32>.size else { return nil }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc >= 0 else { return nil }

        var index = MemoryLayout<Int32>.size
        while index < length, buffer[index] != 0 { index += 1 }  // executable path
        while index < length, buffer[index] == 0 { index += 1 }  // padding

        var arguments: [String] = []
        let wanted = min(Int(argc), maximumCount)
        while arguments.count < wanted, index < length {
            var end = index
            while end < length, buffer[end] != 0 { end += 1 }
            let slice = buffer[index..<min(end, index + maximumLength)]
            arguments.append(String(bytes: slice, encoding: .utf8) ?? "")
            index = end + 1
        }
        return arguments
    }
}
