import AppKit
import KovanUI

/// Builds the notification service with the operating-system notifier and lets it know when the app
/// becomes active again. Owned by `AppDelegate` for the life of the app, which only creates it.
@MainActor
final class NotificationComposition {
    private let notifier = SystemNotifier()
    private let service: NotificationService

    init(model: AppModel, settings: SettingsServices) {
        service = NotificationService(
            sessions: model.sessions,
            workspace: model.workspace,
            notifier: notifier,
            approvalSoundEnabled: { settings.playsApprovalSound }
        )
        // `kovan notify` (design §11.5): a click leads to the session like any other notification.
        let notifier = notifier
        model.onScriptNotification = { notifier.post($0) }
        // The observer lives as long as the app, like this object.
        NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.service.appDidBecomeActive() }
        }
    }
}
