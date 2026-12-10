import Foundation
import KovanCore

/// A row of the sidebar outline: a group or a session.
enum SidebarItem: Hashable, Sendable {
    case group(GroupID)
    case session(SessionID)

    /// The pasteboard representation used while dragging.
    var pasteboardString: String {
        switch self {
        case .group(let id): "g:\(id.raw.uuidString)"
        case .session(let id): "s:\(id.raw.uuidString)"
        }
    }

    /// Reads a pasteboard representation back.
    init?(pasteboardString: String) {
        guard let separator = pasteboardString.firstIndex(of: ":"),
            let uuid = UUID(uuidString: String(pasteboardString[pasteboardString.index(after: separator)...]))
        else { return nil }
        switch pasteboardString[..<separator] {
        case "g": self = .group(GroupID(raw: uuid))
        case "s": self = .session(SessionID(raw: uuid))
        default: return nil
        }
    }
}

/// The order the outline shows, as plain values.
struct SidebarLayout: Equatable, Sendable {
    /// Groups in sidebar order.
    var groups: [GroupID]
    /// Every session of each group in tab order, including those the account filter hides.
    var sessions: [GroupID: [SessionID]]
    /// The sessions of each group that the outline shows (the account filter applied).
    var visible: [GroupID: [SessionID]]
}

/// What a drop changes in the stores.
enum SidebarDropIntent: Equatable, Sendable {
    /// `WorkspaceStore.moveGroup(_:to:)`.
    case moveGroup(GroupID, to: Int)
    /// `SessionStore.move(_:to:at:)`.
    case moveSession(SessionID, to: GroupID, at: Int)
}

/// A validated drop: where the outline should show the drop and what it does when it lands.
struct SidebarDropTarget: Equatable, Sendable {
    /// The parent to propose to the outline view; nil is the root.
    var parent: GroupID?
    /// The child index to propose; `-1` drops onto the parent itself.
    var childIndex: Int
    /// The change to apply.
    var intent: SidebarDropIntent
}

/// Turns what the outline view proposes for a drop into a store intent.
///
/// Pure functions over `SidebarLayout`, so the drop rules are tested without a view.
/// `childIndex` follows `NSOutlineView`: an index among the parent's shown children, counting the
/// dragged row itself, or `-1` for "on the item".
enum SidebarDropResolver {
    static func resolve(
        dragged: SidebarItem, parent: GroupID?, childIndex: Int, layout: SidebarLayout
    ) -> SidebarDropTarget? {
        switch dragged {
        case .group(let id): resolveGroup(id, parent: parent, childIndex: childIndex, layout: layout)
        case .session(let id): resolveSession(id, parent: parent, childIndex: childIndex, layout: layout)
        }
    }

    // MARK: Groups

    private static func resolveGroup(
        _ id: GroupID, parent: GroupID?, childIndex: Int, layout: SidebarLayout
    ) -> SidebarDropTarget? {
        guard let from = layout.groups.firstIndex(of: id) else { return nil }
        // A group never nests: a proposal over another group is moved to the root, before that group
        // when the pointer is on it or above its first child, after it otherwise.
        var proposed: Int
        if let parent {
            guard let over = layout.groups.firstIndex(of: parent) else { return nil }
            proposed = childIndex <= 0 ? over : over + 1
        } else {
            proposed = childIndex < 0 ? layout.groups.count : childIndex
        }
        proposed = min(max(proposed, 0), layout.groups.count)
        let final = proposed - (from < proposed ? 1 : 0)
        return SidebarDropTarget(parent: nil, childIndex: proposed, intent: .moveGroup(id, to: final))
    }

    // MARK: Sessions

    private static func resolveSession(
        _ id: SessionID, parent: GroupID?, childIndex: Int, layout: SidebarLayout
    ) -> SidebarDropTarget? {
        guard let group = parent, let full = layout.sessions[group] else { return nil }
        let rest = full.filter { $0 != id }
        let shown = layout.visible[group] ?? []

        // Dropping onto the group appends.
        guard childIndex >= 0 else {
            return SidebarDropTarget(
                parent: group, childIndex: -1, intent: .moveSession(id, to: group, at: rest.count))
        }
        let proposed = min(childIndex, shown.count)
        let before = shown.prefix(proposed)
        let restShown = shown.filter { $0 != id }
        let position = proposed - (before.contains(id) ? 1 : 0)

        // Translate the position among the shown rows into one among all rows of the group, so that
        // sessions hidden by the account filter keep their place next to their neighbours.
        let index: Int
        if restShown.isEmpty {
            index = rest.count
        } else if position >= restShown.count {
            index = (rest.firstIndex(of: restShown[restShown.count - 1]) ?? rest.count - 1) + 1
        } else {
            index = rest.firstIndex(of: restShown[position]) ?? rest.count
        }
        return SidebarDropTarget(
            parent: group, childIndex: proposed, intent: .moveSession(id, to: group, at: index))
    }

    // MARK: Tabs

    /// The index a tab dropped onto another tab of the same group ends up at.
    ///
    /// Dropping onto a tab takes that tab's place and pushes it, and the ones after it, one step along.
    static func tabIndex(dropOnto target: SessionID, in order: [SessionID]) -> Int? {
        order.firstIndex(of: target)
    }
}
