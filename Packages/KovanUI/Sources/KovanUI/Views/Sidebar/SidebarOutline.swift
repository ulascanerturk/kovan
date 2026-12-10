import SwiftUI

/// The sidebar's tree of groups and sessions: an `NSOutlineView` (ADR-0001) whose rows are SwiftUI views.
struct SidebarOutline: NSViewRepresentable {
    let model: AppModel

    func makeCoordinator() -> SidebarOutlineController {
        SidebarOutlineController(model: model)
    }

    func makeNSView(context: Context) -> NSScrollView {
        context.coordinator.start()
        return context.coordinator.scrollView
    }

    func updateNSView(_ view: NSScrollView, context: Context) {}
}
