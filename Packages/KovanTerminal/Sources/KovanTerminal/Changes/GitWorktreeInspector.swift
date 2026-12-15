import Foundation
import KovanCore

/// The ``WorktreeInspecting`` port over the user's own `git` (ADR-0031).
///
/// Read-only and hardened like ``GitWorkingTreeReader`` (ADR-0023): short runs, no optional locks, nothing
/// from the repository's configuration that could run a program, bounded in size and time. Nothing here
/// creates or removes a worktree — that happens in the session's terminal.
public struct GitWorktreeInspector: WorktreeInspecting {
    /// The longest one `git` run may take.
    static let timeout: Duration = .seconds(5)
    /// The most output read from a run that is not a script, in bytes.
    static let outputBytes = 256 * 1024

    private let git: URL?

    /// Creates the inspector; without a `git` every answer is ``WorktreeError/gitNotFound`` or "no".
    public init(git: URL? = GitLocator.find()) {
        self.git = git
    }

    /// The working tree a directory is in and the repository's main one: `rev-parse --show-toplevel`, the
    /// first entry of `worktree list` and the branch `HEAD` points at.
    public func repository(of directory: URL) async -> Result<WorktreeRepository, WorktreeError> {
        guard let git else { return .failure(.gitNotFound) }
        do {
            let top = try await run(git, in: directory, ["rev-parse", "--show-toplevel"])
            guard top.status == 0, let path = Self.firstLine(top.standardOutput), path.hasPrefix("/") else {
                return .failure(.notARepository)
            }
            let root = URL(fileURLWithPath: path, isDirectory: true)
            let list = try await run(git, in: root, ["worktree", "list", "--porcelain"])
            guard list.status == 0, let main = Self.mainRoot(porcelain: GitWorkingTreeReader.text(list.standardOutput))
            else { return .failure(.failed(Self.message(list))) }
            let head = try await run(git, in: root, ["symbolic-ref", "--quiet", "--short", "HEAD"])
            let branch = head.status == 0 ? Self.firstLine(head.standardOutput) : nil
            return .success(WorktreeRepository(root: root, mainRoot: main, branch: branch))
        } catch let error as WorktreeError {
            return .failure(error)
        } catch {
            return .failure(.failed(error.localizedDescription))
        }
    }

    /// Whether `refs/heads/<name>` exists. A name Git would not accept is never asked about.
    public func branchExists(_ name: String, in repository: URL) async -> Bool {
        guard let git, WorktreeNaming.issue(in: name) == nil else { return false }
        return (try? await hash(of: "refs/heads/\(name)", git, in: repository)) != nil
    }

    /// The script as committed at a revision (`git show <revision>:<path>`).
    public func script(_ script: WorktreeScript, at revision: String, in repository: URL) async -> String? {
        guard let git, !revision.hasPrefix("-") else { return nil }
        // One byte more than allowed is asked for: a cut answer means the script is too large.
        guard
            let shown = try? await run(
                git, in: repository, ["show", "\(revision):\(script.path)"], limit: WorktreeScript.maximumBytes + 1),
            shown.status == 0, !shown.truncated
        else { return nil }
        return Self.scriptText(shown.standardOutput)
    }

    /// The script as the file is in a working tree now; a link or a directory in its place is not read.
    public func script(_ script: WorktreeScript, inWorktree root: URL) async -> String? {
        let file = root.appendingPathComponent(script.path)
        let attributes = try? FileManager.default.attributesOfItem(atPath: file.path)
        guard attributes?[.type] as? FileAttributeType == .typeRegular,
            let size = (attributes?[.size] as? NSNumber)?.intValue, size <= WorktreeScript.maximumBytes,
            let data = try? Data(contentsOf: file)
        else { return nil }
        return Self.scriptText(data)
    }

