import Foundation

/// The signal weights of sdd §13.2 in one place: a weight change is a one-line diff with a test.
public enum PurposeWeights {
    /// A keyword of the prompt (or launch command) matches a class.
    public static let keyword = 3.0
    /// A file-writing or editing tool ran (adds to `code`).
    public static let writeTool = 1.0
    /// A shell command matches a test, review or deploy pattern.
    public static let commandPattern = 2.0
    /// The file a write tool touched is a document or a test.
    public static let fileExtension = 1.5
    /// A read-only tool ran among the first five tool calls without any write (adds to `research`).
    public static let readOnlyTool = 1.0
    /// The git branch starts with a known prefix.
    public static let branchPrefix = 1.0
    /// The number of leading tool calls the read-only rule looks at.
    public static let readOnlyWindow = 5
}

/// The rule tables and the pure functions that turn one event into a score vector (sdd §13.2).
///
/// Nothing here stores text: every function takes a string, returns weights, and forgets the string.
public enum PurposeSignals {
    /// Keyword stems of one class. All stems are already folded (lower case ASCII, see ``TextNormalizer``).
    struct KeywordRule {
        let purpose: Purpose
        /// Match a word that starts with the stem, or a phrase that starts with it.
        let stems: [String]
        /// Match only the whole word.
        let exactWords: [String]
        /// Stems that count only when no `deploy` keyword matched ("staging'e çıkar" is a deploy, not a refactor).
        let stemsUnlessDeploy: [String]

        init(_ purpose: Purpose, stems: [String], exactWords: [String] = [], stemsUnlessDeploy: [String] = []) {
            self.purpose = purpose
            self.stems = stems
            self.exactWords = exactWords
            self.stemsUnlessDeploy = stemsUnlessDeploy
        }
    }

    /// Turkish and English keywords per class (sdd §13.2, first row).
    static let keywordRules: [KeywordRule] = [
        KeywordRule(.test, stems: ["test", "coverage"]),
        KeywordRule(.review, stems: ["review", "incele", "pull request", "denetle"], exactWords: ["pr"]),
        KeywordRule(
            .debug,
            stems: [
                "crash", "stack trace", "stacktrace", "traceback", "exception", "debug", "bug", "hata", "coku", "cokme",
            ]),
        KeywordRule(
            .refactor, stems: ["refactor", "tasi", "yeniden adlandir", "rename", "extract"],
            stemsUnlessDeploy: ["cikar"]),
        KeywordRule(.deploy, stems: ["deploy", "rollout", "staging"], exactWords: ["prod"]),
        KeywordRule(.docs, stems: ["runbook", "readme", "dokuman", "document", "changelog", "docstring"]),
        KeywordRule(
            .research,
            stems: ["nasil calisiyor", "how does", "how do", "arastir", "research", "investigate", "explain", "anlat"],
            exactWords: ["bul", "find"]),
    ]

    /// Tools that write or edit files (lower case).
    static let writeTools: Set<String> = [
        "edit", "write", "multiedit", "notebookedit", "apply_patch", "write_file", "replace",
    ]

    /// Tools that only read or search (lower case).
    static let readTools: Set<String> = [
        "read", "grep", "glob", "read_file", "search", "list_directory", "read_many_files", "search_file_content",
    ]

    /// A shell command pattern: the words must appear in order; a single word matches a command name by prefix.
    struct CommandPattern {
        let purpose: Purpose
        let words: [String]
    }

    /// Bash command patterns (sdd §13.2).
    static let commandPatterns: [CommandPattern] = [
        CommandPattern(purpose: .test, words: ["vitest"]),
        CommandPattern(purpose: .test, words: ["jest"]),
        CommandPattern(purpose: .test, words: ["pytest"]),
        CommandPattern(purpose: .test, words: ["go", "test"]),
        CommandPattern(purpose: .test, words: ["cargo", "test"]),
        CommandPattern(purpose: .test, words: ["xcodebuild", "test"]),
        CommandPattern(purpose: .review, words: ["gh", "pr", "diff"]),
        CommandPattern(purpose: .review, words: ["gh", "pr", "view"]),
        CommandPattern(purpose: .review, words: ["gh", "pr", "review"]),
        CommandPattern(purpose: .review, words: ["git", "diff"]),
        CommandPattern(purpose: .deploy, words: ["kubectl"]),
        CommandPattern(purpose: .deploy, words: ["helm"]),
        CommandPattern(purpose: .deploy, words: ["terraform", "apply"]),
        CommandPattern(purpose: .deploy, words: ["deploy"]),
    ]

