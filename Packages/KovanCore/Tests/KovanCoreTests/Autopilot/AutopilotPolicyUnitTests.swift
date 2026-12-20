import Foundation
import Testing

@testable import KovanCore

@Suite("Autopilot policy: helpers, purity and coding")
struct AutopilotPolicyUnitTests {
    // MARK: Normalisation

    @Test(
        "normalisation trims ASCII space and tab, and collapses runs only without a quote",
        arguments: [
            ("swift test", "swift test"), ("  swift test  ", "swift test"), ("\tswift\t\ttest ", "swift test"),
            ("swift   \t  test", "swift test"), (" echo 'a  b' ", "echo 'a  b'"),
            ("echo \"a  b\"  c", "echo \"a  b\"  c"),
            ("a `b  c`", "a `b  c`"), ("a\u{00A0}b", "a\u{00A0}b"), (" a\u{200B} b ", "a\u{200B} b"), ("a\nb", "a\nb"),
            ("\n a", "\n a"), ("   ", ""), ("", ""), ("ünï  çödé", "ünï çödé"), ("rm My\\  x", "rm My\\  x"),
        ])
    func normalisation(input: String, expected: String) {
        #expect(String(String.UnicodeScalarView(PolicyCommandText.normalised(input))) == expected)
    }

    @Test(
        "matching rule for the trailing 2>&1",
        arguments: [
            ("swift test", "swift test", true), ("swift test 2>&1", "swift test", true),
            ("swift test  2>&1", "swift test", true), ("swift test 2>&1 2>&1", "swift test", false),
            ("2>&1 swift test", "swift test", false), ("swift 2>&1 test", "swift test", false),
            ("swift test 1>&2", "swift test", false), ("swift test2>&1", "swift test", false),
            ("swift test 2>&1 | tail -5", "swift test 2>&1 | tail -5", true),
            ("swift test 2>&1 | tail -5 2>&1", "swift test 2>&1 | tail -5", true),
            ("swift test 2>&1 | tail -5 2>&1 2>&1", "swift test 2>&1 | tail -5", false),
            ("swift test 2>&1", "swift test 2>&1", true), ("swift test 2>&1 2>&1", "swift test 2>&1", true),
            ("swift test", "swift test 2>&1", false), ("swift test 2>&1 2>&1 2>&1", "swift test 2>&1", false),
            ("2>&1", "", false), ("", "", false), ("   ", "  ", false), ("Swift test", "swift test", false),
            ("cafe\u{0301}", "caf\u{00E9}", false),
        ])
    func matching(command: String, listed: String, expected: Bool) {
        #expect(PolicyCommandText.matches(command: command, listed: listed) == expected)
    }

    @Test(
        "what counts as compound",
        arguments: [
            ("a;b", true), ("a&&b", true), ("a||b", true), ("a|b", true), ("a&", true), ("a`b`", true), ("a$(b)", true),
            ("a${b}", true), ("a>b", true), ("a<b", true), ("(a)", true), ("{a}", true), ("a\\", true), ("a*", true),
            ("a?", true), ("a[1]", true), ("a!", true), ("a#b", true), ("a~", true), ("A=1 b", true), ("  A=1 b", true),
            ("a\nb", true), ("a\rb", true), ("a\tb", true), ("a\u{0000}", true), ("a\u{0001}", true),
            ("a\u{00A0}b", true), ("a\u{200B}b", true), ("a\u{FEFF}", true), ("a\u{2028}", true), ("a\u{0085}", true),
            ("a b", false), ("/usr/bin/a b", false), ("a --x=1", false), ("a B=1", false), ("a 'b' \"c\"", false),
            ("a-b_c.d/e", false), ("ünï çödé", false),
        ])
    func compound(text: String, expected: Bool) {
        #expect(PolicyCommandText.looksCompound(text) == expected)
    }

    // MARK: Containment

    @Test(
        "containment needs the separator",
        arguments: [
            ("/proj", "/proj", true), ("/proj", "/proj/a", true), ("/proj", "/proj-evil", false),
            ("/proj", "/proj-evil/a", false), ("/proj", "/pro", false), ("/proj", "/", false), ("/", "/a", true),
            ("/a/b", "/a/b/c/d", true), ("/a/b", "/a", false),
        ])
    func containment(root: String, path: String, expected: Bool) {
        #expect(PolicyProject.contains(root, path) == expected)
    }