    /// Whether a linked worktree is clean (`status --porcelain`) and its branch merged. For the main
    /// working tree only where it is: nothing is removable there, so nothing more is read.
    public func state(of directory: URL) async -> Result<WorktreeState, WorktreeError> {
        guard let git else { return .failure(.gitNotFound) }
        switch await repository(of: directory) {
        case .failure(let error):
            return .failure(error)
        case .success(let repository):
            guard repository.isLinked else {
                return .success(WorktreeState(repository: repository, isClean: false, isMerged: false))
            }
            do {
                let status = try await run(git, in: repository.root, ["status", "--porcelain"])
                let isClean = status.status == 0 && !status.truncated && status.standardOutput.isEmpty
                let isMerged = try await isMerged(repository, git)
                return .success(WorktreeState(repository: repository, isClean: isClean, isMerged: isMerged))
            } catch let error as WorktreeError {
                return .failure(error)
            } catch {
                return .failure(.failed(error.localizedDescription))
            }
        }
    }

    // MARK: Merged

    /// Whether the worktree's branch moved since it was created and all of it is in what the main working
    /// tree has checked out: its tip is an ancestor of that commit, or — after a squash merge — the two
    /// have the same tree. A branch that never moved is new, not merged.
    private func isMerged(_ repository: WorktreeRepository, _ git: URL) async throws -> Bool {
        guard let branch = repository.branch,
            let tip = try await hash(of: "refs/heads/\(branch)", git, in: repository.root),
            let main = try await hash(of: "HEAD", git, in: repository.mainRoot)
        else { return false }
        let reflog = try await run(git, in: repository.root, ["reflog", "show", "--format=%H", "refs/heads/\(branch)"])
        guard reflog.status == 0, reflog.standardOutput.split(separator: UInt8(ascii: "\n")).count > 1 else {
            return false
        }
        let ancestor = try await run(git, in: repository.root, ["merge-base", "--is-ancestor", tip, main])
        if ancestor.status == 0 { return true }
        guard let ours = try await hash(of: "\(tip)^{tree}", git, in: repository.root),
            let theirs = try await hash(of: "\(main)^{tree}", git, in: repository.root)
        else { return false }
        return ours == theirs
    }

    // MARK: Runs

    private func hash(of revision: String, _ git: URL, in directory: URL) async throws -> String? {
        let parsed = try await run(git, in: directory, ["rev-parse", "--verify", "--quiet", revision])
        return parsed.status == 0 ? Self.firstLine(parsed.standardOutput) : nil
    }

    private func run(_ git: URL, in directory: URL, _ command: [String], limit: Int = outputBytes) async throws
        -> BoundedProcess.Outcome
    {
        let outcome = try await BoundedProcess.run(
            executable: git, arguments: GitWorkingTreeReader.hardening + ["-C", directory.path] + command,
            input: Data(), timeout: Self.timeout, outputLimit: limit, environment: GitWorkingTreeReader.environment)
        if outcome.timedOut { throw WorktreeError.timedOut }
        return outcome
    }

    // MARK: Reading

    /// The first entry of `git worktree list --porcelain`: the main working tree (or the bare repository).
    static func mainRoot(porcelain text: String) -> URL? {
        guard let line = text.split(whereSeparator: \.isNewline).first, line.hasPrefix("worktree /") else { return nil }
        return URL(fileURLWithPath: String(line.dropFirst("worktree ".count)), isDirectory: true)
    }

    /// A script's bytes as text; nil for something that is not text.
    static func scriptText(_ data: Data) -> String? {
        guard !data.contains(0) else { return nil }
        return String(bytes: data, encoding: .utf8)
    }

    private static func firstLine(_ data: Data) -> String? {
        String(bytes: data, encoding: .utf8)?
            .split(whereSeparator: \.isNewline).first.map(String.init)
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func message(_ outcome: BoundedProcess.Outcome) -> String {
        let text = GitWorkingTreeReader.text(outcome.standardError)
        let line = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? "exit \(outcome.status)"
        return String(line.prefix(200))
    }
}
