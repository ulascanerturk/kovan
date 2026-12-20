import Foundation
import GRDB
import KovanCore

/// `WorkspaceRepository` over the `workspace`, `tab_group` and `pane_layout` tables.
public struct GRDBWorkspaceRepository: WorkspaceRepository {
    private let writer: any DatabaseWriter

    /// Creates the repository over a database.
    public init(database: KovanDatabase) {
        self.writer = database.writer
    }

    /// Returns the first workspace, creating and saving a default one when the database has none.
    public func loadDefaultWorkspace() async throws -> WorkspaceRecord {
        try await writer.write { db in
            if let row = try Row.fetchOne(db, sql: "SELECT * FROM workspace ORDER BY rowid LIMIT 1") {
                return try Self.workspace(from: row)
            }
            let created = WorkspaceRecord()
            try Self.upsert(created, db)
            return created
        }
    }

    /// Inserts or updates a workspace.
    public func saveWorkspace(_ workspace: WorkspaceRecord) async throws {
        try await writer.write { db in try Self.upsert(workspace, db) }
    }

    /// Returns the groups of a workspace ordered by `sortIndex`.
    public func loadGroups(in workspace: WorkspaceID) async throws -> [TabGroup] {
        try await writer.read { db in
            let sql = "SELECT * FROM tab_group WHERE workspace_id = ? ORDER BY sort_index, name, id"
            let rows = try Row.fetchAll(db, sql: sql, arguments: [workspace.raw.uuidString])
            return try rows.map { try Self.group(from: $0) }
        }
    }

    /// Inserts or updates a group in a workspace.
    public func saveGroup(_ group: TabGroup, in workspace: WorkspaceID) async throws {
        // NULL stands for "ask only": the default is never written out.
        let rules = group.autopilotRules == .default ? nil : try RowCoding.json(group.autopilotRules)
        try await writer.write { db in
            try db.execute(
                sql: """
                    INSERT INTO tab_group (id, workspace_id, name, root_dir, color_token, is_collapsed, sort_index,
                      autopilot_rules_json)
                    VALUES (?, ?, ?, ?, ?, ?, ?, ?)
                    ON CONFLICT(id) DO UPDATE SET workspace_id = excluded.workspace_id, name = excluded.name,
                      root_dir = excluded.root_dir, color_token = excluded.color_token,
                      is_collapsed = excluded.is_collapsed, sort_index = excluded.sort_index,
                      autopilot_rules_json = excluded.autopilot_rules_json
                    """,
                arguments: [
                    group.id.raw.uuidString, workspace.raw.uuidString, group.name, group.rootDirectory?.path,
                    group.colorToken, group.isCollapsed, group.sortIndex, rules,
                ])
        }
    }

    /// Deletes a group; its sessions go with it (`ON DELETE CASCADE`).
    public func deleteGroup(_ id: GroupID) async throws {
        try await writer.write { db in
            try db.execute(sql: "DELETE FROM tab_group WHERE id = ?", arguments: [id.raw.uuidString])
        }
    }

    /// Rewrites `sortIndex` of the given groups to match the order of `ids`.
    public func reorderGroups(_ ids: [GroupID], in workspace: WorkspaceID) async throws {
        try await writer.write { db in
            for (index, id) in ids.enumerated() {
                try db.execute(
                    sql: "UPDATE tab_group SET sort_index = ? WHERE id = ? AND workspace_id = ?",
                    arguments: [index, id.raw.uuidString, workspace.raw.uuidString])
            }
        }
    }

    /// Returns the pane split tree JSON of a workspace, if one was saved.
    public func loadPaneLayout(for workspace: WorkspaceID) async throws -> Data? {
        try await writer.read { db in
            let text = try String.fetchOne(
                db, sql: "SELECT tree_json FROM pane_layout WHERE workspace_id = ?",
                arguments: [workspace.raw.uuidString])
            return text.map { Data($0.utf8) }
        }
    }

    /// Saves the pane split tree JSON of a workspace; `nil` removes it.
    public func savePaneLayout(_ treeJSON: Data?, for workspace: WorkspaceID) async throws {
        let text: String?
        if let treeJSON {
            guard let decoded = String(data: treeJSON, encoding: .utf8) else {
                throw PersistenceError.invalidArgument(reason: "the pane layout is not UTF-8 text")
            }
            text = decoded
        } else {
            text = nil
        }
        try await writer.write { db in
            let key = workspace.raw.uuidString
            guard let text else {
                try db.execute(sql: "DELETE FROM pane_layout WHERE workspace_id = ?", arguments: [key])
                return
            }
            try db.execute(
                sql: """
                    INSERT INTO pane_layout (workspace_id, tree_json) VALUES (?, ?)
                    ON CONFLICT(workspace_id) DO UPDATE SET tree_json = excluded.tree_json
                    """,
                arguments: [key, text])
        }
    }

    private static func upsert(_ workspace: WorkspaceRecord, _ db: Database) throws {
        let frame = try workspace.windowFrame.map { try RowCoding.json($0) }
        try db.execute(
            sql: """
                INSERT INTO workspace (id, name, window_frame, sidebar_width, inspector_open, active_session_id)
                VALUES (?, ?, ?, ?, ?, ?)
                ON CONFLICT(id) DO UPDATE SET name = excluded.name, window_frame = excluded.window_frame,
                  sidebar_width = excluded.sidebar_width, inspector_open = excluded.inspector_open,
                  active_session_id = excluded.active_session_id
                """,
            arguments: [
                workspace.id.raw.uuidString, workspace.name, frame, workspace.sidebarWidth,
                workspace.inspectorOpen, workspace.activeSessionID?.raw.uuidString,
            ])
    }

    private static func workspace(from row: Row) throws -> WorkspaceRecord {
        let frame: String? = row["window_frame"]
        let active: String? = row["active_session_id"]
        return WorkspaceRecord(
            id: WorkspaceID(raw: try RowCoding.uuid(row["id"], column: "workspace.id")),
            name: row["name"],
            windowFrame: try frame.map { try RowCoding.decode(WindowFrame.self, from: $0, column: "window_frame") },
            sidebarWidth: row["sidebar_width"],
            inspectorOpen: row["inspector_open"],
            activeSessionID: try active.map {
                SessionID(raw: try RowCoding.uuid($0, column: "workspace.active_session_id"))
            }
        )
    }

    private static func group(from row: Row) throws -> TabGroup {
        let root: String? = row["root_dir"]
        return TabGroup(
            id: GroupID(raw: try RowCoding.uuid(row["id"], column: "tab_group.id")),
            name: row["name"],
            rootDirectory: RowCoding.url(root),
            colorToken: row["color_token"],
            isCollapsed: row["is_collapsed"],
            sortIndex: row["sort_index"],
            autopilotRules: autopilotRules(row["autopilot_rules_json"])
        )
    }

    /// The rules stored with a group. A missing or unreadable value is "ask only": a value this version
    /// cannot read must never become more permissive than the default.
    private static func autopilotRules(_ json: String?) -> AutopilotGroupRules {
        guard let json,
            let rules = try? RowCoding.decode(AutopilotGroupRules.self, from: json, column: "autopilot_rules_json")
        else { return .default }
        return rules
    }
}
