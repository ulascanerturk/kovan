import Foundation
import KovanCore

/// Reads the new lines of each session's transcript, from where the last read stopped (sdd 14.4).
///
/// The first read of a file starts at most ``initialTail`` bytes before its end; a burst larger than
/// ``maximumRead`` skips ahead the same way. A line still being written is kept for the next read. Only
/// regular files are read; the lines are handed to the adapter and not kept.
public actor TranscriptUsageReader {
    /// How far back the first read of a transcript looks.
    public static let initialTail = 512 * 1024
    /// The most a single read takes before it skips to the end.
    public static let maximumRead = 4 * 1024 * 1024

    private struct Position {
        var path: URL
        var offset: UInt64
        var partial = Data()
    }

    private var positions: [SessionID: Position] = [:]

    /// Creates a reader that has read nothing yet.
    public init() {}

    /// The complete lines added to `path` since the last read for `session`.
    public func newLines(for session: SessionID, at path: URL) -> [Data] {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let size = (attributes[.size] as? NSNumber)?.uint64Value,
            let handle = try? FileHandle(forReadingFrom: path)
        else { return [] }
        defer { try? handle.close() }

        var position = positions[session].flatMap { $0.path == path ? $0 : nil }
        if let current = position, size < current.offset || size - current.offset > UInt64(Self.maximumRead) {
            position = nil  // replaced, truncated, or too far behind: start again near the end
        }
        var skipsFirstLine = false
        if position == nil {
            let start = size > UInt64(Self.initialTail) ? size - UInt64(Self.initialTail) : 0
            position = Position(path: path, offset: start)
            skipsFirstLine = start > 0
        }
        guard var current = position, size > current.offset else {
            if let position { positions[session] = position }
            return []
        }
        guard (try? handle.seek(toOffset: current.offset)) != nil,
            let chunk = try? handle.read(upToCount: Int(size - current.offset))
        else { return [] }
        current.offset += UInt64(chunk.count)

        var buffer = current.partial + chunk
        if skipsFirstLine {
            // The tail started inside a line: drop up to the first newline.
            guard let newline = buffer.firstIndex(of: 0x0A) else {
                current.partial = Data()
                positions[session] = current
                return []
            }
            buffer = buffer[buffer.index(after: newline)...]
        }
        var lines: [Data] = []
        var lineStart = buffer.startIndex
        while let newline = buffer[lineStart...].firstIndex(of: 0x0A) {
            if newline > lineStart { lines.append(Data(buffer[lineStart..<newline])) }
            lineStart = buffer.index(after: newline)
        }
        current.partial = Data(buffer[lineStart...])
        positions[session] = current
        return lines
    }

    /// Forgets a session that ended.
    public func forget(_ session: SessionID) {
        positions[session] = nil
    }
}