    @Test(
        "lexical normalisation",
        arguments: [
            ("/a/b/../c", "/a/c"), ("/a/./b//c/", "/a/b/c"), ("/../..", "/"), ("/a/../../b", "/b"), ("/", "/"),
            ("//a", "/a"),
        ])
    func lexical(path: String, expected: String) {
        #expect(PolicyProject.normalise(path) == expected)
    }

    @Test("with parents kept, only . and empty components go")
    func lexicalKeepingParents() {
        #expect(PolicyProject.normalise("/a/./b/../c//d", keepingParent: true) == "/a/b/../c/d")
    }

    @Test(
        "names that hold or may hold a secret",
        arguments: [
            (".env", true), (".ENV", true), (".env.local", true), (".Env.Production", true), (".envrc", true),
            (".environment", true), (".env-local", true), (".env_production", true), ("prod.env", true),
            (".npmrc", true), (".netrc", true), ("server.pem", true), ("id.KEY", true), (".\u{FF45}nv", true),
            ("env", false), ("my.envelope", false), ("keyboard.swift", false), ("npmrc", false), ("", false),
        ])
    func secretNames(name: String, expected: Bool) {
        #expect(PolicyProject.isSecretName(name) == expected)
    }

    @Test("config directly inside .git is a secret path, config elsewhere is not")
    func gitConfig() {
        #expect(PolicyProject.hasSecretComponent([".git", "config"]))
        #expect(PolicyProject.hasSecretComponent(["a", ".GIT", "Config"]))
        #expect(!PolicyProject.hasSecretComponent([".git", "HEAD"]))
        #expect(!PolicyProject.hasSecretComponent(["config", ".git"]))
        #expect(!PolicyProject.hasSecretComponent(["config"]))
    }

    @Test(
        "folding for protected names",
        arguments: [
            ("AGENT\u{17F}.md", "agents.md"), (".agent\u{17F}", ".agents"), ("fa\u{FB06}lane", "fastlane"),
            ("con\u{FB01}g", "config"), ("\u{212A}ovan", "kovan"), ("\u{FF0E}\u{FF47}\u{FF49}\u{FF54}", ".git"),
            (".G\u{130}T", ".git"), (".g\u{131}t", ".git"), (".gi\u{301}t", ".git"), (".g\u{200D}it", ".git"),
            (".GIT", ".git"), ("plain", "plain"), ("\u{FB00}", "ff"), ("\u{FB02}", "fl"), ("\u{1E9E}", "ss"),
            ("a\u{1E9E}ets", "assets"), ("\u{DF}", "ss"),
        ])
    func folding(input: String, expected: String) {
        #expect(PolicyText.fold(input) == expected)
    }

    @Test(
        "usable paths",
        arguments: [
            ("src/a", true), ("my docs/a b", true), ("/etc/hosts", true), ("src/\u{301}x", true), ("", false),
            (" a", false), ("a ", false), ("\u{A0}a", false), ("a\u{A0}", false), ("~/a", false), ("a\u{0}", false),
            ("a\nb", false), ("a\u{200B}b", false), ("\u{FEFF}a", false), ("a\u{FE0F}", false), ("a\u{2028}b", false),
            ("a\u{202E}b", false), ("a\u{AD}b", false),
        ])
    func usablePaths(path: String, expected: Bool) {
        #expect(PolicyText.isUsablePath(path) == expected)
    }

    @Test("a separator followed by a combining mark still separates")
    func scalarComponents() {
        #expect(PolicyText.components("/a/\u{301}b/c") == ["a", "\u{301}b", "c"])
        #expect(PolicyProject.contains("/proj", "/proj/\u{301}x"))
        #expect(!PolicyProject.contains("/proj", "/proj\u{301}/x"))
        #expect(PolicyProject.normalise("/a/./\u{301}b/../c") == "/a/c")
        #expect(PolicyText.hasComponentPrefix("/a/b/\u{301}c", "/a/b"))
    }

    @Test("a command with a backslash is never collapsed, and a trailing backslash gets no 2>&1 tolerance")
    func backslashes() {
        #expect(!PolicyCommandText.matches(command: "rm -r My\\  Build", listed: "rm -r My\\ Build"))
        #expect(PolicyCommandText.matches(command: "rm -r My\\ Build", listed: "rm -r My\\ Build"))
        #expect(!PolicyCommandText.matches(command: "cat a\\ 2>&1", listed: "cat a\\"))
        #expect(!PolicyCommandText.matches(command: "echo \"x 2>&1", listed: "echo \"x"))
        #expect(PolicyCommandText.matches(command: "echo 'a 2>&1' b 2>&1", listed: "echo 'a 2>&1' b"))
    }

