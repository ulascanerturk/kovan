import GRDB

/// A schema migration with its inverse.
///
/// GRDB's `DatabaseMigrator` only moves forward. Every Kovan migration therefore also carries the SQL that
/// undoes it, so a test can apply and revert it on a temporary database (SDD §8.2: "each migration is tested
/// to be reversible"). A shipped migration is never edited; a change is a new migration.
struct Migration: Sendable {
    /// Unique, ordered identifier registered with `DatabaseMigrator`.
    let name: String
    /// Statements that apply the migration.
    let up: @Sendable (Database) throws -> Void
    /// Statements that revert the migration.
    let down: @Sendable (Database) throws -> Void
}

/// The ordered list of migrations and the `DatabaseMigrator` built from it.
enum KovanMigrations {
    /// Every migration in application order.
    static let all: [Migration] = [.v1, .v2, .v3, .v4, .v5, .v6, .v7, .v8]

    /// Builds the migrator that applies ``all``.
    static func makeMigrator() -> DatabaseMigrator {
        var migrator = DatabaseMigrator()
        for migration in all {
            migrator.registerMigration(migration.name, migrate: migration.up)
        }
        return migrator
    }

    /// Reverts one migration and forgets that it was applied.
    static func revert(_ migration: Migration, in db: Database) throws {
        try migration.down(db)
        try db.execute(sql: "DELETE FROM grdb_migrations WHERE identifier = ?", arguments: [migration.name])
    }
}
