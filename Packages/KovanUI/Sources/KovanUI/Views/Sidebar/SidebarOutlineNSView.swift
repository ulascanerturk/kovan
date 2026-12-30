import AppKit
import SwiftUI

/// The outline view of the sidebar, stripped of everything the design draws itself: no disclosure
/// triangles, indentation or selection highlight. It adds the hooks the controller needs: clicks
/// that were not drags, context menus, ⏎ and ⌫.
final class SidebarOutlineNSView: NSOutlineView {
    /// A click that ended without a drag: row and click count.
    var onClick: ((_ row: Int, _ clickCount: Int) -> Void)?
    /// The context menu of a row.
    var onMenu: ((_ row: Int) -> NSMenu?)?
    /// ⏎ with the outline focused.
    var onReturn: (() -> Void)?
    /// ⌫ with the outline focused.
    var onDelete: (() -> Void)?
    /// True while a mouse press is selecting rows (as opposed to the arrow keys or the store).
    private(set) var isMouseSelecting = false
    /// Set by the controller when the press turned into a drag.
    var didDrag = false

    override func accessibilityLabel() -> String? { Strings.text("sidebar.groups.title") }

    override func frameOfOutlineCell(atRow row: Int) -> NSRect { .zero }

    override func mouseDown(with event: NSEvent) {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        didDrag = false
        isMouseSelecting = true
        super.mouseDown(with: event)
        isMouseSelecting = false
        if row >= 0, !didDrag { onClick?(row, event.clickCount) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let row = self.row(at: convert(event.locationInWindow, from: nil))
        guard row >= 0 else { return nil }
        return onMenu?(row)
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 36, 76: onReturn?()  // return, keypad enter
        case 51, 117: onDelete?()  // delete, forward delete
        default: super.keyDown(with: event)
        }
    }
}

/// A row background that draws nothing: the hosted SwiftUI row paints selection and hover itself.
/// Only the drop-on-group feedback is drawn, in a design-system ink instead of the system blue.
final class SidebarRowView: NSTableRowView {
    override var isEmphasized: Bool {
        get { false }
        set {}
    }

    override func drawBackground(in dirtyRect: NSRect) {}

    override func drawSelection(in dirtyRect: NSRect) {}

    override func drawDraggingDestinationFeedback(in dirtyRect: NSRect) {
        let rect = bounds.insetBy(dx: 9, dy: 1)
        let path = NSBezierPath(roundedRect: rect, xRadius: KovanRadius.md, yRadius: KovanRadius.md)
        path.lineWidth = 1.5
        NSColor(KovanColor.inkSecondary).setStroke()
        path.stroke()
    }
}

/// A cell that lets mouse events fall through to the outline (selection, drag, double click) unless
/// the row is being renamed and its text field needs them.
final class SidebarHostingView: NSHostingView<AnyView> {
    var acceptsHits: () -> Bool = { false }

    override func hitTest(_ point: NSPoint) -> NSView? {
        acceptsHits() ? super.hitTest(point) : nil
    }
}

/// A menu item that runs a closure.
final class SidebarMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(_ title: String, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("SidebarMenuItem is created in code")
    }

    @objc private func fire() { handler() }
}
