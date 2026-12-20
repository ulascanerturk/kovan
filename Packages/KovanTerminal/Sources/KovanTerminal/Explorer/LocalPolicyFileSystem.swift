import CryptoKit
import Darwin
import Foundation
import KovanCore

/// The real disk behind ``AutopilotPolicy``: a ``PolicyFileSystem`` that reads the local file system
/// (ADR-0036).
///
/// The evaluator's safety rests on four guarantees, and this type is where they are kept:
/// - `canonicalPath` resolves symbolic links component by component, `..` physically after the links, even when
///   the tail of the path does not exist yet (the deepest existing ancestor is resolved, the rest is appended);
///   existing components come back in their on-disk spelling (`AGENT\u{17F}.md` opens `AGENTS.md` on APFS, and
///   comes back as `AGENTS.md`); a dangling link is followed to where a write would create the file; a link loop,
///   an existing component that is a named pipe, device or socket, a path that takes more than 1024 steps
///   (links included), an unreadable ancestor, a `..` after a component that does not exist, a path that is relative, empty,
///   contains a NUL, or is absurdly long all give the empty string, which the evaluator treats as "no project"
///   or "outside the project".
/// - `digest` is `sha256:` plus 64 hex digits of the content a link leads to; nil for a missing file, a
///   directory, anything that is not a regular file, an unreadable file, or one over 16 MiB.
/// - `isDirectory` follows links; nil for a missing path and for anything that is neither a regular file nor a
///   directory.
/// - `homeDirectory` is canonicalised with the same function.
///
/// The closures block on disk access: call them (and ``AutopilotPolicy/evaluate(_:toolName:sessionDirectory:rules:escapesSandbox:fileSystem:)``)
/// off the main actor.
public enum LocalPolicyFileSystem {
    /// The largest file that gets a digest, in bytes. A listed script is small; a larger file is not digested and
    /// so its request is asked.
    public static let digestSizeLimit = 16 * 1024 * 1024

    private static let maximumPathBytes = 8192
    private static let maximumComponents = 512
    private static let maximumLinkHops = 40
    /// The most path components one call looks at, links included. A path of 39 links that each walk 150 directories
    /// took a quarter of a second; a real path needs a few dozen.
    private static let maximumSteps = 1024

    /// A ``PolicyFileSystem`` over the local disk.
    public static func make(homeDirectory: String = NSHomeDirectory()) -> PolicyFileSystem {
        PolicyFileSystem(
            canonicalPath: { canonicalPath($0) },
            digest: { digest(of: $0) },
            homeDirectory: canonicalPath(homeDirectory),
            isDirectory: { isDirectory($0) })
    }

    // MARK: canonicalPath

    /// The canonical form of an absolute path, or the empty string on any failure.
    static func canonicalPath(_ path: String) -> String {
        guard path.utf8.first == UInt8(ascii: "/"), path.utf8.count <= maximumPathBytes, !path.utf8.contains(0) else {
            return ""
        }
        var pending = components(path)
        guard pending.count <= maximumComponents else { return "" }
        var resolved: [String] = []
        var hops = 0
        var steps = 0
        var tail: [String] = []
        while !pending.isEmpty {
            let part = pending.removeFirst()
            steps += 1
            guard steps <= maximumSteps else { return "" }
            if part == "." { continue }
            if part == ".." {
                // Physical parent: `resolved` holds no links, so its lexical parent is the real one.
                if !resolved.isEmpty { resolved.removeLast() }
                continue
            }
            let candidate = joined(resolved + [part])
            var info = stat()
            if lstat(candidate, &info) != 0 {
                guard errno == ENOENT else { return "" }
                // The first component that does not exist: the rest is appended as it is. A `..` after it has no
                // physical meaning (the kernel would fail it), so it fails here as well.
                tail = [part] + pending.filter { $0 != "." }
                guard !tail.contains("..") else { return "" }
                break
            }
            if (info.st_mode & S_IFMT) == S_IFLNK {
                hops += 1
                guard hops <= maximumLinkHops, let target = linkTarget(candidate) else { return "" }
                if target.utf8.first == UInt8(ascii: "/") { resolved = [] }
                pending = components(target) + pending
                guard pending.count <= maximumComponents else { return "" }
                continue
            }
            // Only a regular file or a directory is opened (to read its on-disk spelling) or accepted: opening a named
            // pipe would wait for a writer, and a device or a socket is nothing an edit or a read of the project is
            // about. Anything else fails, which the evaluator asks about.
            let kind = info.st_mode & S_IFMT
            guard kind == S_IFREG || kind == S_IFDIR else { return "" }
            resolved = onDiskSpelling(of: candidate).map(components) ?? (resolved + [part])
        }
        return joined(resolved + tail)
    }

    private static func components(_ path: String) -> [String] {
        path.utf8.split(separator: UInt8(ascii: "/"), omittingEmptySubsequences: true).map {
            String(Substring($0))
        }
    }

    private static func joined(_ parts: [String]) -> String { "/" + parts.joined(separator: "/") }

    /// The target of a symbolic link; nil when it cannot be read or is not valid UTF-8 (a repaired name would
    /// name another file).
    private static func linkTarget(_ path: String) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(PATH_MAX) + 1)
        let length = readlink(path, &buffer, Int(PATH_MAX))
        guard length > 0 else { return nil }
        buffer[length] = 0
        return String(validatingCString: buffer)
    }

    /// The path of an existing, link-free file as the volume spells it (the case and the form a case- and
    /// form-insensitive volume stores), or nil when it cannot be asked.
    private static func onDiskSpelling(of path: String) -> String? {
        let descriptor = open(path, O_EVTONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN) + 1)
        guard fcntl(descriptor, F_GETPATH, &buffer) == 0 else { return nil }
        guard let spelled = String(validatingCString: buffer), spelled.utf8.first == UInt8(ascii: "/") else {
            return nil
        }
        return spelled
    }

    // MARK: digest and kind

    /// `sha256:` and the hex digest of a regular file's content, following links.
    static func digest(of path: String) -> String? {
        guard !path.utf8.contains(0) else { return nil }
        let descriptor = open(path, O_RDONLY | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { return nil }
        defer { close(descriptor) }
        var info = stat()
        guard fstat(descriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG, info.st_size <= digestSizeLimit
        else { return nil }
        var hasher = SHA256()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        var total = 0
        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count < 0 { return nil }
            if count == 0 { break }
            total += count
            if total > digestSizeLimit { return nil }
            hasher.update(data: buffer[..<count])
        }
        return "sha256:" + hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// True for a directory, false for a regular file, nil for a missing path or anything else.
    static func isDirectory(_ path: String) -> Bool? {
        guard !path.utf8.contains(0) else { return nil }
        var info = stat()
        guard stat(path, &info) == 0 else { return nil }
        switch info.st_mode & S_IFMT {
        case S_IFDIR: return true
        case S_IFREG: return false
        default: return nil
        }
    }
}
