import Foundation

/// Text helpers for paths and names. Everything works on Unicode scalars: Swift's `Character` merges a `/`
/// with a following combining mark, joiner or variation selector into one grapheme, which would hide a path
/// component from a split or a prefix test, and `String ==` treats canonically equivalent text as equal.
enum PolicyText {
    /// The folding every protected-name, extra-path and script-key comparison goes through. APFS matches names
    /// without regard to case and compatibility forms (`ſ` opens `s`, `ﬆ` opens `st`), so compatibility
    /// decomposition runs first, combining marks and invisible scalars are dropped, then case is folded.
    /// It may match more than the file system does; that only makes the evaluator ask more.
    static func fold(_ text: String) -> String {
        var kept = String.UnicodeScalarView()
        for scalar in text.decomposedStringWithCompatibilityMapping.unicodeScalars where !isIgnorable(scalar) {
            kept.append(scalar)
        }
        // Lower first: U+1E9E (capital sharp s) is `ß` only after lowercasing, and then `ss` after uppercasing.
        return String(kept).lowercased().uppercased().lowercased()
    }

    /// Combining marks and format or default-ignorable scalars (zero width, variation selectors, BOM).
    static func isIgnorable(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .nonspacingMark, .spacingMark, .enclosingMark, .format: return true
        default: return scalar.properties.isDefaultIgnorableCodePoint
        }
    }

    /// Scalar-by-scalar equality.
    static func equal(_ left: String, _ right: String) -> Bool {
        left.unicodeScalars.elementsEqual(right.unicodeScalars)
    }

    /// The non-empty components of a path, split on `/` scalars.
    static func components(_ path: String) -> [String] {
        var parts: [String] = []
        var current = String.UnicodeScalarView()
        for scalar in path.unicodeScalars {
            if scalar == "/" {
                if !current.isEmpty { parts.append(String(current)) }
                current = String.UnicodeScalarView()
            } else {
                current.append(scalar)
            }
        }
        if !current.isEmpty { parts.append(String(current)) }
        return parts
    }

    /// `/` followed by the components.
    static func join(_ parts: [String]) -> String {
        "/" + parts.joined(separator: "/")
    }

    /// True when the first components of `path` equal the components of `prefix`.
    static func hasComponentPrefix(_ path: String, _ prefix: String) -> Bool {
        let head = components(prefix)
        let all = components(path)
        guard all.count >= head.count else { return false }
        return zip(head, all).allSatisfy { equal($0, $1) }
    }

    /// True when the scalar must never appear in a path the evaluator accepts: control, format, default
    /// ignorable and line or paragraph separators.
    static func isUnusualInPath(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator: return true
        default: return scalar.properties.isDefaultIgnorableCodePoint
        }
    }

    /// The one predicate for "invisible" in the rules screen, for command lines and protected paths alike: a control
    /// scalar, anything ``isUnusualInPath(_:)`` rejects (format, default-ignorable, separators) and U+2800, the
    /// braille blank that is drawn as a space.
    static func isInvisibleWhenListed(_ scalar: Unicode.Scalar) -> Bool {
        scalar.properties.generalCategory == .control || isUnusualInPath(scalar) || scalar == "\u{2800}"
    }

    /// A usable path is non-empty, does not start with `~`, does not start or end with a whitespace scalar and
    /// holds no control, format or default-ignorable scalar.
    static func isUsablePath(_ path: String) -> Bool {
        let scalars = path.unicodeScalars
        guard let first = scalars.first, let last = scalars.last, first != "~" else { return false }
        if first.properties.isWhitespace || last.properties.isWhitespace { return false }
        return !scalars.contains(where: isUnusualInPath)
    }
}
