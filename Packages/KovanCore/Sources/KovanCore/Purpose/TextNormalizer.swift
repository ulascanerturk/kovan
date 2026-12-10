import Foundation

/// Case folding for keyword matching: lower case with Turkish rules, then Turkish letters folded to ASCII.
///
/// `lowercased()` alone is wrong for Turkish: `İ` becomes `i` plus a combining dot and `I` should become `ı`.
/// After folding (`ı→i`, `ş→s`, `ğ→g`, `ü→u`, `ö→o`, `ç→c`) "ÇÖKÜYOR", "çöküyor" and "cokuyor" all match.
public enum TextNormalizer {
    private static let folding: [Character: Character] = [
        "ı": "i", "ş": "s", "ğ": "g", "ü": "u", "ö": "o", "ç": "c",
    ]

    /// Lower-cases `text` with Turkish rules and folds Turkish letters to their ASCII counterparts.
    public static func fold(_ text: String) -> String {
        let lowered = text.replacingOccurrences(of: "İ", with: "i").lowercased()
        var result = ""
        result.reserveCapacity(lowered.count)
        for character in lowered {
            // U+0307 is the combining dot that `lowercased()` leaves behind for a decomposed `İ`.
            if character == "\u{307}" { continue }
            result.append(folding[character] ?? character)
        }
        return result
    }

    /// The folded words of `text`: runs of letters and digits, so `staging'e` becomes `staging`, `e`.
    public static func words(_ text: String) -> [String] {
        fold(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    /// The words joined by single spaces with a space at both ends, ready for word-boundary matching.
    static func padded(_ text: String) -> String {
        " " + words(text).joined(separator: " ") + " "
    }
}
