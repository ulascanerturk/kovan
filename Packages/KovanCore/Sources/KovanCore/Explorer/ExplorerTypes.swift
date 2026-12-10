import Foundation

/// How a remote directory is listed: as the user the `ssh` command logged in as, or — after the user
/// allowed it — as the user the terminal switched to (`su`, `sudo -i`; ADR-0016 "Kullanıcı geçişi").
public enum RemoteAccess: Sendable, Hashable {
    /// As the user the connection logs in as.
    case login
    /// As another user through `sudo -n` on the login connection (passwordless sudo only).
    case sudo(user: String)
    /// Through a connection that logs in as another user (that user's key or agent).
    case direct(user: String)

    /// The user the listing runs as, when it is not the login user.
    public var user: String? {
        switch self {
        case .login: nil
        case .sudo(let user), .direct(let user): user
        }
    }
}

/// A directory the explorer of the inspector lists: on this Mac, or on the machine an `ssh` command in
/// the terminal is connected to (ADR-0016). Paths are POSIX paths; runtime state, never stored.
public enum ExplorerLocation: Sendable, Hashable {
    /// A directory on this Mac.
    case local(path: String)
    /// A directory on a remote machine. A nil path is the listing user's home directory, used before
    /// the remote shell has reported where it is; a path may start with `~user` (a prompt title's form).
    case remote(SSHTarget, path: String?, access: RemoteAccess = .login)

    /// The path, when it is known.
    public var path: String? {
        switch self {
        case .local(let path): path
        case .remote(_, let path, _): path
        }
    }

    /// Whether the directory lies on another machine.
    public var isRemote: Bool {
        if case .remote = self { true } else { false }
    }

    /// The same machine with another directory.
    public func with(path: String) -> ExplorerLocation {
        switch self {
        case .local: .local(path: path)
        case .remote(let target, _, let access): .remote(target, path: path, access: access)
        }
    }

    /// The location of a child directory of this one.
    public func appending(_ name: String) -> ExplorerLocation? {
        guard let path else { return nil }
        return with(path: ExplorerPath.join(path, name))
    }
}

/// What one directory entry is.
public enum ExplorerEntryKind: Sendable, Hashable {
    /// A directory, or a symbolic link that leads to one; it can be expanded.
    case directory
    /// A regular file or anything else that is not a directory.
    case file
    /// A symbolic link that does not lead to a directory (or leads nowhere).
    case symlink
}

/// One entry of a listed directory.
public struct ExplorerEntry: Sendable, Hashable, Identifiable {
    /// The entry's name inside its directory.
    public var name: String
    /// What it is.
    public var kind: ExplorerEntryKind

    /// Creates an entry.
    public init(name: String, kind: ExplorerEntryKind) {
        self.name = name
        self.kind = kind
    }

    /// The name; unique within one directory.
    public var id: String { name }
    /// Whether the name starts with a dot.
    public var isHidden: Bool { name.hasPrefix(".") }
    /// Whether the entry can be expanded.
    public var isDirectory: Bool { kind == .directory }

    /// Explorer order: directories first, then names in Finder's order (case-insensitive, numbers by
    /// value).
    public static func explorerOrder(_ lhs: ExplorerEntry, _ rhs: ExplorerEntry) -> Bool {
        if lhs.isDirectory != rhs.isDirectory { return lhs.isDirectory }
        let order = lhs.name.compare(rhs.name, options: [.caseInsensitive, .numeric])
        return order == .orderedSame ? lhs.name < rhs.name : order == .orderedAscending
    }
}

/// The content of one directory.
public struct ExplorerListing: Sendable, Equatable {
    /// The absolute path that was listed (a remote home directory resolved).
    public var path: String
    /// The entries in explorer order.
    public var entries: [ExplorerEntry]
    /// Whether entries were left out because the directory holds more than the explorer shows.
    public var isTruncated: Bool
    /// The user the listing ran as (`id -un` of a remote listing); nil for a local one.
    public var user: String?

    /// Creates a listing.
    public init(path: String, entries: [ExplorerEntry], isTruncated: Bool = false, user: String? = nil) {
        self.path = path
        self.entries = entries
        self.isTruncated = isTruncated
        self.user = user
    }
}

/// Why a directory could not be listed.
public enum ExplorerError: Error, Sendable, Equatable {
    /// The directory does not exist (any more), or is not a directory.
    case notFound
    /// The user may not read the directory.
    case permissionDenied
    /// The remote machine asked for a password or another interactive login, which Kovan never answers.
    case authenticationRequired
    /// The remote machine could not be reached or refused the connection; the text is ssh's own
    /// first line of explanation, when there is one.
    case connectionFailed(String?)
    /// The listing took longer than the explorer waits.
    case timedOut
    /// Listing as another user was refused: `sudo` wants a password or is not allowed, or the
    /// connection as that user was not accepted; the text is the first line of explanation.
    case elevationFailed(String?)
    /// Anything else; the text explains it.
    case failed(String)
}

/// Lists directories for the explorer; `KovanTerminal` implements it, the app injects it (ADR-0009).
public protocol DirectoryListing: Sendable {
    /// Lists one directory.
    func list(_ location: ExplorerLocation) async throws(ExplorerError) -> ExplorerListing
}

/// POSIX path helpers that behave the same for local and remote paths.
public enum ExplorerPath {
    /// `directory/name` without a doubled separator.
    public static func join(_ directory: String, _ name: String) -> String {
        directory.hasSuffix("/") ? directory + name : directory + "/" + name
    }

    /// The last path component, or the path itself for `/`.
    public static func lastComponent(_ path: String) -> String {
        let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/"), trimmed != "/" else { return trimmed }
        return String(trimmed[trimmed.index(after: slash)...])
    }

    /// The directory a path is in; `/` for a top-level path and for `/` itself.
    public static func parent(_ path: String) -> String {
        let trimmed = path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
        guard let slash = trimmed.lastIndex(of: "/") else { return "/" }
        return slash == trimmed.startIndex ? "/" : String(trimmed[..<slash])
    }

    /// Whether `path` is `ancestor` or lies below it.
    public static func isWithin(_ path: String, _ ancestor: String) -> Bool {
        if path == ancestor { return true }
        let prefix = ancestor.hasSuffix("/") ? ancestor : ancestor + "/"
        return path.hasPrefix(prefix)
    }

    /// Quotes a path for a POSIX shell command line (`'…'`, a quote becomes `'\''`).
    public static func shellQuoted(_ path: String) -> String {
        "'" + path.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}
