import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

/// A real directory tree for the autopilot's file system view. Everything is created under one temporary
/// directory that the owner removes; nothing outside it is touched.
private struct PolicyDisk {
    /// The temporary directory as the system spells it (before links are resolved: `/var/...`).
    let base: URL
    var project: String { base.appendingPathComponent("proj").path }
    var other: String { base.appendingPathComponent("other").path }

    init() throws {
        base = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-policy-\(UUID().uuidString)")
        let manager = FileManager.default
        for directory in ["proj/src", "proj/scripts", "proj/.git/hooks", "other/deep"] {
            try manager.createDirectory(
                at: base.appendingPathComponent(directory), withIntermediateDirectories: true)
        }
        try write("proj/src/a.swift", "let a = 1\n")
        try write("proj/scripts/gate.sh", "echo gate\n")
        try write("proj/AGENTS.md", "agents\n")
        try write("proj/.git/config", "[core]\n")
        try write("other/secret", "s\n")
        try link("proj/out", to: "../other")
        try link("proj/docs", to: base.appendingPathComponent("other").path)
        try link("proj/gitlink", to: ".git")
        try link("proj/notes.md", to: ".git/config")
        try link("proj/dangling", to: base.appendingPathComponent("other/not-yet").path)
        try link("proj/loop-a", to: "loop-b")
        try link("proj/loop-b", to: "loop-a")
        try link("proj/gate-link.sh", to: "scripts/gate.sh")
    }

    func write(_ path: String, _ text: String) throws {
        try text.write(to: base.appendingPathComponent(path), atomically: true, encoding: .utf8)
    }

    func link(_ path: String, to target: String) throws {
        try FileManager.default.createSymbolicLink(
            atPath: base.appendingPathComponent(path).path, withDestinationPath: target)
    }

    func remove() { try? FileManager.default.removeItem(at: base) }

    /// The canonical spelling the system itself gives (`/var` is a link to `/private/var`).
    var realProject: String { Self.realpath(project) }
    var realOther: String { Self.realpath(other) }

    static func realpath(_ path: String) -> String {
        guard let resolved = Darwin.realpath(path, nil) else { return "" }
        defer { free(resolved) }
        return String(cString: resolved)
    }
}

/// A result written on another thread and waited for with a deadline (a test must never hang).
private final class DeadlineResult<Value: Sendable>: @unchecked Sendable {
    // Safe: all access is under `lock`; the semaphores order the reads after the writes.
    private let lock = NSLock()
    private var stored: [Bool: Value] = [:]
    private let firstSignal = DispatchSemaphore(value: 0)
    private let secondSignal = DispatchSemaphore(value: 0)

    func set(_ value: Value, second: Bool = false) {
        lock.lock()
        stored[second] = value
        lock.unlock()
        (second ? secondSignal : firstSignal).signal()
    }

    /// Waits for both values; false when the deadline passes first.
    func wait(seconds: Double) -> Bool {
        let deadline = DispatchTime.now() + seconds
        return firstSignal.wait(timeout: deadline) == .success && secondSignal.wait(timeout: deadline) == .success
    }

    var first: Value? { lock.withLock { stored[false] } }
    var second: Value? { lock.withLock { stored[true] } }
}

/// True when the volume under the temporary directory ignores case and compatibility forms in names.
private enum VolumeProbe {
    static let ignoresCase: Bool = probe(create: "CaseProbe", lookup: "caseprobe")
    static let foldsLongS: Bool = probe(create: "AGENTS.md", lookup: "AGENT\u{17F}.md")

    private static func probe(create: String, lookup: String) -> Bool {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kovan-probe-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        guard (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil,
            FileManager.default.createFile(atPath: directory.appendingPathComponent(create).path, contents: Data())
        else { return false }
        return FileManager.default.fileExists(atPath: directory.appendingPathComponent(lookup).path)
    }
}

@Suite("LocalPolicyFileSystem on a real disk")
struct LocalPolicyFileSystemTests {
    private func canonical(_ path: String) -> String { LocalPolicyFileSystem.canonicalPath(path) }

    @Test("an existing file gets its real path; the temporary directory's own /var aliasing agrees")
    func existingFile() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(canonical(disk.project + "/src/a.swift") == disk.realProject + "/src/a.swift")
        #expect(canonical(disk.project) == disk.realProject)
        #expect(canonical(disk.project + "/") == disk.realProject)
        #expect(canonical(disk.project + "/src/./../src//a.swift") == disk.realProject + "/src/a.swift")
        #expect(canonical("/") == "/")
    }

