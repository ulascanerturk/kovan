import AppKit
import KovanTerminal
import SwiftUI

/// Hosts the terminal surface of the active session.
///
/// The surface comes from the session's engine and is opaque to this view (ADR-0012): it is embedded,
/// inset from the edges and given focus, nothing more.
struct TerminalHostView: NSViewRepresentable {
    let session: SessionRuntime

    func makeNSView(context: Context) -> TerminalContainerView {
        TerminalContainerView()
    }

    func updateNSView(_ container: TerminalContainerView, context: Context) {
        container.show(session.surface)
    }
}

/// The AppKit container that swaps terminal surfaces as the active session changes.
final class TerminalContainerView: NSView {
    private weak var current: NSView?
    /// Watches for clicks while the container is in a window (see ``focusTerminalIfClicked(_:)``).
    private var clickMonitor: Any?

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
    }

    /// Makes the shown surface the first responder, unless it already is.
    func focusTerminal() {
        guard let window, let current, window.firstResponder !== current else { return }
        window.makeFirstResponder(current)
    }

    func show(_ surface: any TerminalSurface) {
        let view = surface.view
        guard view !== current else { return }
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
        // Focus follows the session the user switched to; what the session printed while its
        // surface was outside the window is drawn now.
        DispatchQueue.main.async { [weak view] in
            guard let view, let window = view.window else { return }
            window.makeFirstResponder(view)
            surface.requestImmediateFrame()
        }
    }
}
