import Foundation

/// What a file looked like on disk when it was read or written: enough to notice that something else
/// changed it since (design §15.9).
public struct TextFileStamp: Sendable, Hashable {
    /// The file's modification date.
    public var modified: Date
    /// The file's size in bytes.
    public var size: Int

    /// Creates a stamp.
    public init(modified: Date, size: Int) {
        self.modified = modified
        self.size = size
    }
}

/// The contents of a text file opened in the editor.
public struct TextFileContents: Sendable, Equatable {
    /// The text, decoded as UTF-8 without the byte order mark.
    public var text: String
    /// Whether the file started with a UTF-8 byte order mark; it is written back with one.
    public var hasByteOrderMark: Bool
    /// The file's stamp at reading time.
    public var stamp: TextFileStamp

    /// Creates file contents.
    public init(text: String, hasByteOrderMark: Bool = false, stamp: TextFileStamp) {
        self.text = text
        self.hasByteOrderMark = hasByteOrderMark
        self.stamp = stamp
    }
}

/// Why a file could not be read or written.
public enum TextFileError: Error, Sendable, Equatable {
    /// The file does not exist (any more), or is a directory.
    case notFound
    /// The user may not read or write the file.
    case permissionDenied
    /// The file holds NUL bytes or is not valid UTF-8.
    case notText
    /// The file is larger than the editor opens; the value is its size in bytes.
    case tooLarge(Int)
    /// The file changed on disk since it was read or last written; nothing was written.
    case changedOnDisk
    /// Anything else; the text explains it.
    case failed(String)
}

/// Reads and writes the files of the editor tab; `KovanTerminal` implements it, the app injects it
/// (ADR-0009, ADR-0021).
public protocol TextFileStoring: Sendable {
    /// Reads a file as text.
    func read(_ url: URL) async throws(TextFileError) -> TextFileContents
    /// The file's current stamp; nil when it does not exist.
    func stamp(of url: URL) async -> TextFileStamp?
    /// Writes text to a file and returns its new stamp.
    /// - Parameter expected: the stamp the file must still have; nil writes whatever is on disk.
    func write(_ text: String, to url: URL, byteOrderMark: Bool, expecting expected: TextFileStamp?)
        async throws(TextFileError) -> TextFileStamp
}

/// Limits of the editor tab.
public enum TextFileLimits {
    /// Largest file the editor opens, in bytes.
    public static let maximumSize = 10 * 1024 * 1024
    /// How many leading bytes are checked for NUL to tell binary files apart.
    public static let sniffLength = 8192
}
