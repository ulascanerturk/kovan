import Foundation
import KovanCore

/// The explorer's ``DirectoryListing``: local directories through the file system, remote ones through a
/// short `ssh` run (ADR-0016). Local listings run off the caller's actor.
public struct FileSystemExplorer: DirectoryListing {
    /// Creates the explorer service.
    public init() {}

    /// Lists one directory.
    public func list(_ location: ExplorerLocation) async throws(ExplorerError) -> ExplorerListing {
        switch location {
        case .local(let path):
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws(ExplorerError) -> ExplorerListing in try LocalDirectoryReader.list(path) }
            }.value
            return try result.get()
        case .remote(let target, let path, let access):
            return try await RemoteDirectoryReader.list(target, path: path, access: access)
        }
    }
}
