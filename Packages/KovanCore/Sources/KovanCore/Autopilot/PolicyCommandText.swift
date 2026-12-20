import Foundation

/// Text handling of shell commands for ``AutopilotPolicy``. Everything works on Unicode scalars and compares
/// scalar by scalar: Swift's `String ==` treats canonically equivalent text as equal, which is a
/// normalisation this evaluator must not do.
enum PolicyCommandText {
    /// The suffix an agent may add to a listed command: stderr into stdout.
    static let stderrSuffix = Array(" 2>&1".unicodeScalars)

    private static let metacharacters: Set<Unicode.Scalar> = Set(";&|<>()$`\\{}*?[]!#~".unicodeScalars)
    /// Quote characters and the backslash: a text that holds one is never whitespace-collapsed, because a
    /// backslash makes the following space part of a word (`My\ Build`).
    private static let quotes: Set<Unicode.Scalar> = ["'", "\"", "`", "\\"]

    /// Trims ASCII space and tab at both ends; collapses runs of ASCII space and tab to one space unless the text
    /// holds a quote character or a backslash. Nothing else changes.
    static func normalised(_ text: String) -> [Unicode.Scalar] {
        var scalars = Array(text.unicodeScalars)
        func isBlank(_ scalar: Unicode.Scalar) -> Bool { scalar == " " || scalar == "\t" }
        while let last = scalars.last, isBlank(last) { scalars.removeLast() }
        let start = scalars.firstIndex { !isBlank($0) } ?? scalars.endIndex
        scalars.removeFirst(start)
        guard !scalars.contains(where: { quotes.contains($0) }) else { return scalars }
        var collapsed: [Unicode.Scalar] = []
        collapsed.reserveCapacity(scalars.count)
        var previousBlank = false
        for scalar in scalars {
            if isBlank(scalar) {
                if !previousBlank { collapsed.append(" ") }
                previousBlank = true
            } else {
                collapsed.append(scalar)
                previousBlank = false
            }
        }
        return collapsed
    }

    /// The forms of an agent's command that may equal a listed line: the normalised text, and, when it ends with
    /// one ` 2>&1` that stands outside any quote and is not escaped, the text without that one suffix.
    static func candidateForms(of command: String) -> [[Unicode.Scalar]] {
        let form = normalised(command)
        guard form.count > stderrSuffix.count, form.suffix(stderrSuffix.count).elementsEqual(stderrSuffix) else {
            return [form]
        }
        let stripped = Array(form.dropLast(stderrSuffix.count))
        return endsOutsideQuoting(stripped) ? [form, stripped] : [form]
    }

    /// True when no quote is open and no backslash is pending at the end of the text.
    private static func endsOutsideQuoting(_ text: [Unicode.Scalar]) -> Bool {
        var open: Unicode.Scalar?
        var escaped = false
        for scalar in text {
            if escaped {
                escaped = false
            } else if scalar == "\\", open != "'" {
                escaped = true
            } else if let current = open {
                if scalar == current { open = nil }
            } else if scalar == "'" || scalar == "\"" || scalar == "`" {
                open = scalar
            }
        }
        return open == nil && !escaped
    }

    /// True when the command equals the listed line (see ``candidateForms(of:)``). An empty line, or a line with a
    /// control character other than a tab, never matches.
    static func matches(command: String, listed: String) -> Bool {
        guard !hasControlCharacter(listed, exceptTab: true) else { return false }
        let line = normalised(listed)
        guard !line.isEmpty else { return false }
        return candidateForms(of: command).contains { $0 == line }
    }

    /// True when an unlisted command contains a shell metacharacter, a control character, a whitespace or
    /// invisible character other than ASCII space, or starts with an environment-variable assignment.
    static func looksCompound(_ command: String) -> Bool {
        for scalar in command.unicodeScalars {
            if metacharacters.contains(scalar) || isUnusual(scalar) { return true }
        }
        let firstWord = command.unicodeScalars.drop { $0 == " " }.prefix { $0 != " " }
        return firstWord.contains("=")
    }

    /// Control, format (zero width, BOM), separator and any other whitespace scalar except the ASCII space.
    private static func isUnusual(_ scalar: Unicode.Scalar) -> Bool {
        if scalar == " " { return false }
        switch scalar.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .spaceSeparator, .unassigned, .privateUse,
            .surrogate:
            return true
        default:
            return scalar.properties.isWhitespace
        }
    }

    /// True when the text holds a control character (NUL, line breaks, tab, DEL, C1); a tab does not count
    /// when `exceptTab` is set (the normalisation handles tabs).
    static func hasControlCharacter(_ text: String, exceptTab: Bool = false) -> Bool {
        text.unicodeScalars.contains { $0.properties.generalCategory == .control && !(exceptTab && $0 == "\t") }
    }
}
