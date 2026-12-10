import GRDB

extension Migration {
    /// Schema v1: the six tables of SDD §8.2.
    static let v1 = Migration(
        name: "v1_initial_schema",
        up: { db in
            try db.execute(sql: workspaceSQL)
            try db.execute(sql: tabGroupSQL)
            try db.execute(sql: accountProfileSQL)
            try db.execute(sql: sessionSQL)
            try db.execute(sql: "CREATE INDEX idx_session_group ON session(group_id, sort_index)")
            try db.execute(sql: paneLayoutSQL)
            try db.execute(sql: agentEventSQL)
            try db.execute(sql: "CREATE INDEX idx_event_session_ts ON agent_event(session_id, ts)")
        },
        down: { db in
            // Children first, so foreign keys never dangle.
            for table in ["agent_event", "pane_layout", "session", "account_profile", "tab_group", "workspace"] {
                try db.execute(sql: "DROP TABLE IF EXISTS \(table)")
            }
        }
    )

    private static let workspaceSQL = """
        CREATE TABLE workspace (
          id            TEXT PRIMARY KEY,
          name          TEXT NOT NULL,
          window_frame  TEXT,
          sidebar_width REAL NOT NULL DEFAULT 288,
          inspector_open INTEGER NOT NULL DEFAULT 1,
          active_session_id TEXT
        )
        """

    private static let tabGroupSQL = """
        CREATE TABLE tab_group (
          id            TEXT PRIMARY KEY,
          workspace_id  TEXT NOT NULL REFERENCES workspace(id) ON DELETE CASCADE,
          name          TEXT NOT NULL,
          root_dir      TEXT,
          color_token   TEXT,
          is_collapsed  INTEGER NOT NULL DEFAULT 0,
          sort_index    INTEGER NOT NULL
        )
        """

    private static let accountProfileSQL = """
        CREATE TABLE account_profile (
          id             TEXT PRIMARY KEY,
          display_name   TEXT NOT NULL,
          badge_letter   TEXT NOT NULL,
          color_token    TEXT NOT NULL,
          provider       TEXT NOT NULL,
          agent          TEXT NOT NULL,
          plan_label     TEXT,
          config_dir     TEXT,
          env_json       TEXT NOT NULL DEFAULT '{}',
          secret_refs_json TEXT NOT NULL DEFAULT '{}',
          default_model  TEXT,
          sort_index     INTEGER NOT NULL
        )
        """

    private static let sessionSQL = """
        CREATE TABLE session (
          id               TEXT PRIMARY KEY,
          group_id         TEXT NOT NULL REFERENCES tab_group(id) ON DELETE CASCADE,
          title            TEXT NOT NULL,
          title_user_set   INTEGER NOT NULL DEFAULT 0,
          cwd              TEXT NOT NULL,
          git_branch       TEXT,
          launch_cmd_json  TEXT,
          agent            TEXT NOT NULL,
          account_id       TEXT REFERENCES account_profile(id) ON DELETE SET NULL,
          model_id         TEXT,
          model_display    TEXT,
          agent_session_id TEXT,
          purpose          TEXT NOT NULL,
          purpose_source   TEXT NOT NULL,
          status           TEXT NOT NULL,
          unread_done      INTEGER NOT NULL DEFAULT 0,
          ctx_used         INTEGER,
          ctx_window       INTEGER,
          ctx_percent      REAL,
          cost_usd         REAL,
          sort_index       INTEGER NOT NULL,
          created_at       REAL NOT NULL,
          last_activity_at REAL NOT NULL
        )
        """

    private static let paneLayoutSQL = """
        CREATE TABLE pane_layout (
          workspace_id TEXT PRIMARY KEY REFERENCES workspace(id) ON DELETE CASCADE,
          tree_json    TEXT NOT NULL
        )
        """

    private static let agentEventSQL = """
        CREATE TABLE agent_event (
          id          INTEGER PRIMARY KEY AUTOINCREMENT,
          session_id  TEXT NOT NULL REFERENCES session(id) ON DELETE CASCADE,
          ts          REAL NOT NULL,
          kind        TEXT NOT NULL,
          tool_name   TEXT,
          summary     TEXT,
          payload_json TEXT
        )
        """
}
