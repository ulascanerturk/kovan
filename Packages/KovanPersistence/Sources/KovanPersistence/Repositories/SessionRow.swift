import Foundation
import GRDB
import KovanCore

/// Mapping between `SessionMeta` and a row of the `session` table.
extension SessionMeta {
    /// Column list of the `session` table in a fixed order, shared by the insert and the select.
    static let columns = [
        "id", "group_id", "title", "title_user_set", "cwd", "git_branch", "launch_cmd_json", "agent",
        "account_id", "model_id", "model_display", "agent_session_id", "purpose", "purpose_source", "status",
        "unread_done", "ctx_used", "ctx_window", "ctx_percent", "cost_usd", "sort_index", "created_at",
        "last_activity_at", "remote_host_id", "launch_dir",
    ]

    /// `INSERT … ON CONFLICT DO UPDATE`. Never `INSERT OR REPLACE`: replacing deletes the row and would
    /// cascade-delete its `agent_event` rows.
    static let upsertSQL: String = {
        let placeholders = Array(repeating: "?", count: columns.count).joined(separator: ", ")
        let updates = columns.dropFirst().map { "\($0) = excluded.\($0)" }.joined(separator: ", ")
        return """
            INSERT INTO session (\(columns.joined(separator: ", "))) VALUES (\(placeholders))
            ON CONFLICT(id) DO UPDATE SET \(updates)
            """
    }()

    /// Statement arguments in ``columns`` order.
    func rowArguments() throws -> StatementArguments {
        let launch = try launchCommand.map { try RowCoding.json($0) }
        let values: [any DatabaseValueConvertible & Sendable] = [
            id.raw.uuidString, groupID.raw.uuidString, title, titleIsUserSet, workingDirectory.path, gitBranch,
            launch, agent.rawValue, accountID?.raw.uuidString, modelID, modelDisplayName, agentSessionID,
            purpose.rawValue, purposeSource.rawValue, status.rawValue, hasUnreadCompletion,
            context?.usedTokens, context?.windowTokens, context?.usedPercent, context?.costUSD, sortIndex,
            RowCoding.seconds(createdAt), RowCoding.seconds(lastActivityAt), remoteHostID?.raw.uuidString,
            // NULL: not known yet; the empty string: deliberately no project; else the path.
            hasNoProject ? "" : launchDirectory?.path,
        ]
        return StatementArguments(values)
    }

    /// Reads a session from a `SELECT` of ``columns``.
    init(row: Row) throws {
        let launch: String? = row["launch_cmd_json"]
        let usage = ContextUsage(
            usedTokens: row["ctx_used"], windowTokens: row["ctx_window"], usedPercent: row["ctx_percent"],
            costUSD: row["cost_usd"])
        let hasUsage =
            usage.usedTokens != nil || usage.windowTokens != nil || usage.usedPercent != nil
            || usage.costUSD != nil
        let accountText: String? = row["account_id"]
        let remoteHostText: String? = row["remote_host_id"]
        let project = RowCoding.project(row["launch_dir"] as DatabaseValue)
        self.init(
            id: SessionID(raw: try RowCoding.uuid(row["id"], column: "session.id")),
            groupID: GroupID(raw: try RowCoding.uuid(row["group_id"], column: "session.group_id")),
            title: row["title"],
            titleIsUserSet: row["title_user_set"],
            workingDirectory: URL(fileURLWithPath: row["cwd"] as String),
            gitBranch: row["git_branch"],
            launchCommand: try launch.map { try RowCoding.decode([String].self, from: $0, column: "launch_cmd_json") },
            agent: try RowCoding.enumValue(AgentKind.self, row["agent"], column: "session.agent"),
            accountID: try accountText.map { AccountID(raw: try RowCoding.uuid($0, column: "session.account_id")) },
            modelID: row["model_id"],
            modelDisplayName: row["model_display"],
            agentSessionID: row["agent_session_id"],
            remoteHostID: try remoteHostText.map {
                RemoteHostID(raw: try RowCoding.uuid($0, column: "session.remote_host_id"))
            },
            launchDirectory: project.directory,
            hasNoProject: project.hasNoProject,
            purpose: try RowCoding.enumValue(Purpose.self, row["purpose"], column: "session.purpose"),
            purposeSource: try RowCoding.enumValue(
                PurposeSource.self, row["purpose_source"], column: "session.purpose_source"),
            status: try RowCoding.enumValue(SessionStatus.self, row["status"], column: "session.status"),
            hasUnreadCompletion: row["unread_done"],
            context: hasUsage ? usage : nil,
            sortIndex: row["sort_index"],
            createdAt: RowCoding.date(row["created_at"]),
            lastActivityAt: RowCoding.date(row["last_activity_at"])
        )
    }
}
