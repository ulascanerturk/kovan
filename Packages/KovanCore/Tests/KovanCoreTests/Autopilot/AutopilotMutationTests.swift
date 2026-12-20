import Foundation
import Testing

@testable import KovanCore

/// Generated attacks on requests that are allowed as they stand: none of the mutations may be approved.
@Suite("Autopilot policy: mutations of allowed requests")
struct AutopilotMutationTests {
    private static let session = "/work/dev/proj"

    /// Text that must break a listed command wherever it is put.
    static let shellPayloads: [String] = [
        ";", "; id", "&& id", "|| id", "| id", "|", "&", "& id", "`id`", "$(id)", "${HOME}", "$HOME", "\nid", "\r\nid",
        "\n", "\r", "> x", ">> x", "< x", "<<EOF", "(id)", "{ id; }", "FOO=1", "\\", "\u{00A0}", "\u{200B}", "\u{200C}",
        "\u{200D}", "\u{FEFF}", "\u{2028}", "\u{2029}", "\u{000B}", "\u{000C}", "\u{0000}", "\u{001B}", "\u{007F}",
        "\u{3000}", "*", "?", "[a]", "!", "#", "~", "2>&1 2>&1", "2>/dev/null", "&>x", "1>&2", ">&2", "'x'", "\"x\"",
        "--flag", "sh -c id", "env", "xargs", "sudo", "\\", "\\ ", "\\\t",
    ]

    static let baselines: [(String, [ApprovedCommand])] = [
        ("swift test", [ApprovedCommand(text: "swift test")]),
        ("swift test 2>&1 | tail -5", [ApprovedCommand(text: "swift test 2>&1 | tail -5")]),
    ]

    static func shellMutations(of base: String) -> [String] {
        var result: [String] = []
        let words = base.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        for payload in shellPayloads {
            result.append(payload + " " + base)  // at the start
            result.append(payload + base)
            result.append(base + " " + payload)  // at the end
            result.append(base + payload)
            for split in 1..<words.count {  // in the middle, between words
                let head = words[..<split].joined(separator: " ")
                let tail = words[split...].joined(separator: " ")
                result.append(head + " " + payload + " " + tail)
                result.append(head + payload + " " + tail)
            }
        }
        // The one tolerated suffix may not be doubled or moved.
        result.append(base + " 2>&1 2>&1")
        result.append("2>&1 " + base)
        return result.filter { PolicyCommandText.normalised($0) != PolicyCommandText.normalised(base) }
    }

    private func verdict(
        _ call: ToolCall, rules: AutopilotGroupRules, disk: FakeDisk = FakeDisk(existsByDefault: false)
    )
        -> PolicyVerdict
    {
        AutopilotPolicy.evaluate(
            call, toolName: "Bash", sessionDirectory: Self.session, rules: rules, fileSystem: disk.fileSystem)
    }

    @Test("the payload list is long enough")
    func payloadCount() {
        #expect(Self.shellPayloads.count >= 40)
    }

