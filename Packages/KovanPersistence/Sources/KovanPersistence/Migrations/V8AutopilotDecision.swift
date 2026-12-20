import GRDB

extension Migration {
    /// Schema v8: the autopilot's decision log (ADR-0036 item 11, design §8.2).
    ///
    /// A new table and its time index, nothing else. Metadata only: there is no column for a command, a path,
    /// output, a prompt or a name of a group, tab, account or directory. No foreign keys: the rows of a session that
    /// closed and of a group that was deleted keep counting.
    static let v8 = Migration(
        name: "v8_autopilot_decision",
        up: { db in
            try db.execute(
                sql: """
                    CREATE TABLE autopilot_decision (
                      id             INTEGER PRIMARY KEY AUTOINCREMENT,
                      ts             REAL    NOT NULL,
                      session_id     TEXT    NOT NULL,
                      group_id       TEXT    NOT NULL,
                      agent          TEXT    NOT NULL,
                      tool_name      TEXT    NOT NULL,
                      tool_kind      TEXT    NOT NULL,
                      rule_id        TEXT    NOT NULL,
                      policy_version INTEGER NOT NULL,
                      verdict        TEXT    NOT NULL,
                      shadow_rule_id TEXT,
                      shadow_allows  INTEGER,
                      decided_by     TEXT    NOT NULL,
                      outcome        TEXT    NOT NULL
                    )
                    """)
            try db.execute(sql: "CREATE INDEX idx_autopilot_decision_ts ON autopilot_decision(ts)")
        },
        down: { db in
            try db.execute(sql: "DROP INDEX idx_autopilot_decision_ts")
            try db.execute(sql: "DROP TABLE autopilot_decision")
        })
}
