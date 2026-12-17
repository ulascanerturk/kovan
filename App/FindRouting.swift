import AppKit
import KovanUI

/// Where a find command of the Edit menu goes (design §15.8).
///
/// A view that has the keyboard and searches itself keeps the command: a terminal surface answers the
/// standard find action with the engine's find bar, a text view that shows a find bar does too. When
/// nothing in the keyboard's chain takes it — the keyboard is in the explorer, the sidebar, a text
/// field, or in the editor page, which has no find action of AppKit's — the command goes to the tab in
/// front of the main window.
@MainActor
enum FindRouting {
    /// The standard find action; a menu item's tag says which command it is.
    static let panelAction = #selector(NSTextView.performFindPanelAction(_:))

    /// The command a find menu item stands for.
    static func command(for item: NSValidatedUserInterfaceItem) -> FindCommand? {
        switch UInt(exactly: item.tag) {
        case NSFindPanelAction.showFindPanel.rawValue: .show
        case NSFindPanelAction.next.rawValue: .next
        case NSFindPanelAction.previous.rawValue: .previous
        case NSFindPanelAction.setFindString.rawValue: .useSelection
        default: nil
        }
    }

    /// The item a responder is asked about and sent: the standard find action with the command's tag.
    /// The menu's own items carry the app's action, which a responder knows nothing about.
    static func standardItem(for item: NSValidatedUserInterfaceItem) -> NSMenuItem {
        let standard = NSMenuItem(title: "", action: panelAction, keyEquivalent: "")
        standard.tag = item.tag
        return standard
    }

    /// The first responder in a chain that answers the standard find action and accepts this command.
    ///
    /// A responder that answers but refuses is passed over: a field's editor is a text view without a
    /// find bar, and the field may sit in a terminal's find bar — the terminal above it takes the
    /// command then.
    /// - Parameter responder: where the chain starts — the first responder of the key window.
    static func nativeTarget(for item: NSValidatedUserInterfaceItem, from responder: NSResponder?) -> NSResponder? {
        let standard = standardItem(for: item)
        var next = responder
        while let current = next {
            if current.responds(to: panelAction) {
                let accepts = (current as? NSUserInterfaceValidations)?.validateUserInterfaceItem(standard) ?? true
                if accepts { return current }
            }
            next = current.nextResponder
        }
        return nil
    }
}
