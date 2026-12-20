import Foundation
import KovanCore

/// The disk the demo window's autopilot rules screen looks at: a small project held in memory, so that a capture
/// of the screen never depends on the real disk. The project has two scripts; the digest recorded for one of them
/// is the current one and the one recorded for the other is an older one.
enum DemoPolicyFileSystem {
    /// The digest of `scripts/test.sh`, which the demo's command list approved as it is now.
    static let testScriptDigest = "sha256:" + String(repeating: "3f9a1c", count: 10) + "3f9a"
    /// The content `scripts/migrate-db.sh` has now.
    static let migrateScriptDigest = "sha256:" + String(repeating: "b72e40", count: 10) + "b72e"
    /// The content that was approved for `scripts/migrate-db.sh` before it was edited.
    static let migrateScriptApprovedDigest = "sha256:" + String(repeating: "5d08c7", count: 10) + "5d08"

    /// A view of the demo project at `project`, under `home`.
    static func make(project: URL, home: String) -> PolicyFileSystem {
        let root = project.standardized.path
        let files = [
            root + "/scripts/test.sh": testScriptDigest,
            root + "/scripts/migrate-db.sh": migrateScriptDigest,
        ]
        let directories: Set<String> = [root, root + "/scripts", root + "/config"]
        return PolicyFileSystem(
            canonicalPath: { URL(fileURLWithPath: $0).standardized.path },
            digest: { files[$0] },
            homeDirectory: home,
            isDirectory: { path in
                if directories.contains(path) { return true }
                return files[path] != nil ? false : nil
            })
    }
}
