import Foundation
import GRDB
import KovanCore

/// `AccountRepository` over the `account_profile` table. Stores Keychain references, never secret values.
public struct GRDBAccountRepository: AccountRepository {
    private let writer: any DatabaseWriter

    /// Creates the repository over a database.
    public init(database: KovanDatabase) {
        self.writer = database.writer
    }

    /// Returns every profile ordered by `sortIndex`.
    public func loadAccounts() async throws -> [AccountProfile] {
        try await writer.read { db in
            let rows = try Row.fetchAll(db, sql: "SELECT * FROM account_profile ORDER BY sort_index, display_name, id")
            return try rows.map { try Self.account(from: $0) }
        }
    }

    /// Inserts or updates a profile.
    public func upsert(_ account: AccountProfile) async throws {
        let environment = try RowCoding.json(account.environment)
        let refs = try RowCoding.json(account.secretRefs)
        let localServer = try account.localServer.map { try RowCoding.json($0) }
        let deviceTools = try RowCoding.json(account.deviceTools.sorted().map(\.rawValue))
        try await writer.write { db in
            try db.execute(
                sql: """
                    INSERT INTO account_profile (id, display_name, badge_letter, color_token, provider, agent,
                      plan_label, config_dir, env_json, secret_refs_json, default_model, sort_index,
                      local_server_json, kovan_tools, device_tools_json, autopilot_keystrokes)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET display_name = excluded.display_name,
                      badge_letter = excluded.badge_letter, color_token = excluded.color_token,
                      provider = excluded.provider, agent = excluded.agent, plan_label = excluded.plan_label,
                      config_dir = excluded.config_dir, env_json = excluded.env_json,
                      secret_refs_json = excluded.secret_refs_json, default_model = excluded.default_model,
                      sort_index = excluded.sort_index, local_server_json = excluded.local_server_json,
                      kovan_tools = excluded.kovan_tools, device_tools_json = excluded.device_tools_json,
                      autopilot_keystrokes = excluded.autopilot_keystrokes
                    """,
                arguments: [
                    account.id.raw.uuidString, account.displayName, account.badgeLetter, account.colorToken,
                    account.provider.rawValue, account.agent.rawValue, account.planLabel,
                    account.configDirectory?.path, environment, refs, account.defaultModelID, account.sortIndex,
                    localServer, account.offersKovanTools, deviceTools, account.autopilotKeystrokeApproval,
                ])
        }
    }

    /// Deletes a profile; sessions that used it get `account_id = NULL`.
    public func delete(_ id: AccountID) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM account_profile WHERE id = ?", arguments: [id.raw.uuidString])
        }
    }

    /// Returns the limits each profile's CLI reported last. A value this version cannot read is skipped.
    public func loadUsage() async throws -> [AccountID: AccountUsage] {
        try await writer.read { db in
            let rows = try Row.fetchAll(
                db, sql: "SELECT id, usage_json FROM account_profile WHERE usage_json IS NOT NULL")
            var usage: [AccountID: AccountUsage] = [:]
            for row in rows {
                let id = AccountID(raw: try RowCoding.uuid(row["id"], column: "account_profile.id"))
                usage[id] = try? RowCoding.decode(AccountUsage.self, from: row["usage_json"], column: "usage_json")
            }
            return usage
        }
    }

    /// Stores the limits a profile's CLI reported last; `nil` forgets them.
    public func saveUsage(_ usage: AccountUsage?, for id: AccountID) async throws {
        let json = try usage.map { try RowCoding.json($0) }
        try await writer.write { db in
            try db.execute(
                sql: "UPDATE account_profile SET usage_json = ? WHERE id = ?", arguments: [json, id.raw.uuidString])
        }
    }

    private static func account(from row: Row) throws -> AccountProfile {
        let config: String? = row["config_dir"]
        let localServer: String? = row["local_server_json"]
        return AccountProfile(
            id: AccountID(raw: try RowCoding.uuid(row["id"], column: "account_profile.id")),
            displayName: row["display_name"],
            badgeLetter: row["badge_letter"],
            colorToken: row["color_token"],
            provider: try RowCoding.enumValue(ProviderKind.self, row["provider"], column: "account_profile.provider"),
            agent: try RowCoding.enumValue(AgentKind.self, row["agent"], column: "account_profile.agent"),
            planLabel: row["plan_label"],
            configDirectory: RowCoding.url(config),
            environment: try RowCoding.decode([String: String].self, from: row["env_json"], column: "env_json"),
            secretRefs: try RowCoding.decode(
                [String: KeychainRef].self, from: row["secret_refs_json"], column: "secret_refs_json"),
            defaultModelID: row["default_model"],
            sortIndex: row["sort_index"],
            // A value this version cannot read (a server kind added later) leaves a cloud profile.
            localServer: localServer.flatMap {
                try? RowCoding.decode(LocalModelServer.self, from: $0, column: "local_server_json")
            },
            offersKovanTools: row["kovan_tools"],
            // A name this version does not know (a tool added later) is left out.
            deviceTools: Set(
                ((try? RowCoding.decode([String].self, from: row["device_tools_json"], column: "device_tools_json"))
                    ?? []).compactMap(DeviceTool.init(rawValue:))),
            autopilotKeystrokeApproval: row["autopilot_keystrokes"]
        )
    }
}
