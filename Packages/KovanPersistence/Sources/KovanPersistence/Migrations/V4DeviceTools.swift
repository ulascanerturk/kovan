import GRDB

extension Migration {
    /// Schema v4: the third-party device servers a profile gives its agents (ADR-0032).
    ///
    /// One column, a JSON list of names; existing profiles get the default, which is none.
    static let v4 = Migration(
        name: "v4_device_tools",
        up: { db in
            try db.execute(sql: "ALTER TABLE account_profile ADD COLUMN device_tools_json TEXT NOT NULL DEFAULT '[]'")
        },
        down: { db in
            try db.execute(sql: "ALTER TABLE account_profile DROP COLUMN device_tools_json")
        })
}
