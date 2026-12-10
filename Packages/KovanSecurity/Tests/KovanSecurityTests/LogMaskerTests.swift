import Testing

@testable import KovanSecurity

@Suite("LogMasker")
struct LogMaskerTests {
    private static let redacted = LogMasker.placeholder

    /// Input, text that must remain after masking, secret that must be gone.
    private static let positives: [(String, String, String)] = [
        ("key sk-abcdefghijklmnopqrstuvwxyz0123456789 end", "key [REDACTED] end", "abcdefghijkl"),
        ("sk-ant-api03-AbCdEf_GhIj-KlMnOpQrStUv0123456789", "[REDACTED]", "AbCdEf"),
        ("sk-proj-1234567890abcdefghij1234567890", "[REDACTED]", "1234567890abcdefghij"),
        ("(sk-abcdefghijklmnopqrstuvwxyz)", "([REDACTED])", "abcdefghijklmnop"),
        ("AIzaSyA1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q", "[REDACTED]", "A1b2C3d4"),
        ("use AIzaSyA1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q now", "use [REDACTED] now", "A1b2C3d4"),
        ("ANTHROPIC_API_KEY=sk-ant-abc123", "ANTHROPIC_API_KEY=[REDACTED]", "abc123"),
        ("export OPENAI_API_KEY=\"hunter2 with space\"", "export OPENAI_API_KEY=[REDACTED]", "hunter2"),
        ("GITHUB_TOKEN='ghp_xyz'", "GITHUB_TOKEN=[REDACTED]", "ghp_xyz"),
        ("GEMINI_API_KEY = plainvalue", "GEMINI_API_KEY = [REDACTED]", "plainvalue"),
        ("DB_PASSWORD=p@ss", "DB_PASSWORD=[REDACTED]", "p@ss"),
        ("CLIENT_SECRET=abc", "CLIENT_SECRET=[REDACTED]", "abc"),
        ("Authorization: Bearer abc.def-ghi", "Authorization: Bearer [REDACTED]", "abc.def"),
        ("authorization: bearer eyJhbGciOiJIUzI1NiJ9.payload.sig", "authorization: bearer [REDACTED]", "eyJhbGci"),
        ("curl -H 'Bearer abcdefghijklmnopqrstuvwx'", "curl -H 'Bearer [REDACTED]'", "abcdefghijkl"),
        (#"{"api_key": "abc123", "n": 1}"#, #"{"api_key": "[REDACTED]", "n": 1}"#, "abc123"),
    ]

    @Test("secret-looking text is masked", arguments: positives)
    func masksSecrets(input: String, expected: String, secret: String) {
        let masked = LogMasker.mask(input)
        #expect(masked == expected)
        #expect(!masked.contains(secret))
    }

    /// Ordinary text that must come back unchanged.
    private static let negatives = [
        "the task-force-management-document-draft is ready",
        "risk-assessment-framework-for-all-teams",
        "desk-chair-organizer-set-large-size",
        "sk-learn is a library",
        "sk-short",
        "ask-me-anything-about-the-new-release",
        "MAX_TOKENS=4096",
        "tokens: 200",
        "Please summarize the token budget",
        "AIza is a prefix but short",
        "bearer of bad news",
        "Authorization header missing",
        "PATH=/usr/local/bin:/usr/bin",
        "",
    ]

    @Test("ordinary text is left alone", arguments: negatives)
    func leavesText(text: String) {
        #expect(LogMasker.mask(text) == text)
    }

    @Test("several secrets in one line are all masked")
    func multiple() {
        let line = "a sk-abcdefghijklmnopqrstuv b AIzaSyA1b2C3d4E5f6G7h8I9j0K1l2M3n4O5p6Q c API_KEY=z"
        #expect(LogMasker.mask(line) == "a [REDACTED] b [REDACTED] c API_KEY=[REDACTED]")
    }

    @Test("masking works across lines")
    func multiline() {
        let text = "first\nOPENAI_API_KEY=abc\nlast sk-abcdefghijklmnopqrstuv"
        #expect(LogMasker.mask(text) == "first\nOPENAI_API_KEY=[REDACTED]\nlast [REDACTED]")
    }

    @Test("masking is idempotent and deterministic", arguments: positives.map(\.0))
    func idempotent(input: String) {
        let once = LogMasker.mask(input)
        #expect(LogMasker.mask(once) == once)
        #expect(LogMasker.mask(input) == once)
    }
}
