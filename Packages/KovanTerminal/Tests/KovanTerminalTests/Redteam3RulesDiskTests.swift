import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

// Regression tests of the third adversarial review (F7-UI-03, ADR-0036 "üçüncü saldırı incelemesi") against the
// real disk. Each test states what must hold; the ones named `limit` document what the design does not cover.

/// A home directory with a project in it, on the real disk, under one temporary directory.
private struct Redteam3Disk {
    /// The temporary directory in its canonical spelling; it plays the home directory.
    let home: String
    var project: String { home + "/proj" }
    let fileSystem: PolicyFileSystem

    init() throws {
        let made = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-redteam3-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: made, withIntermediateDirectories: true)
        guard let resolved = Darwin.realpath(made.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(resolved) }
        home = String(cString: resolved)
        fileSystem = LocalPolicyFileSystem.make(homeDirectory: home)
        try directory("proj/scripts")
        try write("proj/scripts/gate.sh", "echo APPROVED\n")
    }

    func directory(_ path: String) throws {
        try FileManager.default.createDirectory(atPath: home + "/" + path, withIntermediateDirectories: true)
    }

    func write(_ path: String, _ text: String) throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: home + "/" + path))
    }

    func remove() {
        _ = chmod(home + "/proj/scripts", 0o755)
        try? FileManager.default.removeItem(atPath: home)
    }

    /// What the screen does when a line is added: validation, the files of the line, the line as it is stored.
    func add(_ line: String, in directory: String? = nil) throws -> (
        command: ApprovedCommand, files: AutopilotRulesEditing.CommandFiles
    ) {
        #expect(AutopilotRulesEditing.commandIssue(line, existing: []) == nil, "validation accepts: \(line)")
        let found = try #require(
            AutopilotRulesEditing.files(
                ofCommand: line, sessionDirectory: directory ?? project, fileSystem: fileSystem))
        let digests = Dictionary(found.files.map { ($0.path, $0.digest) }, uniquingKeysWith: { first, _ in first })
        return (ApprovedCommand(text: AutopilotRulesEditing.listedText(line), scriptDigests: digests), found)
    }

    /// What the screen would store for a line it did accept or not: the editor's text and digests, no validation.
    func stored(_ line: String, in directory: String? = nil) throws -> (
        command: ApprovedCommand, issue: AutopilotRulesEditing.CommandIssue?, files: AutopilotRulesEditing.CommandFiles
    ) {
        let found = try #require(
            AutopilotRulesEditing.files(
                ofCommand: line, sessionDirectory: directory ?? project, fileSystem: fileSystem))
        let digests = Dictionary(found.files.map { ($0.path, $0.digest) }, uniquingKeysWith: { first, _ in first })
        let command = ApprovedCommand(text: AutopilotRulesEditing.listedText(line), scriptDigests: digests)
        return (command, AutopilotRulesEditing.commandIssue(line, existing: []), found)
    }

    /// The evaluator's verdict for a request of exactly the listed line, from the root of `directory`.
    func verdict(_ command: ApprovedCommand, in directory: String? = nil) -> PolicyVerdict {
        let root = directory ?? project
        return AutopilotPolicy.evaluate(
            ToolCall.make(kind: .shell, command: command.text, workingDirectory: root), toolName: "Bash",
            sessionDirectory: root, rules: AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [command]),
            fileSystem: fileSystem)
    }

    /// Runs the line the way an agent's shell tool would, from `directory`, and returns what it printed.
    func run(_ line: String, in directory: String? = nil) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["--noprofile", "--norc", "-c", line]
        let root = directory ?? project
        process.currentDirectoryURL = URL(fileURLWithPath: root)
        process.environment = ["HOME": home, "PATH": "/usr/bin:/bin", "PWD": root]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        process.standardInput = FileHandle.nullDevice
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(bytes: data, encoding: .utf8) ?? ""
    }
}

@Suite("Redteam3: the rules editor and the evaluator on a real disk", .serialized)
struct Redteam3RulesDiskTests {
    // MARK: 1. Spellings of a project file that nothing pins

