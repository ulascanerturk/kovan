import Foundation
import GRDB
import Testing

@testable import KovanPersistence

@Suite("Migration")
struct MigrationTests {
    private static let tables = ["agent_event", "account_profile", "pane_layout", "session", "tab_group", "workspace"]

    private func tableNames(_ writer: any DatabaseWriter) throws -> [String] {
        try writer.read { db in
            try String.fetchAll(
                db,
                sql: """
                    SELECT name FROM sqlite_master WHERE type = 'table'
                    AND name NOT LIKE 'sqlite_%' AND name NOT LIKE 'grdb_%' ORDER BY name
                    """)
        }
    }

    @Test("Migration v1 creates exactly the six tables")
    func migrationCreatesSixTables() throws {
        let database = try KovanDatabase.inMemory()
        #expect(try tableNames(database.writer) == Self.tables.sorted())
    }

    @Test("Migration v1 creates the documented indexes")
    func migrationCreatesIndexes() throws {
        let database = try KovanDatabase.inMemory()
        let indexes = try database.writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'")
        }
        #expect(Set(indexes) == ["idx_session_group", "idx_event_session_ts"])
    }

    @Test("Migration v1 columns match the design")
    func migrationColumns() throws {
        let database = try KovanDatabase.inMemory()
        let expected: [String: [String]] = [
            "workspace": ["id", "name", "window_frame", "sidebar_width", "inspector_open", "active_session_id"],
            "tab_group": ["id", "workspace_id", "name", "root_dir", "color_token", "is_collapsed", "sort_index"],
            "account_profile": [
                "id", "display_name", "badge_letter", "color_token", "provider", "agent", "plan_label", "config_dir",
                "env_json", "secret_refs_json", "default_model", "sort_index",
            ],
            "session": SessionColumns.all,
            "pane_layout": ["workspace_id", "tree_json"],
            "agent_event": ["id", "session_id", "ts", "kind", "tool_name", "summary", "payload_json"],
        ]
        for (table, columns) in expected {
            let actual = try database.writer.read { db in try db.columns(in: table).map(\.name) }
            #expect(actual == columns, "columns of \(table)")
        }
    }

    @Test("Migration is idempotent on an already migrated file")
    func migrationIsIdempotent() throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("kovan.sqlite")
        try KovanDatabase(fileURL: url).close()
        let second = try KovanDatabase(fileURL: url)
        let applied = try second.writer.read { db in
            try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")
        }
        #expect(applied == ["v1_initial_schema"])
    }

    @Test("Migration enables WAL and foreign keys")
    func migrationPragmas() throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let database = try KovanDatabase(fileURL: directory.appendingPathComponent("kovan.sqlite"))
        let (mode, foreignKeys) = try database.writer.read { db in
            (try String.fetchOne(db, sql: "PRAGMA journal_mode"), try Int.fetchOne(db, sql: "PRAGMA foreign_keys"))
        }
        #expect(mode == "wal")
        #expect(foreignKeys == 1)
    }

    @Test("Migration v1 can be rolled back and applied again", arguments: KovanMigrations.all.map(\.name))
    func migrationRollback(name: String) throws {
        let database = try KovanDatabase.inMemory()
        let migration = try #require(KovanMigrations.all.first { $0.name == name })
        try database.writer.write { db in
            try KovanMigrations.revert(migration, in: db)
        }
        #expect(try tableNames(database.writer).isEmpty)
        let remaining = try database.writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM grdb_migrations WHERE identifier = ?", arguments: [name])
        }
        #expect(remaining == 0)
        // Applying the migrator again brings the schema back.
        try KovanMigrations.makeMigrator().migrate(database.writer)
        #expect(try tableNames(database.writer) == Self.tables.sorted())
    }

    @Test("Migration names are unique and ordered")
    func migrationNamesUnique() {
        let names = KovanMigrations.all.map(\.name)
        #expect(Set(names).count == names.count)
        #expect(names.first == "v1_initial_schema")
    }
}

/// Column list of the `session` table of schema v1, in declaration order.
enum SessionColumns {
    static let all = [
        "id", "group_id", "title", "title_user_set", "cwd", "git_branch", "launch_cmd_json", "agent", "account_id",
        "model_id", "model_display", "agent_session_id", "purpose", "purpose_source", "status", "unread_done",
        "ctx_used", "ctx_window", "ctx_percent", "cost_usd", "sort_index", "created_at", "last_activity_at",
    ]
}
