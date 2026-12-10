import Foundation
import KovanCore

/// What the explorer leaves out and how much it shows, the same for local and remote directories.
public enum ExplorerLimits {
    /// Names never shown — the defaults of VS Code's `files.exclude`.
    public static let excludedNames: Set<String> = [".git", ".svn", ".hg", "CVS", ".DS_Store", "Thumbs.db"]
    /// Most entries shown for one directory; the rest is reported as truncated.
    public static let maximumEntries = 5000
    /// Longest entry name accepted, in UTF-8 bytes (longer names come only from a misbehaving source).
    public static let maximumNameLength = 1024

    /// Keeps the shown entries of a raw list, sorts them and cuts the list to ``maximumEntries``.
    static func finish(path: String, entries raw: [ExplorerEntry]) -> ExplorerListing {
        let kept = raw.filter { entry in
            !excludedNames.contains(entry.name) && entry.name != "." && entry.name != ".."
                && !entry.name.contains("/") && entry.name.utf8.count <= maximumNameLength
        }
        let sorted = kept.sorted(by: ExplorerEntry.explorerOrder)
        return ExplorerListing(
            path: path, entries: Array(sorted.prefix(maximumEntries)), isTruncated: sorted.count > maximumEntries)
    }
}

/// Lists a directory of this Mac for the explorer of the inspector.
public enum LocalDirectoryReader {
    /// Lists `path`. Symbolic links that lead to a directory count as directories.
    public static func list(_ path: String) throws(ExplorerError) -> ExplorerListing {
        let fileManager = FileManager.default
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw .notFound
        }
        let names: [String]
        do {
            names = try fileManager.contentsOfDirectory(atPath: path)
        } catch {
            throw map(error)
        }
        let entries = names.map { name in
            ExplorerEntry(name: name, kind: kind(of: ExplorerPath.join(path, name)))
        }
        return ExplorerLimits.finish(path: path, entries: entries)
    }

    /// The kind of one entry from `lstat` / `stat`, without following more than the link itself.
    static func kind(of path: String) -> ExplorerEntryKind {
        var info = stat()
        guard lstat(path, &info) == 0 else { return .file }
        switch info.st_mode & S_IFMT {
        case S_IFDIR:
            return .directory
        case S_IFLNK:
            var target = stat()
            return stat(path, &target) == 0 && target.st_mode & S_IFMT == S_IFDIR ? .directory : .symlink
        default:
            return .file
        }
    }

    private static func map(_ error: any Error) -> ExplorerError {
        let nsError = error as NSError
        let posix = (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap {
            $0.domain == NSPOSIXErrorDomain ? Int32($0.code) : nil
        }
        switch (nsError.domain, nsError.code, posix) {
        case (_, _, EACCES?), (_, _, EPERM?), (NSCocoaErrorDomain, NSFileReadNoPermissionError, _):
            return .permissionDenied
        case (_, _, ENOENT?), (_, _, ENOTDIR?), (NSCocoaErrorDomain, NSFileReadNoSuchFileError, _):
            return .notFound
        default:
            return .failed(nsError.localizedDescription)
        }
    }
}
