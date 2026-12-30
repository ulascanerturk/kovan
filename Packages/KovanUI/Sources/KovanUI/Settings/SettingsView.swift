import SwiftUI

/// The settings screen (design §15.19): language, theme and the switches that were spread over the menus.
///
/// Presented by `App/` as an overlay of the main window, like the account screens.
public struct SettingsView: View {
    @Bindable var model: SettingsScreenModel

    /// Creates the view.
    public init(model: SettingsScreenModel) {
        self.model = model
    }

    /// The view hierarchy.
    public var body: some View {
        GeometryReader { window in panel(windowHeight: window.size.height) }
    }

    private func panel(windowHeight: CGFloat) -> some View {
        OverlayPanel(
            width: 600, onDismiss: { model.dismiss() },
            content: {
                OverlayHeader(icon: .settings, titleKey: "settings.title") { EmptyView() }
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) { sections }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: AutopilotRulesView.contentHeight(inWindowOfHeight: windowHeight))
                .fixedSize(horizontal: false, vertical: true)
                footer
            })
    }

    @ViewBuilder private var sections: some View {
        section("settings.section.general") {
            SettingsChoice(
                titleKey: "settings.language", hintKey: "settings.language.hint", options: AppLanguage.allCases,
                selection: $model.language, label: \.title)
            SettingsChoice(
                titleKey: "settings.theme", hintKey: "settings.theme.hint", options: AppTheme.allCases,
                selection: $model.theme, label: { Strings.text("menu.view.theme.\($0.rawValue)") })
        }
        section("settings.section.notifications") {
            SettingsSwitch(
                titleKey: "settings.approvalSound", hintKey: "settings.approvalSound.hint",
                isOn: $model.playsApprovalSound)
        }
        section("settings.section.sidebar") {
            SettingsSwitch(
                titleKey: "settings.pullRequests", hintKey: "settings.pullRequests.hint",
                isOn: $model.showsPullRequests)
        }
        section("settings.section.assistant") {
            SettingsSwitch(
                titleKey: "autopilot.decisions.keep", hintKey: "settings.autopilotDecisions.hint",
                isOn: $model.keepsAutopilotDecisions)
        }
        if model.canUpdate {
            section("settings.section.updates") {
                SettingsSwitch(
                    titleKey: "settings.automaticUpdates", hintKey: "settings.automaticUpdates.hint",
                    isOn: $model.checksForUpdates)
                SettingsSwitch(
                    titleKey: "settings.betaUpdates", hintKey: "settings.betaUpdates.hint", isOn: $model.receivesBeta)
            }
        }
        if model.canEmbedSimulators {
            section("settings.section.experimental") {
                SettingsSwitch(
                    titleKey: "settings.simulatorPane", hintKey: "settings.simulatorPane.hint",
                    isOn: $model.showsSimulatorPane)
            }
        }
    }

    private func section(_ titleKey: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            FieldLabel(key: titleKey)
            content()
        }
    }

    private var footer: some View {
        OverlayFooter {
            Button {
                model.openAccounts()
            } label: {
                Text(kv: "menu.app.accounts")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            Spacer(minLength: 0)
            Button {
                model.dismiss()
            } label: {
                Text(kv: "diagnostics.close")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
        }
    }
}

/// A setting with a few values: its name and hint, and one chip per value, the current one marked.
private struct SettingsChoice<Value: Hashable>: View {
    let titleKey: String
    let hintKey: String
    let options: [Value]
    @Binding var selection: Value
    let label: (Value) -> String

    var body: some View {
        HStack(alignment: .top, spacing: KovanSpace.s4) {
            SettingsLabel(titleKey: titleKey, hintKey: hintKey)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                ForEach(options, id: \.self) { option in
                    FilterChip(label: label(option), account: nil, isOn: option == selection) { selection = option }
                }
            }
            .fixedSize()
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(kv: titleKey))
    }
}

/// A setting that is on or off.
private struct SettingsSwitch: View {
    let titleKey: String
    let hintKey: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(isOn: $isOn) { SettingsLabel(titleKey: titleKey, hintKey: hintKey) }
            .toggleStyle(.checkbox)
    }
}

/// The name of a setting and what it does.
private struct SettingsLabel: View {
    let titleKey: String
    let hintKey: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(kv: titleKey)
                .font(KovanFont.interface(12.5, .medium))
                .foregroundStyle(KovanColor.ink)
            Text(kv: hintKey)
                .font(KovanFont.interface(11.5))
                .foregroundStyle(KovanColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
