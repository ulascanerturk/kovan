import Foundation

/// Masks secret-looking text before it is logged or stored (SDD §18.2, §18.3).
///
/// Deterministic, local and idempotent: `mask(mask(x)) == mask(x)`. It covers
/// - `sk-…` keys (OpenAI and Anthropic style, including `sk-ant-…` and `sk-proj-…`),
/// - `AIza…` Google API keys,
/// - `Authorization: Bearer …` headers and bare `Bearer <long token>`,
/// - the value of an environment-style assignment whose name ends in `API_KEY`, `TOKEN`, `SECRET`, `PASSWORD`
///   or `PASSWD` (for example `ANTHROPIC_API_KEY=…`, `GITHUB_TOKEN=…`), and the same names as JSON keys.
///
/// Apply it to every string that can contain user or agent text. It is a safety net, not a licence to log
/// prompts.
public enum LogMasker {
    /// What a masked secret is replaced with.
    public static let placeholder = "[REDACTED]"

    private struct Rule: @unchecked Sendable {
        // @unchecked Sendable: NSRegularExpression is immutable once created.
        let expression: NSRegularExpression
        let template: String

        init(_ pattern: String, _ template: String) {
            // The patterns are compile-time constants covered by tests; a failure here is a programmer error.
            // swiftlint:disable:next force_try
            self.expression = try! NSRegularExpression(pattern: pattern)
            self.template = template
        }
    }

    /// The rules in application order. A weight-free table: adding a pattern is one line plus a test.
    private static let rules: [Rule] = [
        // Assignments first, so the value is dropped whatever it looks like.
        Rule(
            #"(?i)(\b[A-Z0-9_]*(?:API_?KEY|TOKEN|SECRET|PASSWORD|PASSWD)\s*=\s*)("[^"]*"|'[^']*'|[^\s"']+)"#,
            "$1\(placeholder)"),
        Rule(
            #"(?i)("[a-z0-9_]*(?:api_?key|token|secret|password|passwd)"\s*:\s*)"[^"]*""#,
            "$1\"\(placeholder)\""),
        Rule(#"(?i)(\bauthorization\s*[:=]\s*bearer\s+)[^\s"']+"#, "$1\(placeholder)"),
        Rule(#"(?i)(\bbearer\s+)[A-Za-z0-9._~+/\-]{16,}=*"#, "$1\(placeholder)"),
        // Provider key shapes, anywhere in the text but never inside a longer word ("task-…", "risk-…").
        Rule(#"(?<![A-Za-z0-9_\-])sk-[A-Za-z0-9][A-Za-z0-9_\-]{19,}"#, placeholder),
        Rule(#"(?<![A-Za-z0-9_\-])AIza[0-9A-Za-z_\-]{30,}"#, placeholder),
    ]

    /// Returns `text` with every secret-looking token replaced by ``placeholder``.
    public static func mask(_ text: String) -> String {
        var result = text
        for rule in rules {
            let range = NSRange(result.startIndex..., in: result)
            result = rule.expression.stringByReplacingMatches(in: result, range: range, withTemplate: rule.template)
        }
        return result
    }
}
