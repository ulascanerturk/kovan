import Foundation
import Testing

@testable import KovanCore

/// Words that cannot be resolved, the keys a line must name, the widened file candidates and their cost
/// (F1, F3 and F4 of the third review).
@Suite("Autopilot: files named by a line")
struct AutopilotNamedFilesTests {
    private static let root = "/work/dev/proj"

    /// A fake disk whose canonicaliser gives up (the empty string) on every path that holds `broken`.
    private static func fileSystem(digests: [String: String] = [:], files: [String] = []) -> PolicyFileSystem {
        let base = FakeDisk(digests: digests, files: files, existsByDefault: false)
        let inner = base.fileSystem
        return PolicyFileSystem(
            canonicalPath: { $0.contains("broken") ? "" : inner.canonicalPath($0) }, digest: inner.digest,
            homeDirectory: inner.homeDirectory, isDirectory: inner.isDirectory)
    }

    private static func verdict(_ text: String, digests: [String: String] = [:], _ fileSystem: PolicyFileSystem)
        -> PolicyVerdict
    {
        AutopilotPolicy.evaluate(
            ToolCall(kind: .shell, commandText: text, workingDirectory: root), toolName: "Bash",
            sessionDirectory: root,
            rules: AutopilotGroupRules(
                ruleSet: .safeDevelopment, commands: [ApprovedCommand(text: text, scriptDigests: digests)]),
            fileSystem: fileSystem)
    }

    @Test(
        "a word that cannot be resolved asks, unless it is an absolute path outside the project by its spelling",
        arguments: [
            ("sh scripts/broken.sh", false), ("sh ./broken", false), ("sh /work/dev/proj/broken/x.sh", false),
            ("sh /work/dev/proj/../proj/broken", false), ("cat /dev/broken", true), ("cat /usr/broken/x", true),
            ("cat /work/dev/proj-broken/x", true), ("sh \"scripts/gate.sh \"", false), ("echo \" x\"", false),
            ("echo a\u{200B}b", false),
        ])
    func unresolvable(_ text: String, _ skipped: Bool) throws {
        let fileSystem = Self.fileSystem()
        let verdict = Self.verdict(text, fileSystem)
        let found = try #require(Editing.files(ofCommand: text, sessionDirectory: Self.root, fileSystem: fileSystem))
        if skipped {
            #expect(verdict == .allow(.listedCommand), "\(text)")
            #expect(found.unusable.isEmpty)
        } else {
            #expect(verdict == .ask(.scriptChanged), "\(text)")
            #expect(!found.unusable.isEmpty)
        }
    }

    typealias Editing = AutopilotRulesEditing

    @Test("plain words that resolve and are missing are not affected")
    func plainWords() throws {
        for text in ["make test", "swift build -c release", "git status | head -20", "make test > /dev/null 2>&1"] {
            #expect(Self.verdict(text, Self.fileSystem()) == .allow(.listedCommand), "\(text)")
        }
    }

