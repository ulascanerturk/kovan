import GRDB

extension Migration {
    /// Schema v3: whether an agent Kovan starts for a profile gets the `kovan` commands as tools
    /// (ADR-0030).
    ///
    /// One column; existing profiles get the default, which is "on".
    static let v3 = Migration(
        name: "v3_kovan_tools",
        up: { db in
            try db.execute(sql: "ALTER TABLE account_profile ADD COLUMN kovan_tools INTEGER NOT NULL DEFAULT 1")
        },
        down: { db in
            try db.execute(sql: "ALTER TABLE account_profile DROP COLUMN kovan_tools")
        })
}