    @Test("resolution gives the lexical, canonical and kept-parent forms")
    func resolutionForms() throws {
        let disk = FakeDisk(symlinks: ["/work/dev/proj/link": "/work/dev/other/deep"])
        let project = PolicyProject(sessionDirectory: "/work/dev/proj", fileSystem: disk.fileSystem)
        let resolved = try #require(project.resolve("link/../x", base: nil))
        #expect(resolved.lexical == "/work/dev/proj/x")
        #expect(resolved.forms.contains("/work/dev/other/x"))
        #expect(!resolved.isInside)
        let plain = try #require(project.resolve("src/a.swift", base: "/work/dev/proj"))
        #expect(plain.forms == ["/work/dev/proj/src/a.swift"])
        #expect(plain.isInside)
        #expect(project.resolve("", base: nil) == nil)
        #expect(project.resolve("~/x", base: nil) == nil)
        #expect(project.resolve("a\u{0000}", base: nil) == nil)
        #expect(project.resolve("a", base: "~") == nil)
        #expect(project.resolve(" a", base: nil) == nil)
        #expect(PolicyProject(sessionDirectory: "/", fileSystem: disk.fileSystem).root == nil)
        #expect(PolicyProject(sessionDirectory: "/Users/tester", fileSystem: disk.fileSystem).root == nil)
        #expect(PolicyProject(sessionDirectory: "/Users", fileSystem: disk.fileSystem).root == nil)
        #expect(
            PolicyProject(sessionDirectory: "/Users/tester/p", fileSystem: disk.fileSystem).root == "/Users/tester/p")
    }

    // MARK: Purity

    private func evaluate(_ call: ToolCall?, rules: AutopilotGroupRules, disk: FakeDisk) -> PolicyVerdict {
        AutopilotPolicy.evaluate(
            call, toolName: "Bash", sessionDirectory: "/work/dev/proj", rules: rules, fileSystem: disk.fileSystem)
    }

    @Test("same input, same output, same calls to the file system")
    func purity() {
        let rules = AutopilotGroupRules(
            ruleSet: .safeDevelopment,
            commands: [ApprovedCommand(text: "scripts/gate.sh", scriptDigests: ["scripts/gate.sh": "d"])],
            extraProtectedPaths: ["secrets"])
        let calls: [ToolCall?] = [
            ToolCall(kind: .read, paths: ["a"]), ToolCall(kind: .edit, paths: ["a", ".git/x"]),
            ToolCall(kind: .shell, commandText: "scripts/gate.sh"), ToolCall(kind: .shell, commandText: "id; id"), nil,
            ToolCall(kind: .shell, commandText: "scripts/gate.sh", hasUnrecognizedInput: true),
        ]
        for call in calls {
            let first = FakeDisk(digests: ["/work/dev/proj/scripts/gate.sh": "d"])
            let second = FakeDisk(digests: ["/work/dev/proj/scripts/gate.sh": "d"])
            #expect(evaluate(call, rules: rules, disk: first) == evaluate(call, rules: rules, disk: second))
            let before = first.callCounts
            _ = evaluate(call, rules: rules, disk: first)
            let after = first.callCounts
            #expect(after.canonical - before.canonical == before.canonical)
            #expect(after.digest - before.digest == before.digest)
        }
    }

    @Test("the file system is only asked when the verdict needs it")
    func fileSystemUse() {
        let disk = FakeDisk(digests: ["/work/dev/proj/scripts/gate.sh": "d"])
        let script = ApprovedCommand(text: "scripts/gate.sh", scriptDigests: ["scripts/gate.sh": "d"])
        let rules = AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [script])
        _ = evaluate(ToolCall(kind: .network), rules: rules, disk: disk)
        _ = evaluate(nil, rules: rules, disk: disk)
        _ = evaluate(ToolCall(kind: .shell, commandText: "id"), rules: rules, disk: disk)
        _ = evaluate(ToolCall(kind: .read, paths: ["a"]), rules: AutopilotGroupRules.default, disk: disk)
        #expect(disk.callCounts.canonical == 0)
        #expect(disk.callCounts.digest == 0)
        _ = evaluate(ToolCall(kind: .read, paths: ["a"]), rules: rules, disk: disk)
        #expect(disk.callCounts.digest == 0)
        #expect(disk.callCounts.canonical > 0)
        _ = evaluate(ToolCall(kind: .shell, commandText: "scripts/gate.sh"), rules: rules, disk: disk)
        #expect(disk.callCounts.digest == 1)
    }

    @Test("the evaluator ignores the tool name")
    func toolNameIgnored() {
        let rules = AutopilotGroupRules(ruleSet: .safeDevelopment)
        let call = ToolCall(kind: .network)
        for name in ["", "Read", "AutopilotApproved", "allow.read-in-project"] {
            let verdict = AutopilotPolicy.evaluate(
                call, toolName: name, sessionDirectory: "/work/dev/proj", rules: rules,
                fileSystem: FakeDisk().fileSystem)
            #expect(verdict == .ask(.networkTool))
        }
    }

    @Test("the unrestricted verdict reports a shadow and never approves by itself")
    func unrestrictedShape() {
        let rules = AutopilotGroupRules(ruleSet: .unrestricted)
        let verdict = evaluate(ToolCall(kind: .read, paths: ["a"]), rules: rules, disk: FakeDisk())
        #expect(verdict == .unrestricted(shadow: .allow(.readInProject)))
        #expect(verdict.rule == .freeModelDecides)
        #expect(!verdict.permitsAutomaticApproval)
        #expect(PolicyShadow.ask(.noTarget).verdict == .ask(.noTarget))
        #expect(PolicyShadow.allow(.readInProject).isAllow)
        #expect(AutopilotPolicy.version == 2)
    }

    // MARK: Coding

    @Test("group rules round-trip through JSON")
    func roundTrip() throws {
        let rules = AutopilotGroupRules(
            ruleSet: .safeDevelopment,
            commands: [
                ApprovedCommand(text: "swift test"),
                ApprovedCommand(text: "sh scripts/gate.sh", scriptDigests: ["scripts/gate.sh": "sha256:abc"]),
            ],
            extraProtectedPaths: ["release", "deploy/key"])
        let data = try JSONEncoder().encode(rules)
        #expect(try JSONDecoder().decode(AutopilotGroupRules.self, from: data) == rules)
    }

    @Test(
        "missing keys take their defaults",
        arguments: [
            ("{}", AutopilotGroupRules()),
            (#"{"ruleSet":"read"}"#, AutopilotGroupRules(ruleSet: .read)),
            (#"{"commands":[{"text":"x"}]}"#, AutopilotGroupRules(commands: [ApprovedCommand(text: "x")])),
            (#"{"extraProtectedPaths":["a"]}"#, AutopilotGroupRules(extraProtectedPaths: ["a"])),
        ])
    func missingKeys(json: String, expected: AutopilotGroupRules) throws {
        #expect(try JSONDecoder().decode(AutopilotGroupRules.self, from: Data(json.utf8)) == expected)
    }

    @Test("an unknown rule set does not decode into a more permissive one")
    func unknownRuleSet() {
        let json = Data(#"{"ruleSet":"everything"}"#.utf8)
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(AutopilotGroupRules.self, from: json) }
    }

    @Test("the default is askOnly with nothing else")
    func defaults() {
        #expect(AutopilotGroupRules.default.ruleSet == .askOnly)
        #expect(AutopilotGroupRules.default.commands.isEmpty)
        #expect(AutopilotGroupRules.default.extraProtectedPaths.isEmpty)
    }

    @Test("rule identifiers are a stored contract")
    func ruleRawValues() {
        let expected: Set<String> = [
            "allow.read-in-project", "allow.edit-in-project", "allow.listed-command", "ask.rule-set", "ask.unmatched",
            "ask.unstructured", "ask.compound-command", "ask.outside-project", "ask.protected-path",
            "ask.script-changed", "ask.network-tool", "ask.mcp-tool", "ask.unknown-tool", "ask.no-target",
            "ask.keystroke-path", "ask.working-directory", "ask.sandbox-escape", "ask.shell-expansion",
            "free.model-decides",
        ]
        #expect(Set(PolicyRule.allCases.map(\.rawValue)) == expected)
        #expect(
            Set(AutopilotRuleSet.allCases.map(\.rawValue)) == ["askOnly", "read", "safeDevelopment", "unrestricted"])
    }

    @Test("the sandbox flag and the group's rules survive coding and old data")
    func sandboxAndModelCoding() throws {
        let command = try JSONDecoder().decode(ApprovedCommand.self, from: Data(#"{"text":"x"}"#.utf8))
        #expect(!command.allowsSandboxEscape)
        let on = ApprovedCommand(text: "x", allowsSandboxEscape: true)
        #expect(try JSONDecoder().decode(ApprovedCommand.self, from: JSONEncoder().encode(on)) == on)
        #expect(on != ApprovedCommand(text: "x"))
        let id = GroupID(raw: UUID())
        let old = Data(#"{"id":"\#(id.raw.uuidString)","name":"g","isCollapsed":false,"sortIndex":2}"#.utf8)
        let group = try JSONDecoder().decode(TabGroup.self, from: old)
        #expect(group.autopilotRules == .default)
        let rules = AutopilotGroupRules(ruleSet: .read)
        let made = TabGroup(id: id, name: "g", autopilotRules: rules)
        #expect(try JSONDecoder().decode(TabGroup.self, from: JSONEncoder().encode(made)).autopilotRules == rules)
        let account = AccountProfile(
            id: AccountID(raw: UUID()), displayName: "a", badgeLetter: "A", colorToken: "c", provider: .anthropic,
            agent: .claudeCode, autopilotKeystrokeApproval: true)
        let coded = try JSONEncoder().encode(account)
        #expect(try JSONDecoder().decode(AccountProfile.self, from: coded).autopilotKeystrokeApproval)
        var json = try #require(try JSONSerialization.jsonObject(with: coded) as? [String: Any])
        json.removeValue(forKey: "autopilotKeystrokeApproval")
        let stripped = try JSONSerialization.data(withJSONObject: json)
        #expect(!(try JSONDecoder().decode(AccountProfile.self, from: stripped).autopilotKeystrokeApproval))
    }

    @Test(
        "the strings of a line that may name a file",
        arguments: [
            ("scripts/gate.sh|tee build.log", "scripts/gate.sh"), ("scripts/gate.sh;echo done", "scripts/gate.sh"),
            ("scripts/gate.sh>build.log", "scripts/gate.sh"), ("(scripts/gate.sh)", "scripts/gate.sh"),
            ("bash -c \"scripts/gate.sh --strict\"", "scripts/gate.sh"), ("\"sh\"\tscripts/gate.sh", "scripts/gate.sh"),
            ("sh scripts/\"gate\".sh", "scripts/gate.sh"), ("sh \"scripts/my gate.sh\"", "scripts/my gate.sh"),
            ("sh scripts/my\\ gate.sh", "scripts/my gate.sh"), ("psql app <db/seed.sql", "db/seed.sql"),
            ("make -fbuild/rules.mk test", "build/rules.mk"), ("tool --config=a/b.json", "a/b.json"),
            ("echo `x/y.sh`", "x/y.sh"), ("echo $(x/y.sh)", "x/y.sh"), ("a&&b/c.sh", "b/c.sh"),
            ("sh -c \"sh 'x/y.sh'\"", "x/y.sh"),
        ])
    func fileCandidates(command: String, expected: String) {
        let found = AutopilotPolicy.fileCandidates(inCommand: command)
        #expect(found.contains(expected), "\(command) gave \(found)")
        #expect(!found.contains { $0.hasPrefix("-") })
        #expect(AutopilotPolicy.fileCandidates(inCommand: command) == found, "deterministic")
    }

    @Test(
        "what can be a project",
        arguments: [
            ("/Users/u/dev/proj", true), ("/Users/u/proj", true), ("/Volumes/Disk/dev/proj", true),
            ("/Users/u/dev/.hidden", true), ("/Users/other/.ssh/p", true), ("/Users/u", false), ("/Users", false),
            ("/", false), ("/Volumes", false), ("/Volumes/Disk", false), ("/private/tmp", false),
            ("/Applications", false), ("/Users/u/.ssh", false), ("/Users/u/.config/x/y", false),
            ("/Users/u/Library/LaunchAgents", false), ("/Users/u/library/x", false), ("/Users/u/.hidden", false),
        ])
    func projects(directory: String, expected: Bool) {
        #expect(PolicyProject.isProject(directory, home: "/Users/u") == expected)
    }
}
