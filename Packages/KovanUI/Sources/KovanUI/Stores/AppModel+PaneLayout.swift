import Foundation
import KovanCore

/// Keeping the pane trees across launches (design §15.4): the document in `pane_layout.tree_json`.
extension AppModel {
    /// The layouts as they are stored: terminal panes only. An editor lives in memory, so the tree
    /// closes over its pane; a group left with one pane is not stored.
    var storedPaneLayout: StoredPaneLayout {
        var groups: [GroupID: StoredGroupPanes] = [:]
        for (group, layout) in paneLayouts {
            guard let root = layout.root.compactMapLeaves(\.stored), root.count >= 2 else { continue }
            groups[group] = StoredGroupPanes(root: root, focus: layout.focused.stored)
        }
        return StoredPaneLayout(groups: groups)
    }

    /// Applies the layouts of the last launch, after the sessions are there. A pane whose session is
    /// gone, belongs to another group or is of a kind this version does not know is dropped.
    func restorePaneLayouts(_ stored: StoredPaneLayout?) {
        var restored: [GroupID: PaneLayout] = [:]
        for (group, panes) in stored?.groups ?? [:] {
            let tab: (StoredPane) -> TabRef? = { pane in
                guard let id = pane.sessionID, self.sessions.sessions[id]?.meta.groupID == group else { return nil }
                return .session(id)
            }
            guard let root = panes.root.compactMapLeaves(tab), root.count >= 2,
                root.count <= PaneLayout.maxPanes, Set(root.leaves).count == root.count
            else { continue }
            let focused = panes.focus.flatMap(tab).flatMap { root.contains($0) ? $0 : nil } ?? root.leaves[0]
            restored[group] = PaneLayout(root: root, focused: focused)
        }
        paneLayouts = restored
        lastStoredPaneLayout = stored ?? StoredPaneLayout()
    }

    /// Writes the layouts when they differ from what was written last; called with the debounced save
    /// of the window state. Nothing is written without a repository or before the restore.
    func savePaneLayouts() {
        guard let persistence, let last = lastStoredPaneLayout else { return }
        let stored = storedPaneLayout
        guard stored != last else { return }
        lastStoredPaneLayout = stored
        let data = stored.isEmpty ? nil : try? stored.encoded()
        let workspaceID = workspace.record.id
        let repository = persistence.workspace
        writer.write { try await repository.savePaneLayout(data, for: workspaceID) }
    }
}
