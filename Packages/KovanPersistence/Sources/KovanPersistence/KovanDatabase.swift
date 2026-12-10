import Foundation
import GRDB

/// The SQLite database of Kovan: opens or creates it, enables WAL and foreign keys, and applies migrations.
///
/// The caller chooses the location; nothing here knows `~/Library/Application Support/Kovan`. Repositories are
/// created from an instance (``GRDBSessionRepository``, ``GRDBWorkspaceRepository`` and so on).
public final class KovanDatabase: Sendable {
    /// The GRDB writer. A `DatabasePool` (WAL) for files, a `DatabaseQueue` for memory.
    let writer: any DatabaseWriter

    private init(writer: any DatabaseWriter) throws {
        self.writer = writer
        try KovanMigrations.makeMigrator().migrate(writer)
    }

    /// Opens, creating it when needed, the database file at `fileURL` in WAL mode and migrates it to the
    /// latest schema. Missing parent directories are created.
    public convenience init(fileURL: URL) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        var configuration = Configuration()
        configuration.foreignKeysEnabled = true
        try self.init(writer: DatabasePool(path: fileURL.path, configuration: configuration))
    }

    /// Creates a private in-memory database, migrated to the latest schema. For tests and previews.
    public static func inMemory() throws -> KovanDatabase {
        try KovanDatabase(writer: DatabaseQueue())
    }

    /// Closes the database. The instance must not be used afterwards.
    public func close() throws {
        try writer.close()
    }
}
