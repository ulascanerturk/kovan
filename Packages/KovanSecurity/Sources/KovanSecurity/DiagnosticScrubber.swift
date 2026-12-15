import Foundation

/// Takes what identifies the user out of a line of a diagnostic bundle (SDD §23.1): secrets
/// (``LogMasker``), the home directory, other users' directories, e-mail addresses, the user's name — and
/// where a path leads: below the home directory (outside `~/Library`) and below `/Volumes`, where the
/// user's projects are, only the beginning of a path is kept.
///
/// The bundle's structured fields carry none of these; this is for the free text in it — Kovan's own log
/// lines — and a last net under everything else. Deterministic, local and idempotent.
public struct DiagnosticScrubber: Sendable {
    /// What the home directory becomes.
    public static let homePlaceholder = "~"
    /// What a user's name becomes.
    public static let userPlaceholder = "<user>"
    /// What an e-mail address becomes.
    public static let emailPlaceholder = "<email>"
    /// What the rest of a path into the user's own folders becomes.
    public static let pathPlaceholder = "<path>"

    private struct Rule: @unchecked Sendable {
        // @unchecked Sendable: NSRegularExpression is immutable once created.
        let expression: NSRegularExpression
        let template: String

        init?(_ pattern: String, _ template: String) {
            guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
            self.expression = expression
            self.template = template
        }

        func apply(to text: String) -> String {
            expression.stringByReplacingMatches(
                in: text, range: NSRange(text.startIndex..., in: text), withTemplate: template)
        }
    }

    private let home: String
    private let rules: [Rule]

    /// Creates a scrubber for a user.
    /// - Parameters:
    ///   - home: the home directory; it becomes `~`.
    ///   - user: the short user name; as a whole word it becomes `<user>`. A name shorter than three
    ///     characters is left alone: it would be found in every other word.
    public init(home: String = NSHomeDirectory(), user: String = NSUserName()) {
        self.home = home
        let template = NSRegularExpression.escapedTemplate(for: Self.userPlaceholder)
        let path = NSRegularExpression.escapedTemplate(for: Self.pathPlaceholder)
        // Where a path ends: at a space, a quote or the punctuation a sentence puts after it.
        let rest = #"[^\s"'<>,;:)\]]+"#
        var rules = [
            // The directory of any user, whoever it is, and nothing of what is in it.
            Rule(#"/Users/[^/\s:"'<>]+(?:/"# + rest + ")?", "/Users/" + template),
            // Below the home directory only Kovan's own and the system's folders say nothing of the user.
            Rule(#"(?<![A-Za-z0-9_.\-])~/(?!Library(?:/|\b))"# + rest, "~/" + path),
            // Other disks: projects live there.
            Rule("/Volumes/" + rest, "/Volumes/" + path),
            Rule(
                #"[A-Za-z0-9._%+\-]+@[A-Za-z0-9\-]+(?:\.[A-Za-z0-9\-]+)*\.[A-Za-z]{2,}"#,
                NSRegularExpression.escapedTemplate(for: Self.emailPlaceholder)),
        ]
        if user.count >= 3 {
            let name = NSRegularExpression.escapedPattern(for: user)
            rules.append(Rule("(?<![A-Za-z0-9_<])\(name)(?![A-Za-z0-9_>])", template))
        }
        self.rules = rules.compactMap { $0 }
    }

    /// Returns `text` without secrets and without what names the user.
    public func scrub(_ text: String) -> String {
        var result = LogMasker.mask(text)
        if home.count > 1 { result = result.replacingOccurrences(of: home, with: Self.homePlaceholder) }
        for rule in rules { result = rule.apply(to: result) }
        return result
    }
}
