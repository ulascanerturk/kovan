import GRDB

extension Migration {
    /// Schema v7: the autopilot's rule set of a tab group and the keystroke-approval permission of a profile
    /// (ADR-0036).
    ///
    /// Both additions are columns. `tab_group.autopilot_rules_json` is NULL for "ask only", so every existing
    /// group starts there and the migration writes nothing into existing rows; `account_profile.autopilot_keystrokes`
    /// is 0 (off) for every existing profile. `session.launch_dir` is the directory the session's process was
    /// started in (NULL for a session stored before); the autopilot's project root.
    static let v7 = Migration(
        name: "v7_autopilot_rules",
        up: { db in
            try db.execute(sql: "ALTER TABLE tab_group ADD COLUMN autopilot_rules_json TEXT")
            try db.execute(
                sql: "ALTER TABLE account_profile ADD COLUMN autopilot_keystrokes INTEGER NOT NULL DEFAULT 0")
            try db.execute(sql: "ALTER TABLE session ADD COLUMN launch_dir TEXT")
        },
        down: { db in
            try db.execute(sql: "ALTER TABLE session DROP COLUMN launch_dir")
            try db.execute(sql: "ALTER TABLE account_profile DROP COLUMN autopilot_keystrokes")
            try db.execute(sql: "ALTER TABLE tab_group DROP COLUMN autopilot_rules_json")
        })
}
