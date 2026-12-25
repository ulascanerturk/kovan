import AppKit
import SwiftUI

/// Gives its one subview the width it asks for, but never more than there is.
///
/// A horizontal `ScrollView` takes all the width it is offered, which would push the button after the tabs
/// to the far end; `fixedSize` makes it as wide as its content, and then it has nothing to scroll.
struct FittingWidthLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let subview = subviews.first else { return .zero }
        let ideal = subview.sizeThatFits(.unspecified)
        return CGSize(
            width: min(ideal.width, proposal.width ?? ideal.width),
            height: proposal.height ?? ideal.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
    }
}

/// Lets a mouse wheel scroll the horizontal scroll view this view lies in.
///
/// A plain wheel only turns up and down, and a horizontal scroll view ignores that. Trackpads and the
/// Magic Mouse scroll sideways themselves; their gestures stay with the scroll view.
struct HorizontalWheelScrolling: NSViewRepresentable {
    /// Called when the user scrolls the scroll view, by wheel or by gesture.
    let onScroll: @MainActor () -> Void

    func makeNSView(context: Context) -> HorizontalWheelView {
        HorizontalWheelView()
    }

    func updateNSView(_ view: HorizontalWheelView, context: Context) {
        view.onScroll = onScroll
    }
}

/// The AppKit side of ``HorizontalWheelScrolling``.
final class HorizontalWheelView: NSView {
    /// How far one line of the wheel goes, in points.
    static let pointsPerLine: CGFloat = 30

    /// Watches for wheel events while the view is in a window.
    private var wheelMonitor: Any?
    /// Called when the user scrolls the scroll view, by wheel or by gesture.
    var onScroll: (@MainActor () -> Void)?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let wheelMonitor {
            NSEvent.removeMonitor(wheelMonitor)
            self.wheelMonitor = nil
        }
        guard window != nil else { return }
        wheelMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, self.isUnderPointer(event) else { return event }
            return self.handle(event) ? nil : event
        }
    }

    /// Whether the event lands on the scroll view (not on an overlay above it).
    private func isUnderPointer(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, let scrollView = enclosingScrollView,
            let hit = window.contentView?.hitTest(event.locationInWindow)
        else { return false }
        return hit === scrollView || hit.isDescendant(of: scrollView)
    }

    /// Takes a scroll event over the scroll view. False when the scroll view should get it itself.
    func handle(_ event: NSEvent) -> Bool {
        let isTaken = scroll(with: event)
        if isTaken || event.scrollingDeltaX != 0 { onScroll?() }
        return isTaken
    }

    /// Scrolls sideways by the vertical turn of a wheel. False when the event is not one, or when
    /// everything fits: the event then goes its usual way.
    private func scroll(with event: NSEvent) -> Bool {
        guard event.phase.isEmpty, event.momentumPhase.isEmpty,
            abs(event.scrollingDeltaY) > abs(event.scrollingDeltaX),
            let scrollView = enclosingScrollView, let document = scrollView.documentView
        else { return false }
        let clip = scrollView.contentView
        let end = document.frame.width - clip.bounds.width
        guard end > 0 else { return false }
        let distance = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : Self.pointsPerLine)
        let target = min(max(clip.bounds.origin.x - distance, 0), end)
        clip.scroll(to: NSPoint(x: target, y: clip.bounds.origin.y))
        scrollView.reflectScrolledClipView(clip)
        return true
    }
}
