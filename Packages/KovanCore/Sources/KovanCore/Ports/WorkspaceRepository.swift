import Foundation

/// The persisted frame of a window, stored as `{x, y, w, h}` JSON in `workspace.window_frame`.
public struct WindowFrame: Codable, Sendable, Hashable {
    /// Horizontal origin in points.
    public var x: Double
    /// Vertical origin in points.
    public var y: Double
    /// Width in points.
    public var width: Double
    /// Height in points.
    public var height: Double

    /// Creates a frame.
    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    private enum CodingKeys: String, CodingKey {
        case x
        case y
        case width = "w"
        case height = "h"
    }
}

/// The persisted state of a workspace (one window's worth of groups and sessions).
public struct WorkspaceRecord: Identifiable, Codable, Sendable, Hashable {
    /// Default sidebar width in points (`workspace.sidebar_width` default).
    public static let defaultSidebarWidth: Double = 288

    /// Stable identity.
    public let id: WorkspaceID
    /// Display name.
    public var name: String
    /// Last window frame, if known.
    public var windowFrame: WindowFrame?
    /// Sidebar width in points.
    public var sidebarWidth: Double
    /// Whether the inspector is open.
    public var inspectorOpen: Bool
    /// The session that was active when the state was saved.
    public var activeSessionID: SessionID?

    /// Creates a workspace record.
    public init(
        id: WorkspaceID = WorkspaceID(),
        name: String = "Default",
        windowFrame: WindowFrame? = nil,
        sidebarWidth: Double = WorkspaceRecord.defaultSidebarWidth,
        inspectorOpen: Bool = true,
        activeSessionID: SessionID? = nil
    ) {
        self.id = id
        self.name = name
        self.windowFrame = windowFrame
        self.sidebarWidth = sidebarWidth
        self.inspectorOpen = inspectorOpen
        self.activeSessionID = activeSessionID
    }
}

/// Storage of workspaces, tab groups and the pane layout.
///
/// Implemented by `KovanPersistence`; stores in `KovanUI` depend on this protocol only (ADR-0009).
public protocol WorkspaceRepository: Sendable {
    /// Returns the single default workspace, creating and saving it on first use.
    func loadDefaultWorkspace() async throws -> WorkspaceRecord

    /// Inserts or updates a workspace.
    func saveWorkspace(_ workspace: WorkspaceRecord) async throws

    /// Returns the groups of a workspace ordered by `sortIndex`.
    func loadGroups(in workspace: WorkspaceID) async throws -> [TabGroup]

    /// Inserts or updates a group in a workspace.
    func saveGroup(_ group: TabGroup, in workspace: WorkspaceID) async throws

    /// Deletes a group; the sessions it contains are deleted with it (`ON DELETE CASCADE`).
    func deleteGroup(_ id: GroupID) async throws

    /// Rewrites `sortIndex` of the given groups to match the order of `ids`.
    func reorderGroups(_ ids: [GroupID], in workspace: WorkspaceID) async throws

    /// Returns the pane split tree of a workspace as JSON, or `nil` when none was saved.
    ///
    /// The document (`StoredPaneLayout`, SDD §15.4) is opaque to the persistence layer.
    func loadPaneLayout(for workspace: WorkspaceID) async throws -> Data?

    /// Saves the pane split tree JSON of a workspace; `nil` removes it.
    func savePaneLayout(_ treeJSON: Data?, for workspace: WorkspaceID) async throws
}
