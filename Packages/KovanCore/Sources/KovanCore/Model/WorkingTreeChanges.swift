import Foundation

/// What a working tree differs by from its last commit, at one moment (design §15.10, ADR-0023).
public struct WorkingTreeSnapshot: Sendable, Equatable {
    /// The top directory of the repository.
    public var root: URL
    /// The files that differ, in the order they were reported.
    public var files: [ChangedFile]
    /// Whether a limit cut the snapshot short: output size, number of files, or files too large to read.
    public var isTruncated: Bool

    /// Creates a snapshot.
    public init(root: URL, files: [ChangedFile], isTruncated: Bool = false) {
        self.root = root
        self.files = files
        self.isTruncated = isTruncated
    }

    /// Lines added across all files.
    public var additions: Int { files.reduce(0) { $0 + $1.additions } }
    /// Lines removed across all files.
    public var deletions: Int { files.reduce(0) { $0 + $1.deletions } }
}

/// One file of a working tree that differs from the last commit.
public struct ChangedFile: Sendable, Equatable, Identifiable {
    /// What happened to the file.
    public enum Status: String, Sendable, Equatable {
        /// New in the index.
        case added
        /// Content or mode changed.
        case modified
        /// Removed.
        case deleted
        /// Moved, possibly with changes.
        case renamed
        /// Not tracked yet and not ignored.
        case untracked
    }

    /// The path relative to the repository root; for a renamed file, the new one.
    public var path: String
    /// The path before a rename.
    public var oldPath: String?
    /// What happened to the file.
    public var status: Status
    /// Whether the content is not text; a binary file has no hunks.
    public var isBinary: Bool
    /// The changed regions.
    public var hunks: [ChangeHunk]
    /// Whether the content was left out because the file is too large to read.
    public var isOmitted: Bool

    /// The path identifies the file within a snapshot.
    public var id: String { path }

    /// Creates a changed file.
    public init(
        path: String, oldPath: String? = nil, status: Status, isBinary: Bool = false, hunks: [ChangeHunk] = [],
        isOmitted: Bool = false
    ) {
        self.path = path
        self.oldPath = oldPath
        self.status = status
        self.isBinary = isBinary
        self.hunks = hunks
        self.isOmitted = isOmitted
    }

    /// Lines added.
    public var additions: Int { hunks.reduce(0) { $0 + $1.lines.count { $0.kind == .added } } }
    /// Lines removed.
    public var deletions: Int { hunks.reduce(0) { $0 + $1.lines.count { $0.kind == .removed } } }
    /// All lines of all hunks.
    public var lineCount: Int { hunks.reduce(0) { $0 + $1.lines.count } }
}

/// One changed region of a file with the unchanged lines around it.
public struct ChangeHunk: Sendable, Equatable, Identifiable {
    /// The first line of the region in the old file (1-based; 0 for an added file).
    public var oldStart: Int
    /// The number of old lines in the region.
    public var oldCount: Int
    /// The first line of the region in the new file.
    public var newStart: Int
    /// The number of new lines in the region.
    public var newCount: Int
    /// What git printed after the range: usually the enclosing function or heading.
    public var header: String
    /// The lines in file order.
    public var lines: [ChangeLine]

    /// The ranges identify the hunk within its file.
    public var id: String { "\(oldStart),\(oldCount)+\(newStart),\(newCount)" }

    /// Creates a hunk.
    public init(oldStart: Int, oldCount: Int, newStart: Int, newCount: Int, header: String = "", lines: [ChangeLine]) {
        self.oldStart = oldStart
        self.oldCount = oldCount
        self.newStart = newStart
        self.newCount = newCount
        self.header = header
        self.lines = lines
    }
}

/// One line of a hunk.
public struct ChangeLine: Sendable, Equatable, Identifiable {
    /// Whether the line stayed, came or went.
    public enum Kind: Sendable, Equatable {
        /// In both versions.
        case context
        /// Only in the new version.
        case added
        /// Only in the old version.
        case removed
    }

    /// Whether the line stayed, came or went.
    public var kind: Kind
    /// The line's number in the old file; nil for an added line.
    public var oldNumber: Int?
    /// The line's number in the new file; nil for a removed line.
    public var newNumber: Int?
    /// The text without its line ending.
    public var text: String

    /// The two numbers identify the line within its file; a comment on the line refers to it by them.
    public var id: String { "\(oldNumber.map(String.init) ?? "-"):\(newNumber.map(String.init) ?? "-")" }

    /// Creates a line.
    public init(kind: Kind, oldNumber: Int?, newNumber: Int?, text: String) {
        self.kind = kind
        self.oldNumber = oldNumber
        self.newNumber = newNumber
        self.text = text
    }
}
