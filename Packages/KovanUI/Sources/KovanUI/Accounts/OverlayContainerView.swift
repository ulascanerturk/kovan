import AppKit

/// Holds a screen that is shown over the main window (the palette, the launcher, the forms) and makes it
/// behave like a dialog (design §15.18): it covers its host, takes the keyboard from what lies beneath and
/// gives it back, and while it is there the rest of the window is not in the accessibility tree.
///
/// The container itself is the resting place of the keyboard: it accepts the focus and does nothing with a
/// key, so a screen without a focused control never leaves the keyboard with the terminal beneath.
@MainActor
public final class OverlayContainerView: NSView {
    private let content: NSView
    private weak var previousResponder: NSView?

    /// Wraps a screen; `label` is what VoiceOver calls it.
    public init(content: NSView, label: String) {
        self.content = content
        super.init(frame: .zero)
        translatesAutoresizingMaskIntoConstraints = false
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        pin(content, to: self)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilitySubrole(.dialog)
        setAccessibilityLabel(label)
        setAccessibilityModal(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("OverlayContainerView is created in code")
    }

    override public var acceptsFirstResponder: Bool { true }

    /// ⇥ and ⇧⇥ go from the resting place to the first and the last control; other keys end here.
    override public func keyDown(with event: NSEvent) {
        switch OverlayKey(event: event) {
        case .tab: window?.selectKeyView(following: self)
        case .backtab: window?.selectKeyView(preceding: self)
        default: break
        }
    }

    /// Whether the keyboard is on the screen: on the container or on a control in it.
    public var hasFocus: Bool { holds(window?.firstResponder) }

    /// Whether a control of the screen, not the container, has the keyboard.
    var hasFocusedControl: Bool { hasFocus && window?.firstResponder !== self }

    /// Covers `host` and takes the keyboard. `previous` is what had it before a screen this one replaces.
    public func install(in host: NSView, replacing previous: OverlayContainerView? = nil) {
        guard let window = host.window else { return }
        previousResponder = previous?.previousResponder ?? Self.owner(of: window.firstResponder)
        previous?.removeFromSuperview()
        host.addSubview(self)
        pin(self, to: host)
        // A field of the screen that asks for the keyboard does so later and gets it.
        if !hasFocus { window.makeFirstResponder(self) }
        NSAccessibility.post(element: host, notification: .layoutChanged)
    }

    /// Takes the screen away and hands the keyboard back to what had it, if that is still in the window.
    public func dismiss() {
        let window = window
        let host = superview
        removeFromSuperview()
        if let previousResponder, let window, previousResponder.window === window {
            window.makeFirstResponder(previousResponder)
        }
        if let host { NSAccessibility.post(element: host, notification: .layoutChanged) }
    }

    /// Puts the controls the screen has now into a ring of their own for ⇥ and ⇧⇥.
    ///
    /// AppKit works out the order of a window's views when the window first appears, not for views added
    /// later: without this ⇥ in a form skipped the next field and went to the terminal beneath.
    func closeKeyViewLoop() {
        guard let window else { return }
        window.recalculateKeyViewLoop()
        var last: NSView = self
        var seen: Set<ObjectIdentifier> = [ObjectIdentifier(self)]
        while let next = last.nextKeyView, next.isDescendant(of: self),
            seen.insert(ObjectIdentifier(next)).inserted
        {
            last = next
        }
        last.nextKeyView = self
    }

    /// Takes the keyboard back when it went to something beneath the screen.
    func confineFocus() {
        guard let window, !hasFocus else { return }
        window.makeFirstResponder(self)
    }

    /// The screen on top of `host`'s other views, if one is shown.
    public static func frontmost(in host: NSView) -> OverlayContainerView? {
        host.subviews.last { $0 is OverlayContainerView } as? OverlayContainerView
    }

    private func holds(_ responder: NSResponder?) -> Bool {
        guard let view = Self.owner(of: responder) else { return false }
        return view === self || view.isDescendant(of: self)
    }

    /// The view that has the keyboard. A text field edits through the window's shared field editor, which is
    /// gone once the field loses the keyboard; the field stands for it.
    private static func owner(of responder: NSResponder?) -> NSView? {
        if let editor = responder as? NSTextView, editor.isFieldEditor, let field = editor.delegate as? NSView {
            return field
        }
        return responder as? NSView
    }

    private func pin(_ view: NSView, to host: NSView) {
        NSLayoutConstraint.activate([
            view.topAnchor.constraint(equalTo: host.topAnchor),
            view.bottomAnchor.constraint(equalTo: host.bottomAnchor),
            view.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            view.trailingAnchor.constraint(equalTo: host.trailingAnchor),
        ])
    }
}

/// A view whose accessibility children are the overlay screen alone while one is shown over it.
///
/// Overridden, not set: `setAccessibilityChildren(nil)` does not bring the view's own children back.
@MainActor
open class OverlayHostView: NSView {
    override open func accessibilityChildren() -> [Any]? {
        if let overlay = OverlayContainerView.frontmost(in: self) { return [overlay] }
        return super.accessibilityChildren()
    }
}
