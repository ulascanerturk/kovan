import Foundation
import KovanTerminal

/// A find command of the Edit menu (⌘F, ⌘G, ⇧⌘G, ⌘E).
public enum FindCommand: String, Sendable, Equatable, CaseIterable {
    /// Show the find bar of the tab in front.
    case show
    /// Go to the next match.
    case next
    /// Go to the previous match.
    case previous
    /// Search for the selection.
    case useSelection

    /// The command as the terminal surface names it.
    var terminalAction: TerminalFindAction {
        switch self {
        case .show: .show
        case .next: .next
        case .previous: .previous
        case .useSelection: .useSelection
        }
    }
}

/// Find in the tab in front, wherever the keyboard is in the window (design §15.8).
///
/// With the keyboard on a terminal the engine's surface answers the standard find actions itself, and
/// in the editor the page does. These intents are for the rest: the keyboard in the explorer after a
/// single click opened a file, in the sidebar, in the right panel — and the Edit menu while an editor
/// is in front.
extension AppModel {
    /// Whether the tab in front can be searched: a terminal or a loaded editor. The changes, the
    /// browser and the device tabs have no find.
    public var canFind: Bool {
        switch frontTab {
        case .editor: editors.canFind
        case .session(let id): sessions.sessions[id] != nil
        case .changes, .browser, .device, nil: false
        }
    }

    /// Runs a find command on the tab in front; the tab takes the keyboard with it.
    public func find(_ command: FindCommand) {
        switch frontTab {
        case .editor: editors.find(command)
        case .session(let id): sessions.sessions[id]?.surface.performFind(command.terminalAction)
        case .changes, .browser, .device, nil: break
        }
    }
}