    /// Git branch prefixes (sdd §13.2).
    static let branchPrefixes: [(prefix: String, purpose: Purpose)] = [
        ("fix/", .debug), ("test/", .test), ("docs/", .docs), ("refactor/", .refactor), ("feat/", .code),
    ]

    /// Extensions of written files that point at documentation.
    static let docExtensions: Set<String> = ["md", "mdx"]

    // MARK: Contributions

    /// Keyword contribution of a prompt or launch command: each matching class gets ``PurposeWeights/keyword`` once.
    public static func contribution(forPrompt text: String) -> [Purpose: Double] {
        let padded = TextNormalizer.padded(text)
        var hits: Set<Purpose> = []
        for rule in keywordRules where matches(rule.stems, rule.exactWords, in: padded) {
            hits.insert(rule.purpose)
        }
        for rule in keywordRules where !rule.stemsUnlessDeploy.isEmpty && !hits.contains(.deploy) {
            if matches(rule.stemsUnlessDeploy, [], in: padded) { hits.insert(rule.purpose) }
        }
        return Dictionary(uniqueKeysWithValues: hits.map { ($0, PurposeWeights.keyword) })
    }

    /// Contribution of a tool call.
    /// - Parameters:
    ///   - name: the tool name.
    ///   - input: the classifier-safe summary of the tool input.
    ///   - toolIndex: how many tool calls came before this one.
    ///   - wroteBefore: whether an earlier tool call wrote a file.
    public static func contribution(
        forTool name: String, input: ToolInputSummary, toolIndex: Int, wroteBefore: Bool
    ) -> [Purpose: Double] {
        var result: [Purpose: Double] = [:]
        let tool = name.lowercased()
        if writeTools.contains(tool) {
            result[.code, default: 0] += PurposeWeights.writeTool
            if let purpose = purpose(forWrittenExtension: input.fileExtension) {
                result[purpose, default: 0] += PurposeWeights.fileExtension
            }
        } else if readTools.contains(tool), toolIndex < PurposeWeights.readOnlyWindow, !wroteBefore {
            result[.research, default: 0] += PurposeWeights.readOnlyTool
        }
        if let prefix = input.commandPrefix {
            for purpose in commandPurposes(in: prefix) {
                result[purpose, default: 0] += PurposeWeights.commandPattern
            }
        }
        return result
    }

    /// Whether the tool writes or edits files.
    public static func isWriteTool(_ name: String) -> Bool {
        writeTools.contains(name.lowercased())
    }

    /// Contribution of a git branch name by its prefix.
    public static func contribution(forBranch branch: String) -> [Purpose: Double] {
        let lowered = branch.lowercased()
        guard let match = branchPrefixes.first(where: { lowered.hasPrefix($0.prefix) }) else { return [:] }
        return [match.purpose: PurposeWeights.branchPrefix]
    }

    // MARK: Matching

    private static func matches(_ stems: [String], _ exact: [String], in padded: String) -> Bool {
        stems.contains { padded.contains(" " + $0) } || exact.contains { padded.contains(" " + $0 + " ") }
    }

    private static func purpose(forWrittenExtension value: String?) -> Purpose? {
        guard let value else { return nil }
        let ext = TextNormalizer.fold(value).drop(while: { $0 == "." })
        if docExtensions.contains(String(ext)) { return .docs }
        // Best effort for compound suffixes such as `test.ts` or `spec.rb`; the summary carries no full path.
        if ext.contains("test") || ext.contains("spec") { return .test }
        return nil
    }

    /// The classes whose command pattern occurs in the first words of a shell command (each class once).
    private static func commandPurposes(in prefix: String) -> [Purpose] {
        let tokens = prefix.lowercased().split(whereSeparator: { $0.isWhitespace }).map(String.init)
        var found: [Purpose] = []
        for pattern in commandPatterns where !found.contains(pattern.purpose) && matches(pattern.words, in: tokens) {
            found.append(pattern.purpose)
        }
        return found
    }

    private static func matches(_ words: [String], in tokens: [String]) -> Bool {
        var index = 0
        for (position, word) in words.enumerated() {
            let found = tokens[index...].firstIndex { token in
                // The command name may carry a path (`./node_modules/.bin/jest`) or a suffix (`deploy.sh`).
                let name = position == 0 ? (token.split(separator: "/").last.map(String.init) ?? token) : token
                return words.count == 1 ? name.hasPrefix(word) : name == word
            }
            guard let found else { return false }
            index = found + 1
        }
        return true
    }
}
