import Foundation
import Testing

@testable import KovanCore

@Suite("Worktrees")
struct WorktreeTests {
    @Test(
        "names Git accepts as a branch are accepted",
        arguments: ["fix-login", "feat/palette", "v2.1", "ÖzelDal", "a", "user@host", "feat/a.b/c"])
    func goodNames(name: String) {
        #expect(WorktreeNaming.issue(in: name) == nil)
    }

    @Test(
        "names Git refuses are refused before anything runs",
        arguments: [
            "two words", "-dash", "/lead", "trail/", "dot.", "a..b", "a//b", "x.lock", "feat/.hidden", "a~1", "a^",
            "a:b", "what?", "star*", "br[acket", "back\\slash", "at@{0}", "@", "tab\there", "line\nbreak",
            "feat/x.lock/y",
        ])
    func badNames(name: String) {
        #expect(WorktreeNaming.issue(in: name) == .invalid)
    }

    @Test("an empty name and one that is too long have their own answers")
    func edges() {
        #expect(WorktreeNaming.issue(in: "") == .empty)
        #expect(WorktreeNaming.issue(in: String(repeating: "a", count: 100)) == nil)
        #expect(WorktreeNaming.issue(in: String(repeating: "a", count: 101)) == .tooLong)
    }

    @Test("a worktree goes beside its repository, one folder per name")
    func directory() {
        let root = URL(fileURLWithPath: "/Users/ada/Code/kovan")
        #expect(
            WorktreeNaming.directory(forRepository: root, name: "fix-login").path
                == "/Users/ada/Code/kovan-worktrees/fix-login")
        #expect(
            WorktreeNaming.directory(forRepository: root, name: "feat/palette/arama").path
                == "/Users/ada/Code/kovan-worktrees/feat-palette-arama")
    }

    @Test("a new branch is created from where the user is; an existing one is checked out; setup is optional")
    func preparation() {
        let repository = URL(fileURLWithPath: "/Users/ada/Code/kovan")
        let directory = URL(fileURLWithPath: "/Users/ada/Code/kovan-worktrees/fix")
        var plan = WorktreePlan(
            repository: repository, name: "fix", directory: directory, branchExists: false, runsSetup: false)
        #expect(
            plan.preparation == [
                [
                    "git", "-C", "/Users/ada/Code/kovan", "worktree", "add", "-b", "fix",
                    "/Users/ada/Code/kovan-worktrees/fix",
                ],
                ["cd", "/Users/ada/Code/kovan-worktrees/fix"],
            ])
        plan.branchExists = true
        plan.runsSetup = true
        #expect(
            plan.preparation == [
                [
                    "git", "-C", "/Users/ada/Code/kovan", "worktree", "add", "/Users/ada/Code/kovan-worktrees/fix",
                    "fix",
                ],
                ["cd", "/Users/ada/Code/kovan-worktrees/fix"], ["sh", ".kovan/worktree-setup.sh"],
            ])
    }

    @Test("removing is never forced and never touches the branch; cleanup runs first, inside the worktree")
    func removal() {
        let main = URL(fileURLWithPath: "/Users/ada/Code/kovan")
        let directory = URL(fileURLWithPath: "/Users/ada/Code/kovan-worktrees/fix")
        var removal = WorktreeRemoval(mainRoot: main, directory: directory, runsCleanup: false)
        #expect(removal.commands == [["git", "-C", main.path, "worktree", "remove", directory.path]])
        removal.runsCleanup = true
        #expect(
            removal.commands == [
                ["cd", directory.path], ["sh", ".kovan/worktree-cleanup.sh"], ["cd", main.path],
                ["git", "-C", main.path, "worktree", "remove", directory.path],
            ])
        let words = removal.commands.flatMap { $0 }
        #expect(!words.contains("--force") && !words.contains("-f") && !words.contains("branch"))
    }

    @Test("a line for the shell quotes what needs it and stops at the first failure")
    func shellLine() {
        #expect(ShellLine.quoted("plain/path-1.0") == "plain/path-1.0")
        #expect(ShellLine.quoted("iki kelime") == "'iki kelime'")
        #expect(ShellLine.quoted("it's") == #"'it'\''s'"#)
        #expect(ShellLine.quoted("") == "''")
        #expect(ShellLine.quoted("$(rm)") == "'$(rm)'")
        #expect(
            ShellLine.joined([["cd", "/tmp/a b"], ["sh", ".kovan/worktree-setup.sh"]])
                == "cd '/tmp/a b' && sh .kovan/worktree-setup.sh")
    }

    @Test("only a linked worktree that is clean and merged is worth removing")
    func removable() {
        let main = URL(fileURLWithPath: "/r/kovan")
        let linked = WorktreeRepository(
            root: URL(fileURLWithPath: "/r/kovan-worktrees/fix"), mainRoot: main, branch: "fix")
        #expect(linked.isLinked)
        #expect(WorktreeState(repository: linked, isClean: true, isMerged: true).isRemovable)
        #expect(!WorktreeState(repository: linked, isClean: false, isMerged: true).isRemovable)
        #expect(!WorktreeState(repository: linked, isClean: true, isMerged: false).isRemovable)
        let own = WorktreeRepository(root: main, mainRoot: main, branch: "main")
        #expect(!own.isLinked && !WorktreeState(repository: own, isClean: true, isMerged: true).isRemovable)
    }
}
