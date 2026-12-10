import Foundation

/// A folder in the sidebar tree that holds sessions.
public struct TabGroup: Identifiable, Codable, Sendable, Hashable {
    /// Stable identity.
    public let id: GroupID
    /// Display name, for example "ödeme-servisi".
    public var name: String
    /// Default working directory of new sessions in the group.
    public var rootDirectory: URL?
    /// Theme colour token.
    public var colorToken: String?
    /// Whether the group is collapsed in the sidebar.
    public var isCollapsed: Bool
    /// Position among siblings.
    public var sortIndex: Int

    /// Creates a group.
    public init(
        id: GroupID,
        name: String,
        rootDirectory: URL? = nil,
        colorToken: String? = nil,
        isCollapsed: Bool = false,
        sortIndex: Int = 0
    ) {
        self.id = id
        self.name = name
        self.rootDirectory = rootDirectory
        self.colorToken = colorToken
        self.isCollapsed = isCollapsed
        self.sortIndex = sortIndex
    }
}
