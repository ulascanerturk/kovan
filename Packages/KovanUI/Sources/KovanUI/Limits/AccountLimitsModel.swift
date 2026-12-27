import Foundation
import KovanCore

extension AccountStore {
    /// The profiles that have plan limits to show: not a local model server, and either one whose CLI
    /// reported limits or one without an API key of its own (an API-key account has no plan limits, but
    /// a gateway may still report a spending limit for it).
    public var limitedAccounts: [AccountProfile] {
        accounts.filter { !$0.isLocal && (usage[$0.id] != nil || $0.secretRefs.isEmpty) }
    }
}

/// The window that lists every account's limits (design §14.4): opened from the sidebar and the palette,
/// shown by `App/` as an overlay of the main window. It reads the account store; its only state is whether
/// it is open.
@MainActor
@Observable
public final class AccountLimitsModel: OverlayKeyHandling {
    /// One account and what its CLI reported last.
    public struct Entry: Identifiable {
        /// The profile.
        public let account: AccountProfile
        /// Its limits; nil when its CLI has not reported any.
        public let usage: AccountUsage?
        /// Whether its CLI is being asked for them now.
        public let isAsking: Bool
        /// The profile's identifier.
        public var id: AccountID { account.id }
    }

    /// Whether the window is open.
    public private(set) var isPresented = false
    /// Removes the overlay; set by the app.
    @ObservationIgnored public var onDismiss: (@MainActor () -> Void)?

    @ObservationIgnored private let app: AppModel

    /// Creates the model over the app's stores.
    public init(app: AppModel) {
        self.app = app
    }

    /// The accounts with plan limits, in the order of the account list.
    public var entries: [Entry] {
        app.accounts.limitedAccounts.map {
            Entry(account: $0, usage: app.accounts.usage[$0.id], isAsking: app.usageAsking.contains($0.id))
        }
    }

    /// Opens the window and asks every account's CLI for its limits, a session of it running or not (ADR-0038).
    public func present() {
        isPresented = true
        app.refreshUsage(onRequest: true)
    }

    /// Closes the window.
    public func dismiss() {
        guard isPresented else { return }
        isPresented = false
        onDismiss?()
    }

    /// `esc` and `⏎` close.
    public func handleKey(_ key: OverlayKey) -> Bool {
        guard key == .escape || key == .return else { return false }
        dismiss()
        return true
    }
}
