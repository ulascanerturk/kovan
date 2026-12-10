import AppKit
import KovanUI
import SwiftUI

/// Shows one overlay screen (the agent launcher or the account profiles) over the content of the main
/// window, the same way the palette is shown: an overlay view, not a child window, so the window stays
/// key and the window snapshot captures it. While it is open, an ``OverlayKeyMonitor`` gives it the
/// keyboard and keeps typing away from the terminal underneath.
@MainActor
final class OverlayPresenter {
    private weak var window: NSWindow?
    private var overlay: NSView?
    private var monitor: OverlayKeyMonitor?
    private weak var previousResponder: NSResponder?

    init(window: NSWindow) {
        self.window = window
    }

    /// Whether an overlay is on screen.
    var isPresented: Bool { overlay != nil }

    /// Replaces whatever is shown with `view`, routing keys to `keys`.
    func present(_ view: some View, keys: some OverlayKeyHandling) {
        let wasPresented = isPresented
        let responder = window?.firstResponder
        dismiss(restoringFocus: false)
        guard let host = window?.contentView, let window else { return }
        if !wasPresented { previousResponder = responder }

        let hosting = NSHostingView(rootView: view)
        hosting.safeAreaRegions = []
        hosting.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(hosting)
        NSLayoutConstraint.activate([
            hosting.topAnchor.constraint(equalTo: host.topAnchor),
            hosting.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            hosting.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            hosting.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
        overlay = hosting
        monitor = OverlayKeyMonitor(window: window, handler: keys)
    }

    /// Removes the overlay and hands the keyboard focus back to what had it.
    func dismiss() {
        dismiss(restoringFocus: true)
    }

    private func dismiss(restoringFocus: Bool) {
        monitor?.stop()
        monitor = nil
        overlay?.removeFromSuperview()
        overlay = nil
        guard restoringFocus else { return }
        // The terminal that had the focus may be gone by now; then the action that follows picks the new focus.
        if let responder = previousResponder as? NSView, responder.window === window {
            window?.makeFirstResponder(responder)
        }
        previousResponder = nil
    }
}
