import Foundation
import Observation

/// The choices of the settings screen that live outside the window state: in the preferences of the app
/// and in the updater. Implemented by `App/`.
@MainActor
public protocol SettingsServicing: AnyObject {
    /// Whether a sound plays when a session starts to wait for an approval.
    var playsApprovalSound: Bool { get set }
    /// Whether this build has a running updater; without one the update choices are not shown.
    var canUpdate: Bool { get }
    /// Whether Kovan looks for updates by itself.
    var checksForUpdates: Bool { get set }
    /// Whether pre-releases are offered.
    var receivesBeta: Bool { get set }
    /// Called when one of the choices changed somewhere else (the Kovan menu).
    var onChange: (@MainActor () -> Void)? { get set }
}

/// State and intents of the settings screen (design §15.19). Every choice applies at once; there is
/// nothing to save.
@MainActor
@Observable
public final class SettingsScreenModel: OverlayKeyHandling {
    /// Called when the screen should go away.
    @ObservationIgnored public var onDismiss: (@MainActor () -> Void)?

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let services: any SettingsServicing
    /// Counts the reads of ``services``, which is not observable itself.
    private var revision = 0

    /// Creates the model over the app's stores and the choices kept outside them.
    public init(app: AppModel, services: any SettingsServicing) {
        self.app = app
        self.services = services
        services.onChange = { [weak self] in self?.revision += 1 }
    }

    // MARK: Choices of the window state

    /// The language of the app.
    public var language: AppLanguage {
        get { app.language }
        set { app.setLanguage(newValue) }
    }

    /// The theme of the app.
    public var theme: AppTheme {
        get { app.theme }
        set { app.setTheme(newValue) }
    }

    /// Whether the sidebar shows open pull requests.
    public var showsPullRequests: Bool {
        get { app.showsPullRequests }
        set { if newValue != app.showsPullRequests { app.togglePullRequests() } }
    }

    /// Whether the autopilot's decisions are written down.
    public var keepsAutopilotDecisions: Bool {
        get { app.keepsAutopilotDecisions }
        set { app.setKeepsAutopilotDecisions(newValue) }
    }

    /// Whether this Mac can show a simulator inside Kovan; otherwise the choice is not offered.
    public var canEmbedSimulators: Bool { app.devices.canEmbedSimulators }

    /// Whether an iOS simulator shows in a device pane.
    public var showsSimulatorPane: Bool {
        get { app.showsSimulatorPane }
        set { if newValue != app.showsSimulatorPane { app.toggleSimulatorPane() } }
    }

    // MARK: Choices kept elsewhere

    /// Whether a sound plays when a session starts to wait for an approval.
    public var playsApprovalSound: Bool {
        get { read(\.playsApprovalSound) }
        set { write(\.playsApprovalSound, newValue) }
    }

    /// Whether the update choices are offered.
    public var canUpdate: Bool { services.canUpdate }

    /// Whether Kovan looks for updates by itself.
    public var checksForUpdates: Bool {
        get { read(\.checksForUpdates) }
        set { write(\.checksForUpdates, newValue) }
    }

    /// Whether pre-releases are offered.
    public var receivesBeta: Bool {
        get { read(\.receivesBeta) }
        set { write(\.receivesBeta, newValue) }
    }

    private func read(_ choice: KeyPath<any SettingsServicing, Bool>) -> Bool {
        _ = revision
        return services[keyPath: choice]
    }

    private func write(_ choice: ReferenceWritableKeyPath<any SettingsServicing, Bool>, _ value: Bool) {
        services[keyPath: choice] = value
        revision += 1
    }

    // MARK: Intents

    /// Goes on to the account profiles, which have a screen of their own.
    public func openAccounts() {
        app.onOpenAccounts?()
    }

    /// Closes the screen.
    public func dismiss() {
        onDismiss?()
    }

    /// `esc` closes; everything else belongs to the focused control.
    public func handleKey(_ key: OverlayKey) -> Bool {
        guard key == .escape else { return false }
        dismiss()
        return true
    }
}
