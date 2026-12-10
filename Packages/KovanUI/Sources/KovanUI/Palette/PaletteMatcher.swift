import Foundation

/// A text prepared for fuzzy matching: every character folded to one comparable scalar, plus the
/// score bonus of matching at each position.
///
/// Folding is Turkish-aware and diacritic-insensitive: `İ`, `I`, `ı` and `i` are one letter, and
/// `ö ü ş ç ğ` match `o u s c g`. Folding is one scalar per original character, so a position in
/// the folded text is a position in the original text and highlighting stays exact.
///
/// Build it once per item when the palette opens; matching then allocates nothing per item except
/// the scoring rows of the candidates that pass the subsequence check.
struct PaletteText: Sendable, Equatable {
    /// The text as given.
    let original: String
    /// Folded scalar per original character.
    let folded: [UInt32]
    /// Bonus for matching at each position (start of text, start of a word, camel-case hump).
    let bonus: [Int]

    /// Creates the prepared text.
    init(_ text: String) {
        original = text
        let characters = Array(text)
        folded = characters.map(PaletteFolding.fold)
        var bonus = [Int](repeating: 0, count: characters.count)
        for index in characters.indices {
            bonus[index] = PaletteScoring.bonus(at: index, in: characters)
        }
        self.bonus = bonus
    }

    /// Number of characters.
    var count: Int { folded.count }
}

/// A query prepared for matching: folded, without whitespace (a space in the query never has to match).
struct PaletteQuery: Sendable, Equatable {
    /// Folded scalars of the characters of the query.
    let folded: [UInt32]

    /// Creates the prepared query.
    init(_ text: String) {
        folded = text.filter { !$0.isWhitespace }.map(PaletteFolding.fold)
    }

    /// True when there is nothing to match; every item then matches with score 0.
    var isEmpty: Bool { folded.isEmpty }
}

/// How well a query matched a text, and where.
struct PaletteMatch: Sendable, Equatable {
    /// Higher is better; 0 for an empty query.
    let score: Int
    /// Character offsets of the matched characters, ascending.
    let positions: [Int]

    /// The matched positions as merged half-open ranges, for highlighting.
    var ranges: [Range<Int>] {
        var result: [Range<Int>] = []
        for position in positions {
            if let last = result.last, last.upperBound == position {
                result[result.count - 1] = last.lowerBound..<(position + 1)
            } else {
                result.append(position..<(position + 1))
            }
        }
        return result
    }
}

/// Subsequence fuzzy matching (design §16.2): word-start and consecutive matches score up, gaps
/// score down. The best-scoring alignment is found by dynamic programming, so the highlighted
/// characters are the ones that produced the score.
enum PaletteMatcher {
    /// Matches `query` against `text`.
    /// - Returns: nil when the query is not a subsequence of the text.
    static func match(_ query: PaletteQuery, in text: PaletteText) -> PaletteMatch? {
        if query.isEmpty { return PaletteMatch(score: 0, positions: []) }
        let needle = query.folded
        let hay = text.folded
        guard needle.count <= hay.count, isSubsequence(needle, of: hay) else { return nil }

        let rows = needle.count
        let columns = hay.count
        let negative = Int.min / 4
        // ending[i][j]: best score with needle[i] matched exactly at hay[j]; best[i][j]: with needle[0...i]
        // matched anywhere in hay[0...j].
        var ending = [Int](repeating: negative, count: rows * columns)
        var best = [Int](repeating: negative, count: rows * columns)
        for row in 0..<rows {
            let gap = row == rows - 1 ? PaletteScoring.gapTrailing : PaletteScoring.gapInner
            for column in 0..<columns {
                let index = row * columns + column
                if needle[row] == hay[column] {
                    if row == 0 {
                        ending[index] =
                            max(PaletteScoring.gapLeadingCap, column * PaletteScoring.gapLeading)
                            + text.bonus[column]
                    } else if column > 0 {
                        let previous = (row - 1) * columns + column - 1
                        ending[index] = max(
                            best[previous] + text.bonus[column],
                            ending[previous] + PaletteScoring.consecutive
                        )
                    }
                }
                let carried = column > 0 ? best[index - 1] + gap : negative
                best[index] = max(ending[index], carried)
            }
        }
        let score = best[rows * columns - 1]
        guard score > negative / 2 else { return nil }
        return PaletteMatch(
            score: score, positions: backtrack(rows: rows, columns: columns, ending: ending, best: best))
    }

    /// True when every needle scalar occurs in order in the haystack.
    private static func isSubsequence(_ needle: [UInt32], of hay: [UInt32]) -> Bool {
        var next = 0
        for scalar in hay where next < needle.count && scalar == needle[next] {
            next += 1
        }
        return next == needle.count
    }

    /// Recovers the matched positions of the best alignment.
    private static func backtrack(rows: Int, columns: Int, ending: [Int], best: [Int]) -> [Int] {
        var positions = [Int](repeating: 0, count: rows)
        var matchRequired = false
        var column = columns - 1
        for row in stride(from: rows - 1, through: 0, by: -1) {
            while column >= 0 {
                let index = row * columns + column
                if ending[index] > Int.min / 8, matchRequired || ending[index] == best[index] {
                    // The previous needle character must sit right before this one when that is how
                    // this score was reached.
                    matchRequired =
                        row > 0 && column > 0
                        && ending[index] == ending[(row - 1) * columns + column - 1] + PaletteScoring.consecutive
                    positions[row] = column
                    column -= 1
                    break
                }
                column -= 1
            }
        }
        return positions
    }
}

/// The scoring constants of ``PaletteMatcher``.
enum PaletteScoring {
    /// A match at the very start of the text (a prefix match).
    static let prefix = 30
    /// A match at the start of a word (after a space, dash, slash, dot, underscore or similar).
    static let wordStart = 24
    /// A match on a camel-case hump or a digit after letters.
    static let hump = 14
    /// A match directly after the previous matched character.
    static let consecutive = 20
    /// Per character skipped before the first match.
    static let gapLeading = -1
    /// Largest total leading-gap penalty.
    static let gapLeadingCap = -8
    /// Per character skipped between two matches.
    static let gapInner = -3
    /// Per character left after the last match.
    static let gapTrailing = -1

    /// The bonus of matching the character at `index`.
    static func bonus(at index: Int, in characters: [Character]) -> Int {
        if index == 0 { return prefix }
        let previous = characters[index - 1]
        let current = characters[index]
        if isSeparator(previous) { return current.isLetter || current.isNumber ? wordStart : 0 }
        if current.isUppercase, previous.isLowercase { return hump }
        if current.isNumber, previous.isLetter { return hump }
        return 0
    }

    private static func isSeparator(_ character: Character) -> Bool {
        character.isWhitespace || "-_/.:·(),|".contains(character)
    }
}

/// Character folding for matching.
enum PaletteFolding {
    /// The comparable scalar of a character: lower case, `ı İ I` → `i`, diacritics removed.
    static func fold(_ character: Character) -> UInt32 {
        if let ascii = character.asciiValue {
            return UInt32(ascii >= 65 && ascii <= 90 ? ascii + 32 : ascii)
        }
        switch character {
        case "ı", "İ": return 105
        default: break
        }
        let lowered = String(character).lowercased()
        let stripped = lowered.decomposedStringWithCanonicalMapping.unicodeScalars.first ?? "?"
        return stripped.value
    }
}
