import Foundation

/// Reads the unified diff `git diff` prints into ``ChangedFile`` values (design §15.10).
///
/// The text is another program's output over files Kovan does not control: anything that does not fit is
/// skipped, never trusted and never a reason to fail.
public enum UnifiedDiffParser {
    /// The files of a diff, in its order.
    public static func parse(_ text: String) -> [ChangedFile] {
        var files: [ChangedFile] = []
        var current: FileBuilder?
        // A carriage return and a line feed are one `Character` in Swift: a file with Windows line
        // endings would not be split at "\n" alone.
        for line in text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" }) {
            if line.hasPrefix("diff --git ") {
                if let finished = current?.build() { files.append(finished) }
                current = FileBuilder(headerLine: line)
            } else {
                current?.take(line)
            }
        }
        if let finished = current?.build() { files.append(finished) }
        return files
    }

    /// A path as git prints it: plain, or in double quotes with C escapes when it has unusual bytes.
    static func unquoted(_ path: Substring) -> String {
        guard path.hasPrefix("\""), path.hasSuffix("\""), path.count >= 2 else { return String(path) }
        var bytes: [UInt8] = []
        var iterator = path.dropFirst().dropLast().utf8.makeIterator()
        while let byte = iterator.next() {
            guard byte == UInt8(ascii: "\\"), let escaped = iterator.next() else {
                bytes.append(byte)
                continue
            }
            switch escaped {
            case UInt8(ascii: "n"): bytes.append(0x0A)
            case UInt8(ascii: "t"): bytes.append(0x09)
            case UInt8(ascii: "r"): bytes.append(0x0D)
            case UInt8(ascii: "0")...UInt8(ascii: "7"):
                // Up to three octal digits name one byte.
                var value = Int(escaped - UInt8(ascii: "0"))
                for _ in 0..<2 {
                    guard let digit = iterator.next(), (UInt8(ascii: "0")...UInt8(ascii: "7")).contains(digit) else {
                        break
                    }
                    value = value * 8 + Int(digit - UInt8(ascii: "0"))
                }
                bytes.append(UInt8(truncatingIfNeeded: value))
            default: bytes.append(escaped)
            }
        }
        return String(bytes: bytes, encoding: .utf8) ?? String(bytes: bytes, encoding: .isoLatin1) ?? String(path)
    }

    /// The path of a `--- a/…` or `+++ b/…` line without its one-letter prefix; nil for `/dev/null`.
    static func pathAfterPrefix(_ text: Substring) -> String? {
        let path = unquoted(text)
        if path == "/dev/null" { return nil }
        guard path.count > 2, path.dropFirst().hasPrefix("/") else { return path }
        return String(path.dropFirst(2))
    }

    /// The path of `diff --git a/<path> b/<path>` when both sides name the same file — all the header
    /// tells for a binary file or a change of mode only.
    static func pathInHeader(_ header: Substring) -> String? {
        let rest = header.dropFirst("diff --git ".count)
        if rest.hasPrefix("\"") {
            // Quoted: the first quoted string is the old side.
            guard let end = rest.dropFirst().firstIndex(of: "\"") else { return nil }
            return pathAfterPrefix(rest[...end])
        }
        // "a/" + path + " b/" + path
        let length = rest.count - 5
        guard length > 0, length.isMultiple(of: 2) else { return nil }
        let half = length / 2
        let old = rest.dropFirst(2).prefix(half)
        let new = rest.dropFirst(2 + half + 3)
        guard rest.hasPrefix("a/"), old == new, rest.dropFirst(2 + half).hasPrefix(" b/") else { return nil }
        return String(old)
    }
}

/// One file of a diff while its lines are read.
private struct FileBuilder {
    private var headerPath: String?
    private var oldPath: String?
    private var newPath: String?
    private var renamedFrom: String?
    private var renamedTo: String?
    private var isNew = false
    private var isDeleted = false
    private var isBinary = false
    private var hunks: [ChangeHunk] = []
    private var hunk: HunkBuilder?

    init(headerLine: Substring) {
        headerPath = UnifiedDiffParser.pathInHeader(headerLine)
    }

