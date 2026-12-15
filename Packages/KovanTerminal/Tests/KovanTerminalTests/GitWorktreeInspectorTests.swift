import Foundation
import KovanCore
import Testing

@testable import KovanTerminal

/// The inspector against real repositories under the temporary directory. The worktrees are created by
/// the same commands Kovan puts in a session's terminal (``WorktreePlan``).
@Suite("Git worktree inspector", .enabled(if: GitLocator.find() != nil), .timeLimit(.minutes(1)))
struct GitWorktreeInspectorTests {
    private let git = GitLocator.find() ?? URL(fileURLWithPath: "/nonexistent/git")

    /// A repository with one commit and a project setup script, and where its worktrees go.
    private func makeRepository() throws -> TemporaryRepository {
        let repository = try TemporaryRepository(git: git)
        try repository.write("echo kur\n", to: ".kovan/worktree-setup.sh")
        try repository.write("bir\n", to: "a.txt")
        try repository.commitAll("ilk")
        return repository
    }

    private func cleanUp(_ repository: TemporaryRepository) {
        try? FileManager.default.removeItem(
            at: WorktreeNaming.directory(forRepository: repository.root, name: "x")
                .deletingLastPathComponent())
        repository.remove()
    }

    /// Runs the plan's `git worktree add` the way the terminal would, and returns the worktree.
    private func addWorktree(_ name: String, to repository: TemporaryRepository, branchExists: Bool = false) throws
        -> TemporaryRepository
    {
        let directory = WorktreeNaming.directory(forRepository: repository.root, name: name)
        let plan = WorktreePlan(
            repository: repository.root, name: name, directory: directory, branchExists: branchExists,
            runsSetup: false)
        let add = try #require(plan.preparation.first)
        #expect(Array(add.prefix(3)) == ["git", "-C", repository.root.path])
        #expect(try repository.runWords(Array(add.dropFirst(3))) == 0)
        return TemporaryRepository(git: git, existing: directory)
    }

    @Test("a directory outside a repository is not one; the main working tree is its own root")
    func repository() async throws {
        let inspector = GitWorktreeInspector(git: git)
        let outside = try TemporaryRepository(git: git, initialized: false)
        defer { outside.remove() }
        #expect(await inspector.repository(of: outside.root) == .failure(.notARepository))
        #expect(await GitWorktreeInspector(git: nil).repository(of: outside.root) == .failure(.gitNotFound))

        let repository = try makeRepository()
        defer { cleanUp(repository) }
        let nested = repository.root.appendingPathComponent(".kovan")
        let found = try await inspector.repository(of: nested).get()
        #expect(found == WorktreeRepository(root: repository.root, mainRoot: repository.root, branch: "main"))
        #expect(!found.isLinked)
        let state = try await inspector.state(of: repository.root).get()
        #expect(!state.isRemovable)
    }

    @Test("a worktree created by the plan is linked to its repository, on its own branch")
    func linked() async throws {
        let inspector = GitWorktreeInspector(git: git)
        let repository = try makeRepository()
        defer { cleanUp(repository) }
        #expect(await inspector.branchExists("main", in: repository.root))
        #expect(!(await inspector.branchExists("fix/login", in: repository.root)))
        #expect(!(await inspector.branchExists("--all", in: repository.root)))

        let worktree = try addWorktree("fix/login", to: repository)
        #expect(worktree.root.lastPathComponent == "fix-login")
        let found = try await inspector.repository(of: worktree.root).get()
        #expect(found == WorktreeRepository(root: worktree.root, mainRoot: repository.root, branch: "fix/login"))
        #expect(found.isLinked)
        #expect(await inspector.branchExists("fix/login", in: repository.root))

        // An existing branch is checked out instead of created.
        try repository.run("branch", "eski")
        let old = try addWorktree("eski", to: repository, branchExists: true)
        #expect(try await inspector.repository(of: old.root).get().branch == "eski")
    }

    @Test("a new worktree is not merged; one whose commits are in the main branch is, while it is clean")
    func merged() async throws {
        let inspector = GitWorktreeInspector(git: git)
        let repository = try makeRepository()
        defer { cleanUp(repository) }
        let worktree = try addWorktree("fix", to: repository)

        var state = try await inspector.state(of: worktree.root).get()
        #expect(state.isClean && !state.isMerged, "a branch that never moved is new, not merged")

        try worktree.write("iki\n", to: "a.txt")
        state = try await inspector.state(of: worktree.root).get()
        #expect(!state.isClean && !state.isRemovable)
        try worktree.commitAll("düzeltme")
        state = try await inspector.state(of: worktree.root).get()
        #expect(state.isClean && !state.isMerged, "committed but not in the main branch")

        try repository.run("merge", "--quiet", "--ff-only", "fix")
        state = try await inspector.state(of: worktree.root).get()
        #expect(state.isRemovable)

        try worktree.write("yeni\n", to: "untracked.txt")
        state = try await inspector.state(of: worktree.root).get()
        #expect(state.isMerged && !state.isClean, "an untracked file keeps git from removing the worktree")
    }

