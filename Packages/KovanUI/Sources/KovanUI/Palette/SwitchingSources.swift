import KovanCore
import SwiftUI

/// The models the active tab can switch to (design §16.2 `ModelItem`): one row per model and account
/// that offers it, each saying what running it will do.
@MainActor
struct ModelItemSource: PaletteItemSource {
    let app: AppModel
    var section: PaletteSection { .models }

    func items() -> [PaletteItem] {
        SwitchingChoices(app: app).modelChoices().map { choice in
            let account = choice.profile
            var item = PaletteItem(
                id: choice.id, section: .models, title: choice.model.displayName,
                subtitle: choice.model.provider.displayName,
                keywords: [choice.shortName, choice.model.id, account?.displayName].compactMap { $0 },
                action: .switchModel(choice.model, account?.id),
                accessibilityLabel: Self.accessibilityLabel(choice))
            item.icon = .model
            if let account {
                item.badge = PaletteBadge(letter: account.badgeLetter, color: KovanColor.account(account.colorToken))
            }
            item.detail = Self.detail(choice)
            item.shortcut = choice.plan == .newTab ? "⌥⏎" : "⏎"
            item.contextRank = choice.isCurrentAccount ? 1 : 0
            return item
        }
    }

    /// "Şirket ile · canlı değiştir", or "Şirket ile · şu an" for what the tab already runs.
    static func detail(_ choice: ModelChoice) -> String {
        var parts: [String] = []
        if let account = choice.profile { parts.append(Strings.format("switch.withAccount", account.displayName)) }
        parts.append(choice.hint)
        return parts.joined(separator: " · ")
    }

    private static func accessibilityLabel(_ choice: ModelChoice) -> String {
        [choice.model.displayName, detail(choice)].joined(separator: ", ")
    }
}

/// The account profiles (design §16.2 `AccountItem`); running one opens a new tab under it.
@MainActor
struct AccountItemSource: PaletteItemSource {
    let app: AppModel
    var section: PaletteSection { .accounts }

    func items() -> [PaletteItem] {
        SwitchingChoices(app: app).accountChoices().map { choice in
            let profile = choice.profile
            var item = PaletteItem(
                id: choice.id, section: .accounts, title: profile.displayName, subtitle: profile.planLabel,
                keywords: [profile.provider.displayName, profile.linkedShortCode].compactMap { $0 },
                action: .switchAccount(profile.id), accessibilityLabel: Self.accessibilityLabel(choice))
            item.tileBadge = PaletteBadge(letter: profile.badgeLetter, color: KovanColor.account(profile.colorToken))
            item.detail = Self.detail(choice)
            item.contextRank = choice.isCurrent ? 1 : 0
            return item
        }
    }

    /// "Etkin · %58 kullanıldı"; usage only when the CLI reported it, "yeni sekme" otherwise.
    static func detail(_ choice: AccountChoice) -> String {
        var parts: [String] = []
        if choice.isCurrent { parts.append(Strings.text("switch.account.active")) }
        if let usage = choice.usageText { parts.append(usage) }
        if parts.isEmpty { parts.append(Strings.text("switch.plan.newTab")) }
        return parts.joined(separator: " · ")
    }

    private static func accessibilityLabel(_ choice: AccountChoice) -> String {
        [choice.profile.displayName, choice.profile.planLabel, detail(choice)].compactMap { $0 }
            .joined(separator: ", ")
    }
}