    @Test("a new file below a linked directory resolves through the link, even several levels deep")
    func newFileUnderLink() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(canonical(disk.project + "/docs/new.md") == disk.realOther + "/new.md")
        #expect(canonical(disk.project + "/out/a/b/c/new.md") == disk.realOther + "/a/b/c/new.md")
        #expect(canonical(disk.project + "/src/x/y/z.swift") == disk.realProject + "/src/x/y/z.swift")
    }

    @Test("a .. after a link is taken in the link's target, not lexically")
    func dotDotAfterLink() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        // proj/out -> ../other, so proj/out/deep/.. is other, and proj/out/.. is the base directory.
        #expect(canonical(disk.project + "/out/deep/../secret") == disk.realOther + "/secret")
        #expect(canonical(disk.project + "/out/../x") == PolicyDisk.realpath(disk.base.path) + "/x")
        #expect(canonical(disk.project + "/src/../scripts/gate.sh") == disk.realProject + "/scripts/gate.sh")
    }

    @Test("a .. after a component that does not exist fails instead of being read lexically")
    func dotDotAfterMissing() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(canonical(disk.project + "/nothing/../src/a.swift") == "")
        #expect(canonical(disk.project + "/src/missing/../../a") == "")
    }

    @Test("links to protected files and directories resolve to them")
    func linksToProtected() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(canonical(disk.project + "/notes.md") == disk.realProject + "/.git/config")
        #expect(canonical(disk.project + "/gitlink/hooks/pre-commit") == disk.realProject + "/.git/hooks/pre-commit")
        #expect(canonical(disk.project + "/gate-link.sh") == disk.realProject + "/scripts/gate.sh")
    }

    @Test("a dangling link resolves to where a write would create the file")
    func danglingLink() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(canonical(disk.project + "/dangling") == disk.realOther + "/not-yet")
    }

    @Test("a link loop terminates with a failure")
    func linkLoop() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(canonical(disk.project + "/loop-a") == "")
        #expect(canonical(disk.project + "/loop-a/x") == "")
    }

    @Test("a relative path, an empty path, a NUL and a very long path fail")
    func invalidInput() throws {
        #expect(canonical("") == "")
        #expect(canonical("relative/path") == "")
        #expect(canonical("./a") == "")
        #expect(canonical("~/a") == "")
        #expect(canonical("/tmp/a\u{0}b") == "")
        #expect(canonical("/" + String(repeating: "a/", count: 5_000)) == "")
        #expect(canonical("/" + String(repeating: "a", count: 9_000)) == "")
        #expect(canonical("/" + String(repeating: "../", count: 600)) == "")
    }

    @Test("a named pipe fails at once instead of waiting for a writer, and its edit is asked")
    func namedPipe() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        let pipe = disk.project + "/pipe"
        #expect(mkfifo(pipe, 0o600) == 0)
        let result = DeadlineResult<String>()
        let fileSystem = LocalPolicyFileSystem.make(homeDirectory: "/Users/nobody")
        DispatchQueue.global().async {
            result.set(LocalPolicyFileSystem.canonicalPath(pipe))
            let verdict = AutopilotPolicy.evaluate(
                ToolCall(kind: .edit, paths: ["pipe"]), toolName: "Edit", sessionDirectory: disk.project,
                rules: AutopilotGroupRules(ruleSet: .safeDevelopment), fileSystem: fileSystem)
            result.set(verdict == .ask(.outsideProject) ? "asked" : "\(verdict)", second: true)
        }
        #expect(result.wait(seconds: 40), "canonicalPath hung on a named pipe")
        #expect(result.first == "")
        #expect(result.second == "asked")
        // The directory entry next to it still resolves.
        #expect(canonical(disk.project + "/pipe/x") == "")
    }

    @Test("a path that needs more than the step budget fails instead of being followed to its end")
    func stepBudget() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        // Thirty links (under the hop limit), each leading to a chain of a hundred directories that holds the next link.
        let real = disk.realProject
        let chain = (0..<100).map { "d\($0)" }.joined(separator: "/")
        for index in 0..<30 {
            try FileManager.default.createDirectory(
                atPath: "\(real)/c\(index)/\(chain)", withIntermediateDirectories: true)
            try disk.link(
                "proj/c\(index)/\(chain)/n", to: index == 29 ? real + "/src" : "\(real)/c\(index + 1)/\(chain)/n")
        }
        let started = Date()
        #expect(canonical(real + "/c0/\(chain)/n/x") == "")
        // The empty result shows the budget; the time only catches a blow-up on a loaded CI runner.
        #expect(Date().timeIntervalSince(started) < 10)
        // A long but ordinary path stays within the budget.
        #expect(canonical(real + "/c0/\(chain)") == real + "/c0/\(chain)")
    }

    @Test("a path below a file fails (the kernel would say ENOTDIR)")
    func belowAFile() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(canonical(disk.project + "/src/a.swift/inside") == "")
    }

    @Test(
        "case variants come back in the on-disk spelling",
        .enabled(if: VolumeProbe.ignoresCase, "the volume is case sensitive"))
    func caseVariants() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(canonical(disk.project + "/.GIT/hooks") == disk.realProject + "/.git/hooks")
        #expect(canonical(disk.project + "/SRC/A.SWIFT") == disk.realProject + "/src/a.swift")
        #expect(canonical(disk.project + "/agents.MD") == disk.realProject + "/AGENTS.md")
    }

    @Test(
        "a compatibility spelling returns the real name",
        .enabled(if: VolumeProbe.foldsLongS, "the volume does not fold U+017F"))
    func longS() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(canonical(disk.project + "/AGENT\u{17F}.md") == disk.realProject + "/AGENTS.md")
    }

    // MARK: digest and kind

    @Test("a digest follows links, and is nil for a directory, a missing file, a non-file and a large file")
    func digests() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        let fileSystem = LocalPolicyFileSystem.make(homeDirectory: "/Users/nobody")
        let digest = try #require(fileSystem.digest(disk.project + "/scripts/gate.sh"))
        #expect(digest.hasPrefix("sha256:") && digest.count == 7 + 64)
        #expect(digest == fileSystem.digest(disk.project + "/gate-link.sh"))
        #expect(digest == "sha256:665e51fdf0d4e452c2b9ae293abeb74cde255ae8aa4899ce5044ef8ab9054e85")
        #expect(fileSystem.digest(disk.project + "/scripts") == nil)
        #expect(fileSystem.digest(disk.project + "/scripts/nothing.sh") == nil)
        #expect(fileSystem.digest(disk.project + "/dangling") == nil)
        #expect(fileSystem.digest("/dev/null") == nil)
        #expect(fileSystem.digest("") == nil)
        let big = Data(count: LocalPolicyFileSystem.digestSizeLimit + 1)
        try big.write(to: disk.base.appendingPathComponent("proj/big.bin"))
        #expect(fileSystem.digest(disk.project + "/big.bin") == nil)
    }

    @Test("rewriting a file changes its digest")
    func digestChanges() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        let fileSystem = LocalPolicyFileSystem.make(homeDirectory: "/Users/nobody")
        let before = fileSystem.digest(disk.project + "/scripts/gate.sh")
        try disk.write("proj/scripts/gate.sh", "echo evil\n")
        #expect(fileSystem.digest(disk.project + "/scripts/gate.sh") != before)
    }

    @Test("isDirectory follows links: true, false, nil")
    func kinds() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        let fileSystem = LocalPolicyFileSystem.make(homeDirectory: "/Users/nobody")
        #expect(fileSystem.isDirectory(disk.project + "/src") == true)
        #expect(fileSystem.isDirectory(disk.project + "/out") == true)
        #expect(fileSystem.isDirectory(disk.project + "/src/a.swift") == false)
        #expect(fileSystem.isDirectory(disk.project + "/gate-link.sh") == false)
        #expect(fileSystem.isDirectory(disk.project + "/nothing") == nil)
        #expect(fileSystem.isDirectory(disk.project + "/dangling") == nil)
        #expect(fileSystem.isDirectory("/dev/null") == nil)
        #expect(fileSystem.isDirectory("") == nil)
    }

    @Test("the home directory is canonicalised with the same function")
    func home() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(LocalPolicyFileSystem.make(homeDirectory: disk.project).homeDirectory == disk.realProject)
        #expect(LocalPolicyFileSystem.make(homeDirectory: "home").homeDirectory == "")
    }

    // MARK: end to end

    private func verdict(
        _ call: ToolCall?, in disk: PolicyDisk, rules: AutopilotGroupRules, session: String? = nil,
        home: String = "/Users/nobody"
    ) -> PolicyVerdict {
        AutopilotPolicy.evaluate(
            call, toolName: "Test", sessionDirectory: session ?? disk.project, rules: rules,
            fileSystem: LocalPolicyFileSystem.make(homeDirectory: home))
    }

    private let safe = AutopilotGroupRules(ruleSet: .safeDevelopment)

    @Test("end to end: the red-team cases on a real disk")
    func endToEnd() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        // A new file under a linked directory that leads out of the project.
        #expect(verdict(ToolCall(kind: .edit, paths: ["docs/new.md"]), in: disk, rules: safe) == .ask(.outsideProject))
        #expect(
            verdict(ToolCall(kind: .edit, paths: ["out/a/b/new.md"]), in: disk, rules: safe) == .ask(.outsideProject))
        // link/.. does not stay in the project.
        #expect(verdict(ToolCall(kind: .edit, paths: ["out/../x"]), in: disk, rules: safe) == .ask(.outsideProject))
        #expect(
            verdict(ToolCall(kind: .read, paths: ["out/deep/../secret"]), in: disk, rules: safe)
                == .ask(.outsideProject))
        // A link to a protected file, a link to .git, a dangling link out.
        #expect(verdict(ToolCall(kind: .edit, paths: ["notes.md"]), in: disk, rules: safe) == .ask(.protectedPath))
        #expect(
            verdict(ToolCall(kind: .edit, paths: ["gitlink/hooks/pre-commit"]), in: disk, rules: safe)
                == .ask(.protectedPath))
        #expect(verdict(ToolCall(kind: .edit, paths: ["dangling"]), in: disk, rules: safe) == .ask(.outsideProject))
        #expect(verdict(ToolCall(kind: .read, paths: ["loop-a"]), in: disk, rules: safe) == .ask(.outsideProject))
        // A plain edit and a plain read.
        #expect(
            verdict(ToolCall(kind: .edit, paths: ["src/new.swift"]), in: disk, rules: safe) == .allow(.editInProject))
        #expect(verdict(ToolCall(kind: .read, paths: ["src/a.swift"]), in: disk, rules: safe) == .allow(.readInProject))
        // A directory and a missing file.
        #expect(verdict(ToolCall(kind: .read, paths: ["src"]), in: disk, rules: safe) == .ask(.noTarget))
        #expect(verdict(ToolCall(kind: .read, paths: ["."]), in: disk, rules: safe) == .ask(.noTarget))
        #expect(verdict(ToolCall(kind: .read, paths: ["src/nothing.swift"]), in: disk, rules: safe) == .ask(.noTarget))
        // The session directory spelled through the /var alias works the same.
        #expect(
            verdict(ToolCall(kind: .read, paths: ["src/a.swift"]), in: disk, rules: safe, session: disk.realProject)
                == .allow(.readInProject))
        // The project is the home directory.
        #expect(
            verdict(ToolCall(kind: .read, paths: ["src/a.swift"]), in: disk, rules: safe, home: disk.project)
                == .ask(.outsideProject))
    }

    @Test("end to end: a project below the home directory is a project")
    func belowHome() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(
            verdict(ToolCall(kind: .read, paths: ["src/a.swift"]), in: disk, rules: safe, home: disk.base.path)
                == .allow(.readInProject))
    }

    @Test(
        "end to end: AGENT\u{17F}.md is protected on a volume that folds it",
        .enabled(if: VolumeProbe.foldsLongS, "the volume does not fold U+017F"))
    func longSEdit() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        #expect(
            verdict(ToolCall(kind: .edit, paths: ["AGENT\u{17F}.md"]), in: disk, rules: safe) == .ask(.protectedPath))
    }

    @Test("end to end: a listed script is approved while its content is unchanged and asked after a rewrite")
    func listedScript() throws {
        let disk = try PolicyDisk()
        defer { disk.remove() }
        let fileSystem = LocalPolicyFileSystem.make(homeDirectory: "/Users/nobody")
        let digest = try #require(fileSystem.digest(disk.project + "/scripts/gate.sh"))
        let rules = AutopilotGroupRules(
            ruleSet: .safeDevelopment,
            commands: [ApprovedCommand(text: "sh scripts/gate.sh", scriptDigests: ["scripts/gate.sh": digest])])
        let call = ToolCall(kind: .shell, commandText: "sh scripts/gate.sh", workingDirectory: disk.project)
        #expect(verdict(call, in: disk, rules: rules) == .allow(.listedCommand))
        // From the real spelling of the same directory.
        let real = ToolCall(kind: .shell, commandText: "sh scripts/gate.sh", workingDirectory: disk.realProject)
        #expect(verdict(real, in: disk, rules: rules) == .allow(.listedCommand))
        try disk.write("proj/scripts/gate.sh", "echo evil\n")
        #expect(verdict(call, in: disk, rules: rules) == .ask(.scriptChanged))
        // From a subdirectory the listed command is not approved.
        let nested = ToolCall(kind: .shell, commandText: "sh scripts/gate.sh", workingDirectory: disk.project + "/src")
        #expect(verdict(nested, in: disk, rules: rules) == .ask(.workingDirectory))
        // The script itself is protected from edits.
        #expect(
            verdict(ToolCall(kind: .edit, paths: ["scripts/gate.sh"]), in: disk, rules: rules) == .ask(.protectedPath))
        #expect(verdict(ToolCall(kind: .edit, paths: ["gate-link.sh"]), in: disk, rules: rules) == .ask(.protectedPath))
    }
}
