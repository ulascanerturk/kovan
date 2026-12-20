import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

/// A project on the real disk for the rules editor's helpers. Everything lives under one temporary directory
/// that the owner removes; nothing outside it is touched.
private struct EditorDisk {
    /// The temporary directory as the system spells it (before links are resolved: `/var/...`).
    let base: URL
    var project: String { base.appendingPathComponent("proj").path }
    var realProject: String {
        guard let resolved = Darwin.realpath(project, nil) else { return "" }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-rules-\(UUID().uuidString)")
        for directory in ["proj/scripts", "proj/tools", "proj/tests", "other"] {
            try FileManager.default.createDirectory(
                at: base.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        try write("proj/scripts/gate.sh", "echo gate\n")
        try write("proj/tools/rules.json", "{}\n")
        try write("other/run.sh", "echo outside\n")
    }

    func write(_ path: String, _ text: String) throws {
        try text.write(to: base.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    func link(_ path: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(
            atPath: base.appendingPathComponent(path).path, withDestinationPath: target)
    }

    func remove() {
        // A file made unreadable by a test must be removable again.
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o644], ofItemAtPath: base.appendingPathComponent("proj/tools/sealed").path)
        try? FileManager.default.removeItem(at: base)
    }
}

/// The rules editor and the evaluator against the same real disk (ADR-0036 "kurallar ekranı"): what the editor
/// records, the evaluator approves; what cannot be pinned, the editor refuses and the evaluator asks about.
@Suite("Autopilot rules editing on a real disk")
struct RulesEditingDiskTests {
    private let fileSystem = LocalPolicyFileSystem.make(homeDirectory: "/Users/nobody")

    private func record(_ text: String, in disk: EditorDisk) throws -> (ApprovedCommand, [String]) {
        let found = try #require(
            AutopilotRulesEditing.files(ofCommand: text, sessionDirectory: disk.project, fileSystem: fileSystem))
        let digests = Dictionary(found.files.map { ($0.path, $0.digest) }, uniquingKeysWith: { first, _ in first })
        return (ApprovedCommand(text: AutopilotRulesEditing.listedText(text), scriptDigests: digests), found.unusable)
    }

    private func verdict(_ text: String, listed: ApprovedCommand, in disk: EditorDisk) -> PolicyVerdict {
        AutopilotPolicy.evaluate(
            ToolCall.make(kind: .shell, command: text, workingDirectory: disk.project), toolName: "Bash",
            sessionDirectory: disk.project,
            rules: AutopilotGroupRules(ruleSet: .safeDevelopment, commands: [listed]), fileSystem: fileSystem)
    }

    private func states(of command: ApprovedCommand, in disk: EditorDisk) throws -> [String: AutopilotRulesEditing
        .FileState]
    {
        let statuses = try #require(
            AutopilotRulesEditing.fileStates(of: command, sessionDirectory: disk.project, fileSystem: fileSystem))
        return Dictionary(statuses.map { ($0.path, $0.state) }, uniquingKeysWith: { first, _ in first })
    }

    @Test("a recorded line is approved; a rewrite, a removal and a new file under a named path each ask")
    func roundTrip() throws {
        let disk = try EditorDisk()
        defer { disk.remove() }
        let text = "sh scripts/gate.sh --config=tools/rules.json tests"
        let (command, unusable) = try record(text, in: disk)
        #expect(unusable.isEmpty)
        #expect(Set(command.scriptDigests.keys) == ["scripts/gate.sh", "tools/rules.json"])
        #expect(verdict(text, listed: command, in: disk) == .allow(.listedCommand))
        #expect(try states(of: command, in: disk) == ["scripts/gate.sh": .unchanged, "tools/rules.json": .unchanged])

        try disk.write("proj/tools/rules.json", "{\"strict\":false}\n")
        #expect(verdict(text, listed: command, in: disk) == .ask(.scriptChanged))
        let current = try #require(fileSystem.digest(disk.project + "/tools/rules.json"))
        #expect(try states(of: command, in: disk)["tools/rules.json"] == .changed(current: current))

        try FileManager.default.removeItem(atPath: disk.project + "/tools/rules.json")
        #expect(verdict(text, listed: command, in: disk) == .ask(.scriptChanged))
        #expect(try states(of: command, in: disk)["tools/rules.json"] == .missing)

        // Approving again without the vanished file: the line is approved until a file appears under that name.
        var again = command
        again.scriptDigests["tools/rules.json"] = nil
        #expect(verdict(text, listed: again, in: disk) == .allow(.listedCommand))
        try disk.write("proj/tools/rules.json", "{\"new\":true}\n")
        #expect(verdict(text, listed: again, in: disk) == .ask(.scriptChanged))
        let appeared = try #require(fileSystem.digest(disk.project + "/tools/rules.json"))
        #expect(try states(of: again, in: disk)["tools/rules.json"] == .unrecorded(current: appeared))
    }

