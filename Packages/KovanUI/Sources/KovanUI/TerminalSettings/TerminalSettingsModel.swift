import Foundation
import KovanCore
import Observation

/// State and intents of the terminal settings window (the gear of the pane header): the name, the
/// purpose icon and the group of one terminal, edited together and applied on save.
@MainActor
@Observable
public final class TerminalSettingsModel: OverlayKeyHandling {
    /// The terminal being edited, while the window is open.
    public private(set) var sessionID: SessionID?
    /// The name shown on the tab and in the sidebar.
    public var name = ""
    /// The chosen purpose icon, or nil to let Kovan choose it from what the session does.
    public var purpose: Purpose?
    /// The group the terminal belongs to.
    public var groupID: GroupID?

    /// Called when the window should go away.
    @ObservationIgnored public var onDismiss: (@MainActor () -> Void)?

    @ObservationIgnored private let app: AppModel

    /// Creates the model over the app's stores.
    public init(app: AppModel) {
        self.app = app
    }

    // MARK: Reading

    /// The terminal being edited.
    public var session: SessionRuntime? { sessionID.flatMap { app.sessions.sessions[$0] } }

    /// The groups the terminal can be in.
    public var groups: [TabGroup] { app.workspace.groups }

    /// The purpose Kovan chose itself, shown while the choice is "automatic".
    public var automaticPurpose: Purpose? {
        guard let session, purpose == nil else { return nil }
        return session.meta.purposeSource == .automatic ? session.meta.purpose : nil
    }

    /// The account of the terminal, if it has one.
    public var account: AccountProfile? { app.accounts.account(session?.meta.accountID) }

    /// Whether saving would change anything.
    public var hasChanges: Bool {
        guard let session else { return false }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let currentPurpose = session.meta.purposeSource == .manual ? session.meta.purpose : nil
        return (!trimmed.isEmpty && trimmed != session.meta.title) || purpose != currentPurpose
            || groupID != session.meta.groupID
    }

    // MARK: Intents

    /// Opens the settings of a terminal with its current values.
    public func present(_ id: SessionID) {
        guard let session = app.sessions.sessions[id] else { return }
        sessionID = id
        name = session.meta.title
        purpose = session.meta.purposeSource == .manual ? session.meta.purpose : nil
        groupID = session.meta.groupID
    }

    /// Applies what changed and closes the window. An empty name leaves the name as it is; a name the
    /// user gives sticks (the terminal's own title no longer replaces it).
    public func save() {
        defer { dismiss() }
        guard let sessionID, let session else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty, trimmed != session.meta.title { app.sessions.rename(sessionID, to: trimmed) }
        let currentPurpose = session.meta.purposeSource == .manual ? session.meta.purpose : nil
        if purpose != currentPurpose { app.sessions.setPurpose(sessionID, purpose) }
        if let groupID, groupID != session.meta.groupID { app.sessions.move(sessionID, to: groupID, at: Int.max) }
    }

    /// Closes the terminal itself (asking first when work is in progress) and the window.
    public func closeTerminal() {
        let id = sessionID
        dismiss()
        if let id { app.requestClose(id) }
    }

    /// Closes the window without applying anything.
    public func dismiss() {
        sessionID = nil
        onDismiss?()
    }

    /// `⏎` saves, `esc` closes.
    public func handleKey(_ key: OverlayKey) -> Bool {
        switch key {
        case .return:
            save()
            return true
        case .escape:
            dismiss()
            return true
        default:
            return false
        }
    }
}
