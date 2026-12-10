import Foundation
import KovanCore

/// Reads and writes the local files of the editor tab (ADR-0021, design §15.9).
///
/// Reading accepts UTF-8 text only (a byte order mark is remembered) up to
/// ``TextFileLimits/maximumSize``. Writing follows symbolic links to their target and replaces the file
/// the way macOS saves documents (a temporary file on the same volume, then
/// `FileManager.replaceItemAt`), which keeps the file's permissions and extended attributes. A write
/// that expects a stamp stops with ``TextFileError/changedOnDisk`` when the file changed meanwhile.
public actor LocalTextFileStore: TextFileStoring {
    private static let byteOrderMark: [UInt8] = [0xEF, 0xBB, 0xBF]

    /// Creates the store.
    public init() {}

    /// Reads a file as UTF-8 text, following symbolic links.
    public func read(_ url: URL) throws(TextFileError) -> TextFileContents {
        let target = url.resolvingSymlinksInPath()
        let stamp = try Self.existingStamp(of: target)
        guard stamp.size <= TextFileLimits.maximumSize else { throw .tooLarge(stamp.size) }
        let data: Data
        do {
            data = try Data(contentsOf: target)
        } catch {
            throw Self.map(error)
        }
        return try Self.decode(data, stamp: stamp)
    }

    /// The file's current stamp; nil when it does not exist.
    public func stamp(of url: URL) -> TextFileStamp? {
        try? Self.existingStamp(of: url.resolvingSymlinksInPath())
    }

    /// Writes text to the file (or the target of a symbolic link) and returns its new stamp.
    public func write(_ text: String, to url: URL, byteOrderMark: Bool, expecting expected: TextFileStamp?)
        throws(TextFileError) -> TextFileStamp
    {
        let target = url.resolvingSymlinksInPath()
        let current = try? Self.existingStamp(of: target)
        if let expected, current != expected { throw .changedOnDisk }
        var data = Data(byteOrderMark ? Self.byteOrderMark : [])
        data.append(contentsOf: Array(text.utf8))
        do {
            if current == nil {
                try data.write(to: target, options: .atomic)
            } else {
                try Self.replace(target, with: data)
            }
        } catch {
            throw Self.map(error)
        }
        return try Self.existingStamp(of: target)
    }

    /// Decodes file contents: NUL bytes near the start or invalid UTF-8 mean the file is not text.
    static func decode(_ data: Data, stamp: TextFileStamp) throws(TextFileError) -> TextFileContents {
        if data.prefix(TextFileLimits.sniffLength).contains(0) { throw .notText }
        let hasMark = data.starts(with: byteOrderMark)
        let body = hasMark ? data.dropFirst(byteOrderMark.count) : data[...]
        guard let text = String(bytes: body, encoding: .utf8) else { throw .notText }
        return TextFileContents(text: text, hasByteOrderMark: hasMark, stamp: stamp)
    }

    /// Writes `data` next to the file and swaps it in, keeping the original's metadata.
    private static func replace(_ target: URL, with data: Data) throws {
        let fileManager = FileManager.default
        let scratch = try fileManager.url(
            for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: target, create: true)
        defer { try? fileManager.removeItem(at: scratch) }
        let temporary = scratch.appendingPathComponent(target.lastPathComponent)
        try data.write(to: temporary)
        _ = try fileManager.replaceItemAt(target, withItemAt: temporary)
    }

    private static func existingStamp(of url: URL) throws(TextFileError) -> TextFileStamp {
        let attributes: [FileAttributeKey: Any]
        do {
            attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        } catch {
            throw map(error)
        }
        guard attributes[.type] as? FileAttributeType != .typeDirectory else { throw .notFound }
        let modified = attributes[.modificationDate] as? Date ?? .distantPast
        let size = (attributes[.size] as? NSNumber)?.intValue ?? 0
        return TextFileStamp(modified: modified, size: size)
    }

    private static func map(_ error: any Error) -> TextFileError {
        if let error = error as? TextFileError { return error }
        let nsError = error as NSError
        let posix =
            nsError.domain == NSPOSIXErrorDomain
            ? Int32(nsError.code)
            : (nsError.userInfo[NSUnderlyingErrorKey] as? NSError).flatMap {
                $0.domain == NSPOSIXErrorDomain ? Int32($0.code) : nil
            }
        switch (nsError.domain, nsError.code, posix) {
        case (_, _, EACCES?), (_, _, EPERM?), (_, _, EROFS?),
            (NSCocoaErrorDomain, NSFileReadNoPermissionError, _),
            (NSCocoaErrorDomain, NSFileWriteNoPermissionError, _),
            (NSCocoaErrorDomain, NSFileWriteVolumeReadOnlyError, _):
            return .permissionDenied
        case (_, _, ENOENT?), (_, _, ENOTDIR?), (_, _, EISDIR?),
            (NSCocoaErrorDomain, NSFileReadNoSuchFileError, _),
            (NSCocoaErrorDomain, NSFileNoSuchFileError, _):
            return .notFound
        default:
            return .failed(nsError.localizedDescription)
        }
    }
}
