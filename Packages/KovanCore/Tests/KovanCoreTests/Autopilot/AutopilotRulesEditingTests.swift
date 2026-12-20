import Foundation
import Testing

@testable import KovanCore

@Suite("Autopilot rules editing")
struct AutopilotRulesEditingTests {
    private static let root = "/work/dev/proj"
    typealias Editing = AutopilotRulesEditing

    // MARK: Command lines

    @Test(
        "listedText gives the evaluator's form: trimmed, blanks collapsed unless quoting",
        arguments: [
            ("  make test \t", "make test"), ("make  test", "make test"), ("", ""), (" \t ", ""),
            ("echo \"a  b\" ", "echo \"a  b\""), ("a\\ \\ b", "a\\ \\ b"), ("echo 'a\tb'  ", "echo 'a\tb'"),
            ("\u{A0}make", "\u{A0}make"), ("make\n", "make\n"), ("make\u{200B}", "make\u{200B}"),
            ("\tmake\ttest\t", "make test"),
        ])
    func listedText(_ input: String, _ expected: String) {
        #expect(Editing.listedText(input).unicodeScalars.elementsEqual(expected.unicodeScalars))
    }

    private static let longest = String(repeating: "a", count: 4096)

    static let commandCases: [(String, String?, Editing.CommandIssue?)] = [
        ("", nil, .empty), (" \t ", nil, .empty),
        (longest + "a", nil, .tooLong), (longest + "\n", nil, .tooLong),
        ("make\ntest", nil, .controlCharacter), ("make\r\ntest", nil, .controlCharacter),
        ("make\u{0}", nil, .controlCharacter), ("make\u{7F}", nil, .controlCharacter),
        ("make\u{1B}[0m", nil, .controlCharacter), ("make\u{85}test", nil, .controlCharacter),
        ("make\u{A0}test", nil, .invisibleCharacter), ("make\u{200B}test", nil, .invisibleCharacter),
        ("make\u{200D}test", nil, .invisibleCharacter), ("\u{FEFF}make", nil, .invisibleCharacter),
        ("make\u{2028}test", nil, .invisibleCharacter), ("make\u{2029}test", nil, .invisibleCharacter),
        ("make\u{3000}test", nil, .invisibleCharacter), ("make\u{E000}", nil, .invisibleCharacter),
        ("make test\u{A0}", nil, .invisibleCharacter),
        ("make test", "make test", .duplicate), (" make test ", "make test", .duplicate),
        ("make  test", "make test", .duplicate), ("make\ttest", "make test", .duplicate),
        ("make test", "make \t test", .duplicate),
        ("echo \"a b\"", "echo \"a b\"", .duplicate), ("echo 'a b'", "echo 'a  b'", nil),
        ("echo \"a  b\"", nil, .repeatedBlank), ("echo 'a\tb'", nil, .repeatedBlank),
        ("echo a\\  b", nil, .repeatedBlank), ("echo \"a b\"", nil, nil),
        ("echo $HOME", nil, .shellExpansion), ("echo \"$HOME\"", nil, .shellExpansion),
        ("echo `date`", nil, .shellExpansion), ("ls *.swift", nil, .shellExpansion),
        ("ls a?", nil, .shellExpansion), ("ls [a]", nil, .shellExpansion), ("echo {a,b}", nil, .shellExpansion),
        ("ls ~/x", nil, .shellExpansion), ("X=~/x run", nil, .shellExpansion),
        ("cd sub && make", nil, .shellExpansion), ("pushd sub", nil, .shellExpansion),
        ("bash -c 'cd sub; make'", nil, .shellExpansion), ("make test", "make test", .duplicate),
        ("bash scripts/gate.sh\u{2800}", nil, .invisibleCharacter),
        ("make test\u{FE0F}", nil, .invisibleCharacter), ("make\u{3164}test", nil, .invisibleCharacter),
        ("make\u{034F}test", nil, .invisibleCharacter), ("make\u{E0100}", nil, .invisibleCharacter),
        ("echo K", "echo \u{212A}", .duplicate), ("echo \u{212A}", "echo K", .duplicate),
        ("echo caf\u{00E9}", "echo cafe\u{0301}", .duplicate), ("echo ok;", "echo ok\u{037E}", .duplicate),
        ("echo ok\u{037E} x", "echo ok; x", .duplicate),
        ("echo \"a b\"", "echo \"a  b\"", nil), ("make test 2>&1", "make test", nil),
        ("make test", "make test 2>&1", nil), ("make test", "make Test", nil),
    ]

