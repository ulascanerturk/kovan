import Foundation

/// The visible rows of a terminal as one text, with the line and range questions an assistive program asks of
/// a text area (design §15.18). Offsets are UTF-16, as `NSRange` counts them.
struct TerminalAccessibilityText: Equatable {
    /// The rows from the top of the screen, joined by line breaks; the empty rows after the last written one
    /// are left out, but never the row of the cursor.
    let text: String
    /// The range of each row, its line break included.
    private let rows: [NSRange]

    /// Joins `lines`, keeping at least `minimumRows` of them.
    init(lines: [String], keeping minimumRows: Int = 0) {
        var kept = lines.map { line in
            var line = line.replacingOccurrences(of: "\u{0}", with: " ")
            while line.last == " " { line.removeLast() }
            return line
        }
        while kept.count > max(minimumRows, 0), kept.last?.isEmpty == true { kept.removeLast() }
        var ranges: [NSRange] = []
        var start = 0
        for (index, line) in kept.enumerated() {
            let length = line.utf16.count + (index < kept.count - 1 ? 1 : 0)
            ranges.append(NSRange(location: start, length: length))
            start += length
        }
        text = kept.joined(separator: "\n")
        rows = ranges
    }

    /// The length of the text.
    var count: Int { text.utf16.count }

    /// The row that holds an offset; the last row for an offset behind the text.
    func row(at offset: Int) -> Int {
        rows.lastIndex { $0.location <= max(offset, 0) } ?? 0
    }

    /// The range of a row; empty at the end of the text for a row that does not exist.
    func range(ofRow row: Int) -> NSRange {
        rows.indices.contains(row) ? rows[row] : NSRange(location: count, length: 0)
    }

    /// The part of the text a range covers, clamped to the text; nil for a range outside it.
    func string(in range: NSRange) -> String? {
        let whole = NSRange(location: 0, length: count)
        guard range.location != NSNotFound, range.location >= 0, range.location <= count else { return nil }
        return (text as NSString).substring(with: NSIntersectionRange(range, whole))
    }
}
