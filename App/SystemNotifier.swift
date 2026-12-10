import AppKit
import KovanCore
import KovanUI
import UserNotifications

/// The operating-system side of the notification service: macOS notifications, the Dock badge and the
/// approval sound.
///
/// `UNUserNotificationCenter.current()` crashes in a process that has no bundle identifier, which is
/// what an unbundled SwiftPM build is. That build only gets the Dock badge and the sound; the
/// notification centre is never touched. Permission is asked for at the first notification, never at launch.
@MainActor
final class SystemNotifier: NSObject, SystemNotifying, UNUserNotificationCenterDelegate {
    /// Told when the user clicks a notification.
    var onActivate: (@MainActor (SessionID) -> Void)?

    private let usesNotificationCenter = Bundle.main.bundleIdentifier != nil
    private var sound: NSSound?

    override init() {
        super.init()
        // Setting the delegate does not prompt; it lets a click on a notification of an earlier launch arrive.
        if usesNotificationCenter { UNUserNotificationCenter.current().delegate = self }
    }

    func post(_ notification: SystemNotification) {
        guard usesNotificationCenter else { return }
        Task { await deliver(notification) }
    }

    func setDockBadge(_ count: Int) {
        NSApp.dockTile.badgeLabel = count > 0 ? String(count) : nil
    }

    func playAttentionSound() {
        sound = NSSound(named: "Glass")
        sound?.play()
    }

    private func deliver(_ notification: SystemNotification) async {
        let center = UNUserNotificationCenter.current()
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined:
            guard (try? await center.requestAuthorization(options: [.alert, .badge])) == true else { return }
        case .denied:
            return
        default:
            break
        }
        let content = UNMutableNotificationContent()
        content.title = notification.title
        content.body = notification.body
        content.threadIdentifier = notification.sessionID.raw.uuidString
        content.userInfo = ["sessionID": notification.sessionID.raw.uuidString]
        // One pending notification per session and kind: a repeat replaces the earlier one.
        let identifier = "\(notification.kind)-\(notification.sessionID.raw.uuidString)"
        try? await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let text = response.notification.request.content.userInfo["sessionID"] as? String,
            let raw = UUID(uuidString: text)
        else { return }
        await MainActor.run {
            NSApp.activate()
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
            onActivate?(SessionID(raw: raw))
        }
    }
}
