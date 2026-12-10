import AppKit
import KovanUI

/// Builds the notification service with the operating-system notifier and lets it know when the app
/// becomes active again. Owned by `AppDelegate` for the life of the app, which only creates it.
@MainActor
final class NotificationComposition {
    private let notifier = SystemNotifier()
    private let service: NotificationService

    init(model: AppModel) {
        service = NotificationService(
            sessions: model.sessions,
            workspace: model.workspace,
            notifier: notifier,
            // No settings screen yet: the sound is opt-in through `defaults`.
            approvalSoundEnabled: { UserDefaults.standard.bool(forKey: "notifications.approvalSound") }
        )
        // The observer lives as long as the app, like this object.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.service.appDidBecomeActive() }
        }
    }
}