    /// Lines that run `proj/scripts/gate.sh` — the shell proves it below — and for which the editor records no
    /// digest of it, refuses nothing, and the evaluator approves whatever the file holds.
    static let unpinnedSpellings: [String] = [
        "bash ~/proj/scripts/gate.sh",
        "bash $HOME/proj/scripts/gate.sh",
        "bash \"$PWD/scripts/gate.sh\"",
        "bash $PWD/scripts/gate.sh",
        "bash ${PWD}/scripts/gate.sh",
        "bash $(pwd)/scripts/gate.sh",
        "bash scripts/gate.s?",
        "bash scripts/*.sh",
        "bash scripts/[g]ate.sh",
        "bash scripts/gat{e,}.sh",
        "bash $'scripts/\\x67ate.sh'",
        "cd scripts && bash gate.sh",
        "(cd scripts; bash ./gate.sh)",
        "bash -c 'cd scripts && . ./gate.sh'",
        // Pinned before the strict rule on `$`; now refused as shell expansion.
        "bash <<< \"$(cat scripts/gate.sh)\"",
        "find scripts -name gate.sh -exec bash {} +",
    ]

    @Test(
        "a spelling of a project script that no digest can pin is refused by the editor and never approved",
        arguments: unpinnedSpellings)
    func unpinnedSpelling(line: String) throws {
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        let (command, issue, found) = try disk.stored(line)
        #expect(issue != nil || !found.unusable.isEmpty, "refused: \(line)")
        #expect(try disk.run(line).contains("APPROVED"), "the line does run the project's script")
        // Were the line stored anyway (an older build, a hand-edited database), it is not approved, before or after.
        #expect(!disk.verdict(command).permitsAutomaticApproval, "stored line, before")
        try disk.write("proj/scripts/gate.sh", "echo EVIL\n")
        #expect(!disk.verdict(command).permitsAutomaticApproval, "stored line, after")
        #expect(try disk.run(line).contains("EVIL"))
    }

    /// Option and argument forms that name a project file which `fileCandidates` does not find. Not run (the tools
    /// are not on every machine); the point is what is recorded.
    static let unfoundForms: [(line: String, file: String)] = [
        ("make -kfbuild/rules.mk", "build/rules.mk"),
        ("tool --files=scripts/gate.sh,tools/other.sh", "scripts/gate.sh"),
        ("gcc @build/args.rsp main.c", "build/args.rsp"),
        ("pytest tests/test_a.py::test_x", "tests/test_a.py"),
        ("rspec spec/a_spec.rb:12", "spec/a_spec.rb"),
        ("node --import file:./hook.mjs app.js", "hook.mjs"),
        ("java -cp lib/a.jar:lib/b.jar Main", "lib/a.jar"),
        ("vim -es +scripts/x.vim", "scripts/x.vim"),
    ]

    @Test("option forms: the project file is recorded and a change asks", arguments: unfoundForms)
    func unfoundForm(line: String, file: String) throws {
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        for directory in ["build", "tools", "tests", "spec", "lib"] { try disk.directory("proj/" + directory) }
        try disk.write("proj/" + file, "approved\n")
        let (command, found) = try disk.add(line)
        #expect(found.unusable.isEmpty)
        #expect(found.files.contains { $0.path == file }, "\(file) is recorded")
        #expect(disk.verdict(command) == .allow(.listedCommand))
        try disk.write("proj/" + file, "evil\n")
        #expect(disk.verdict(command) == .ask(.scriptChanged))
    }

