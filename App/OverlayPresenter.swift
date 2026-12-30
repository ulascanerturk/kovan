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
    private var overlay: OverlayContainerView?
    private var labelKey = ""
    private var monitor: OverlayKeyMonitor?

    init(window: NSWindow) {
        self.window = window
    }

    /// Whether an overlay is on screen.
    var isPresented: Bool { overlay != nil }

    /// Replaces whatever is shown with `view`, routing keys to `keys`. `labelKey` names the screen for
    /// VoiceOver.
    func present(_ view: some View, labelKey: String, keys: some OverlayKeyHandling) {
        guard let host = window?.contentView, let window else { return }
        monitor?.stop()
        let hosting = NSHostingView(rootView: view)
        hosting.safeAreaRegions = []
        let container = OverlayContainerView(content: hosting, label: KovanStrings.text(labelKey))
        container.install(in: host, replacing: overlay)
        overlay = container
        self.labelKey = labelKey
        monitor = OverlayKeyMonitor(window: window, overlay: container, handler: keys)
    }

    /// Names the open screen again after the language changed.
    func languageChanged() {
        overlay?.setAccessibilityLabel(KovanStrings.text(labelKey))
    }

    /// Removes the overlay and hands the keyboard focus back to what had it. The terminal that had it may be
    /// gone by now; then the action that follows picks the new focus.
    func dismiss() {
        monitor?.stop()
        monitor = nil
        overlay?.dismiss()
        overlay = nil
    }
}
