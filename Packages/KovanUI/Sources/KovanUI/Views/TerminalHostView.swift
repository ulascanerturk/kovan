import AppKit
import KovanTerminal
import SwiftUI

/// Hosts the terminal surface of the active session.
///
/// The surface comes from the session's engine and is opaque to this view (ADR-0012): it is embedded,
/// inset from the edges and given focus, nothing more.
struct TerminalHostView: NSViewRepresentable {
    let session: SessionRuntime
    /// The session's name, for VoiceOver.
    let title: String
    /// Whether this terminal takes the keyboard when it is shown: in a split only the focused pane does.
    var takesFocus = true
    /// Called when a click lands on the terminal (a split's pane gets the focus with it).
    var onClick: (@MainActor () -> Void)?

    func makeNSView(context: Context) -> TerminalContainerView {
        TerminalContainerView()
    }

    func updateNSView(_ container: TerminalContainerView, context: Context) {
        container.onClick = onClick
        container.show(session.surface, takesFocus: takesFocus)
        // The engine says what is on screen, the UI which terminal it is (design §15.18).
        session.surface.view.setAccessibilityLabel(Strings.format("a11y.terminal", title))
    }
}

/// The AppKit container that swaps terminal surfaces as the active session changes.
final class TerminalContainerView: NSView {
    private weak var current: NSView?
    /// Watches for clicks while the container is in a window (see ``focusTerminalIfClicked(_:)``).
    private var clickMonitor: Any?
    /// Whether the shown surface should have the keyboard.
    private var takesFocus = true
    /// Called after a click on the surface gave it the keyboard.
    var onClick: (@MainActor () -> Void)?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("TerminalContainerView is created in code")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        guard window != nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.focusTerminalIfClicked(event)
            return event
        }
    }

    /// A click on the terminal gives it the keyboard.
    ///
    /// The surface is the engine's own view and takes its clicks itself, but it does not claim the
    /// keyboard back from a text field elsewhere in the window (the assistant's input, a form): after
    /// typing there, a click on the terminal left the keys where they were. The event is only watched,
    /// never consumed, so selection and mouse reporting work as before.
    func focusTerminalIfClicked(_ event: NSEvent) {
        guard let window, event.window === window, let current else { return }
        // Only a click that really lands on the surface: not one on an overlay shown above it.
        guard let hit = window.contentView?.hitTest(event.locationInWindow),
            hit === current || hit.isDescendant(of: current)
        else { return }
        focusTerminal()
        onClick?()
    }

    /// Makes the shown surface the first responder, unless it already is.
    func focusTerminal() {
        guard let window, let current, window.firstResponder !== current else { return }
        window.makeFirstResponder(current)
    }

    func show(_ surface: any TerminalSurface, takesFocus: Bool = true) {
        let view = surface.view
        let gainsFocus = takesFocus && !self.takesFocus
        self.takesFocus = takesFocus
        guard view !== current else {
            // The pane of a split that just got the focus takes the keyboard.
            if gainsFocus { DispatchQueue.main.async { [weak self] in self?.focusTerminal() } }
            return
        }
        current?.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        let insets = KovanMetrics.terminalInsets
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor, constant: insets.top),
            view.leadingAnchor.constraint(equalTo: leadingAnchor, constant: insets.leading),
            view.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -insets.trailing),
            view.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -insets.bottom),
        ])
        current = view
        // Focus follows the session the user switched to (in a split, only to the focused pane); what
        // the session printed while its surface was outside the window is drawn now.
        DispatchQueue.main.async { [weak view] in
            guard let view, let window = view.window else { return }
            if takesFocus { window.makeFirstResponder(view) }
            surface.requestImmediateFrame()
        }
    }
}