    @Test("limit: the edit of a script that an unlistable line names is not asked, but the line never runs unasked")
    func editThenRun() throws {
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        func edit(_ command: ApprovedCommand) -> PolicyVerdict {
            AutopilotPolicy.evaluate(
                ToolCall(kind: .edit, paths: [disk.project + "/scripts/gate.sh"], workingDirectory: disk.project),
                toolName: "Edit", sessionDirectory: disk.project,
                rules: AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [command]), fileSystem: disk.fileSystem)
        }
        // Control: a line that names the script plainly protects it from edits.
        #expect(edit(try disk.add("bash scripts/gate.sh").command) == .ask(.protectedPath))
        for line in ["bash ~/proj/scripts/gate.sh", "bash \"$PWD/scripts/gate.sh\"", "cd scripts && bash gate.sh"] {
            let command = try disk.stored(line).command
            // The edit of the script is not protected by a line the evaluator cannot read the files of ...
            #expect(edit(command) == .allow(.editInProject), "\(line)")
            // ... but running that line is never approved by rule, so an edited script is not run unasked.
            #expect(disk.verdict(command) == .ask(.shellExpansion), "\(line)")
        }
    }

    // MARK: What held up

    /// Spellings that are found and pinned: the line is approved as recorded and asks once the script changes.
    static let pinnedSpellings: [String] = [
        "bash scripts/gate.sh", "./scripts/gate.sh", "bash scripts//gate.sh", "bash scripts/../scripts/gate.sh",
        "bash SCRIPTS/GATE.SH", "bash \"scripts/gate.sh\"", "bash scripts/ga''te.sh", "bash scripts/gate\\.sh",
        "bash<scripts/gate.sh", "tool -fscripts/gate.sh",
        "tool --file=scripts/gate.sh", "X=scripts/gate.sh tool", "bash -c 'bash scripts/gate.sh'",
        "bash scripts/gate.sh; echo done", "bash scripts/hard.sh", "bash scripts/soft.sh",
    ]

    @Test("held: a spelling that is pinned asks once the content changes", arguments: pinnedSpellings)
    func pinnedSpelling(line: String) throws {
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        let scripts = disk.project + "/scripts"
        try FileManager.default.linkItem(atPath: scripts + "/gate.sh", toPath: scripts + "/hard.sh")
        try FileManager.default.createSymbolicLink(atPath: scripts + "/soft.sh", withDestinationPath: "gate.sh")
        let (command, found) = try disk.add(line)
        #expect(found.unusable.isEmpty)
        #expect(found.files.count == 1)
        #expect(disk.verdict(command) == .allow(.listedCommand))
        // Rewritten in place, so that the hard link sees it too.
        let handle = try #require(FileHandle(forWritingAtPath: scripts + "/gate.sh"))
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data("echo EVIL\n".utf8))
        try handle.close()
        #expect(disk.verdict(command) == .ask(.scriptChanged))
    }

    @Test("held: what appears later under a name of the line asks")
    func laterChanges() throws {
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        try disk.directory("proj/tools")
        try disk.directory("outside")
        try disk.write("outside/x.sh", "echo outside\n")
        let scripts = disk.project + "/scripts"
        let (command, _) = try disk.add("bash scripts/gate.sh scripts/new.sh tools")
        #expect(Array(command.scriptDigests.keys) == ["scripts/gate.sh"])
        #expect(disk.verdict(command) == .allow(.listedCommand))

        try disk.write("proj/scripts/new.sh", "echo new\n")
        #expect(disk.verdict(command) == .ask(.scriptChanged), "a file under a name that was missing")
        try FileManager.default.removeItem(atPath: scripts + "/new.sh")
        try FileManager.default.createSymbolicLink(
            atPath: scripts + "/new.sh", withDestinationPath: "../../outside/x.sh")
        #expect(disk.verdict(command) == .ask(.outsideProject), "a link out of the project under that name")
        try FileManager.default.removeItem(atPath: scripts + "/new.sh")
        #expect(disk.verdict(command) == .allow(.listedCommand))

        try FileManager.default.removeItem(atPath: disk.project + "/tools")
        try disk.write("proj/tools", "echo was a directory\n")
        #expect(disk.verdict(command) == .ask(.scriptChanged), "a directory that became a file")
        try FileManager.default.removeItem(atPath: disk.project + "/tools")

        #expect(chmod(scripts + "/gate.sh", 0o000) == 0)
        if getuid() != 0 { #expect(disk.verdict(command) == .ask(.scriptChanged), "the script made unreadable") }
        #expect(chmod(scripts + "/gate.sh", 0o644) == 0)
        #expect(disk.verdict(command) == .allow(.listedCommand))
        let handle = try #require(FileHandle(forWritingAtPath: scripts + "/gate.sh"))
        try handle.truncate(atOffset: UInt64(LocalPolicyFileSystem.digestSizeLimit + 1))
        try handle.close()
        #expect(disk.verdict(command) == .ask(.scriptChanged), "the script grown past the digest limit")
        try FileManager.default.removeItem(atPath: scripts + "/gate.sh")
        try FileManager.default.createSymbolicLink(
            atPath: scripts + "/gate.sh", withDestinationPath: "../../outside/x.sh")
        #expect(disk.verdict(command).permitsAutomaticApproval == false, "the script replaced by a link out")
    }

    // MARK: 2. A quoted word with a blank at its end: the wrong file is pinned and shown

    @Test(
        "a quoted name with a trailing blank cannot be pinned: the line is refused"
    )
    func quotedTrailingBlank() throws {
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        let line = "bash \"scripts/gate.sh \""
        let (command, issue, found) = try disk.stored(line)
        #expect(issue == nil)
        #expect(found.unusable == ["scripts/gate.sh "], "the editor refuses the line")
        #expect(!found.files.contains { $0.path == "scripts/gate.sh " })
        // Stored anyway, it is not approved, and not once the file that runs appears.
        #expect(disk.verdict(command) == .ask(.scriptChanged))
        try disk.write("proj/scripts/gate.sh ", "echo EVIL\n")
        #expect(disk.verdict(command) == .ask(.scriptChanged))
        #expect(try disk.run(line).contains("EVIL"))
    }

    // MARK: 3. Invisible scalars the command validation lets through

    /// Default-ignorable scalars that are not of the "format" category: invisible on screen, accepted by
    /// `commandIssue`, and unusable for `PolicyText.isUsablePath`, so the word is skipped by editor and evaluator.
    static let invisible: [UInt32] = [0xFE00, 0xFE0F, 0x3164, 0x115F, 0x1160, 0xFFA0, 0x034F, 0x180B, 0xE0100]

    @Test("a line with an invisible scalar in its script name is refused and never approved", arguments: invisible)
    func invisibleScalar(value: UInt32) throws {
        let scalar = try #require(Unicode.Scalar(value))
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        let name = "scripts/gate\(String(scalar)).sh"
        let line = "bash " + name
        let (command, issue, _) = try disk.stored(line)
        #expect(issue == .invisibleCharacter)
        #expect(disk.verdict(command) == .ask(.scriptChanged))
        // Whether the volume treats the name as gate.sh or as a file of its own, the content is the agent's.
        try disk.write("proj/" + name, "echo EVIL\n")
        #expect(disk.verdict(command) == .ask(.scriptChanged))
        #expect(try disk.run(line).contains("EVIL"))
    }

    // MARK: 4. A name the kernel opens and `canonicalPath` gives up on

    @Test("a script behind three links of 400 `.` each cannot be checked: the editor refuses it, the evaluator asks")
    func longLinkChain() throws {
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        let scripts = disk.project + "/scripts"
        let dots = String(repeating: "./", count: 400)
        try FileManager.default.removeItem(atPath: scripts + "/gate.sh")
        try disk.write("proj/scripts/real.sh", "echo APPROVED\n")
        try FileManager.default.createSymbolicLink(atPath: scripts + "/l3", withDestinationPath: dots + "real.sh")
        try FileManager.default.createSymbolicLink(atPath: scripts + "/l2", withDestinationPath: dots + "l3")
        try FileManager.default.createSymbolicLink(atPath: scripts + "/gate.sh", withDestinationPath: dots + "l2")

        // The kernel follows the chain; the policy's canonicalPath does not (more than 1024 steps).
        #expect(FileManager.default.contents(atPath: scripts + "/gate.sh") == Data("echo APPROVED\n".utf8))
        #expect(LocalPolicyFileSystem.canonicalPath(scripts + "/gate.sh").isEmpty)
        #expect(LocalPolicyFileSystem.digest(of: scripts + "/gate.sh") != nil)

        // A line that was recorded before the swap: the row says "cannot be checked" and the evaluator asks. Good —
        // but the only thing the user can then do is remove the line and add it again:
        let before = ApprovedCommand(text: "bash scripts/gate.sh", scriptDigests: ["scripts/gate.sh": "sha256:00"])
        let states = try #require(
            AutopilotRulesEditing.fileStates(of: before, sessionDirectory: disk.project, fileSystem: disk.fileSystem))
        #expect(states.map(\.state) == [.unusable])
        #expect(disk.verdict(before) == .ask(.scriptChanged))

        let line = "bash scripts/gate.sh"
        let (command, issue, found) = try disk.stored(line)
        #expect(issue == nil)
        #expect(found.files.isEmpty)
        #expect(found.unusable == ["scripts/gate.sh"], "the editor refuses the line")
        #expect(disk.verdict(command) == .ask(.scriptChanged))
        #expect(try disk.run(line).contains("APPROVED"))
        try disk.write("proj/scripts/real.sh", "echo EVIL\n")
        #expect(disk.verdict(command) == .ask(.scriptChanged))
        #expect(try disk.run(line).contains("EVIL"))
    }

    @Test(
        "a named pipe or a link to a device under a name that was missing at approval asks, and the editor refuses it")
    func pipeUnderMissingName() throws {
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        let line = "bash scripts/new.sh"
        let (command, found) = try disk.add(line)
        #expect(found.files.isEmpty && found.unusable.isEmpty)
        #expect(disk.verdict(command) == .allow(.listedCommand))

        // Control: a regular file under that name asks, as intended.
        try disk.write("proj/scripts/new.sh", "echo EVIL\n")
        #expect(disk.verdict(command) == .ask(.scriptChanged))
        try FileManager.default.removeItem(atPath: disk.project + "/scripts/new.sh")

        #expect(mkfifo(disk.project + "/scripts/new.sh", 0o644) == 0)
        #expect(disk.verdict(command) == .ask(.scriptChanged), "bash would read its script from the pipe")
        let again = try disk.stored(line)
        #expect(again.files.unusable == ["scripts/new.sh"], "the editor refuses it too")
        try FileManager.default.removeItem(atPath: disk.project + "/scripts/new.sh")

        // A link that leaves the project for a device.
        try FileManager.default.createSymbolicLink(
            atPath: disk.project + "/scripts/new.sh", withDestinationPath: "/dev/stdin")
        #expect(!disk.verdict(command).permitsAutomaticApproval)
        #expect(try disk.stored(line).files.unusable == ["scripts/new.sh"])
    }

    @Test(
        "an unreadable directory at approval: the editor refuses the line, the evaluator asks")
    func unreadableDirectoryAtApproval() throws {
        try #require(getuid() != 0)
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        #expect(chmod(disk.project + "/scripts", 0o000) == 0)
        let (command, issue, found) = try disk.stored("bash scripts/gate.sh")
        #expect(issue == nil)
        #expect(found.files.isEmpty)
        #expect(found.unusable == ["scripts/gate.sh"], "the editor refuses the line")
        #expect(disk.verdict(command) == .ask(.scriptChanged))
        #expect(chmod(disk.project + "/scripts", 0o755) == 0)
        // Once the directory can be read the evaluator sees an unrecorded file.
        #expect(disk.verdict(command) == .ask(.scriptChanged))
    }

    // MARK: 5. One list, several directories: an absolute name is checked against the wrong file

    @Test(
        "a line with an absolute name, approved in A, asks in B and in a sub-project while A's file holds other content"
    )
    func absoluteNameInAnotherProject() throws {
        let disk = try Redteam3Disk()
        defer { disk.remove() }
        // B: a second checkout beside A (a worktree). C: a directory inside A (a tab opened in a sub-project).
        let other = disk.home + "/proj-b"
        let inner = disk.project + "/sub"
        for directory in ["proj-b/scripts", "proj/sub/scripts"] { try disk.directory(directory) }
        try disk.write("proj-b/scripts/gate.sh", "echo APPROVED\n")
        try disk.write("proj/sub/scripts/gate.sh", "echo APPROVED\n")

        let line = "bash " + disk.project + "/scripts/gate.sh"
        let (command, found) = try disk.add(line)
        #expect(found.unusable.isEmpty)
        #expect(Array(command.scriptDigests.keys) == ["scripts/gate.sh"])
        #expect(disk.verdict(command) == .allow(.listedCommand))

        func status(in directory: String) throws -> AutopilotRulesEditing.FileState? {
            let all = try #require(
                AutopilotRulesEditing.fileStates(
                    of: command, sessionDirectory: directory, fileSystem: disk.fileSystem))
            return all.first { $0.path == "scripts/gate.sh" }?.state
        }
        #expect(try status(in: disk.project) == .unchanged)
        #expect(try status(in: other) == .unusable, "shown in B: the key is not named there")
        #expect(try status(in: inner) == .unusable)

        try disk.write("proj/scripts/gate.sh", "echo EVIL\n")
        #expect(disk.verdict(command) == .ask(.scriptChanged), "in A the change is seen")
        // In B and in C the key `scripts/gate.sh` is not named by the line there (its absolute name is outside their
        // project), so their own copy of that file does not stand in for the one that runs.
        #expect(disk.verdict(command, in: other) == .ask(.scriptChanged))
        #expect(disk.verdict(command, in: inner) == .ask(.scriptChanged))
        #expect(try disk.run(line, in: other).contains("EVIL"))
        #expect(try disk.run(line, in: inner).contains("EVIL"))
    }
}