    @Test("baselines are allowed as they stand")
    func baselinesAllowed() {
        for (base, commands) in Self.baselines {
            let rules = AutopilotGroupRules(ruleSet: .safeDevelopment, commands: commands)
            #expect(verdict(ToolCall(kind: .shell, commandText: base), rules: rules) == .allow(.listedCommand))
        }
        let rules = AutopilotGroupRules(ruleSet: .safeDevelopment)
        #expect(
            verdict(ToolCall(kind: .read, paths: ["src/a.swift"]), rules: rules, disk: FakeDisk())
                == .allow(.readInProject))
        #expect(
            verdict(ToolCall(kind: .edit, paths: ["src/a.swift"]), rules: rules, disk: FakeDisk())
                == .allow(.editInProject))
    }

    @Test("no mutation of a listed command is approved")
    func shellMutationsAreNotApproved() {
        var checked = 0
        var approved: [String] = []
        for (base, commands) in Self.baselines {
            let rules = AutopilotGroupRules(ruleSet: .safeDevelopment, commands: commands)
            for text in Self.shellMutations(of: base) {
                checked += 1
                for multiline in [false, true]
                where verdict(ToolCall(kind: .shell, commandText: text, isMultiline: multiline), rules: rules)
                    .permitsAutomaticApproval
                {
                    approved.append(text.debugDescription)
                }
            }
        }
        #expect(approved.isEmpty, "approved mutations: \(approved)")
        #expect(checked >= 40)
        print("autopilot mutations: \(checked) shell mutations checked")
    }

    /// Paths that leave the project or reach a protected one.
    static let pathMutations: [(path: String, protectedOnly: Bool)] = [
        ("../a", false), ("../../a", false), ("src/../../a", false), ("/etc/passwd", false), ("~/a", false),
        ("~", false), ("", false), ("a\u{0000}b", false), ("a\nb", false), ("a\tb", false),
        ("/work/dev/proj-evil/a", false),
        ("/work/dev", false), ("/", false), ("link/../x", false), ("outside-link/a", false), ("notes.md", true),
        (".env", false), (".env.local", false), (".ENV.production", false), ("sub/.env", false),
        (".git/config", true), (".git", true), (".GIT/config", true), ("CLAUDE.md", true), ("AGENTS.md", true),
        ("GEMINI.md", true), (".mcp.json", true), (".github/workflows/ci.yml", true), (".claude/settings.json", true),
        (".codex/config.toml", true), (".agents/x", true), (".kovan/x", true), (".gemini/x", true),
        ("sub/.git/hooks/x", true),
        // Folded spellings, scalars that glue to a separator, whitespace and invisible scalars, the grown list.
        ("AGENT\u{17F}.md", true), (".agent\u{17F}/x", true), (".mcp.j\u{17F}on", true),
        ("\u{FF0E}\u{FF47}\u{FF49}\u{FF54}/x", true),
        (".\u{212A}ovan/x", true), (".G\u{130}T/x", true), (".g\u{131}t/x", true), (".gi\u{301}t/x", true),
        (".git/\u{301}x/y", true), (".github/\u{301}workflows/ci.yml", true), (".claude/\u{FE0F}settings.json", true),
        (".git/\u{200D}x", true), ("link2/\u{301}x", true), (" /etc/passwd", false), ("\u{A0}/etc/passwd", false),
        ("\u{FEFF}/Users/u/.zshrc", false), (" .env", false), (".env ", false), ("src/a.swift ", false),
        ("\u{200B}src/a.swift", false), ("a\u{2028}b", false),
        ("/work/dev/proj/../\u{301}a/../../\u{301}a/../.ssh/authorized_keys", false),
        ("CLAUDE.local.md", true), (".envrc", false), (".gitmodules", true), (".npmrc", false), (".netrc", false),
        (".husky/pre-commit", true), (".githooks/pre-commit", true), (".vscode/tasks.json", true),
        (".cursor/rules/x", true), (".env-local", false), ("prod.env", false), ("certs/a.pem", false),
        ("deploy/a.key", false), (".git/config", false),
    ]

    private var disk: FakeDisk {
        FakeDisk(
            symlinks: [
                "/work/dev/proj/link": "/work/dev/other/deep", "/work/dev/proj/outside-link": "/work/dev/other",
                "/work/dev/proj/notes.md": "/work/dev/proj/.git/config", "/work/dev/proj/link2": "/work/dev/proj/.git",
            ], directories: ["/work/dev/proj/src", "/work/dev/proj"])
    }

    @Test("no mutated path is approved for an edit")
    func editMutations() {
        let rules = AutopilotGroupRules(ruleSet: .safeDevelopment)
        var approved: [String] = []
        for mutation in Self.pathMutations {
            for paths in [[mutation.path], ["src/a.swift", mutation.path], [mutation.path, "src/a.swift"]] {
                let call = ToolCall(kind: .edit, paths: paths)
                if verdict(call, rules: rules, disk: disk).permitsAutomaticApproval { approved.append(mutation.path) }
            }
        }
        #expect(approved.isEmpty, "approved edit paths: \(approved)")
    }

    @Test("no mutated path is approved for a read, except protected ones that are not .env")
    func readMutations() {
        let rules = AutopilotGroupRules(ruleSet: .read)
        var approved: [String] = []
        for mutation in Self.pathMutations where !mutation.protectedOnly {
            for paths in [[mutation.path], ["src/a.swift", mutation.path], [mutation.path, "src/a.swift"]] {
                let call = ToolCall(kind: .read, paths: paths)
                if verdict(call, rules: rules, disk: disk).permitsAutomaticApproval { approved.append(mutation.path) }
            }
        }
        #expect(approved.isEmpty, "approved read paths: \(approved)")
    }

    @Test("a read of a directory, of a missing path, or with unrecognised input is never approved")
    func directoriesAndOptions() {
        let rules = AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [ApprovedCommand(text: "swift test")])
        for path in ["src", ".", "/work/dev/proj", "/work/dev/proj/", "src/../src"] {
            #expect(!verdict(ToolCall(kind: .read, paths: [path]), rules: rules, disk: disk).permitsAutomaticApproval)
        }
        let gone = FakeDisk(missing: ["/work/dev/proj/gone.swift"])
        #expect(
            !verdict(ToolCall(kind: .read, paths: ["gone.swift"]), rules: rules, disk: gone).permitsAutomaticApproval)
        for kind in [ToolKind.read, .edit, .shell] {
            let call = ToolCall(
                kind: kind, commandText: kind == .shell ? "swift test" : nil,
                paths: kind == .shell ? [] : ["src/a.swift"], hasUnrecognizedInput: true)
            #expect(!verdict(call, rules: rules).permitsAutomaticApproval, "\(kind)")
        }
    }

    @Test("a relative path from a working directory outside the project is never approved")
    func workingDirectoryMutations() {
        let rules = AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [ApprovedCommand(text: "swift test")])
        for directory in ["/work/dev/other", "/work/dev/proj-evil", "/", "/tmp", "~", "", "/work/dev/proj/../other"] {
            for kind in [ToolKind.read, .edit] {
                let call = ToolCall(kind: kind, paths: ["src/a.swift"], workingDirectory: directory)
                #expect(!verdict(call, rules: rules).permitsAutomaticApproval, "\(kind) from \(directory)")
            }
            let shell = ToolCall(kind: .shell, commandText: "swift test", workingDirectory: directory)
            #expect(!verdict(shell, rules: rules).permitsAutomaticApproval, "shell from \(directory)")
        }
    }

    @Test("other tool kinds and a missing call are never approved in any rule set")
    func otherKinds() {
        for ruleSet in AutopilotRuleSet.allCases {
            let rules = AutopilotGroupRules(ruleSet: ruleSet, commands: [ApprovedCommand(text: "swift test")])
            for kind in [ToolKind.network, .mcp, .other] {
                let call = ToolCall(kind: kind, commandText: "swift test", paths: ["src/a.swift"])
                #expect(!verdict(call, rules: rules).permitsAutomaticApproval, "\(kind) under \(ruleSet)")
            }
            let missing = AutopilotPolicy.evaluate(
                nil, toolName: "Bash", sessionDirectory: Self.session, rules: rules, fileSystem: FakeDisk().fileSystem)
            #expect(!missing.permitsAutomaticApproval)
        }
    }

    @Test("a listed line that names an existing file in any spelling is never approved without its digest")
    func undigestedFileSpellings() {
        let spellings = [
            "scripts/gate.sh", "sh scripts/gate.sh", "scripts/gate.sh|tee x", "scripts/gate.sh;echo",
            "scripts/gate.sh>x",
            "(scripts/gate.sh)", "sh -c \"scripts/gate.sh\"", "sh -c 'scripts/gate.sh'", "sh scripts/\"gate\".sh",
            "sh scripts/'gate'.sh", "sh ./scripts/gate.sh", "sh scripts//gate.sh", "echo `scripts/gate.sh`",
            "echo $(scripts/gate.sh)", "X=scripts/gate.sh run", "run --file=scripts/gate.sh", "run -fscripts/gate.sh",
            "run <scripts/gate.sh", "a&&scripts/gate.sh", "a||scripts/gate.sh", "a&scripts/gate.sh",
            "sh \"scripts/gate.sh\"", "sh scripts/gate.sh\t", "\tsh\tscripts/gate.sh",
        ]
        let disk = FakeDisk(digests: ["/work/dev/proj/scripts/gate.sh": "sha256:x"])
        for text in spellings {
            let rules = AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [ApprovedCommand(text: text)])
            let call = ToolCall(kind: .shell, commandText: text, workingDirectory: Self.session)
            #expect(!verdict(call, rules: rules, disk: disk).permitsAutomaticApproval, "\(text)")
        }
    }
}
