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
    /// What the assistant's autopilot may approve in this group (ADR-0036); ask only by default.
    public var autopilotRules: AutopilotGroupRules

    /// Creates a group.
    public init(
        id: GroupID,
        name: String,
        rootDirectory: URL? = nil,
        colorToken: String? = nil,
        isCollapsed: Bool = false,
        sortIndex: Int = 0,
        autopilotRules: AutopilotGroupRules = .default
    ) {
        self.id = id
        self.name = name
        self.rootDirectory = rootDirectory
        self.colorToken = colorToken
        self.isCollapsed = isCollapsed
        self.sortIndex = sortIndex
        self.autopilotRules = autopilotRules
    }

    /// Decodes a group; a group encoded before ``autopilotRules`` existed has no such key and means ask only.
    public init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(GroupID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        rootDirectory = try values.decodeIfPresent(URL.self, forKey: .rootDirectory)
        colorToken = try values.decodeIfPresent(String.self, forKey: .colorToken)
        isCollapsed = try values.decode(Bool.self, forKey: .isCollapsed)
        sortIndex = try values.decode(Int.self, forKey: .sortIndex)
        autopilotRules = try values.decodeIfPresent(AutopilotGroupRules.self, forKey: .autopilotRules) ?? .default
    }
}
