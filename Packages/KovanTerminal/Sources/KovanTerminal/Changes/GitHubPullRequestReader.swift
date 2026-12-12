import Foundation
import KovanCore

/// The ``PullRequestLookup`` port over the user's own `gh` (ADR-0024).
///
/// This file is the only place in Kovan that runs `gh`. It reaches GitHub with the user's own sign-in;
/// Kovan reads no token. The app calls it only while the user has turned the feature on.
public struct GitHubPullRequestReader: PullRequestLookup {
    /// The longest one run may take.
    static let timeout: Duration = .seconds(10)
    /// The most output read.
    static let outputBytes = 64 * 1024
    /// The longest title kept.
    static let titleLimit = 200

    private let gh: URL?
    private let git: URL?

    /// Creates the reader; without a `gh` there is never a pull request.
    public init(gh: URL? = GitHubPullRequestReader.findCLI(), git: URL? = GitLocator.find()) {
        self.gh = gh
        self.git = git
    }

    /// Where `gh` is looked for: Homebrew on Apple silicon, then on Intel.
    static let candidates = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh"]

    /// The first `gh` that can be run; nil when there is none.
    public static func findCLI() -> URL? {
        candidates.first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    /// The variables `gh` runs with: a path where it finds git, the user's home for its own sign-in, the
    /// `GH_*` / `GITHUB_TOKEN` variables Kovan itself has (never read, only passed on), and no prompt,
    /// spinner, colour or update notice.
    static func environment(inherited: [String: String], git: URL?) -> [String: String] {
        var path = ["/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"]
        if let directory = git?.deletingLastPathComponent().path { path.insert(directory, at: 0) }
        var environment = [
            "PATH": path.joined(separator: ":"), "HOME": NSHomeDirectory(), "LC_ALL": "C",
            "GH_PROMPT_DISABLED": "1", "GH_NO_UPDATE_NOTIFIER": "1", "GH_SPINNER_DISABLED": "1", "NO_COLOR": "1",
        ]
        for (name, value) in inherited where name.hasPrefix("GH_") || name == "GITHUB_TOKEN" {
            environment[name] = environment[name] ?? value
        }
        return environment
    }

    /// The open pull request of the branch checked out at `directory`, asked with `gh pr view` in that
    /// directory; nil when `gh` is missing, signed out or slow, when the branch has none or it is closed.
    public func openPullRequest(in directory: URL) async -> PullRequestInfo? {
        guard let gh else { return nil }
        let outcome = try? await BoundedProcess.run(
            executable: gh, arguments: ["pr", "view", "--json", "number,title,state,isDraft"], input: Data(),
            timeout: Self.timeout, outputLimit: Self.outputBytes,
            environment: Self.environment(inherited: ProcessInfo.processInfo.environment, git: git),
            workingDirectory: directory)
        // No pull request for the branch, not signed in, not a GitHub repository: all exit non-zero.
        guard let outcome, outcome.status == 0, !outcome.timedOut, !outcome.truncated else { return nil }
        return Self.parse(outcome.standardOutput)
    }

    /// The pull request in `gh pr view --json` output, when it is open; nil for a closed or merged one
    /// and for anything that does not fit.
    static func parse(_ data: Data) -> PullRequestInfo? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let number = object["number"] as? Int, number > 0,
            (object["state"] as? String)?.uppercased() == "OPEN"
        else { return nil }
        let rawTitle = (object["title"] as? String) ?? ""
        let title = String(
            rawTitle.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.map(Character.init)
                .prefix(titleLimit))
        return PullRequestInfo(number: number, title: title, isDraft: object["isDraft"] as? Bool ?? false)
    }
}
