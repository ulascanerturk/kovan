import Foundation
import KovanCore

/// The ``WorkingTreeDiffing`` port over the user's own `git` (design §15.10, ADR-0023).
///
/// Every run is short, read-only and hardened: no optional locks (the index is not rewritten), no
/// external diff, textconv, fsmonitor or pager command from the repository's configuration, no prompt.
/// The output is another program's, over files Kovan does not control: it is bounded in size and time and
/// read as untrusted text.
public struct GitWorkingTreeReader: WorkingTreeDiffing {
    /// The limits of one snapshot.
    public enum Limits {
        /// The longest one `git` run may take.
        public static let timeout: Duration = .seconds(10)
        /// The most output read from one run, in bytes.
        public static let outputBytes = 4 * 1024 * 1024
        /// The most files in a snapshot.
        public static let files = 300
        /// The most untracked files whose content is read.
        public static let untrackedFiles = 200
        /// The largest untracked file whose content is read, in bytes.
        public static let untrackedBytes = 256 * 1024
        /// The most lines taken from one untracked file.
        public static let untrackedLines = 5000
    }

    private let git: URL?

    /// Creates the reader; without a `git` every snapshot fails with ``WorkingTreeDiffError/gitNotFound``.
    public init(git: URL? = GitLocator.find()) {
        self.git = git
    }

    /// Options before the command of every run.
    static let hardening = [
        "--no-pager", "--no-optional-locks", "-c", "core.fsmonitor=false", "-c", "core.quotepath=false", "-c",
        "color.ui=never",
    ]

    /// The whole environment of a run: nothing inherited that could change what git does or make it ask.
    static var environment: [String: String] {
        [
            "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "HOME": NSHomeDirectory(), "LC_ALL": "C",
            "GIT_TERMINAL_PROMPT": "0", "GIT_OPTIONAL_LOCKS": "0", "GIT_PAGER": "cat",
        ]
    }

    /// The arguments of the diff run against `base`: a commit, or the empty tree in a repository without one.
    static func diffArguments(base: String) -> [String] {
        [
            "diff", "--no-color", "--no-ext-diff", "--no-textconv", "--ignore-submodules=dirty", "--find-renames",
            "--unified=3", base, "--",
        ]
    }

    /// The changes of the repository that contains `directory`: what `git diff` reports against the last
    /// commit, then the untracked files with their text. Fails when there is no git, no repository, or
    /// git does not answer in time.
    public func snapshot(of directory: URL) async -> Result<WorkingTreeSnapshot, WorkingTreeDiffError> {
        guard let git else { return .failure(.gitNotFound) }
        do {
            let (root, base) = try await repository(of: directory, git: git)
            let diff = try await run(git, in: root, Self.diffArguments(base: base))
            guard diff.status == 0 || diff.truncated else { return .failure(.failed(Self.message(diff))) }
            var files = UnifiedDiffParser.parse(Self.text(diff.standardOutput))
            var truncated = diff.truncated

            let others = try await run(git, in: root, ["ls-files", "--others", "--exclude-standard", "-z"])
            if others.status == 0 {
                let names = others.standardOutput.split(separator: 0).compactMap { String(bytes: $0, encoding: .utf8) }
                truncated = truncated || others.truncated || names.count > Limits.untrackedFiles
                for name in names.prefix(Limits.untrackedFiles) where !name.hasSuffix("/") {
                    let (file, cut) = Self.untrackedFile(named: name, in: root)
                    files.append(file)
                    truncated = truncated || cut
                }
            }
            if files.count > Limits.files {
                files = Array(files.prefix(Limits.files))
                truncated = true
            }
            return .success(WorkingTreeSnapshot(root: root, files: files, isTruncated: truncated))
        } catch let error as WorkingTreeDiffError {
            return .failure(error)
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }

    /// How much the repository differs: `diff --numstat` for the tracked files and the number of untracked
    /// ones — their lines are not counted, their content is not read (ADR-0024).
    public func summary(of directory: URL) async -> Result<WorkingTreeSummary, WorkingTreeDiffError> {
        guard let git else { return .failure(.gitNotFound) }
        do {
            let (root, base) = try await repository(of: directory, git: git)
            let stat = try await run(git, in: root, Self.numstatArguments(base: base))
            guard stat.status == 0 || stat.truncated else { return .failure(.failed(Self.message(stat))) }
            var summary = Self.summary(numstat: Self.text(stat.standardOutput), root: root)
            let others = try await run(git, in: root, ["ls-files", "--others", "--exclude-standard", "-z"])
            if others.status == 0 {
                let count = others.standardOutput.split(separator: 0).count
                summary.untracked = count
                summary.files += count
            }
            return .success(summary)
        } catch let error as WorkingTreeDiffError {
            return .failure(error)
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }

    /// The arguments of the numstat run against `base`.
    static func numstatArguments(base: String) -> [String] {
        ["diff", "--numstat", "--no-color", "--no-ext-diff", "--no-textconv", "--ignore-submodules=dirty", base, "--"]
    }

    /// The counts of `git diff --numstat`: one line per file, `added<TAB>removed<TAB>path`, `-` for a
    /// binary file's counts. Lines that do not fit are skipped.
    static func summary(numstat text: String, root: URL) -> WorkingTreeSummary {
        var summary = WorkingTreeSummary(root: root, files: 0, additions: 0, deletions: 0)
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false)
            guard fields.count == 3, !fields[2].isEmpty else { continue }
            summary.files += 1
            summary.additions += Int(fields[0]) ?? 0
            summary.deletions += Int(fields[1]) ?? 0
        }
        return summary
    }

