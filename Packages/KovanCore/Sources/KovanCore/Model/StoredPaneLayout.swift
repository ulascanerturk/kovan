import Foundation

/// A pane as it is stored: the kind of content and the identifier of what it shows (design §15.4).
///
/// The kind is kept as text so that a layout written by a newer version can still be read: a kind this
/// version does not know stays in the value and the reader drops the pane.
public struct StoredPane: Codable, Hashable, Sendable {
    /// The kind of a terminal pane; its identifier is the session's.
    public static let sessionKind = "session"

    /// The kind of a changes pane (design §15.10); its identifier is its session's.
    public static let changesKind = "changes"

    /// What the pane shows: ``sessionKind`` or ``changesKind``; `browser` is reserved.
    public var kind: String
    /// The identifier of the content, as its kind defines it.
    public var id: UUID

    /// Creates a stored pane.
    public init(kind: String, id: UUID) {
        self.kind = kind
        self.id = id
    }

    /// The stored form of a terminal pane.
    public init(session: SessionID) {
        self.init(kind: Self.sessionKind, id: session.raw)
    }

    /// The stored form of the changes pane of a session.
    public init(changesOf session: SessionID) {
        self.init(kind: Self.changesKind, id: session.raw)
    }

    /// The session of a terminal pane; nil for every other kind.
    public var sessionID: SessionID? {
        kind == Self.sessionKind ? SessionID(raw: id) : nil
    }

    /// The session a changes pane belongs to; nil for every other kind.
    public var changesSessionID: SessionID? {
        kind == Self.changesKind ? SessionID(raw: id) : nil
    }
}

/// The stored pane tree of one tab group.
public struct StoredGroupPanes: Codable, Equatable, Sendable {
    /// The tree.
    public var root: PaneNode<StoredPane>
    /// The pane that had the focus.
    public var focus: StoredPane?

    /// Creates the stored tree of a group.
    public init(root: PaneNode<StoredPane>, focus: StoredPane? = nil) {
        self.root = root
        self.focus = focus
    }
}

/// The pane trees of a workspace's groups: the content of `pane_layout.tree_json` (design §8.2, §15.4).
///
/// The persistence layer carries the document as opaque JSON; this type owns its format.
public struct StoredPaneLayout: Equatable, Sendable {
    /// The version of the document this build writes and reads.
    public static let currentVersion = 1

    /// The tree of every group that is split.
    public var groups: [GroupID: StoredGroupPanes]

    /// Creates a layout.
    public init(groups: [GroupID: StoredGroupPanes] = [:]) {
        self.groups = groups
    }

    /// Whether no group is split.
    public var isEmpty: Bool { groups.isEmpty }

    /// The document as JSON, with sorted keys so that the same layout always gives the same bytes.
    public func encoded() throws -> Data {
        let document = Document(
            version: Self.currentVersion,
            groups: Dictionary(uniqueKeysWithValues: groups.map { ($0.key.raw.uuidString, $0.value) }))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(document)
    }

    /// Reads a stored document. Nil when it is not a layout this build understands — malformed JSON or
    /// another version — so that a bad layout never keeps a workspace from being restored.
    public static func decode(_ data: Data) -> StoredPaneLayout? {
        guard let document = try? JSONDecoder().decode(Document.self, from: data),
            document.version == currentVersion
        else { return nil }
        var groups: [GroupID: StoredGroupPanes] = [:]
        for (key, panes) in document.groups {
            guard let raw = UUID(uuidString: key) else { continue }
            groups[GroupID(raw: raw)] = panes
        }
        return StoredPaneLayout(groups: groups)
    }

    private struct Document: Codable {
        var version: Int
        var groups: [String: StoredGroupPanes]

        enum CodingKeys: String, CodingKey {
            case version = "v"
            case groups
        }
    }
}
