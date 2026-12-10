import KovanCore
import SwiftUI

/// The content of the pane header's model menu: the same choices and actions as the palette's model
/// rows, grouped by account, each saying what it will do.
struct ModelMenuContent: View {
    let model: AppModel

    var body: some View {
        let choices = SwitchingChoices(app: model).modelChoices()
        let groups = Self.grouped(choices)
        if groups.isEmpty {
            Text(kv: "switch.menu.noModels")
        }
        ForEach(groups, id: \.id) { group in
            if groups.count > 1, let profile = group.profile {
                Section(Strings.format("switch.withAccount", profile.displayName)) {
                    rows(group.choices)
                }
            } else {
                rows(group.choices)
            }
        }
    }

    private func rows(_ choices: [ModelChoice]) -> some View {
        ForEach(choices) { choice in
            Button {
                Task {
                    await model.switchModel(to: choice.model, account: choice.profile, inNewTab: false)
                }
            } label: {
                let title = "\(choice.model.displayName)  ·  \(choice.hint)"
                if choice.isCurrent {
                    Label(title, systemImage: "checkmark")
                } else {
                    Text(verbatim: title)
                }
            }
            .disabled(choice.plan == .unavailable)
        }
    }

    /// The choices of one account, in order.
    private struct AccountGroup {
        let id: String
        let profile: AccountProfile?
        var choices: [ModelChoice]
    }

    private static func grouped(_ choices: [ModelChoice]) -> [AccountGroup] {
        var groups: [AccountGroup] = []
        for choice in choices {
            let id = choice.profile?.id.raw.uuidString ?? "-"
            if let index = groups.firstIndex(where: { $0.id == id }) {
                groups[index].choices.append(choice)
            } else {
                groups.append(AccountGroup(id: id, profile: choice.profile, choices: [choice]))
            }
        }
        return groups
    }
}

/// The content of the pane header's account menu: every profile; choosing one opens a new tab.
struct AccountMenuContent: View {
    let model: AppModel

    var body: some View {
        let choices = SwitchingChoices(app: model).accountChoices()
        Section(Strings.text("switch.menu.accountsHeader")) {
            ForEach(choices) { choice in
                Button {
                    Task { await model.switchAccount(to: choice.profile) }
                } label: {
                    let title = [
                        choice.profile.displayName, choice.profile.planLabel, AccountItemSource.detail(choice),
                    ]
                    .compactMap { $0 }.joined(separator: "  ·  ")
                    if choice.isCurrent {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(verbatim: title)
                    }
                }
            }
        }
    }
}
