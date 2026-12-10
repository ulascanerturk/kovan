import Foundation
import Testing

@testable import KovanTerminal

/// The branch comes from the repository's `HEAD` file, without running git (sdd 14.4).
@Suite("Git branch reader")
struct GitBranchReaderTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("kovan-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    @Test("a branch, from the repository root and from a directory inside it")
    func branchFromHead() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("ref: refs/heads/fix/login-timeout\n", to: root.appendingPathComponent(".git/HEAD"))
        let nested = root.appendingPathComponent("Sources/App", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)

        #expect(GitBranchReader.branch(at: root) == "fix/login-timeout")
        #expect(GitBranchReader.branch(at: nested) == "fix/login-timeout")
    }

    @Test("a detached HEAD gives the short commit")
    func detachedHead() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try write("83f727e5c1d0a9b8e7f6a5b4c3d2e1f0a9b8c7d6\n", to: root.appendingPathComponent(".git/HEAD"))
        #expect(GitBranchReader.branch(at: root) == "83f727e")
    }

    @Test("a worktree's .git file points at its git directory, relative or absolute")
    func worktree() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let main = root.appendingPathComponent("main")
        try write("ref: refs/heads/main\n", to: main.appendingPathComponent(".git/HEAD"))
        try write(
            "ref: refs/heads/feat/palette\n", to: main.appendingPathComponent(".git/worktrees/palette/HEAD"))
        let absolute = root.appendingPathComponent("palette")
        try write(
            "gitdir: \(main.appendingPathComponent(".git/worktrees/palette").path)\n",
            to: absolute.appendingPathComponent(".git"))
        let relative = root.appendingPathComponent("relative")
        try write("gitdir: ../main/.git/worktrees/palette\n", to: relative.appendingPathComponent(".git"))

        #expect(GitBranchReader.branch(at: absolute) == "feat/palette")
        #expect(GitBranchReader.branch(at: relative) == "feat/palette")
    }

    @Test("outside a repository, or with an unreadable HEAD, there is no branch")
    func noRepository() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(GitBranchReader.branch(at: root) == nil)
        try write("garbage\n", to: root.appendingPathComponent(".git/HEAD"))
        #expect(GitBranchReader.branch(at: root) == nil)
    }

    @Test(
        "HEAD contents",
        arguments: [
            ("ref: refs/heads/main", "main"),
            ("ref: refs/remotes/origin/x", "refs/remotes/origin/x"),
            ("ref: ", nil),
            ("abc", nil),
        ])
    func headContents(_ head: String, _ expected: String?) {
        #expect(GitBranchReader.branch(fromHead: head) == expected)
    }
}
