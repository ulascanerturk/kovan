import GRDB

extension Migration {
    /// Schema v6: remote machine profiles and the profile a session was opened with (ADR-0035).
    ///
    /// A new table without a secret column, and one nullable column on `session`. The column is not a
    /// foreign key: SQLite cannot drop a column that is part of one, and every migration has to be
    /// reversible. A session whose profile is gone keeps the identifier and can no longer be started again.
    static let v6 = Migration(
        name: "v6_remote_hosts",
        up: { db in
            try db.execute(
                sql: """
                    CREATE TABLE remote_host (
                      id                 TEXT PRIMARY KEY,
                      display_name       TEXT NOT NULL,
                      host               TEXT NOT NULL,
                      user               TEXT,
                      port               INTEGER,
                      identity_file      TEXT,
                      start_directory    TEXT,
                      start_command      TEXT,
                      connects_at_launch INTEGER NOT NULL DEFAULT 0,
                      reconnects         INTEGER NOT NULL DEFAULT 0,
                      sort_index         INTEGER NOT NULL
                    )
                    """)
            try db.execute(sql: "ALTER TABLE session ADD COLUMN remote_host_id TEXT")
        },
        down: { db in
            try db.execute(sql: "ALTER TABLE session DROP COLUMN remote_host_id")
            try db.execute(sql: "DROP TABLE remote_host")
        })
}
