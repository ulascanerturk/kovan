import Foundation

/// The git branch of a working directory, read from the repository's `HEAD` file (sdd 14.4).
///
/// No `git` process is started: the reader walks up from the directory to the first `.git`, follows a
/// worktree's or submodule's `gitdir:` pointer, and reads `HEAD`. A branch gives its name, a detached
/// `HEAD` the first seven characters of the commit; anything it cannot read gives `nil`.
public enum GitBranchReader {
    /// The branch of the repository that contains `directory`, or `nil` outside a repository.
    public static func branch(at directory: URL) -> String? {
        guard let gitDirectory = gitDirectory(containing: directory) else { return nil }
        let headFile = gitDirectory.appendingPathComponent("HEAD")
        guard let head = read(headFile) else { return nil }
        return branch(fromHead: head)
    }

    /// The branch named by the contents of a `HEAD` file.
    static func branch(fromHead head: String) -> String? {
        let line = head.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = "ref: "
        if line.hasPrefix(prefix) {
            let reference = String(line.dropFirst(prefix.count))
            let heads = "refs/heads/"
            let name = reference.hasPrefix(heads) ? String(reference.dropFirst(heads.count)) : reference
            return name.isEmpty ? nil : name
        }
        let isCommit = line.count >= 7 && line.allSatisfy(\.isHexDigit)
        return isCommit ? String(line.prefix(7)) : nil
    }

    /// The git directory of the repository around `directory`: a `.git` directory, or where a `.git`
    /// file (worktree, submodule) points.
    static func gitDirectory(containing directory: URL) -> URL? {
        let fileManager = FileManager.default
        var current = directory.standardizedFileURL
        while true {
            let candidate = current.appendingPathComponent(".git")
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: candidate.path, isDirectory: &isDirectory) {
                if isDirectory.boolValue { return candidate }
                return pointedGitDirectory(candidate, relativeTo: current)
            }
            // At the root `deletingLastPathComponent()` gives `/..`, `/../..`…, never `/` again.
            if current.pathComponents.count <= 1 { return nil }
            current = current.deletingLastPathComponent()
        }
    }

    /// The directory a `.git` file names (`gitdir: <path>`), relative paths resolved against `base`.
    private static func pointedGitDirectory(_ file: URL, relativeTo base: URL) -> URL? {
        guard let contents = read(file) else { return nil }
        let prefix = "gitdir:"
        guard let line = contents.split(whereSeparator: \.isNewline).first, line.hasPrefix(prefix) else {
            return nil
        }
        let path = line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
        guard !path.isEmpty else { return nil }
        return path.hasPrefix("/")
            ? URL(fileURLWithPath: path, isDirectory: true)
            : base.appendingPathComponent(path, isDirectory: true).standardizedFileURL
    }

    /// A small text file; `HEAD` and `.git` files are a line long.
    private static func read(_ file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 4096) else { return nil }
        return String(bytes: data, encoding: .utf8)
    }
}
