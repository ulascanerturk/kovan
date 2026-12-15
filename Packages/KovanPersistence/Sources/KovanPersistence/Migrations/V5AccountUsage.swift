import GRDB

extension Migration {
    /// Schema v5: the limits an account's CLI reported last (design §14.4).
    ///
    /// One nullable column, a JSON `AccountUsage`: shares, reset times and when each was reported. Nothing
    /// else of a report is kept; a profile that never reported has `NULL`.
    static let v5 = Migration(
        name: "v5_account_usage",
        up: { db in
            try db.execute(sql: "ALTER TABLE account_profile ADD COLUMN usage_json TEXT")
        },
        down: { db in
            try db.execute(sql: "ALTER TABLE account_profile DROP COLUMN usage_json")
        })
}
