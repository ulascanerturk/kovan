import Testing

@testable import KovanCore

@Suite("Purpose signals and weights")
struct PurposeSignalsTests {
    @Test("the weights are the numbers of sdd 13.2")
    func weights() {
        #expect(PurposeWeights.keyword == 3.0)
        #expect(PurposeWeights.writeTool == 1.0)
        #expect(PurposeWeights.commandPattern == 2.0)
        #expect(PurposeWeights.fileExtension == 1.5)
        #expect(PurposeWeights.readOnlyTool == 1.0)
        #expect(PurposeWeights.branchPrefix == 1.0)
        #expect(PurposeWeights.readOnlyWindow == 5)
    }

    /// Prompts in Turkish and English and the single class each must hit.
    static let prompts: [(text: String, purpose: Purpose)] = [
        ("write tests for the parser", .test),
        ("parser için test yaz", .test),
        ("review this PR", .review),
        ("bu değişikliği İNCELE", .review),
        ("the app crashes on launch", .debug),
        ("uygulama açılışta çöküyor", .debug),
        ("there is a stack trace in the log", .debug),
        ("bu hatayı düzelt", .debug),
        ("rename this module", .refactor),
        ("bu fonksiyonu başka dosyaya taşı", .refactor),
        ("yeniden adlandır", .refactor),
        ("deploy to staging", .deploy),
        ("staging'e çıkar", .deploy),
        ("start the rollout", .deploy),
        ("update the README", .docs),
        ("runbook'u güncelle", .docs),
        ("DOKÜMAN yaz", .docs),
        ("how does the scheduler work", .research),
        ("nasıl çalışıyor bu modül", .research),
        ("araştır: neden yavaş", .research),
    ]

    @Test("a prompt hits exactly its class with the keyword weight", arguments: prompts)
    func promptKeywords(_ item: (text: String, purpose: Purpose)) {
        let result = PurposeSignals.contribution(forPrompt: item.text)
        #expect(result[item.purpose] == 3.0, "\(item.text)")
        #expect(result.count == 1, "\(item.text)")
    }

    @Test("words match by stem at a word start, not inside a word")
    func wordBoundaries() {
        #expect(PurposeSignals.contribution(forPrompt: "the latest build").isEmpty)
        #expect(PurposeSignals.contribution(forPrompt: "improve the pricing page").isEmpty)
        #expect(PurposeSignals.contribution(forPrompt: "testing the cache")[.test] == 3.0)
        #expect(PurposeSignals.contribution(forPrompt: "hatırla").isEmpty)
    }

    @Test("an ambiguous çıkar is a refactor unless a deploy keyword is present")
    func cikarAmbiguity() {
        #expect(PurposeSignals.contribution(forPrompt: "bunu ayrı fonksiyona çıkar") == [.refactor: 3.0])
        #expect(PurposeSignals.contribution(forPrompt: "staging'e çıkar") == [.deploy: 3.0])
    }

    /// Shell command prefixes and the class they point at.
    static let commands: [(prefix: String, purpose: Purpose?)] = [
        ("pytest -q", .test), ("npx vitest run", .test), ("./node_modules/.bin/jest --ci", .test),
        ("go test ./...", .test), ("cargo test --all", .test), ("xcodebuild -scheme Kovan test", .test),
        ("gh pr diff 12", .review), ("gh pr view 12", .review), ("git diff HEAD~1", .review),
        ("kubectl apply -f x.yaml", .deploy), ("helm upgrade app", .deploy), ("terraform apply", .deploy),
        ("npm run deploy", .deploy), ("./deploy.sh", .deploy),
        ("ls -la", nil), ("git status", nil), ("go build ./...", nil), ("terraform plan", nil), ("google-chrome", nil),
    ]

    @Test("bash command patterns weigh 2.0 for their class", arguments: commands)
    func commandPatterns(_ item: (prefix: String, purpose: Purpose?)) {
        let result = PurposeSignals.contribution(
            forTool: "Bash", input: ToolInputSummary(commandPrefix: item.prefix), toolIndex: 0, wroteBefore: false)
        if let purpose = item.purpose {
            #expect(result == [purpose: 2.0], "\(item.prefix)")
        } else {
            #expect(result.isEmpty, "\(item.prefix)")
        }
    }

    @Test(
        "write tools add to code; documentation and test files add 1.5 more",
        arguments: [
            ("Edit", "swift", [Purpose.code: 1.0]),
            ("write_file", "md", [Purpose.code: 1.0, .docs: 1.5]),
            ("Write", ".mdx", [Purpose.code: 1.0, .docs: 1.5]),
            ("apply_patch", "test.ts", [Purpose.code: 1.0, .test: 1.5]),
            ("replace", "spec.rb", [Purpose.code: 1.0, .test: 1.5]),
        ])
    func writeTools(_ item: (String, String, [Purpose: Double])) {
        let result = PurposeSignals.contribution(
            forTool: item.0, input: ToolInputSummary(fileExtension: item.1), toolIndex: 0, wroteBefore: false)
        #expect(result == item.2)
    }

    @Test("read-only tools count for research only among the first five calls and before any write")
    func readOnlyWindow() {
        func research(index: Int, wrote: Bool) -> Double? {
            PurposeSignals.contribution(
                forTool: "Read", input: ToolInputSummary(), toolIndex: index, wroteBefore: wrote)[.research]
        }
        #expect(research(index: 0, wrote: false) == 1.0)
        #expect(research(index: 4, wrote: false) == 1.0)
        #expect(research(index: 5, wrote: false) == nil)
        #expect(research(index: 1, wrote: true) == nil)
        for tool in ["Grep", "Glob", "read_file", "search"] {
            let result = PurposeSignals.contribution(
                forTool: tool, input: ToolInputSummary(), toolIndex: 0, wroteBefore: false)
            #expect(result == [.research: 1.0])
        }
    }

    static let branches: [(branch: String, purpose: Purpose?)] = [
        ("fix/login-crash", .debug), ("test/parser", .test), ("docs/readme", .docs),
        ("refactor/store", .refactor), ("feat/search", .code), ("FIX/upper", .debug), ("main", nil), ("hotfix/x", nil),
    ]

    @Test("branch prefixes weigh 1.0", arguments: branches)
    func branchPrefix(_ item: (branch: String, purpose: Purpose?)) {
        let result = PurposeSignals.contribution(forBranch: item.branch)
        #expect(result == (item.purpose.map { [$0: 1.0] } ?? [:]))
    }
}
