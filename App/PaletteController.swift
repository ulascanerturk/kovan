import AppKit
import KovanUI
import SwiftUI

/// Presents the ⌘K palette as an overlay over the content of the main window.
///
/// An overlay view, not a child window: the window stays key, so the keyboard focus, the menu bar and
/// the responder chain behave as before; closing the palette hands the focus back by plain
/// `makeFirstResponder`; resizing, full screen and Spaces need no extra handling; and the window
/// snapshot used for design comparison captures it. The cost is that the panel cannot leave the window,
/// which the design does not ask for.
@MainActor
final class PaletteController {
    private let model: PaletteModel
    private weak var window: NSWindow?
    private var overlay: OverlayContainerView?

    init(model: PaletteModel, window: NSWindow) {
        self.model = model
        self.window = window
        model.onDismiss = { [weak self] in self?.dismiss() }
    }

    /// Whether the palette is on screen.
    var isPresented: Bool { overlay != nil }

    /// Shows the palette, or narrows it to another scope when it is already open.
    func present(scope: PaletteScope = .all, query: String = "") {
        if isPresented {
            // ⌘K again closes; ⌘⇧M / ⌘⇧A while open switch the scope.
            if scope == .all { dismiss() } else { model.setScope(scope) }
            return
        }
        guard let host = window?.contentView else { return }
        model.present(scope: scope, query: query)

        let view = NSHostingView(rootView: PaletteView(model: model))
        view.safeAreaRegions = []
        let container = OverlayContainerView(content: view, label: KovanStrings.text("palette.a11y.label"))
        container.install(in: host)
        overlay = container
    }

    /// Removes the palette and gives the keyboard focus back to what had it. The terminal that had it may be
    /// gone by now (a closed tab); then the action that follows picks the new focus.
    func dismiss() {
        overlay?.dismiss()
        overlay = nil
    }
}
