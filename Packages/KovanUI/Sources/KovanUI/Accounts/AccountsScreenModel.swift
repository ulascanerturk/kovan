import Foundation
import KovanCore
import Observation

/// A removal waiting for the user's confirmation.
public struct ProfileRemoval: Equatable, Sendable {
    /// The profile that would be removed.
    public let profile: AccountProfile
    /// Whether the profile directory is deleted too. Off by default: it holds the CLI's sign-in and history.
    public var deletesDirectory = false
}

/// State and intents of the account profiles screen: the list, the create / edit form, the removal
/// confirmation and the connection tests.
@MainActor
@Observable
public final class AccountsScreenModel: OverlayKeyHandling {
    /// The open create / edit form, if any.
    public private(set) var form: ProfileFormModel?
    /// The removal waiting for confirmation, if any.
    public private(set) var removal: ProfileRemoval?
    /// The last connection test of each profile, in memory only.
    public private(set) var versionResults: [AccountID: CLIVersionResult] = [:]
    /// Profiles whose connection test is running.
    public private(set) var testing: Set<AccountID> = []

    /// Closes the screen; set by whoever presents it.
    @ObservationIgnored public var onDismiss: (@MainActor () -> Void)?

    @ObservationIgnored private let app: AppModel
    @ObservationIgnored private let services: any ProfileServicing

    /// Creates the screen model.
    public init(app: AppModel, services: any ProfileServicing) {
        self.app = app
        self.services = services
    }

    /// The profiles in display order.
    public var accounts: [AccountProfile] { app.accounts.accounts }

    /// Whether profiles of an agent can be tested and launched in this build.
    public func isSupported(_ agent: AgentKind) -> Bool { services.supportedAgents.contains(agent) }

    /// The number of open tabs that run under a profile, for the removal warning.
    public func openSessionCount(of profile: AccountProfile) -> Int {
        app.sessions.sessions.values.filter { $0.meta.accountID == profile.id }.count
    }

    // MARK: Opening

    /// Shows the list, or the create form straight away.
    public func present(creating: Bool = false) {
        discardForm()
        removal = nil
        if creating { beginCreate() }
    }

    /// Opens the form for a new profile.
    public func beginCreate() {
        discardForm()
        form = ProfileFormModel(app: app, services: services)
    }

    /// Opens the form for an existing profile.
    public func beginEdit(_ profile: AccountProfile) {
        discardForm()
        form = ProfileFormModel(app: app, services: services, editing: profile)
    }

    /// Whether the profile's directory was made by Kovan and may be deleted with the profile.
    public func ownsDirectory(of profile: AccountProfile) -> Bool { services.ownsDirectory(of: profile) }

    /// Shows what installing a profile's hooks again would change; nothing is written before approval.
    public func beginReinstallHooks(_ profile: AccountProfile) {
        discardForm()
        form = ProfileFormModel(app: app, services: services, reinstallingHooksOf: profile)
    }

    /// Closes the form and shows the list.
    public func closeForm() {
        discardForm()
    }

    /// Opens an agent tab with a profile, so the user signs in with the CLI's own flow, and closes the screen.
    @discardableResult
    public func openLoginSession(_ profile: AccountProfile) -> Task<Void, Never> {
        dismiss()
        return app.launchAgent(profile: profile, model: nil)
    }

    // MARK: Connection test

    /// Runs the CLI's `--version` for a profile and remembers the answer.
    @discardableResult
    public func testConnection(_ profile: AccountProfile) -> Task<Void, Never> {
        testing.insert(profile.id)
        versionResults[profile.id] = nil
        let services = services
        return Task {
            let result = await services.checkVersion(of: profile)
            versionResults[profile.id] = result
            testing.remove(profile.id)
        }
    }

    // MARK: Removal

    /// Asks for confirmation to remove a profile.
    public func beginRemove(_ profile: AccountProfile) {
        discardForm()
        removal = ProfileRemoval(profile: profile)
    }

    /// Sets whether the profile directory is deleted with the profile.
    public func setRemovalDeletesDirectory(_ deletes: Bool) {
        removal?.deletesDirectory = deletes
    }

    /// Drops the removal without doing anything.
    public func cancelRemoval() {
        removal = nil
    }

    /// Removes the profile: hooks, Keychain entries, optionally the directory, then the profile itself.
    ///
    /// A cleanup step that fails does not keep the profile: the hooks are harmless outside Kovan
    /// (`KOVAN_HOOK` is unset there). The failures are reported through ``AppModel/lastError``.
    public func confirmRemoval() {
        guard let removal else { return }
        let profile = removal.profile
        var problems: [String] = []
        func attempt(_ step: () throws -> Void) {
            do { try step() } catch { problems.append(error.localizedDescription) }
        }
        attempt { try services.uninstallHooks(from: profile) }
        attempt { try services.deleteSecrets(of: profile) }
        // Only a directory Kovan made can go; a linked account's directory is the user's own.
        if removal.deletesDirectory, services.ownsDirectory(of: profile) {
            attempt { try services.removeDirectory(of: profile) }
        }
        app.accounts.remove(profile.id)
        versionResults[profile.id] = nil
        self.removal = nil
        if !problems.isEmpty {
            app.lastError = Strings.format("accounts.error.removal", problems.joined(separator: " "))
        }
    }

    // MARK: Keys

    /// Handles a key; see ``OverlayKeyHandling``. `esc` steps back: review → fields → list → closed.
    public func handleKey(_ key: OverlayKey) -> Bool {
        guard key == .escape else { return false }
        if removal != nil {
            cancelRemoval()
        } else if let form {
            if case .review = form.step { form.backToDetails() } else { closeForm() }
        } else {
            dismiss()
        }
        return true
    }

    /// Closes the screen, forgetting any secret still in the form.
    public func dismiss() {
        discardForm()
        removal = nil
        onDismiss?()
    }

    /// Forgets every secret and closes the form; called whenever the screen leaves its form state.
    public func discardForm() {
        form?.discardSecret()
        form = nil
    }
}