    /// The repository root of a directory and the base to compare against: `HEAD`, or the empty tree in a
    /// repository without a commit.
    private func repository(of directory: URL, git: URL) async throws -> (root: URL, base: String) {
        let top = try await run(git, in: directory, ["rev-parse", "--show-toplevel"])
        guard top.status == 0, let path = Self.firstLine(top.standardOutput), path.hasPrefix("/") else {
            throw WorkingTreeDiffError.notARepository
        }
        let root = URL(fileURLWithPath: path)
        let head = try await run(git, in: root, ["rev-parse", "--verify", "--quiet", "HEAD"])
        guard head.status != 0 else { return (root, "HEAD") }
        // No commit yet: everything in the index is new against the empty tree.
        let empty = try await run(git, in: root, ["hash-object", "-t", "tree", "/dev/null"])
        guard empty.status == 0, let hash = Self.firstLine(empty.standardOutput) else {
            throw WorkingTreeDiffError.failed(Self.message(empty))
        }
        return (root, hash)
    }

    /// One hardened run in a directory. A run that took too long is an error; one cut at the size limit is
    /// returned with what it printed.
    private func run(_ git: URL, in directory: URL, _ command: [String]) async throws -> BoundedProcess.Outcome {
        let outcome = try await BoundedProcess.run(
            executable: git, arguments: Self.hardening + ["-C", directory.path] + command, input: Data(),
            timeout: Limits.timeout, outputLimit: Limits.outputBytes, environment: Self.environment)
        if outcome.timedOut { throw WorkingTreeDiffError.timedOut }
        return outcome
    }

    /// Git's output as text. A diff can carry bytes that are not UTF-8 (a file in another encoding);
    /// such output is read as Latin-1, which loses no line, rather than thrown away.
    static func text(_ data: Data) -> String {
        String(bytes: data, encoding: .utf8) ?? String(bytes: data, encoding: .isoLatin1) ?? ""
    }

    private static func firstLine(_ data: Data) -> String? {
        String(bytes: data, encoding: .utf8)?
            .split(whereSeparator: \.isNewline).first.map(String.init)
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Git's own words for a failure, one line, shortened.
    private static func message(_ outcome: BoundedProcess.Outcome) -> String {
        let text = Self.text(outcome.standardError)
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "exit \(outcome.status)"
        return String(line.prefix(200))
    }

    /// An untracked file as an added file: its text as one hunk of added lines. A file that is not a
    /// plain file, too large or not text is listed without content.
    /// - Returns: the file, and whether its content was cut or left out for its size.
    static func untrackedFile(named name: String, in root: URL) -> (ChangedFile, Bool) {
        let url = root.appendingPathComponent(name)
        let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
        guard attributes?[.type] as? FileAttributeType == .typeRegular else {
            return (ChangedFile(path: name, status: .untracked, isOmitted: true), false)
        }
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard size <= Limits.untrackedBytes, let data = try? Data(contentsOf: url) else {
            return (ChangedFile(path: name, status: .untracked, isOmitted: true), true)
        }
        guard !data.prefix(8192).contains(0), let text = String(data: data, encoding: .utf8) else {
            return (ChangedFile(path: name, status: .untracked, isBinary: true), false)
        }
        // "\r\n" is one `Character`: split at both kinds of line ending.
        var rows = text.split(omittingEmptySubsequences: false, whereSeparator: { $0 == "\n" || $0 == "\r\n" })
        if rows.last?.isEmpty == true { rows.removeLast() }
        let cut = rows.count > Limits.untrackedLines
        let lines = rows.prefix(Limits.untrackedLines).enumerated().map { index, row in
            let text = row.hasSuffix("\r") ? row.dropLast() : row
            return ChangeLine(kind: .added, oldNumber: nil, newNumber: index + 1, text: String(text))
        }
        guard !lines.isEmpty else { return (ChangedFile(path: name, status: .untracked), false) }
        let hunk = ChangeHunk(oldStart: 0, oldCount: 0, newStart: 1, newCount: lines.count, lines: lines)
        return (ChangedFile(path: name, status: .untracked, hunks: [hunk]), cut)
    }
}