    mutating func take(_ raw: Substring) {
        if var open = hunk {
            if open.take(raw) {
                hunk = open
                return
            }
            hunks.append(open.build())
            hunk = nil
        }
        if raw.hasPrefix("@@ ") {
            hunk = HunkBuilder(rangeLine: raw)
        } else if raw.hasPrefix("--- ") {
            oldPath = UnifiedDiffParser.pathAfterPrefix(raw.dropFirst(4))
        } else if raw.hasPrefix("+++ ") {
            newPath = UnifiedDiffParser.pathAfterPrefix(raw.dropFirst(4))
        } else if raw.hasPrefix("rename from ") {
            renamedFrom = UnifiedDiffParser.unquoted(raw.dropFirst("rename from ".count))
        } else if raw.hasPrefix("rename to ") {
            renamedTo = UnifiedDiffParser.unquoted(raw.dropFirst("rename to ".count))
        } else if raw.hasPrefix("new file mode") {
            isNew = true
        } else if raw.hasPrefix("deleted file mode") {
            isDeleted = true
        } else if raw.hasPrefix("Binary files ") || raw.hasPrefix("GIT binary patch") {
            isBinary = true
        }
    }

    func build() -> ChangedFile? {
        var finished = hunks
        if let hunk { finished.append(hunk.build()) }
        guard let path = renamedTo ?? newPath ?? oldPath ?? headerPath, !path.isEmpty else { return nil }
        let status: ChangedFile.Status =
            if renamedTo != nil { .renamed } else if isNew { .added } else if isDeleted { .deleted } else { .modified }
        return ChangedFile(
            path: path, oldPath: status == .renamed ? renamedFrom : nil, status: status, isBinary: isBinary,
            hunks: finished.filter { !$0.lines.isEmpty })
    }
}

/// One hunk while its lines are read: the range line says how many lines of each side follow.
private struct HunkBuilder {
    private let oldStart: Int
    private let oldCount: Int
    private let newStart: Int
    private let newCount: Int
    private let header: String
    private var oldLeft: Int
    private var newLeft: Int
    private var oldNumber: Int
    private var newNumber: Int
    private var lines: [ChangeLine] = []

    /// `@@ -12,7 +12,9 @@ func name()`; a count left out is 1.
    init?(rangeLine: Substring) {
        let parts = rangeLine.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: false)
        guard parts.count >= 4, parts[0] == "@@", parts[3] == "@@",
            let old = Self.range(parts[1], sign: "-"), let new = Self.range(parts[2], sign: "+")
        else { return nil }
        (oldStart, oldCount) = old
        (newStart, newCount) = new
        header = parts.count > 4 ? String(parts[4]) : ""
        oldLeft = oldCount
        newLeft = newCount
        oldNumber = oldStart
        newNumber = newStart
    }

    private static func range(_ text: Substring, sign: Character) -> (Int, Int)? {
        guard text.first == sign else { return nil }
        let numbers = text.dropFirst().split(separator: ",", omittingEmptySubsequences: false)
        guard let start = numbers.first.flatMap({ Int($0) }), start >= 0 else { return nil }
        let count = numbers.count > 1 ? Int(numbers[1]) : 1
        guard let count, count >= 0, count <= 1_000_000 else { return nil }
        return (start, count)
    }

    /// Takes one line of the hunk; false when the hunk is over and the line belongs to what follows.
    mutating func take(_ raw: Substring) -> Bool {
        if raw.hasPrefix("\\") { return true }  // "\ No newline at end of file"
        guard oldLeft > 0 || newLeft > 0 else { return false }
        var text = raw.dropFirst()
        if text.hasSuffix("\r") { text = text.dropLast() }
        switch raw.first {
        case "+" where newLeft > 0:
            lines.append(ChangeLine(kind: .added, oldNumber: nil, newNumber: newNumber, text: String(text)))
            newNumber += 1
            newLeft -= 1
        case "-" where oldLeft > 0:
            lines.append(ChangeLine(kind: .removed, oldNumber: oldNumber, newNumber: nil, text: String(text)))
            oldNumber += 1
            oldLeft -= 1
        case " " where oldLeft > 0 && newLeft > 0, nil where oldLeft > 0 && newLeft > 0:
            // Some tools strip the single space of an empty context line.
            lines.append(ChangeLine(kind: .context, oldNumber: oldNumber, newNumber: newNumber, text: String(text)))
            oldNumber += 1
            newNumber += 1
            oldLeft -= 1
            newLeft -= 1
        default:
            return false
        }
        return true
    }

    func build() -> ChangeHunk {
        ChangeHunk(
            oldStart: oldStart, oldCount: oldCount, newStart: newStart, newCount: newCount, header: header,
            lines: lines)
    }
}
