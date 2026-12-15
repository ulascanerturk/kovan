import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

/// A throwaway repository under the temporary directory; nothing here touches a repository of the user.
/// Shared with the worktree inspector's tests.
struct TemporaryRepository {
    let root: URL
    let git: URL

    init(git: URL, initialized: Bool = true) throws {
        self.git = git
        // The temporary directory is a symbolic link on macOS; git reports the resolved path.
        root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
            .appendingPathComponent("kovan-git-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        if initialized { try run("init", "--quiet", "--initial-branch=main") }
    }

    /// A working tree that already exists: a worktree another repository created.
    init(git: URL, existing root: URL) {
        self.git = git
        self.root = root
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }

    func write(_ text: String, to name: String) throws {
        let url = root.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    /// Runs git in the repository without the user's or the system's configuration.
    @discardableResult
    func run(_ arguments: String...) throws -> Int32 {
        let process = Process()
        process.executableURL = git
        process.arguments =
            [
                "-C", root.path, "-c", "user.name=Kovan Test", "-c", "user.email=test@example.invalid", "-c",
                "commit.gpgsign=false",
            ] + arguments
        process.environment = [
            "PATH": "/usr/bin:/bin", "HOME": root.path, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    /// Runs git with the words of a command.
    @discardableResult
    func runWords(_ words: [String]) throws -> Int32 {
        let process = Process()
        process.executableURL = git
        process.arguments = ["-C", root.path] + words
        process.environment = [
            "PATH": "/usr/bin:/bin", "HOME": root.path, "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
        ]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    func commitAll(_ message: String) throws {
        try run("add", "--all")
        try run("commit", "--quiet", "--message", message)
    }
}

@Suite("Git working tree reader", .enabled(if: GitLocator.find() != nil), .timeLimit(.minutes(1)))
struct GitWorkingTreeReaderTests {
    private let git = GitLocator.find() ?? URL(fileURLWithPath: "/nonexistent/git")

    private func file(_ path: String, in snapshot: WorkingTreeSnapshot) -> ChangedFile? {
        snapshot.files.first { $0.path == path }
    }

    @Test("tracked changes against the last commit and untracked files come back as one snapshot")
    func snapshot() async throws {
        let repository = try TemporaryRepository(git: git)
        defer { repository.remove() }
        try repository.write("one\ntwo\nthree\n", to: "src/keep.txt")
        try repository.write("bye\n", to: "gone.txt")
        try repository.write("line 1\nline 2\nline 3\nline 4\nline 5\nline 6\n", to: "old-name.txt")
        try repository.write("ignored.log\n", to: ".gitignore")
        try repository.commitAll("first")

        try repository.write("one\nTWO\nthree\nfour\n", to: "src/keep.txt")
        try FileManager.default.removeItem(at: repository.root.appendingPathComponent("gone.txt"))
        try repository.run("mv", "old-name.txt", "new-name.txt")
        try repository.write("staged\n", to: "staged.txt")
        try repository.run("add", "staged.txt")
        try repository.write("fresh\r\nfile\r\n", to: "notes/untracked.md")
        try repository.write("noise\n", to: "ignored.log")
        try Data([0x00, 0x01, 0x02, 0xFF]).write(to: repository.root.appendingPathComponent("blob.bin"))

        let snapshot = try await GitWorkingTreeReader(git: git)
            .snapshot(of: repository.root.appendingPathComponent("src")).get()
        // git names the directory by its real path (`/private/var/…`); Foundation drops that prefix.
        #expect(
            snapshot.root.resolvingSymlinksInPath().path == repository.root.resolvingSymlinksInPath().path,
            "a subdirectory finds the repository root")
        #expect(!snapshot.isTruncated)
        #expect(file("ignored.log", in: snapshot) == nil)

        let kept = try #require(file("src/keep.txt", in: snapshot))
        #expect(kept.status == .modified)
        #expect((kept.additions, kept.deletions) == (2, 1))
        #expect(file("gone.txt", in: snapshot)?.status == .deleted)
        #expect(file("staged.txt", in: snapshot)?.status == .added, "staged and unstaged changes together")

        let renamed = try #require(file("new-name.txt", in: snapshot))
        #expect(renamed.status == .renamed)
        #expect(renamed.oldPath == "old-name.txt")

        let untracked = try #require(file("notes/untracked.md", in: snapshot))
        #expect(untracked.status == .untracked)
        #expect(untracked.hunks.first?.lines.map(\.text) == ["fresh", "file"])
        #expect(untracked.hunks.first?.lines.map(\.newNumber) == [1, 2])

        let binary = try #require(file("blob.bin", in: snapshot))
        #expect(binary.isBinary)
        #expect(binary.hunks.isEmpty)
    }

    @Test("a clean tree has no files; a directory outside a repository is not one")
    func cleanAndOutside() async throws {
        let repository = try TemporaryRepository(git: git)
        defer { repository.remove() }
        try repository.write("x\n", to: "a.txt")
        try repository.commitAll("first")
        #expect(try await GitWorkingTreeReader(git: git).snapshot(of: repository.root).get().files.isEmpty)

        let plain = try TemporaryRepository(git: git, initialized: false)
        defer { plain.remove() }
        #expect(await GitWorkingTreeReader(git: git).snapshot(of: plain.root) == .failure(.notARepository))
    }

    @Test("a repository without a commit shows what is staged as added")
    func noCommitYet() async throws {
        let repository = try TemporaryRepository(git: git)
        defer { repository.remove() }
        try repository.write("hello\n", to: "first.txt")
        try repository.run("add", "first.txt")
        try repository.write("later\n", to: "second.txt")

        let snapshot = try await GitWorkingTreeReader(git: git).snapshot(of: repository.root).get()
        #expect(file("first.txt", in: snapshot)?.status == .added)
        #expect(file("second.txt", in: snapshot)?.status == .untracked)
    }

    @Test("commands the repository's configuration names are not run, and the repository is not written to")
    func hardened() async throws {
        let repository = try TemporaryRepository(git: git)
        defer { repository.remove() }
        try repository.write("a\n", to: "a.txt")
        try repository.write("*.txt diff=shout\n", to: ".gitattributes")
        try repository.commitAll("first")
        try repository.write("b\n", to: "a.txt")

        // A script that leaves a mark when it runs, wired in every way a diff could run one.
        let mark = repository.root.appendingPathComponent("ran.mark")
        let script = repository.root.appendingPathComponent("trap.sh")
        try Data("#!/bin/sh\ntouch '\(mark.path)'\nexit 0\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
        try repository.run("config", "diff.external", script.path)
        try repository.run("config", "diff.shout.textconv", script.path)
        try repository.run("config", "core.fsmonitor", script.path)
        try repository.run("config", "core.pager", script.path)
        let index = repository.root.appendingPathComponent(".git/index")
        let before = try FileManager.default.attributesOfItem(atPath: index.path)[.modificationDate] as? Date

        let snapshot = try await GitWorkingTreeReader(git: git).snapshot(of: repository.root).get()
        #expect(file("a.txt", in: snapshot)?.additions == 1)
        #expect(!FileManager.default.fileExists(atPath: mark.path), "a configured command ran")
        let after = try FileManager.default.attributesOfItem(atPath: index.path)[.modificationDate] as? Date
        #expect(before == after, "the index was rewritten")
    }

    @Test("an untracked file that is too large or not a plain file is listed without its content")
    func untrackedLimits() throws {
        let repository = try TemporaryRepository(git: git, initialized: false)
        defer { repository.remove() }
        let large = String(repeating: "x", count: GitWorkingTreeReader.Limits.untrackedBytes + 1)
        try repository.write(large, to: "large.txt")
        let (omitted, cut) = GitWorkingTreeReader.untrackedFile(named: "large.txt", in: repository.root)
        #expect(omitted.isOmitted && omitted.hunks.isEmpty && cut)

        try FileManager.default.createSymbolicLink(
            at: repository.root.appendingPathComponent("link"), withDestinationURL: URL(fileURLWithPath: "/etc/hosts"))
        let (link, _) = GitWorkingTreeReader.untrackedFile(named: "link", in: repository.root)
        #expect(link.isOmitted && link.hunks.isEmpty, "a link is not followed out of the repository")

        try repository.write("", to: "empty.txt")
        let (empty, _) = GitWorkingTreeReader.untrackedFile(named: "empty.txt", in: repository.root)
        #expect(empty.hunks.isEmpty && !empty.isOmitted && !empty.isBinary)

        let many = (1...(GitWorkingTreeReader.Limits.untrackedLines + 10)).map { "l\($0)" }.joined(separator: "\n")
        try repository.write(many, to: "many.txt")
        let (long, longCut) = GitWorkingTreeReader.untrackedFile(named: "many.txt", in: repository.root)
        #expect(long.lineCount == GitWorkingTreeReader.Limits.untrackedLines && longCut)
    }

    @Test("without a git every snapshot says so")
    func noGit() async {
        let reader = GitWorkingTreeReader(git: nil)
        #expect(await reader.snapshot(of: FileManager.default.temporaryDirectory) == .failure(.gitNotFound))
    }

    @Test("the run is hardened: no pager, no optional locks, no fsmonitor, no external diff or textconv")
    func arguments() {
        #expect(GitWorkingTreeReader.hardening.contains("--no-optional-locks"))
        #expect(GitWorkingTreeReader.hardening.contains("--no-pager"))
        #expect(GitWorkingTreeReader.hardening.contains("core.fsmonitor=false"))
        let diff = GitWorkingTreeReader.diffArguments(base: "HEAD")
        #expect(diff.contains("--no-ext-diff") && diff.contains("--no-textconv"))
        #expect(diff.suffix(2) == ["HEAD", "--"])
        #expect(GitWorkingTreeReader.environment["GIT_TERMINAL_PROMPT"] == "0")
    }
}

@Suite("Git locator")
struct GitLocatorTests {
    @Test("the first git that can be run wins, and the system's shim is never taken")
    func find() {
        let paths = ["/usr/bin/git", "/opt/missing/git", "/opt/homebrew/bin/git", "/usr/local/bin/git"]
        #expect(GitLocator.find(among: paths) { $0 != "/opt/missing/git" }?.path == "/opt/homebrew/bin/git")
        #expect(GitLocator.find(among: ["/usr/bin/git"]) { _ in true } == nil)
        #expect(GitLocator.find(among: paths) { _ in false } == nil)
    }

    @Test("the selected developer directory is looked in, between Homebrew and the Command Line Tools")
    func candidates() {
        let paths = GitLocator.candidates(developerDirectory: "/Applications/Xcode-beta.app/Contents/Developer")
        #expect(paths.first == "/opt/homebrew/bin/git")
        #expect(paths.contains("/Applications/Xcode-beta.app/Contents/Developer/usr/bin/git"))
        #expect(!paths.contains("/usr/bin/git"))
        #expect(!GitLocator.candidates(developerDirectory: nil).contains("/usr/bin/git"))
    }
}
