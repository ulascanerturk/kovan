import GRDB

extension Migration {
    /// Schema v2: an account profile may point at a model server on this Mac (ADR-0022).
    ///
    /// One nullable column; existing profiles are cloud profiles and keep `NULL`.
    static let v2 = Migration(
        name: "v2_local_model_server",
        up: { db in
            try db.execute(sql: "ALTER TABLE account_profile ADD COLUMN local_server_json TEXT")
        },
        down: { db in
            try db.execute(sql: "ALTER TABLE account_profile DROP COLUMN local_server_json")
        })
}