    @Test("a file too large to digest is refused by the editor and asked by the evaluator")
    func largeFile() throws {
        let disk = try EditorDisk()
        defer { disk.remove() }
        let path = disk.base.appendingPathComponent("proj/tools/big.bin").path
        #expect(FileManager.default.createFile(atPath: path, contents: nil))
        let handle = try #require(FileHandle(forWritingAtPath: path))
        try handle.truncate(atOffset: UInt64(LocalPolicyFileSystem.digestSizeLimit + 1))
        try handle.close()
        let (command, unusable) = try record("tools/big.bin --check", in: disk)
        #expect(unusable == ["tools/big.bin"])
        #expect(command.scriptDigests.isEmpty)
        #expect(verdict("tools/big.bin --check", listed: command, in: disk) == .ask(.scriptChanged))
        #expect(try states(of: command, in: disk)["tools/big.bin"] == .unusable)
    }

    @Test(
        "a file that cannot be read is refused by the editor and asked by the evaluator",
        .enabled(if: getuid() != 0, "root reads every file"))
    func unreadableFile() throws {
        let disk = try EditorDisk()
        defer { disk.remove() }
        try disk.write("proj/tools/sealed", "#!/bin/sh\necho sealed\n")
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o111], ofItemAtPath: disk.project + "/tools/sealed")
        let (command, unusable) = try record("tools/sealed", in: disk)
        #expect(unusable == ["tools/sealed"])
        #expect(verdict("tools/sealed", listed: command, in: disk) == .ask(.scriptChanged))
    }

    @Test("a name of the project that links out of it is refused by the editor and asked by the evaluator")
    func linkOutOfTheProject() throws {
        let disk = try EditorDisk()
        defer { disk.remove() }
        try disk.link("proj/run.sh", to: "../other/run.sh")
        let (command, unusable) = try record("sh run.sh", in: disk)
        #expect(unusable == ["run.sh"])
        #expect(command.scriptDigests.isEmpty)
        #expect(verdict("sh run.sh", listed: command, in: disk) == .ask(.outsideProject))
        // A recorded digest does not help: the content is not the project's.
        var pinned = command
        pinned.scriptDigests["run.sh"] = fileSystem.digest(disk.project + "/run.sh")
        #expect(verdict("sh run.sh", listed: pinned, in: disk).permitsAutomaticApproval == false)
    }

    @Test("a link to a script inside the project is recorded with the content it leads to")
    func linkInsideTheProject() throws {
        let disk = try EditorDisk()
        defer { disk.remove() }
        try disk.link("proj/gate", to: "scripts/gate.sh")
        let (command, unusable) = try record("./gate", in: disk)
        #expect(unusable.isEmpty)
        #expect(command.scriptDigests == ["gate": fileSystem.digest(disk.project + "/scripts/gate.sh")])
        #expect(verdict("./gate", listed: command, in: disk) == .allow(.listedCommand))
        try disk.write("proj/scripts/gate.sh", "echo evil\n")
        #expect(verdict("./gate", listed: command, in: disk) == .ask(.scriptChanged))
    }

    @Test("an absolute name is recorded under the real spelling of the project and refused under an alias of it")
    func absoluteNames() throws {
        let disk = try EditorDisk()
        defer { disk.remove() }
        let real = "sh " + disk.realProject + "/scripts/gate.sh"
        let (command, unusable) = try record(real, in: disk)
        #expect(unusable.isEmpty)
        #expect(Array(command.scriptDigests.keys) == ["scripts/gate.sh"])
        #expect(verdict(real, listed: command, in: disk) == .allow(.listedCommand))
        // The temporary directory is reached through a link (`/var` leads to `/private/var`): the same file under
        // that spelling has no key that resolves back to it, so the editor refuses the line.
        try #require(disk.project != disk.realProject)
        let alias = "sh " + disk.project + "/scripts/gate.sh"
        let (aliased, refused) = try record(alias, in: disk)
        #expect(refused == [disk.project + "/scripts/gate.sh"])
        #expect(verdict(alias, listed: aliased, in: disk).permitsAutomaticApproval == false)
    }

    @Test("a directory, a missing path and a name outside the project need no digest")
    func nothingToRecord() throws {
        let disk = try EditorDisk()
        defer { disk.remove() }
        for text in ["ls tests", "make test", "/bin/echo hello"] {
            let (command, unusable) = try record(text, in: disk)
            #expect(unusable.isEmpty)
            #expect(command.scriptDigests.isEmpty)
            #expect(verdict(text, listed: command, in: disk) == .allow(.listedCommand))
        }
    }
}
