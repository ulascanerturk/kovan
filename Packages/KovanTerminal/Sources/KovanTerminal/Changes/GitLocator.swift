import Foundation

/// Finds a `git` to run (ADR-0023).
///
/// `/usr/bin/git` is never used: it is a shim that opens the "install the command line developer tools"
/// dialog on a Mac without them. Only real binaries at known places count.
public enum GitLocator {
    /// Where the selected developer directory is recorded (`xcode-select -p`).
    static let developerDirectoryLink = "/var/db/xcode_select_link"

    /// The places to look, in order: Homebrew, the selected developer directory, the Command Line Tools,
    /// Xcode.
    static func candidates(developerDirectory: String?) -> [String] {
        var paths = ["/opt/homebrew/bin/git", "/usr/local/bin/git"]
        if let developerDirectory { paths.append(developerDirectory + "/usr/bin/git") }
        paths.append("/Library/Developer/CommandLineTools/usr/bin/git")
        paths.append("/Applications/Xcode.app/Contents/Developer/usr/bin/git")
        return paths
    }

    /// The first `git` that exists and can be run; nil when there is none.
    public static func find() -> URL? {
        let manager = FileManager.default
        let developerDirectory = try? manager.destinationOfSymbolicLink(atPath: developerDirectoryLink)
        return find(among: candidates(developerDirectory: developerDirectory)) { manager.isExecutableFile(atPath: $0) }
    }

    /// The first candidate that passes; the shim is refused even when it is offered.
    static func find(among paths: [String], isExecutable: (String) -> Bool) -> URL? {
        paths.first { $0 != "/usr/bin/git" && isExecutable($0) }.map { URL(fileURLWithPath: $0) }
    }
}
