import Foundation
import GRDB
import KovanCore
import Testing

@testable import KovanPersistence

@Suite("Migration")
struct MigrationTests {
    /// The tables of schema v1; migration v6 adds `remote_host`.
    private static let baseTables = [
        "agent_event", "account_profile", "pane_layout", "session", "tab_group", "workspace",
    ]
    private static let tablesWithHosts = baseTables + ["remote_host"]
    private static let tables = tablesWithHosts + ["autopilot_decision"]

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

    @Test("The migrations create exactly the six tables of v1, the remote machines of v6 and the decision log of v8")
    func migrationCreatesTables() throws {
        let database = try KovanDatabase.inMemory()
        #expect(try tableNames(database.writer) == Self.tables.sorted())
    }

    @Test("The migrations create the documented indexes (v1 and the time index of v8)")
    func migrationCreatesIndexes() throws {
        let database = try KovanDatabase.inMemory()
        let indexes = try database.writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'")
        }
        #expect(Set(indexes) == ["idx_session_group", "idx_event_session_ts", "idx_autopilot_decision_ts"])
    }

    @Test("The columns match the design (v1, the additions of v2 to v5, the remote machines of v6)")
    func migrationColumns() throws {
        let database = try KovanDatabase.inMemory()
        let expected: [String: [String]] = [
            "workspace": ["id", "name", "window_frame", "sidebar_width", "inspector_open", "active_session_id"],
            "tab_group": [
                "id", "workspace_id", "name", "root_dir", "color_token", "is_collapsed", "sort_index",
                "autopilot_rules_json",
            ],
            "account_profile": [
                "id", "display_name", "badge_letter", "color_token", "provider", "agent", "plan_label", "config_dir",
                "env_json", "secret_refs_json", "default_model", "sort_index", "local_server_json", "kovan_tools",
                "device_tools_json", "usage_json", "autopilot_keystrokes",
            ],
            "session": SessionColumns.all,
            "remote_host": [
                "id", "display_name", "host", "user", "port", "identity_file", "start_directory", "start_command",
                "connects_at_launch", "reconnects", "sort_index",
            ],
            "pane_layout": ["workspace_id", "tree_json"],
            "agent_event": ["id", "session_id", "ts", "kind", "tool_name", "summary", "payload_json"],
            "autopilot_decision": AutopilotDecisionColumns.all,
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
        #expect(
            applied.sorted() == [
                "v1_initial_schema", "v2_local_model_server", "v3_kovan_tools", "v4_device_tools", "v5_account_usage",
                "v6_remote_hosts", "v7_autopilot_rules", "v8_autopilot_decision",
            ])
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

    @Test(
        "Every migration can be rolled back, with those after it, and applied again",
        arguments: KovanMigrations.all.map(\.name))
    func migrationRollback(name: String) throws {
        let database = try KovanDatabase.inMemory()
        let index = try #require(KovanMigrations.all.firstIndex { $0.name == name })
        // Newest first: a migration is only ever undone after the ones that build on it.
        try database.writer.write { db in
            for migration in KovanMigrations.all[index...].reversed() {
                try KovanMigrations.revert(migration, in: db)
            }
        }
        let applied = try database.writer.read { db in
            try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")
        }
        #expect(Set(applied) == Set(KovanMigrations.all[..<index].map(\.name)))
        if index == 0 {
            #expect(try tableNames(database.writer).isEmpty)
        } else {
            let kept = index >= 6 ? Self.tablesWithHosts : Self.baseTables
            #expect(try tableNames(database.writer) == kept.sorted(), "earlier migrations stay")
        }
        // Applying the migrator again brings the schema back.
        try KovanMigrations.makeMigrator().migrate(database.writer)
        #expect(try tableNames(database.writer) == Self.tables.sorted())
        let columns = try database.writer.read { db in try db.columns(in: "account_profile").map(\.name) }
        #expect(columns.last == "autopilot_keystrokes")
    }

    @Test("Rolling back v6 removes the remote machines and the session column; sessions stay")
    func v6Rollback() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let hosts = GRDBRemoteHostRepository(database: seeded.database)
        let host = RemoteHost(displayName: "Üretim", host: "prod")
        try await hosts.upsert(host)
        let sessions = GRDBSessionRepository(database: seeded.database)
        var session = Fixtures.session(in: seeded.group.id)
        session.remoteHostID = host.id
        try await sessions.upsert(session)

        try await seeded.database.writer.write { db in
            try KovanMigrations.revert(.v8, in: db)
            try KovanMigrations.revert(.v7, in: db)
            try KovanMigrations.revert(.v6, in: db)
        }
        #expect(try tableNames(seeded.database.writer) == Self.baseTables.sorted())
        let columns = try await seeded.database.writer.read { db in try db.columns(in: "session").map(\.name) }
        #expect(!columns.contains("remote_host_id"))
        #expect(columns.last == "last_activity_at")
        let kept = try await seeded.database.writer.read { db in
            try String.fetchAll(db, sql: "SELECT id FROM session")
        }
        #expect(kept == [session.id.raw.uuidString])

        // Applied again: the table is back, empty, and the session has no remote machine.
        try KovanMigrations.makeMigrator().migrate(seeded.database.writer)
        #expect(try await hosts.loadHosts().isEmpty)
        #expect(try await sessions.loadSessions().map(\.remoteHostID) == [nil])
    }

    @Test("Rolling back v5 removes only its column")
    func v5Rollback() throws {
        let database = try KovanDatabase.inMemory()
        try database.writer.write { db in
            try KovanMigrations.revert(.v8, in: db)
            try KovanMigrations.revert(.v7, in: db)
            try KovanMigrations.revert(.v5, in: db)
        }
        let columns = try database.writer.read { db in try db.columns(in: "account_profile").map(\.name) }
        #expect(!columns.contains("usage_json"))
        #expect(columns.last == "device_tools_json")
    }

    @Test("Rolling back v4 (after v5) removes only its column")
    func v4Rollback() throws {
        let database = try KovanDatabase.inMemory()
        try database.writer.write { db in
            try KovanMigrations.revert(.v8, in: db)
            try KovanMigrations.revert(.v7, in: db)
            try KovanMigrations.revert(.v5, in: db)
            try KovanMigrations.revert(.v4, in: db)
        }
        let columns = try database.writer.read { db in try db.columns(in: "account_profile").map(\.name) }
        #expect(!columns.contains("device_tools_json"))
        #expect(columns.last == "kovan_tools")
    }

    @Test("Rolling back v3 (after v5 and v4) removes only its column; profiles keep everything else")
    func v3Rollback() throws {
        let database = try KovanDatabase.inMemory()
        try database.writer.write { db in
            try KovanMigrations.revert(.v8, in: db)
            try KovanMigrations.revert(.v7, in: db)
            try KovanMigrations.revert(.v5, in: db)
            try KovanMigrations.revert(.v4, in: db)
            try KovanMigrations.revert(.v3, in: db)
        }
        let columns = try database.writer.read { db in try db.columns(in: "account_profile").map(\.name) }
        #expect(!columns.contains("kovan_tools"))
        #expect(columns.last == "local_server_json")
    }

    @Test("Rolling back v2 (after v5, v4 and v3) removes only its column")
    func v2Rollback() throws {
        let database = try KovanDatabase.inMemory()
        try database.writer.write { db in
            try KovanMigrations.revert(.v8, in: db)
            try KovanMigrations.revert(.v7, in: db)
            try KovanMigrations.revert(.v5, in: db)
            try KovanMigrations.revert(.v4, in: db)
            try KovanMigrations.revert(.v3, in: db)
            try KovanMigrations.revert(.v2, in: db)
        }
        let columns = try database.writer.read { db in try db.columns(in: "account_profile").map(\.name) }
        #expect(!columns.contains("local_server_json"))
        #expect(columns.last == "sort_index")
    }

    /// What a released 0.1.x left behind: schema v1 and one profile.
    private func writeV1Database(at url: URL, account id: AccountID) throws {
        let queue = try DatabaseQueue(path: url.path)
        var migrator = DatabaseMigrator()
        migrator.registerMigration(Migration.v1.name, migrate: Migration.v1.up)
        try migrator.migrate(queue)
        try queue.write { db in
            try db.execute(
                sql: """
                    INSERT INTO account_profile (id, display_name, badge_letter, color_token, provider, agent,
                      sort_index) VALUES (?, 'Şirket', 'Ş', 'account.teal', 'anthropic', 'claude-code', 0)
                    """,
                arguments: [id.raw.uuidString])
        }
        try queue.close()
    }

    @Test("A database written by a v1 build upgrades and keeps its profiles as cloud profiles")
    func upgradeFromV1() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("kovan.sqlite")
        let id = AccountID()
        try writeV1Database(at: url, account: id)

        let database = try KovanDatabase(fileURL: url)
        let repository = GRDBAccountRepository(database: database)
        let loaded = try await repository.loadAccounts()
        #expect(loaded.map(\.id) == [id])
        #expect(loaded.first?.localServer == nil)
        #expect(loaded.first?.displayName == "Şirket")
        #expect(loaded.first?.offersKovanTools == true, "a profile from before v3 offers the tools")
        #expect(loaded.first?.deviceTools == [], "and has no device tools")

        // The upgraded file takes a local profile.
        var local = try #require(loaded.first)
        local.provider = .local
        local.localServer = LocalModelServer(kind: .ollama)
        local.defaultModelID = "qwen-test"
        try await repository.upsert(local)
        #expect(try await repository.loadAccounts() == [local])
    }

    @Test("Rolling back v7 drops both columns and keeps the rows; applied again, groups ask only")
    func v7Rollback() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let accounts = GRDBAccountRepository(database: seeded.database)
        var account = Fixtures.account()
        account.autopilotKeystrokeApproval = true
        try await accounts.upsert(account)
        var group = seeded.group
        group.autopilotRules = AutopilotGroupRules(ruleSet: .safeDevelopment)
        try await GRDBWorkspaceRepository(database: seeded.database).saveGroup(group, in: seeded.workspace.id)

        try await seeded.database.writer.write { db in
            try KovanMigrations.revert(.v8, in: db)
            try KovanMigrations.revert(.v7, in: db)
        }
        let groupColumns = try await seeded.database.writer.read { db in try db.columns(in: "tab_group").map(\.name) }
        let accountColumns = try await seeded.database.writer.read { db in
            try db.columns(in: "account_profile").map(\.name)
        }
        #expect(!groupColumns.contains("autopilot_rules_json"))
        #expect(!accountColumns.contains("autopilot_keystrokes"))
        #expect(try await Fixtures.count(seeded.database, "tab_group") == 1)
        #expect(try await Fixtures.count(seeded.database, "account_profile") == 1)

        try KovanMigrations.makeMigrator().migrate(seeded.database.writer)
        let groups = try await GRDBWorkspaceRepository(database: seeded.database).loadGroups(in: seeded.workspace.id)
        #expect(groups.map(\.autopilotRules) == [.default])
        #expect(try await accounts.loadAccounts().map(\.autopilotKeystrokeApproval) == [false])
    }

    @Test("Groups and profiles written before v7 read as ask only and without keystroke approval")
    func upgradeFromV6() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("kovan.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        var migrator = DatabaseMigrator()
        for migration in KovanMigrations.all.dropLast(2) {
            migrator.registerMigration(migration.name, migrate: migration.up)
        }
        try migrator.migrate(queue)
        let workspace = WorkspaceID()
        let group = GroupID()
        try await queue.write { db in
            try db.execute(
                sql: "INSERT INTO workspace (id, name, sidebar_width, inspector_open) VALUES (?, 'w', 240, 1)",
                arguments: [workspace.raw.uuidString])
            try db.execute(
                sql:
                    "INSERT INTO tab_group (id, workspace_id, name, is_collapsed, sort_index) VALUES (?, ?, 'g', 0, 0)",
                arguments: [group.raw.uuidString, workspace.raw.uuidString])
        }
        try queue.close()
        let database = try KovanDatabase(fileURL: url)
        let groups = try await GRDBWorkspaceRepository(database: database).loadGroups(in: workspace)
        #expect(groups.map(\.autopilotRules) == [.default])
    }

    @Test("Rolling back v8 drops the table and its index, keeps other tables; applied again it is empty")
    func v8Rollback() async throws {
        let seeded = try await Fixtures.seededDatabase()
        let log = GRDBAutopilotDecisionLog(database: seeded.database)
        try await log.append(DecisionFixtures.record())
        let sessions = GRDBSessionRepository(database: seeded.database)
        try await sessions.upsert(Fixtures.session(in: seeded.group.id))

        try await seeded.database.writer.write { db in try KovanMigrations.revert(.v8, in: db) }
        #expect(try tableNames(seeded.database.writer) == Self.tablesWithHosts.sorted())
        let indexes = try await seeded.database.writer.read { db in
            try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'index' AND name LIKE 'idx_%'")
        }
        #expect(!indexes.contains("idx_autopilot_decision_ts"))
        let applied = try await seeded.database.writer.read { db in
            try String.fetchAll(db, sql: "SELECT identifier FROM grdb_migrations")
        }
        #expect(!applied.contains("v8_autopilot_decision") && applied.contains("v7_autopilot_rules"))
        #expect(try await Fixtures.count(seeded.database, "session") == 1, "other tables keep their rows")

        try KovanMigrations.makeMigrator().migrate(seeded.database.writer)
        #expect(try tableNames(seeded.database.writer) == Self.tables.sorted())
        #expect(try await log.count() == 0)
    }

    @Test("A database at schema v7 upgrades and gets an empty decision log")
    func upgradeFromV7() async throws {
        let directory = try Fixtures.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("kovan.sqlite")
        let queue = try DatabaseQueue(path: url.path)
        var migrator = DatabaseMigrator()
        for migration in KovanMigrations.all.dropLast() {
            migrator.registerMigration(migration.name, migrate: migration.up)
        }
        try migrator.migrate(queue)
        try queue.close()
        let database = try KovanDatabase(fileURL: url)
        #expect(try await GRDBAutopilotDecisionLog(database: database).count() == 0)
        let columns = try await database.writer.read { db in try db.columns(in: "autopilot_decision").map(\.name) }
        #expect(columns == AutopilotDecisionColumns.all)
    }

    @Test("Migration names are unique and ordered")
    func migrationNamesUnique() {
        let names = KovanMigrations.all.map(\.name)
        #expect(Set(names).count == names.count)
        #expect(names.first == "v1_initial_schema")
    }
}

/// Column list of the `session` table — schema v1 and the remote machine of v6 — in declaration order.
enum SessionColumns {
    static let all = [
        "id", "group_id", "title", "title_user_set", "cwd", "git_branch", "launch_cmd_json", "agent", "account_id",
        "model_id", "model_display", "agent_session_id", "purpose", "purpose_source", "status", "unread_done",
        "ctx_used", "ctx_window", "ctx_percent", "cost_usd", "sort_index", "created_at", "last_activity_at",
        "remote_host_id", "launch_dir",
    ]
}

/// Column list of the `autopilot_decision` table (design §8.2, schema v8) in declaration order. A new column
/// fails the tests until the design note says so.
enum AutopilotDecisionColumns {
    static let all = [
        "id", "ts", "session_id", "group_id", "agent", "tool_name", "tool_kind", "rule_id", "policy_version",
        "verdict", "shadow_rule_id", "shadow_allows", "decided_by", "outcome",
    ]
}
