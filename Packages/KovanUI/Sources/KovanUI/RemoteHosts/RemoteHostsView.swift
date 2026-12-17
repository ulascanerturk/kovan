import KovanCore
import SwiftUI

/// The remote machines screen ("Uzak makineler", design §15.17): the list with connect / edit / remove,
/// the names offered from the ssh configuration, the form and the removal confirmation.
///
/// Presented by `App/` as an overlay of the main window, like the account profiles.
public struct RemoteHostsView: View {
    let model: RemoteHostsScreenModel

    private static let rowHeight: CGFloat = 52

    /// Creates the remote machines view.
    public init(model: RemoteHostsScreenModel) {
        self.model = model
    }

    /// The view hierarchy.
    public var body: some View {
        OverlayPanel(
            width: 720, labelKey: "remoteHosts.title", onDismiss: { model.dismiss() },
            content: {
                if let removal = model.removal {
                    removalConfirmation(removal)
                } else if let form = model.form {
                    RemoteHostFormView(form: form, onSave: { model.saveForm() }, onClose: { model.closeForm() })
                } else {
                    list
                }
            })
    }

    // MARK: List

    @ViewBuilder
    private var list: some View {
        OverlayHeader(icon: .external, titleKey: "remoteHosts.title") {
            Button {
                model.beginCreate()
            } label: {
                HStack(spacing: 6) {
                    IconView(.plus, size: 14)
                    Text(kv: "remoteHosts.add")
                }
            }
            .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
        }
        if model.hosts.isEmpty, model.suggestions.isEmpty {
            empty
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(model.hosts) { host in row(host) }
                    if !model.suggestions.isEmpty {
                        Text(kv: "remoteHosts.suggestions.title")
                            .kovanText(.overline)
                            .foregroundStyle(KovanColor.inkMuted)
                            .padding(
                                EdgeInsets(top: model.hosts.isEmpty ? 2 : 12, leading: 10, bottom: 4, trailing: 10)
                            )
                            .accessibilityAddTraits(.isHeader)
                        ForEach(model.suggestions, id: \.self) { name in suggestionRow(name) }
                    }
                }
                .padding(10)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(height: listHeight)
        }
        OverlayFooter {
            Text(verbatim: Strings.format("remoteHosts.count", model.hosts.count))
            Spacer(minLength: 0)
            Text(kv: "accounts.hint.close")
        }
    }

    /// The height of the list: every row up to seven, then it scrolls.
    private var listHeight: CGFloat {
        let rows = model.hosts.count + model.suggestions.count
        let header: CGFloat = model.suggestions.isEmpty ? 0 : 32
        return min(CGFloat(rows), 7) * (Self.rowHeight + 2) + header + 18
    }

    private var empty: some View {
        VStack(spacing: 8) {
            IconView(.external, size: 20)
                .foregroundStyle(KovanColor.inkSecondary)
                .frame(width: 44, height: 44)
                .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.lg))
            Text(kv: "remoteHosts.empty.title")
                .font(KovanFont.interface(14, .semibold))
                .foregroundStyle(KovanColor.ink)
                .padding(.top, 4)
            Text(kv: "remoteHosts.empty.detail")
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 64)
        .frame(maxWidth: .infinity)
        .frame(height: 220)
        .accessibilityElement(children: .combine)
    }

    private func row(_ host: RemoteHost) -> some View {
        HStack(spacing: 12) {
            IconView(.external, size: 15)
                .foregroundStyle(KovanColor.inkSecondary)
                .frame(width: 32, height: 32)
                .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: host.displayName)
                    .font(KovanFont.interface(13.5, .medium))
                    .foregroundStyle(KovanColor.inkStrong)
                HStack(spacing: 6) {
                    Text(verbatim: host.address)
                        .font(KovanFont.mono(11.5))
                        .truncationMode(.middle)
                    ForEach(tags(of: host), id: \.self) { key in
                        Text(verbatim: "·")
                        Text(kv: key)
                    }
                }
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.inkSecondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            Button {
                model.connect(host)
            } label: {
                Text(kv: "remoteHosts.connect")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            Menu {
                Button {
                    model.beginEdit(host)
                } label: {
                    Text(kv: "remoteHosts.edit")
                }
                Button(role: .destructive) {
                    model.beginRemove(host)
                } label: {
                    Text(kv: "remoteHosts.remove")
                }
            } label: {
                IconView(.more)
            }
            .menuStyle(.button)
            .menuIndicator(.hidden)
            .buttonStyle(KovanIconButtonStyle(kind: .secondary, size: .sm))
            .accessibilityLabel(Text(verbatim: host.displayName))
        }
        .padding(.horizontal, 10)
        .frame(height: Self.rowHeight)
        .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .accessibilityElement(children: .contain)
    }

    /// The options of a profile that are on, as String Catalog keys.
    private func tags(of host: RemoteHost) -> [String] {
        (host.connectsAtLaunch ? ["remoteHosts.tag.atLaunch"] : [])
            + (host.reconnects ? ["remoteHosts.tag.reconnects"] : [])
    }

    private func suggestionRow(_ name: String) -> some View {
        HStack(spacing: 12) {
            IconView(.plus, size: 14)
                .foregroundStyle(KovanColor.inkMuted)
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)
            Text(verbatim: name)
                .font(KovanFont.mono(12.5))
                .foregroundStyle(KovanColor.ink)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 8)
            Button {
                model.addSuggestion(name)
            } label: {
                Text(kv: "remoteHosts.suggestions.add")
            }
            .buttonStyle(KovanButtonStyle(kind: .ghost, size: .sm))
            .accessibilityLabel(Text(verbatim: Strings.format("remoteHosts.suggestions.add.a11y", name)))
        }
        .padding(.horizontal, 10)
        .frame(height: Self.rowHeight)
        .overlay {
            RoundedRectangle(cornerRadius: KovanRadius.md)
                .strokeBorder(KovanColor.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    // MARK: Removal

    @ViewBuilder
    private func removalConfirmation(_ host: RemoteHost) -> some View {
        let open = model.openSessionCount(of: host)
        OverlayHeader(icon: .close, titleKey: "remoteHosts.remove") { EmptyView() }
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: Strings.format("remoteHosts.remove.title", host.displayName))
                .font(KovanFont.interface(14, .semibold))
                .foregroundStyle(KovanColor.inkStrong)
            Text(kv: "remoteHosts.remove.detail")
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if open > 0 {
                Text(verbatim: Strings.format("remoteHosts.remove.openTabs", open))
                    .font(KovanFont.interface(12))
                    .foregroundStyle(KovanColor.inkStrong)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        OverlayFooter {
            Spacer(minLength: 0)
            Button {
                model.cancelRemoval()
            } label: {
                Text(kv: "accounts.form.cancel")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            Button {
                model.confirmRemoval()
            } label: {
                Text(kv: "remoteHosts.remove")
            }
            .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
        }
    }
}

/// The form of a remote machine profile. No field holds a secret: `ssh` asks for a password in the
/// tab when it needs one.
struct RemoteHostFormView: View {
    @Bindable var form: RemoteHostFormModel
    let onSave: () -> Void
    let onClose: () -> Void

    private enum Field: Hashable {
        case name, host, user, port, identityFile, startDirectory, startCommand
    }

    @FocusState private var focus: Field?

    var body: some View {
        OverlayHeader(
            icon: .external,
            titleKey: form.editing == nil ? "remoteHosts.form.title.new" : "remoteHosts.form.title.edit"
        ) { EmptyView() }
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                field(
                    "remoteHosts.field.name", text: $form.name, .name, placeholder: "",
                    issues: [.emptyName, .duplicateName])
                field(
                    "remoteHosts.field.host", text: $form.host, .host, placeholder: "api.example.com",
                    issues: [.emptyHost, .invalidHost], hint: "remoteHosts.field.host.hint", isMono: true)
                HStack(alignment: .top, spacing: 12) {
                    field(
                        "remoteHosts.field.user", text: $form.user, .user, placeholder: "deploy",
                        issues: [.invalidUser],
                        isMono: true)
                    field(
                        "remoteHosts.field.port", text: $form.port, .port, placeholder: "22", issues: [.invalidPort],
                        isMono: true
                    )
                    .frame(width: 120)
                }
                field(
                    "remoteHosts.field.identity", text: $form.identityFile, .identityFile,
                    placeholder: "~/.ssh/id_ed25519", issues: [.invalidIdentityFile],
                    hint: "remoteHosts.field.identity.hint", isMono: true)
                field(
                    "remoteHosts.field.directory", text: $form.startDirectory, .startDirectory,
                    placeholder: "~/projects/app", issues: [.invalidStartDirectory], isMono: true)
                field(
                    "remoteHosts.field.command", text: $form.startCommand, .startCommand,
                    placeholder: "tmux new -A -s main", issues: [.invalidStartCommand],
                    hint: "remoteHosts.field.command.hint", isMono: true)
                VStack(alignment: .leading, spacing: 8) {
                    toggle("remoteHosts.option.atLaunch", isOn: $form.connectsAtLaunch)
                    toggle("remoteHosts.option.reconnect", isOn: $form.reconnects)
                    note("remoteHosts.option.reconnect.hint", color: KovanColor.inkMuted)
                        .padding(.leading, 22)
                }
                note("remoteHosts.form.note", color: KovanColor.inkSecondary)
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: 596)
        .onAppear { focus = form.editing == nil && form.host.isEmpty ? .name : nil }
        OverlayFooter {
            Spacer(minLength: 0)
            Button(action: onClose) {
                Text(kv: "accounts.form.cancel")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            Button(action: onSave) {
                Text(kv: "remoteHosts.form.save")
            }
            .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
            .keyboardShortcut(.defaultAction)
        }
    }

    /// A labelled text field with the sentence of its first problem, else its hint.
    private func field(
        _ labelKey: String, text: Binding<String>, _ field: Field, placeholder: String, issues: [RemoteHostIssue],
        hint: String? = nil, isMono: Bool = false
    ) -> some View {
        let issue = form.issues.first { issues.contains($0) }
        return VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: labelKey, isFocused: focus == field)
            TextField(placeholder, text: text)
                .focused($focus, equals: field)
                .onSubmit(onSave)
                .modifier(FieldStyle(isInvalid: issue != nil, isFocused: focus == field))
                .font(isMono ? KovanFont.mono(12.5) : KovanFont.interface(13))
                .autocorrectionDisabled()
                .accessibilityLabel(Text(kv: labelKey))
            if let issue {
                note(issue.messageKey, color: KovanColor.statusFailed)
            } else if let hint {
                note(hint, color: KovanColor.inkMuted)
            }
        }
    }

    private func toggle(_ key: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(kv: key)
                .font(KovanFont.interface(12.5, .medium))
                .foregroundStyle(KovanColor.ink)
        }
        .toggleStyle(.checkbox)
    }

    private func note(_ key: String, color: Color) -> some View {
        Text(kv: key)
            .font(KovanFont.interface(11.5))
            .foregroundStyle(color)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The line under the terminal of a remote machine's tab that is not connected (design §15.17): the
/// reconnect that waits, with its countdown, or the offer to connect by hand.
struct RemoteEndedSessionView: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    var body: some View {
        HStack(spacing: 10) {
            StatusGlyph(shape: .idle, size: 12)
            content
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.lineStrong) }
    }

    @ViewBuilder
    private var content: some View {
        if model.sessions.remoteHost(of: session.id) == nil {
            label(Strings.text("remote.ended.removed"))
            Spacer(minLength: 8)
        } else if let pending = session.pendingReconnect {
            // The seconds left, counted down once a second while the line shows.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                label(Self.waitingText(pending, at: context.date))
            }
            Spacer(minLength: 8)
            button("remote.reconnect.now", prominent: true) { model.reconnectNow(session.id) }
            button("remote.reconnect.stop", prominent: false) { model.sessions.stopReconnecting(session.id) }
        } else {
            label(
                session.reconnectGaveUp
                    ? Strings.format("remote.reconnect.gaveUp", model.sessions.reconnectPolicy.maxAttempts)
                    : Strings.text("remote.ended.closed"))
            Spacer(minLength: 8)
            button("remote.ended.connect", prominent: true) { model.restartSession(session.id, resume: false) }
        }
    }

    /// "Connection lost — reconnecting in 4 s (attempt 2 of 5)".
    static func waitingText(_ pending: PendingReconnect, at now: Date) -> String {
        let seconds = max(0, Int(pending.startsAt.timeIntervalSince(now).rounded(.up)))
        return Strings.format("remote.reconnect.waiting", seconds, pending.attempt, pending.maxAttempts)
    }

    private func label(_ text: String) -> some View {
        Text(verbatim: text)
            .font(KovanFont.interface(12.5))
            .foregroundStyle(KovanColor.inkSecondary)
            .lineLimit(1)
    }

    private func button(_ key: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(kv: key)
        }
        .buttonStyle(KovanButtonStyle(kind: prominent ? .secondary : .ghost, size: .sm))
    }
}
