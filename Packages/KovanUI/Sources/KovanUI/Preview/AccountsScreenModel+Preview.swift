import Foundation

/// The states of the account profiles screen that design checks and captures open it in.
public enum AccountsPreviewStage: String, Sendable, CaseIterable {
    /// The profile list.
    case list
    /// The empty create form.
    case create
    /// The create form after a failed validation.
    case invalid
    /// The hook review step of a new profile.
    case review
    /// The "saved" step.
    case saved
    /// The removal confirmation of the first profile.
    case remove
    /// The list after a connection test of every profile.
    case tested
}

extension AccountsScreenModel {
    /// Opens the screen in a given state, for captures (`KOVAN_OPEN_ACCOUNTS`). Fills the form with
    /// sample values; the "saved" stage really creates a profile and so needs writable services.
    public func present(stage: AccountsPreviewStage) {
        present()
        switch stage {
        case .list:
            break
        case .create:
            beginCreate()
        case .invalid:
            beginCreate()
            form?.setName(accounts.first?.displayName ?? "")
            form?.setBadgeLetter(accounts.first?.badgeLetter ?? "")
            form?.submit()
        case .review:
            beginCreate()
            form?.setName("Deneme")
            form?.submit()
        case .saved:
            beginCreate()
            form?.setName("Deneme")
            form?.submit()
            form?.approveAndInstall()
        case .remove:
            if let first = accounts.first { beginRemove(first) }
        case .tested:
            for account in accounts { testConnection(account) }
        }
    }
}