    @Test("a recorded key must be named by the line in this session")
    func keyMustBeNamed() {
        let digests = [Self.root + "/scripts/gate.sh": "sha256:g"]
        let disk = Self.fileSystem(digests: digests)
        #expect(
            Self.verdict("bash scripts/gate.sh", digests: ["scripts/gate.sh": "sha256:g"], disk)
                == .allow(.listedCommand))
        #expect(
            Self.verdict("bash ./scripts//gate.sh", digests: ["scripts/gate.sh": "sha256:g"], disk)
                == .allow(.listedCommand))
        #expect(
            Self.verdict("make test", digests: ["scripts/gate.sh": "sha256:g"], disk) == .ask(.scriptChanged))
        #expect(
            Self.verdict("bash scripts/other.sh", digests: ["scripts/gate.sh": "sha256:g"], disk)
                == .ask(.scriptChanged))
        // The line named it with an absolute path of another project: not the same file here.
        #expect(
            Self.verdict(
                "bash /work/dev/other/scripts/gate.sh", digests: ["scripts/gate.sh": "sha256:g"], disk)
                == .ask(.scriptChanged))
    }

    @Test("fileStates agrees with the evaluator: a key no word names is unusable, another spelling is unchanged")
    func statesFollowNaming() throws {
        let digests = [Self.root + "/scripts/gate.sh": "sha256:g"]
        let disk = Self.fileSystem(digests: digests)
        func state(of text: String) throws -> Editing.FileState? {
            let command = ApprovedCommand(text: text, scriptDigests: ["scripts/gate.sh": "sha256:g"])
            let statuses = try #require(
                Editing.fileStates(of: command, sessionDirectory: Self.root, fileSystem: disk))
            return statuses.first { $0.path == "scripts/gate.sh" }?.state
        }
        #expect(try state(of: "bash scripts/gate.sh") == .unchanged)
        #expect(try state(of: "bash ./scripts//gate.sh") == .unchanged)
        #expect(try state(of: "make test") == .unusable)
        #expect(try state(of: "bash /work/dev/other/scripts/gate.sh") == .unusable)
        for text in ["make test", "bash /work/dev/other/scripts/gate.sh"] {
            #expect(
                Self.verdict(text, digests: ["scripts/gate.sh": "sha256:g"], disk) == .ask(.scriptChanged), "\(text)")
        }
    }

    // MARK: File candidates

    @Test(
        "the widened candidates find the file of an option form",
        arguments: [
            ("make -kfbuild/rules.mk", "build/rules.mk"), ("tool --files=a.sh,build/rules.mk", "build/rules.mk"),
            ("gcc @build/rules.mk", "build/rules.mk"), ("pytest build/rules.mk::t", "build/rules.mk"),
            ("rspec build/rules.mk:12", "build/rules.mk"),
            ("node --import file:./build/rules.mk x", "./build/rules.mk"),
            ("java -cp lib/a.jar:build/rules.mk M", "build/rules.mk"), ("vim -es +build/rules.mk", "build/rules.mk"),
            ("tool x#build/rules.mk", "build/rules.mk"), ("tool a%build/rules.mk", "build/rules.mk"),
            ("tool -abcdefghijklmn=build/rules.mk", "build/rules.mk"),
            ("tool -zzzzzzzzzzzzzbuild/rules.mk", "build/rules.mk"),
        ])
    func widened(_ text: String, _ key: String) {
        #expect(AutopilotPolicy.fileCandidates(inCommand: text).contains(key), "\(text)")
    }

    @Test("a short-option cluster is tried only up to its seventeenth scalar")
    func clusterLimit() {
        let near = "-" + String(repeating: "x", count: 14) + "build/rules.mk"  // suffix from scalar 16 on
        let far = "-" + String(repeating: "x", count: 30) + "build/rules.mk"
        #expect(AutopilotPolicy.fileCandidates(inCommand: "t " + near).contains("build/rules.mk"))
        #expect(!AutopilotPolicy.fileCandidates(inCommand: "t " + far).contains("build/rules.mk"))
    }

    /// Lines of 4096 scalars shaped to produce as many candidates as possible.
    private static func worstLines() -> [String] {
        func fill(_ unit: String) -> String { String(String(repeating: unit, count: 4096).prefix(4096)) }
        var distinctWords = ""
        var counter = 0
        while distinctWords.count < 4090 {
            distinctWords += "w\(counter) "
            counter += 1
        }
        var clusters = ""
        counter = 0
        while clusters.count < 4070 {
            clusters += "-abcdefghijklmnopq\(counter) "
            counter += 1
        }
        func words(_ unit: String, length: Int) -> String {
            // Several words of `length` scalars each, separated by a blank, filling 4096 scalars.
            let word = String(String(repeating: unit, count: length).prefix(length))
            return String(String(repeating: word + " ", count: 4096 / (length + 1) + 1).prefix(4095))
        }
        return [
            words("a=", length: 1000), words("=,", length: 1000), words("-a=", length: 1000),
            words("a=b,c:d@e+f#g%h/", length: 1000), words("a=", length: 512), fill("a="), fill("a,"), fill("-a="),
            fill("a=b,c:d@e+f#g%h/"), fill("=,"), String(distinctWords.prefix(4096)),
            String(clusters.prefix(4096)), "bash -c \"" + fill("a=b ").dropLast(10) + "\"",
        ]
    }

    @Test("a word longer than a path can be is kept whole: the evaluator asks and the editor refuses, options included")
    func overlongWord() throws {
        for text in [
            "tool " + String(repeating: "a", count: 1025), "tool -" + String(repeating: "a=", count: 600),
            "bash -c \"" + String(repeating: "x ", count: 400) + String(repeating: "y", count: 1100) + "\"",
        ] {
            let fileSystem = Self.fileSystem()
            #expect(Self.verdict(text, fileSystem) == .ask(.scriptChanged), "\(text.prefix(30))")
            let found = try #require(
                Editing.files(ofCommand: text, sessionDirectory: Self.root, fileSystem: fileSystem))
            #expect(!found.unusable.isEmpty)
        }
        // At the limit a word is still taken apart.
        let atLimit = "tool " + String(repeating: "a", count: 1024)
        #expect(Self.verdict(atLimit, Self.fileSystem()) == .allow(.listedCommand))
    }

    @Test("the candidates of a 4096-scalar line stay bounded and the evaluation is quick")
    func cost() throws {
        for line in Self.worstLines() {
            let start = ContinuousClock.now
            let candidates = AutopilotPolicy.fileCandidates(inCommand: line)
            let rules = AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [ApprovedCommand(text: line)])
            _ = AutopilotPolicy.evaluate(
                ToolCall(kind: .shell, commandText: line, workingDirectory: Self.root), toolName: "Bash",
                sessionDirectory: Self.root, rules: rules,
                fileSystem: FakeDisk(existsByDefault: false).fileSystem)
            let elapsed = ContinuousClock.now - start
            print("cost: \(line.prefix(12).debugDescription) \(candidates.count) candidates, \(elapsed)")
            #expect(candidates.count < 6_000, "\(line.prefix(20))")
            // The count above is the bound that matters. The clock only has to catch a blow-up, so its limit
            // is far above what a slow, loaded CI runner needs (3.5 s for one line there, under 1 s here).
            #expect(elapsed < .seconds(30), "\(line.prefix(20))")
        }
    }
}
