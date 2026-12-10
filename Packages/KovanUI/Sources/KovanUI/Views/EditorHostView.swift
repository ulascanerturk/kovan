import AppKit
import SwiftUI

/// Hosts the window's editor surface (ADR-0021): the one web view moves into whichever editor tab is
/// in front. Showing it does not take the keyboard; opening a file with focus or clicking it does.
struct EditorHostView: NSViewRepresentable {
    let display: any EditorDisplaying

    func makeNSView(context: Context) -> EditorContainerView {
        EditorContainerView()
    }

    func updateNSView(_ container: EditorContainerView, context: Context) {
        container.show(display.view)
    }
}

/// The AppKit container of the editor surface.
final class EditorContainerView: NSView {
    private weak var current: NSView?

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
