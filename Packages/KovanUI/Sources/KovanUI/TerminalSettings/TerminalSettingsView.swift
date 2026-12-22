import KovanCore
import SwiftUI

/// The terminal settings window: name, purpose icon and group of the active terminal.
///
/// Presented by `App/` as an overlay of the main window, like the palette and the account screens.
public struct TerminalSettingsView: View {
    let model: TerminalSettingsModel
    @FocusState private var nameIsFocused: Bool

    /// Creates the settings view.
    public init(model: TerminalSettingsModel) {
        self.model = model
    }

    /// The view hierarchy.
    public var body: some View {
        OverlayPanel(
            width: 520, onDismiss: { model.dismiss() },
            content: {
                OverlayHeader(icon: .settings, titleKey: "terminalSettings.title") { EmptyView() }
                VStack(alignment: .leading, spacing: 16) {
                    nameField
                    purposeField
                    if model.groups.count > 1 { groupField }
                    details
                }
                .padding(16)
                OverlayFooter {
                    Button {
                        model.closeTerminal()
                    } label: {
                        Text(kv: "session.close")
                    }
                    .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                    Spacer(minLength: 0)
                    Button {
                        model.dismiss()
                    } label: {
                        Text(kv: "accounts.form.cancel")
                    }
                    .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                    Button {
                        model.save()
                    } label: {
                        Text(kv: "accounts.form.save")
                    }
                    .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
                }
            }
        )
        .onAppear { nameIsFocused = true }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "terminalSettings.name")
            TextField(
                Strings.text("terminalSettings.name.placeholder"),
                text: Binding(get: { model.name }, set: { model.name = $0 })
            )
            .focused($nameIsFocused)
            .onSubmit { model.save() }
            .modifier(FieldStyle(isInvalid: false, isFocused: nameIsFocused))
        }
    }

    private var purposeField: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                FieldLabel(key: "terminalSettings.icon")
                Spacer()
                Button {
                    model.purpose = nil
                } label: {
                    Text(kv: model.purpose == nil ? "inspector.purpose.automatic" : "inspector.purpose.backToAutomatic")
                        .font(KovanFont.interface(11))
                        .underline(model.purpose != nil)
                        .kovanFocusRing()
                }
                .buttonStyle(.plain)
                .kovanPointerCursor()
                .foregroundStyle(KovanColor.inkSecondary)
                .disabled(model.purpose == nil)
            }
            PurposeGrid(
                selection: model.purpose ?? model.automaticPurpose, isAutomatic: model.purpose == nil,
                onSelect: { model.purpose = $0 })
            Text(kv: "inspector.purpose.hint")
                .font(KovanFont.interface(11.5))
                .lineSpacing(2)
                .foregroundStyle(KovanColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var groupField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "terminalSettings.group")
            Picker(
                "", selection: Binding(get: { model.groupID }, set: { model.groupID = $0 })
            ) {
                ForEach(model.groups, id: \.id) { group in
                    Text(verbatim: group.name).tag(Optional(group.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
        }
    }

    @ViewBuilder private var details: some View {
        if let session = model.session {
            VStack(alignment: .leading, spacing: 6) {
                detail("inspector.session.directory", session.meta.workingDirectory.abbreviatedPath, mono: true)
                if let account = model.account {
                    detail("inspector.session.account", account.displayName, mono: false)
                }
                if let modelName = session.meta.modelDisplayName {
                    detail("inspector.session.model", modelName, mono: false)
                }
            }
            .padding(.top, 2)
        }
    }

    private func detail(_ key: String, _ value: String, mono: Bool) -> some View {
        HStack(spacing: 10) {
            Text(kv: key)
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.inkMuted)
                .frame(width: 84, alignment: .leading)
            Text(verbatim: value)
                .font(mono ? KovanTextStyle.monoSmall.font : KovanTextStyle.small.font)
                .foregroundStyle(KovanColor.ink)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }
}