    @Test("commandIssue names the first problem of a line", arguments: commandCases)
    func commandIssue(_ text: String, _ listed: String?, _ expected: Editing.CommandIssue?) {
        let existing = listed.map { [ApprovedCommand(text: $0)] } ?? []
        #expect(Editing.commandIssue(text, existing: existing) == expected)
    }

    @Test("a line of exactly 4096 scalars passes, with surrounding blanks, tabs inside and Turkish letters")
    func acceptedLines() {
        #expect(Editing.commandIssue(Self.longest, existing: []) == nil)
        #expect(Editing.commandIssue(" \t" + Self.longest + "\t ", existing: []) == nil)
        #expect(Editing.commandIssue("make\ttest", existing: []) == nil)
        #expect(Editing.commandIssue("echo İstanbul ığş", existing: []) == nil)
        #expect(
            Editing.commandIssue("swift test 2>&1 | tail -5", existing: [ApprovedCommand(text: "swift test")]) == nil)
    }

    // MARK: Files of a command line

    private static func disk(
        digests: [String: String] = [:], files: [String] = [], directories: [String] = [],
        symlinks: [String: String] = [:]
    ) -> PolicyFileSystem {
        FakeDisk(
            symlinks: symlinks, digests: digests, directories: directories, files: files, existsByDefault: false
        ).fileSystem
    }

    private static let scriptDigests: [String: String] = [
        root + "/scripts/gate.sh": "sha256:gate", root + "/tools/check.py": "sha256:check",
        root + "/tools/rules.json": "sha256:rules", root + "/build/rules.mk": "sha256:mk",
    ]

    private static func found(_ command: String, _ fileSystem: PolicyFileSystem? = nil) -> Editing.CommandFiles? {
        Editing.files(
            ofCommand: command, sessionDirectory: root, fileSystem: fileSystem ?? disk(digests: scriptDigests))
    }

    @Test(
        "files(ofCommand:) finds the existing files a line points at",
        arguments: [
            ("scripts/gate.sh", ["scripts/gate.sh"]), ("./scripts//gate.sh", ["scripts/gate.sh"]),
            ("sh scripts/gate.sh", ["scripts/gate.sh"]),
            ("python3 tools/check.py --config=tools/rules.json", ["tools/check.py", "tools/rules.json"]),
            ("bash -c \"scripts/gate.sh --strict\"", ["scripts/gate.sh"]),
            ("sh 'scripts/gate.sh' && sh scripts/gate.sh", ["scripts/gate.sh"]),
            ("/work/dev/proj/scripts/gate.sh", ["scripts/gate.sh"]),
            ("make test 2>&1 | tail -5", []),
        ])
    func findsFiles(_ command: String, _ keys: [String]) throws {
        let result = try #require(Self.found(command))
        #expect(result.files.map(\.path) == keys)
        #expect(result.unusable.isEmpty)
        for file in result.files {
            #expect(file.digest == Self.scriptDigests[Self.root + "/" + file.path])
        }
    }

    @Test("a directory and a missing path need no digest and are left out")
    func directoriesAndMissing() throws {
        let fileSystem = Self.disk(digests: Self.scriptDigests, directories: [Self.root + "/src"])
        let result = try #require(Self.found("ls src nothing", fileSystem))
        #expect(result == Editing.CommandFiles(files: [], unusable: []))
    }

    @Test("an existing file that cannot be digested cannot be recorded")
    func undigestable() throws {
        let fileSystem = Self.disk(digests: Self.scriptDigests, files: [Self.root + "/big.bin"])
        let result = try #require(Self.found("sh scripts/gate.sh big.bin big.bin", fileSystem))
        #expect(result.files.map(\.path) == ["scripts/gate.sh"])
        #expect(result.unusable == ["big.bin"])
    }

    @Test("a link out of the project is unusable, a word lexically outside is not a project file")
    func linksOut() throws {
        let fileSystem = Self.disk(
            digests: Self.scriptDigests, files: ["/work/dev/other/x.sh"],
            symlinks: [Self.root + "/out": "/work/dev/other", Self.root + "/x.sh": "/work/dev/other/x.sh"])
        let result = try #require(Self.found("cat out x.sh /usr/bin/env ..", fileSystem))
        #expect(result.files.isEmpty)
        #expect(result.unusable.contains("out"))
        #expect(result.unusable.contains("x.sh"))
        #expect(!result.unusable.contains("/usr/bin/env"))
        #expect(!result.unusable.contains(".."))
    }

    @Test("an absolute word spelled through a link cannot be keyed relative to the root")
    func absoluteThroughLink() throws {
        let alias = "/work/alias/scripts/gate.sh"
        let fileSystem = Self.disk(
            digests: Self.scriptDigests.merging([alias: "sha256:gate"]) { first, _ in first },
            symlinks: ["/work/alias": Self.root])
        let result = try #require(Self.found(alias, fileSystem))
        #expect(result.files.isEmpty)
        #expect(result.unusable == [alias])
    }

    @Test("without a project there is nothing to find", arguments: ["/", "/Users/tester", "relative/dir", ""])
    func noProject(_ directory: String) {
        let fileSystem = Self.disk(digests: Self.scriptDigests)
        #expect(Editing.files(ofCommand: "scripts/gate.sh", sessionDirectory: directory, fileSystem: fileSystem) == nil)
        #expect(
            Editing.fileStates(
                of: ApprovedCommand(text: "scripts/gate.sh"), sessionDirectory: directory, fileSystem: fileSystem)
                == nil)
    }

    // MARK: File states

    @Test("fileStates reports every state in order")
    func states() throws {
        let fileSystem = Self.disk(
            digests: [Self.root + "/a.sh": "sha:a", Self.root + "/b.sh": "sha:b-new", Self.root + "/d.sh": "sha:d"],
            files: [Self.root + "/e.sh", Self.root + "/big.bin"])
        let command = ApprovedCommand(
            text: "sh a.sh b.sh c.sh d.sh e.sh big.bin",
            scriptDigests: ["a.sh": "sha:a", "b.sh": "sha:b", "c.sh": "sha:c", "e.sh": "sha:e", "/etc/x": "sha:x"])
        let statuses = try #require(
            Editing.fileStates(of: command, sessionDirectory: Self.root, fileSystem: fileSystem))
        #expect(
            statuses == [
                .init(path: "/etc/x", approved: "sha:x", state: .unusable),
                .init(path: "a.sh", approved: "sha:a", state: .unchanged),
                .init(path: "b.sh", approved: "sha:b", state: .changed(current: "sha:b-new")),
                .init(path: "c.sh", approved: "sha:c", state: .missing),
                .init(path: "e.sh", approved: "sha:e", state: .unusable),
                .init(path: "d.sh", approved: nil, state: .unrecorded(current: "sha:d")),
                .init(path: "big.bin", approved: nil, state: .unusable),
            ])
    }

    @Test("a recorded key that leads out of the project is unusable")
    func keyOutside() throws {
        let fileSystem = Self.disk(
            digests: ["/work/dev/other/x.sh": "sha:x"], symlinks: [Self.root + "/link": "/work/dev/other"])
        let command = ApprovedCommand(text: "true", scriptDigests: ["link/x.sh": "sha:x", "../x.sh": "sha:x"])
        let statuses = try #require(
            Editing.fileStates(of: command, sessionDirectory: Self.root, fileSystem: fileSystem))
        #expect(statuses.map(\.state) == [.unusable, .unusable])
    }

    // MARK: Round trip with the evaluator

    private static func verdict(_ command: ApprovedCommand, text: String, _ fileSystem: PolicyFileSystem)
        -> PolicyVerdict
    {
        AutopilotPolicy.evaluate(
            ToolCall(kind: .shell, commandText: text, workingDirectory: root), toolName: "Bash",
            sessionDirectory: root, rules: AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [command]),
            fileSystem: fileSystem)
    }

    @Test(
        "a line built from the editor's result is allowed, and every way to break it asks",
        arguments: [
            "scripts/gate.sh", "  sh scripts/gate.sh\t", "python3 tools/check.py --config=tools/rules.json",
            "bash -c \"scripts/gate.sh --strict\"", "make test 2>&1 | tail -5", "sh ./scripts//gate.sh 2>&1",
            "FOO=scripts/gate.sh run", "swift test", "make test", "npm run lint", "sh scripts/gate.sh --strict",
            "make test 2>&1", "make test > /dev/null 2>&1", "make test 2>/dev/null", "git status | head -20",
            "swift build -c release", "make -kfbuild/rules.mk", "tool --files=scripts/gate.sh,tools/check.py",
            "gcc @build/rules.mk main.c", "tool x#build/rules.mk",
        ])
    func roundTrip(_ typed: String) throws {
        let text = Editing.listedText(typed)
        #expect(Editing.commandIssue(typed, existing: []) == nil)
        let result = try #require(Self.found(text))
        try #require(result.unusable.isEmpty)
        let command = ApprovedCommand(
            text: text, scriptDigests: Dictionary(uniqueKeysWithValues: result.files.map { ($0.path, $0.digest) }))
        #expect(Self.verdict(command, text: text, Self.disk(digests: Self.scriptDigests)) == .allow(.listedCommand))
        #expect(
            Editing.fileStates(
                of: command, sessionDirectory: Self.root, fileSystem: Self.disk(digests: Self.scriptDigests))?
                .allSatisfy { $0.state == .unchanged } == true)

        for file in result.files {
            let path = Self.root + "/" + file.path
            var changed = Self.scriptDigests
            changed[path] = "sha256:other"
            var gone = Self.scriptDigests
            gone[path] = nil
            var unreadable = Self.scriptDigests
            unreadable[path] = nil
            let broken: [(String, PolicyFileSystem)] = [
                ("changed", Self.disk(digests: changed)), ("gone", Self.disk(digests: gone)),
                ("undigestable", Self.disk(digests: unreadable, files: [path])),
            ]
            for (what, fileSystem) in broken {
                #expect(!Self.verdict(command, text: text, fileSystem).permitsAutomaticApproval, "\(file.path) \(what)")
            }
        }

        // A file that appears under another name the line contains: with a digest, without one, as a link out.
        let known = Set(result.files.map { Self.root + "/" + $0.path })
        for word in AutopilotPolicy.fileCandidates(inCommand: text) where !word.hasPrefix("/") {
            let path = PolicyProject.normalise(Self.root + "/" + word)
            if known.contains(path) { continue }
            let appeared: [(String, PolicyFileSystem)] = [
                (
                    "digested",
                    Self.disk(digests: Self.scriptDigests.merging([path: "sha256:new"]) { first, _ in first })
                ),
                ("undigestable", Self.disk(digests: Self.scriptDigests, files: [path])),
                (
                    "link out",
                    Self.disk(
                        digests: Self.scriptDigests, files: ["/work/dev/other/t"],
                        symlinks: [path: "/work/dev/other/t"])
                ),
            ]
            for (what, fileSystem) in appeared {
                #expect(!Self.verdict(command, text: text, fileSystem).permitsAutomaticApproval, "\(word) \(what)")
            }
        }
    }

    // MARK: Protected paths

    static let protectedCases: [(String, [String], Result<String, Editing.ProtectedPathIssue>)] = [
        ("", [], .failure(.empty)),
        (" a", [], .failure(.surroundingWhitespace)), ("a ", [], .failure(.surroundingWhitespace)),
        ("\ta", [], .failure(.surroundingWhitespace)), ("a\u{A0}", [], .failure(.surroundingWhitespace)),
        ("~", [], .failure(.homeRelative)), ("~/x", [], .failure(.homeRelative)),
        ("/etc", [], .failure(.absolute)), ("/", [], .failure(.absolute)),
        ("a\u{200B}b", [], .failure(.invisibleCharacter)), ("a\nb", [], .failure(.invisibleCharacter)),
        ("a\u{2028}b", [], .failure(.invisibleCharacter)), ("a\u{0}b", [], .failure(.invisibleCharacter)),
        ("a\u{FEFF}b", [], .failure(.invisibleCharacter)),
        ("src/*", [], .failure(.pattern)), ("a?", [], .failure(.pattern)), ("[a]", [], .failure(.pattern)),
        ("{a,b}", [], .failure(.pattern)), ("a]", [], .failure(.pattern)),
        ("~/*", [], .failure(.homeRelative)), ("/a*", [], .failure(.absolute)),
        (" *", [], .failure(.surroundingWhitespace)), ("*\u{200B}", [], .failure(.invisibleCharacter)),
        ("\u{301}", [], .failure(.invisibleCharacter)), ("a/\u{301}/b", [], .failure(.invisibleCharacter)),
        ("config/secrets\u{2800}", [], .failure(.invisibleCharacter)), ("a\u{FE0F}", [], .failure(.invisibleCharacter)),
        ("../x", [], .failure(.outsideProject)), ("a/../../x", [], .failure(.outsideProject)),
        ("..", [], .failure(.outsideProject)),
        ("a/b", [], .success("a/b")), ("a/b/", [], .success("a/b")), ("./a//b/", [], .success("a/b")),
        ("a/../b", [], .success("b")), ("a/./b/../c", [], .success("a/c")),
        (".", [], .success(".")), ("./", [], .success(".")), ("a/..", [], .success(".")),
        (".github", [], .success(".github")), ("Düzen/İçerik", [], .success("Düzen/İçerik")),
        ("scripts", ["scripts"], .failure(.duplicate)), ("Scripts", ["scripts"], .failure(.duplicate)),
        ("./scripts/", ["scripts"], .failure(.duplicate)), ("scripts/x/..", ["scripts"], .failure(.duplicate)),
        ("scripts", ["./Scripts//"], .failure(.duplicate)),
        ("agents.md", ["AGENT\u{17F}.md"], .failure(.duplicate)),
        ("AGENT\u{17F}.md", ["agents.md"], .failure(.duplicate)),
        ("İstanbul", ["istanbul"], .failure(.duplicate)), ("ısmail", ["Ismail"], .failure(.duplicate)),
        (".", [""], .failure(.duplicate)), ("./", ["."], .failure(.duplicate)), ("", [""], .failure(.empty)),
        ("a/b", ["a"], .success("a/b")), ("a", ["a/b"], .success("a")),
    ]

    @Test("protectedPath normalises or names the problem", arguments: protectedCases)
    func protectedPath(_ text: String, _ existing: [String], _ expected: Result<String, Editing.ProtectedPathIssue>) {
        let actual = Editing.protectedPath(text, existing: existing)
        switch (actual, expected) {
        case (.success(let left), .success(let right)):
            #expect(left.unicodeScalars.elementsEqual(right.unicodeScalars), "\(text.debugDescription)")
        default:
            #expect(actual == expected, "\(text.debugDescription)")
        }
    }

    @Test(
        "protectsEverything is true only for entries without a real component",
        arguments: [
            ("", true), (".", true), ("./", true), ("/", true), ("./.", true), ("a", false), ("./a", false),
            ("..", true), ("x/..", true), ("../..", true), ("a/../b", false), (".hidden", false), ("a/.", false),
            ("\u{301}", true), ("./\u{301}/.", true), ("/work", false),
        ])
    func protectsEverything(_ entry: String, _ expected: Bool) {
        #expect(Editing.protectsEverything(entry) == expected)
    }

    @Test("the built-in lists are the evaluator's, sorted")
    func builtIns() {
        #expect(Editing.builtInProtectedDirectories == PolicyProject.protectedDirectories.sorted())
        #expect(Editing.builtInProtectedFileNames == PolicyProject.protectedFileNames.sorted())
        #expect(Editing.builtInProtectedDirectories.contains(".git"))
        #expect(Editing.builtInProtectedFileNames.contains("claude.md"))
        #expect(Editing.builtInProtectedDirectories == Editing.builtInProtectedDirectories.sorted())
    }
}
