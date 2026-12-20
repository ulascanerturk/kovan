import AppKit

/// The question before a group's autopilot rule set becomes "unrestricted" (ADR-0036): it says plainly that
/// the assistant's model alone decides what gets approved there, and that terminal output can mislead it.
@MainActor
public enum UnrestrictedRulesAlert {
    /// Asks on the window, or in a dialog of its own without one.
    /// - Returns: true when the user chose to go on.
    public static func ask(group: String, in window: NSWindow?) async -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = Strings.format("autopilot.unrestricted.title", group)
        alert.informativeText = Strings.text("autopilot.unrestricted.message")
        alert.addButton(withTitle: Strings.text("autopilot.unrestricted.action"))
        alert.addButton(withTitle: Strings.text("sidebar.confirm.cancel"))
        let response: NSApplication.ModalResponse
        if let window {
            response = await alert.beginSheetModal(for: window)
        } else {
            response = alert.runModal()
        }
        return response == .alertFirstButtonReturn
    }
}