    @Test("a squash merge is recognised while the two branches hold the same files")
    func squash() async throws {
        let inspector = GitWorktreeInspector(git: git)
        let repository = try makeRepository()
        defer { cleanUp(repository) }
        let worktree = try addWorktree("ozellik", to: repository)
        try worktree.write("iki\n", to: "a.txt")
        try worktree.commitAll("bir")
        try worktree.write("üç\n", to: "b.txt")
        try worktree.commitAll("iki")
        #expect(try await inspector.state(of: worktree.root).get().isMerged == false)

        try repository.run("merge", "--quiet", "--squash", "ozellik")
        try repository.run("commit", "--quiet", "--message", "ozellik (squash)")
        #expect(try await inspector.state(of: worktree.root).get().isRemovable)

        // Once the main branch moves on, ancestry cannot tell any more: no suggestion, never a wrong one.
        try repository.write("dört\n", to: "c.txt")
        try repository.commitAll("sonra")
        #expect(try await inspector.state(of: worktree.root).get().isMerged == false)
    }

    /// Runs a command line the way a session's terminal does, in one shell, and returns what it printed.
    private func runLine(_ line: String, shell: String, in directory: URL) throws -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: shell)
        process.arguments = ["-c", line]
        process.currentDirectoryURL = directory
        process.environment = [
            "PATH": git.deletingLastPathComponent().path + ":/usr/bin:/bin", "HOME": directory.path,
            "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
        ]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(bytes: data, encoding: .utf8) ?? "")
    }

    @Test(
        "the line Kovan puts in a terminal creates the worktree, enters it, runs setup and only then the agent",
        arguments: ["/bin/zsh", "/bin/bash", "/bin/sh"])
    func terminalLine(shell: String) throws {
        let repository = try makeRepository()
        defer { cleanUp(repository) }
        try repository.write("echo kuruldu > kurulum.txt\n", to: ".kovan/worktree-setup.sh")
        try repository.commitAll("kurulum")
        let directory = WorktreeNaming.directory(forRepository: repository.root, name: "iki kelime'li")
        let plan = WorktreePlan(
            repository: repository.root, name: "fix", directory: directory, branchExists: false, runsSetup: true)
        // `pwd` stands in for the agent.
        let line = ShellLine.joined(plan.preparation) + " && exec pwd"
        let first = try runLine(line, shell: shell, in: repository.root)
        #expect(first.status == 0)
        // Git says what it did first; the last line is the stand-in agent's.
        #expect(first.output.split(whereSeparator: \.isNewline).last.map(String.init) == directory.path)
        #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent("kurulum.txt").path))

        // A second time git refuses (the branch and the folder exist): nothing after it runs.
        let second = try runLine(line, shell: shell, in: repository.root)
        #expect(second.status != 0 && second.output.isEmpty, "the agent does not start")

        // Removing: git refuses while setup's file is untracked, and nothing is forced.
        let removal = WorktreeRemoval(mainRoot: repository.root, directory: directory, runsCleanup: false)
        #expect(try runLine(ShellLine.joined(removal.commands), shell: shell, in: repository.root).status != 0)
        #expect(FileManager.default.fileExists(atPath: directory.path))
        try FileManager.default.removeItem(at: directory.appendingPathComponent("kurulum.txt"))
        #expect(try runLine(ShellLine.joined(removal.commands), shell: shell, in: repository.root).status == 0)
        #expect(!FileManager.default.fileExists(atPath: directory.path))
        #expect(try repository.run("rev-parse", "--verify", "--quiet", "refs/heads/fix") == 0, "the branch stays")
    }

    @Test("a project script is read as committed and as it is in a worktree; too large or binary is none")
    func scripts() async throws {
        let inspector = GitWorktreeInspector(git: git)
        let repository = try makeRepository()
        defer { cleanUp(repository) }
        #expect(await inspector.script(.setup, at: "HEAD", in: repository.root) == "echo kur\n")
        #expect(await inspector.script(.cleanup, at: "HEAD", in: repository.root) == nil)
        #expect(await inspector.script(.setup, at: "refs/heads/yok", in: repository.root) == nil)
        #expect(await inspector.script(.setup, at: "--output=/tmp/x", in: repository.root) == nil)

        // What is committed counts, not what is being edited.
        try repository.write("echo değişti\n", to: ".kovan/worktree-setup.sh")
        try repository.write("echo temizle\n", to: ".kovan/worktree-cleanup.sh")
        #expect(await inspector.script(.setup, at: "HEAD", in: repository.root) == "echo kur\n")
        #expect(await inspector.script(.setup, inWorktree: repository.root) == "echo değişti\n")
        #expect(await inspector.script(.cleanup, inWorktree: repository.root) == "echo temizle\n")

        try repository.write(
            String(repeating: "#", count: WorktreeScript.maximumBytes + 1), to: ".kovan/worktree-setup.sh")
        #expect(await inspector.script(.setup, inWorktree: repository.root) == nil)
        try repository.commitAll("büyük")
        #expect(await inspector.script(.setup, at: "HEAD", in: repository.root) == nil)
    }
}
