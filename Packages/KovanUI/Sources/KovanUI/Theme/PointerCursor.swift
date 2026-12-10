import AppKit
import SwiftUI

extension View {
    /// Shows the pointing hand over a clickable control, as the design system's `cursor: pointer` does for
    /// buttons, icon buttons, chips, sidebar rows, tabs, pickers and palette items.
    ///
    /// A disabled control (`isEnabled` of the environment) and `active == false` keep the system pointer —
    /// a row being renamed, for example, leaves the I-beam to its text field.
    func kovanPointerCursor(_ active: Bool = true) -> some View {
        modifier(PointingHandCursor(active: active))
    }
}

/// The pointing hand over the view while it is hovered.
private struct PointingHandCursor: ViewModifier {
    let active: Bool
    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        let shows = active && isEnabled
        if #available(macOS 15, *) {
            content.pointerStyle(shows ? .link : nil)
        } else {
            content.onContinuousHover { phase in
                guard shows else { return }
                switch phase {
                case .active: NSCursor.pointingHand.set()
                case .ended: NSCursor.arrow.set()
                }
            }
        }
    }
}
