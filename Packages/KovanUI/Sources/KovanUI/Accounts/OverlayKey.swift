import AppKit

/// A key the overlay screens (agent launcher, account profiles) react to.
public enum OverlayKey: Equatable, Sendable {
    case up, down, left, right
    case tab, backtab
    case `return`, escape, space
}

/// A screen shown over the main window that takes the keyboard while it is open.
@MainActor
public protocol OverlayKeyHandling: AnyObject {
    /// Handles a key; returns true when it was used. Called only for keys typed outside a text field,
    /// except `escape`, which is always offered.
    func handleKey(_ key: OverlayKey) -> Bool
}

extension OverlayKey {
    /// The overlay key of an event, or nil for any other key or one typed with ⌘, ⌃ or ⌥.
    public init?(event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return nil }
        switch event.keyCode {
        case 126: self = .up
        case 125: self = .down
        case 123: self = .left
        case 124: self = .right
        case 48: self = event.modifierFlags.contains(.shift) ? .backtab : .tab
        case 36, 76: self = .return
        case 53: self = .escape
        case 49: self = .space
        default: return nil
        }
    }
}

/// Routes the keys of the window to an overlay while it is shown.
///
/// A local event monitor, not a responder: the terminal underneath keeps the first responder, and
/// nothing typed may reach it while an overlay is open. Keys typed into a text field of the overlay
/// stay with the field; only `esc` is taken from it (not while an input method is composing).
@MainActor
public final class OverlayKeyMonitor {
    private var monitor: Any?
    private weak var window: NSWindow?
    private weak var handler: (any OverlayKeyHandling)?

    /// Starts routing the keys of `window` to `handler`.
    public init(window: NSWindow, handler: any OverlayKeyHandling) {
        self.window = window
        self.handler = handler
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            // Local monitors run on the main thread; the event never leaves it.
            nonisolated(unsafe) let event = event
            let consumed = MainActor.assumeIsolated { self?.route(event) ?? false }
            return consumed ? nil : event
        }
    }

    /// Stops routing keys.
    public func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// Returns true when the event was consumed.
    private func route(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, let handler else { return false }
        // Menu shortcuts (⌘Q, ⌘W, …) keep working.
        if event.modifierFlags.contains(.command) { return false }
        if let editor = window.firstResponder as? NSTextView, editor.isFieldEditor {
            guard event.keyCode == 53, !editor.hasMarkedText() else { return false }
            return handler.handleKey(.escape)
        }
        // Whatever is typed must not reach the terminal beneath.
        if let key = OverlayKey(event: event) { _ = handler.handleKey(key) }
        return true
    }
}
