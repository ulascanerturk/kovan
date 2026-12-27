import Foundation
import KovanAgents
import KovanCore

/// One way to change the model of the active tab: a model an account offers.
///
/// The palette rows and the pane header menus are both built from these, so the two always offer the
/// same choices with the same hints.
struct ModelChoice: Identifiable, Equatable {
    var id: String { "model:\(model.id):\(profile?.id.raw.uuidString ?? "-")" }
    let model: ModelRef
    /// The name for narrow places.
    let shortName: String
    /// The account the model runs under; nil for an agent the user started by hand (no profile).
    let profile: AccountProfile?
    /// What running the choice does.
    let plan: ModelSwitchPlan
    /// The active tab shows this model.
    let isCurrentModel: Bool
    /// The active tab runs under this account.
    let isCurrentAccount: Bool

    /// The choice describes what the tab already is; running it changes nothing.
    var isCurrent: Bool { isCurrentModel && isCurrentAccount }

    /// What the choice does, in words: "canlı değiştir", "yeni sekme", or "şu an" for the current one.
    var hint: String { Strings.text(isCurrent ? "switch.current" : planKey) }

    /// String Catalog key of the sentence that says what will happen.
    var planKey: String {
        switch plan {
        case .live: "switch.plan.live"
        case .afterTurn: "switch.plan.afterTurn"
        case .newTab: "switch.plan.newTab"
        case .unavailable: "switch.plan.unavailable"
        }
    }
}

/// One way to change the account: a profile, which always opens a new tab.
struct AccountChoice: Identifiable, Equatable {
    var id: String { "account:\(profile.id.raw.uuidString)" }
    let profile: AccountProfile
    /// The active tab runs under this account.
    let isCurrent: Bool
    /// "%58 kullanıldı", only when the CLI reported usage; never estimated.
    let usageText: String?
}

/// The model and account choices for the active tab, read from the stores and the catalog.
@MainActor
struct SwitchingChoices {
    let app: AppModel

    /// The tab a choice applies to.
    var target: SessionRuntime? { app.sessions.activeSession }

    /// The models the active tab can switch to, current account first, in the CLI's order.
    ///
    /// One choice per account that runs the same CLI; a plain shell tab or no tab has none.
    func modelChoices() -> [ModelChoice] {
        guard let session = target, session.meta.agent != .none else { return [] }
        let current = app.accounts.account(session.meta.accountID)
        var profiles: [AccountProfile?] = app.accounts.accounts.filter { $0.agent == session.meta.agent }.map { $0 }
        if let current, let index = profiles.firstIndex(where: { $0?.id == current.id }) {
            profiles.move(fromOffsets: [index], toOffset: 0)
        } else if current == nil {
            profiles.insert(nil, at: 0)
        }
        var choices: [ModelChoice] = []
        for profile in profiles {
            guard let provider = profile?.provider ?? Self.provider(of: session.meta.agent) else { continue }
            // What the account's CLI or local server lists; the catalog stands in until it answered
            // (ADR-0038), and for an agent without a profile.
            var entries = app.modelCatalog.models(for: provider)
            if let profile {
                app.loadModels(for: profile)
                entries = app.models(for: profile)
            }
            for entry in entries {
                let model = ModelRef(id: entry.id, displayName: entry.display, provider: provider)
                let sameAccount = profile?.id == session.meta.accountID
                let plan =
                    sameAccount
                    ? app.sessions.modelSwitchPlan(for: session.id, to: model)
                    : (profile == nil ? .unavailable : .newTab)
                choices.append(
                    ModelChoice(
                        model: model, shortName: entry.short, profile: profile, plan: plan,
                        isCurrentModel: session.meta.modelID == entry.id, isCurrentAccount: sameAccount))
            }
        }
        return choices
    }

    /// Every profile, the active tab's account marked, with the usage its CLI reported.
    func accountChoices() -> [AccountChoice] {
        let currentID = target?.meta.accountID
        return app.accounts.accounts.map { profile in
            let used = app.accounts.usage[profile.id]?.current(at: Date()).session
            // A local server has no account limits to report.
            let usage =
                profile.isLocal
                ? Strings.text("usage.local")
                : used.map { Strings.format("switch.usage", Int($0.usedPercent.rounded())) }
            return AccountChoice(profile: profile, isCurrent: profile.id == currentID, usageText: usage)
        }
    }

    /// The provider whose models a CLI offers, for an agent started by hand without a profile.
    private static func provider(of agent: AgentKind) -> ProviderKind? {
        switch agent {
        case .claudeCode: .anthropic
        case .codex: .openai
        case .geminiCLI: .google
        case .generic, .none: nil
        }
    }
}

extension AppModel {
    /// Applies a model choice to the active tab, or to a new tab. A failure goes to ``lastError``.
    public func switchModel(to model: ModelRef, account: AccountProfile?, inNewTab: Bool = false) async {
        guard let active = sessions.activeSessionID else { return }
        do {
            try await sessions.switchModel(active, to: model, account: account, inNewTab: inNewTab)
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Opens a new agent tab with the account, next to the active tab (same directory and group), or in
    /// the active group when no tab is open. A failure goes to ``lastError``.
    public func switchAccount(to profile: AccountProfile) async {
        do {
            if let active = sessions.activeSessionID {
                try await sessions.switchAccount(active, to: profile)
            } else if let group = activeGroup {
                let directory = group.rootDirectory ?? FileManager.default.homeDirectoryForCurrentUser
                try await sessions.openAgent(profile: profile, model: nil, in: group.id, cwd: directory)
            }
        } catch {
            lastError = error.localizedDescription
        }
    }
}

extension ProviderKind {
    /// The vendor's name as the interface shows it.
    var displayName: String {
        switch self {
        case .anthropic: "Anthropic"
        case .openai: "OpenAI"
        case .google: "Google"
        case .local: Strings.text("provider.local")
        case .custom: Strings.text("provider.custom")
        }
    }
}
