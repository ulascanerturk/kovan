import AppKit

/// Entry point. The app uses the AppKit life cycle: the window is an `NSWindow` built in code
/// and SwiftUI is hosted inside it (ADR-0001).
@main
@MainActor
enum Main {
    static func main() {
        let application = NSApplication.shared
        let delegate = AppDelegate()
        application.delegate = delegate
        application.setActivationPolicy(.regular)
        application.run()
    }
}
