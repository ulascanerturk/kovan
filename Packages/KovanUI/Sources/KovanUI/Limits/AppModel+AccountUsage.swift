import Foundation
import KovanCore

/// Asks an account's own CLI how much of its limits is used (ADR-0038). `App/` implements it with a short run
/// of the CLI that calls no model; Kovan itself never contacts a provider.
public protocol AccountUsageAsking: Sendable {
    /// The limits the CLI reports now; nil when it cannot say (signed out, no plan limits, an older CLI).
    func usage(of profile: AccountProfile) async -> AccountUsage?
}

/// How often an account's CLI is asked by itself (ADR-0038). There is no timer: something has to happen first.
enum AccountQueryInterval {
    /// Between two questions about an account's limits.
    static let usage: TimeInterval = 5 * 60
    /// The same when the user opened the window that shows them.
    static let usageOnRequest: TimeInterval = 60
    /// How long a list of models is taken as current.
    static let models: TimeInterval = 60 * 60
    /// How long a question about models that brought nothing is not repeated.
    static let failedModels: TimeInterval = 5 * 60
}

/// Account limits without a running session: the ones a session reports by itself come through
/// ``SessionStore`` (design §14.4).
extension AppModel {
    /// Asks the CLI of every account with plan limits, one after the other: at launch, and — `onRequest` —
    /// when the window of all limits opens. An account asked a moment ago is left out.
    public func refreshUsage(onRequest: Bool = false) {
        let interval = onRequest ? AccountQueryInterval.usageOnRequest : AccountQueryInterval.usage
        for profile in accounts.accounts { askUsage(of: profile, interval: interval) }
    }

    /// An agent's turn ended: the limits of its account have moved. The status line does not report the
    /// weekly limits of single models, so the CLI is asked.
    func turnEnded(for id: AccountID) {
        guard let profile = accounts.account(id) else { return }
        askUsage(of: profile, interval: AccountQueryInterval.usage)
    }

    private func askUsage(of profile: AccountProfile, interval: TimeInterval) {
        // A local server and an account with an API key have no plan limits to ask for.
        guard usageService != nil, !profile.isLocal, profile.secretRefs.isEmpty else { return }
        let now = sessions.dependencies.now()
        if let asked = usageAskedAt[profile.id], now.timeIntervalSince(asked) < interval { return }
        guard usageAsking.insert(profile.id).inserted else { return }
        usageAskedAt[profile.id] = now
        usageQueue.append(profile.id)
        guard usageLoop == nil else { return }
        usageLoop = Task { [weak self] in
            while await self?.askNextUsage() == true {}
        }
    }

    /// Asks the first account of the queue. One CLI runs at a time, so many accounts do not start many
    /// processes at once.
    /// - Returns: false when the queue is empty.
    private func askNextUsage() async -> Bool {
        guard let service = usageService, !usageQueue.isEmpty else {
            usageLoop = nil
            return false
        }
        let id = usageQueue.removeFirst()
        defer { usageAsking.remove(id) }
        guard let profile = accounts.account(id), let usage = await service.usage(of: profile) else { return true }
        accounts.setUsage(usage, for: id, at: sessions.dependencies.now())
        return true
    }
}
