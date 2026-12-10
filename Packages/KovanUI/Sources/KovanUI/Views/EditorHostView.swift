import AppKit
import SwiftUI

/// Hosts the window's editor surface (ADR-0021): the one web view moves into whichever editor tab is
/// in front. Showing it does not take the keyboard; opening a file with focus or clicking it does.
struct EditorHostView: NSViewRepresentable {
    let display: any EditorDisplaying
    /// Called when a click lands on the editor (a split's pane gets the focus with it).
    var onClick: (@MainActor () -> Void)?

    func makeNSView(context: Context) -> EditorContainerView {
        EditorContainerView()
    }

    func updateNSView(_ container: EditorContainerView, context: Context) {
        container.onClick = onClick
        container.show(display.view)
    }
}

/// The AppKit container of the editor surface.
final class EditorContainerView: NSView {
    private weak var current: NSView?
    /// Watches for clicks on the editor while the container is in a window; never consumes them.
    private var clickMonitor: Any?
    /// Called when a click lands on the editor.
    var onClick: (@MainActor () -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let clickMonitor {
            NSEvent.removeMonitor(clickMonitor)
            self.clickMonitor = nil
        }
        guard window != nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            self?.noteClick(event)
            return event
        }
    }

    /// Reports a click that lands on the editor surface (not on an overlay above it).
    private func noteClick(_ event: NSEvent) {
        guard let onClick, let window, event.window === window, let current,
            let hit = window.contentView?.hitTest(event.locationInWindow),
            hit === current || hit.isDescendant(of: current)
        else { return }
        onClick()
    }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("EditorContainerView is created in code")
    }

    func show(_ view: NSView) {
        guard view !== current || view.superview !== self else { return }
        current?.removeFromSuperview()
        view.removeFromSuperview()
        view.translatesAutoresizingMaskIntoConstraints = false
        addSubview(view)
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: topAnchor),
            view.leadingAnchor.constraint(equalTo: leadingAnchor),
            view.trailingAnchor.constraint(equalTo: trailingAnchor),
            view.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        current = view
    }
}
