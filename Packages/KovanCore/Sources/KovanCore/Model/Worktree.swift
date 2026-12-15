import Foundation

/// A script a project keeps for its worktrees (ADR-0031): run in the session's terminal, visibly, after
/// the user saw and approved its text.
public enum WorktreeScript: String, Sendable, CaseIterable {
    /// Makes a new worktree ready (dependencies, generated files); runs before the agent starts.
    case setup
    /// Undoes what setup did outside the worktree; runs before the worktree is removed.
    case cleanup

    /// Where the script lives, relative to the working tree's root.
    public var path: String { ".kovan/worktree-\(rawValue).sh" }

    /// The largest script that is read and run, in bytes.
    public static let maximumBytes = 64 * 1024
}

/// The rules for a worktree's name and place (ADR-0031).
public enum WorktreeNaming {
    /// Why a name cannot be used.
    public enum Issue: Error, Equatable, Sendable {
        /// Nothing was typed.
        case empty
        /// Longer than ``maximumLength``.
        case tooLong
        /// Not a branch name Git accepts.
        case invalid
    }

    /// The longest name.
    public static let maximumLength = 100

    /// What is wrong with a name, or nil. The name is a branch name, so Git's rules for one apply
    /// (`git check-ref-format --branch`), checked here so the user is told before anything runs.
    public static func issue(in name: String) -> Issue? {
        guard !name.isEmpty else { return .empty }
        guard name.count <= maximumLength else { return .tooLong }
        let forbidden: Set<Character> = [" ", "~", "^", ":", "?", "*", "[", "\\"]
        let isBad =
            name.contains { forbidden.contains($0) || $0.isNewline }
            || name.unicodeScalars.contains { $0.value < 0x20 || $0.value == 0x7F }
            || name.hasPrefix("-") || name.hasPrefix("/") || name.hasSuffix("/") || name.hasSuffix(".")
            || name.hasSuffix(".lock") || name.contains("..") || name.contains("//") || name.contains("@{")
            || name == "@" || name.split(separator: "/").contains { $0.hasPrefix(".") || $0.hasSuffix(".lock") }
        return isBad ? .invalid : nil
    }

    /// Where the worktree of a name goes: beside the repository, in `<repository>-worktrees/<name>`. A `/`
    /// in the name becomes `-`, so every worktree is one folder.
    /// - Parameter mainRoot: the root of the repository's main working tree.
    public static func directory(forRepository mainRoot: URL, name: String) -> URL {
        let folder = mainRoot.lastPathComponent + "-worktrees"
        // A directory URL, like the ones the inspector makes of the paths Git reports: the two compare equal.
        return URL(
            fileURLWithPath: mainRoot.deletingLastPathComponent().path + "/" + folder + "/"
                + name.replacingOccurrences(of: "/", with: "-"), isDirectory: true)
    }
}

/// A worktree to open an agent in (ADR-0031): what is created, and the commands that create it.
///
/// Kovan runs none of these commands itself: they are put in front of the agent's own command and run in
/// the session's terminal, by the user's shell, where the user sees them and what Git answers.
public struct WorktreePlan: Sendable, Equatable {
    /// The working tree the commands start from: its commit is what a new branch is created from.
    public var repository: URL
    /// The branch, and the worktree's name.
    public var name: String
    /// The directory the worktree is created in.
    public var directory: URL
    /// Whether a local branch of that name exists: it is checked out; else a new one is created.
    public var branchExists: Bool
    /// Whether the project's setup script runs before the agent; only after the user approved its text.
    public var runsSetup: Bool

    /// Creates a plan.
    public init(repository: URL, name: String, directory: URL, branchExists: Bool, runsSetup: Bool) {
        self.repository = repository
        self.name = name
        self.directory = directory
        self.branchExists = branchExists
        self.runsSetup = runsSetup
    }

    /// The commands that create the worktree and make it ready, each as words, in order; the agent starts
    /// only if every one succeeded.
    public var preparation: [[String]] {
        var add = ["git", "-C", repository.path, "worktree", "add"]
        add += branchExists ? [directory.path, name] : ["-b", name, directory.path]
        var commands = [add, ["cd", directory.path]]
        if runsSetup { commands.append(["sh", WorktreeScript.setup.path]) }
        return commands
    }
}

/// Removing a worktree (ADR-0031): never forced, and the branch stays.
public struct WorktreeRemoval: Sendable, Equatable {
    /// The repository's main working tree, where the command runs.
    public var mainRoot: URL
    /// The worktree that goes.
    public var directory: URL
    /// Whether the project's cleanup script runs first; only after the user approved its text.
    public var runsCleanup: Bool

    /// Creates a removal.
    public init(mainRoot: URL, directory: URL, runsCleanup: Bool) {
        self.mainRoot = mainRoot
        self.directory = directory
        self.runsCleanup = runsCleanup
    }

    /// The commands, each as words, in order; a later one runs only if the earlier ones succeeded. Git
    /// refuses a worktree with changes or untracked files, and nothing here overrides that.
    public var commands: [[String]] {
        let remove = ["git", "-C", mainRoot.path, "worktree", "remove", directory.path]
        guard runsCleanup else { return [remove] }
        return [["cd", directory.path], ["sh", WorktreeScript.cleanup.path], ["cd", mainRoot.path], remove]
    }
}

/// Commands as one line for a POSIX-like shell (zsh, bash, fish 3 and later): words quoted where needed,
/// commands joined so that each runs only after the one before it succeeded.
public enum ShellLine {
    /// Quotes one word; plain words are left as they are.
    public static func quoted(_ word: String) -> String {
        let safe = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-./=:@%+,"
        if !word.isEmpty, word.allSatisfy({ safe.contains($0) }) { return word }
        return "'" + word.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// The commands on one line, joined by `&&`.
    public static func joined(_ commands: [[String]]) -> String {
        commands.map { $0.map(quoted).joined(separator: " ") }.joined(separator: " && ")
    }
}
