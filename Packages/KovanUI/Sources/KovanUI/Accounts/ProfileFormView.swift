import KovanAgents
import KovanCore
import SwiftUI

/// The create / edit form of an account profile with its hook-review and "saved" steps. Shown inside
/// ``AccountsView``.
struct ProfileFormView: View {
    let form: ProfileFormModel
    let onClose: () -> Void
    let onOpenLogin: (AccountProfile) -> Void

    private enum Focus: Hashable { case name, letter, key }
    @FocusState private var focus: Focus?

    var body: some View {
        switch form.step {
        case .details: details
        case .review(let report): review(report)
        case .saved(let profile): saved(profile)
        }
    }

    // MARK: Details

    private var details: some View {
        VStack(spacing: 0) {
            OverlayHeader(
                icon: .plus, titleKey: form.mode == .create ? "accounts.form.createTitle" : "accounts.form.editTitle"
            ) { EmptyView() }
            VStack(alignment: .leading, spacing: 16) {
                if form.mode == .create { agentField }
                if form.offersSource { ExistingAccountSection(form: form) }
                if form.isLocal {
                    LocalServerSection(
                        form: form.local, addressIssue: form.localAddressIssue?.message,
                        modelIssue: form.localModelIssue?.message)
                }
                nameField
                HStack(alignment: .top, spacing: 20) {
                    letterField
                    colorField
                }
                if form.acceptsAPIKey { keyField }
                if form.offersToolsChoice {
                    KovanToolsToggle(
                        isOn: Binding(get: { form.offersKovanTools }, set: { form.offersKovanTools = $0 }))
                    DeviceToolsToggles(selection: Binding(get: { form.deviceTools }, set: { form.deviceTools = $0 }))
                    AutopilotKeystrokeToggle(
                        isOn: Binding(
                            get: { form.autopilotKeystrokeApproval }, set: { form.autopilotKeystrokeApproval = $0 }))
                }
                if let message = form.errorMessage { errorText(message) }
            }
            .padding(16)
            OverlayFooter {
                Spacer(minLength: 0)
                Button(action: onClose) { Text(kv: "accounts.form.cancel") }
                    .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                Button {
                    form.submit()
                } label: {
                    Text(kv: form.mode == .create ? "accounts.form.next" : "accounts.form.save")
                }
                .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
            }
        }
        .onAppear { focus = .name }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "accounts.form.name")
            TextField(
                Strings.text("accounts.form.name.placeholder"),
                text: Binding(get: { form.name }, set: { form.setName($0) })
            )
            .focused($focus, equals: .name)
            .onSubmit { form.submit() }
            .modifier(FieldStyle(isInvalid: form.nameIssue != nil, isFocused: focus == .name))
            if let issue = form.nameIssue { issueText(issue.message) }
        }
    }

    private var letterField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "accounts.form.letter")
            HStack(spacing: 10) {
                TextField(
                    "", text: Binding(get: { form.badgeLetter }, set: { form.setBadgeLetter($0) })
                )
                .focused($focus, equals: .letter)
                .onSubmit { form.submit() }
                .multilineTextAlignment(.center)
                .font(KovanFont.mono(14, .semibold))
                .modifier(FieldStyle(isInvalid: form.letterIssue != nil, isFocused: focus == .letter))
                .frame(width: 52)
                BadgeTile(account: nil, letter: form.badgeLetter, colorToken: form.colorToken, size: 32)
            }
            if let issue = form.letterIssue {
                issueText(issue.message).frame(width: 190, alignment: .leading)
            }
        }
    }

    private var colorField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "accounts.form.color")
            HStack(spacing: 8) {
                ForEach(KovanColor.accountTokens, id: \.self) { token in
                    Button {
                        form.setColor(token)
                    } label: {
                        Circle()
                            .fill(KovanColor.account(token))
                            .frame(width: 22, height: 22)
                            .overlay {
                                Circle().strokeBorder(
                                    token == form.colorToken ? KovanColor.inkStrong : .clear, lineWidth: 2
                                )
                                .padding(-3)
                            }
                            .kovanFocusRing(radius: 11)
                    }
                    .buttonStyle(.plain)
                    .kovanPointerCursor()
                    .accessibilityLabel(Text(kv: "a11y.color." + token.replacingOccurrences(of: "account.", with: "")))
                    .accessibilityAddTraits(token == form.colorToken ? [.isButton, .isSelected] : .isButton)
                }
            }
            .frame(height: 32)
        }
    }

    private var agentField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "accounts.form.agent")
            HStack(spacing: 8) {
                ForEach(ProfileFormModel.agents, id: \.self) { agent in
                    agentChoice(agent)
                }
            }
        }
    }

    private func agentChoice(_ agent: AgentKind) -> some View {
        let supported = form.isSupported(agent)
        let isSelected = agent == form.agent
        return Button {
            form.setAgent(agent)
        } label: {
            HStack(spacing: 8) {
                Text(verbatim: agent.productName).font(KovanFont.interface(12.5, .medium))
                if !supported {
                    Text(kv: "accounts.agent.soon")
                        .font(KovanFont.interface(11))
                        .foregroundStyle(KovanColor.inkMuted)
                }
            }
            .foregroundStyle(
                supported ? (isSelected ? KovanColor.inkStrong : KovanColor.inkSecondary) : KovanColor.inkMuted
            )
            .frame(maxWidth: .infinity)
            .frame(height: 34)
            .background(
                isSelected ? KovanColor.surfaceSelected : KovanColor.surfaceTile,
                in: RoundedRectangle(cornerRadius: KovanRadius.md)
            )
            .overlay {
                RoundedRectangle(cornerRadius: KovanRadius.md)
                    .strokeBorder(isSelected ? KovanColor.lineSelected : KovanColor.lineStrong)
            }
            .opacity(supported ? 1 : 0.6)
            .kovanFocusRing()
        }
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .disabled(!supported)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var keyField: some View {
        VStack(alignment: .leading, spacing: 6) {
            FieldLabel(key: "accounts.form.apiKey")
            SecureField(
                Strings.text("accounts.form.apiKey.placeholder"),
                text: Binding(get: { form.apiKey }, set: { form.setAPIKey($0) })
            )
            .focused($focus, equals: .key)
            .onSubmit { form.submit() }
            .modifier(FieldStyle(isInvalid: false, isFocused: focus == .key))
            Text(kv: form.hasStoredKey ? "accounts.form.apiKey.stored" : "accounts.form.apiKey.hint")
                .font(KovanFont.interface(11.5))
                .foregroundStyle(KovanColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Hook review

    private func review(_ report: HookInstallReport) -> some View {
        let lines = HookDiff.lines(before: report.before, after: report.after)
        return VStack(spacing: 0) {
            OverlayHeader(icon: .shieldAlert, titleKey: "accounts.hooks.title") { EmptyView() }
            VStack(alignment: .leading, spacing: 12) {
                Text(kv: "accounts.hooks.intro")
                    .font(KovanFont.interface(12.5))
                    .foregroundStyle(KovanColor.inkSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    FieldLabel(key: "accounts.hooks.file")
                    Text(verbatim: report.configurationFile.abbreviatedPath)
                        .font(KovanFont.mono(11.5))
                        .foregroundStyle(KovanColor.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                DiffView(lines: lines, isChange: report.isChange)
                decisionToggle
                VStack(alignment: .leading, spacing: 3) {
                    // Codex runs a hook only after the user reviewed and trusted it in the CLI; Kovan
                    // never bypasses that.
                    if form.agent == .codex { Text(kv: "accounts.hooks.codexTrust") }
                    Text(verbatim: Strings.format("accounts.hooks.events", report.events.count))
                    Text(kv: report.before == nil ? "accounts.hooks.created" : "accounts.hooks.backup")
                    Text(kv: "accounts.hooks.skipHint")
                }
                .font(KovanFont.interface(11.5))
                .foregroundStyle(KovanColor.inkMuted)
                if let message = form.errorMessage { errorText(message) }
            }
            .padding(16)
            OverlayFooter {
                if !form.isReinstall {
                    Button {
                        form.backToDetails()
                    } label: {
                        Text(kv: "accounts.form.back")
                    }
                    .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                }
                Spacer(minLength: 0)
                if !form.isReinstall {
                    Button {
                        form.saveWithoutHooks()
                    } label: {
                        Text(kv: "accounts.hooks.skip")
                    }
                    .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                }
                Button {
                    form.approveAndInstall()
                } label: {
                    Text(kv: report.isChange ? "accounts.hooks.install" : "accounts.form.save")
                }
                .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
            }
        }
    }

    /// The opt-in for answering approvals on Kovan's card instead of in the CLI's own prompt.
    private var decisionToggle: some View {
        Toggle(
            isOn: Binding(get: { form.decidesApprovals }, set: { form.decidesApprovals = $0 })
        ) {
            VStack(alignment: .leading, spacing: 2) {
                Text(kv: "accounts.hooks.decideInKovan")
                    .font(KovanFont.interface(12.5, .medium))
                    .foregroundStyle(KovanColor.ink)
                Text(kv: "accounts.hooks.decideInKovan.hint")
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .toggleStyle(.checkbox)
    }

    // MARK: Saved

    private func saved(_ profile: AccountProfile) -> some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                BadgeTile(account: profile, size: 44)
                Text(kv: "accounts.saved.title")
                    .font(KovanFont.interface(14, .semibold))
                    .foregroundStyle(KovanColor.ink)
                    .padding(.top, 4)
                Text(verbatim: profile.displayName)
                    .font(KovanFont.interface(12.5, .medium))
                    .foregroundStyle(KovanColor.ink)
                Text(kv: "accounts.saved.detail")
                    .font(KovanFont.interface(12.5))
                    .foregroundStyle(KovanColor.inkSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 48)
            .frame(maxWidth: .infinity)
            .frame(height: 230)
            .accessibilityElement(children: .combine)
            OverlayFooter {
                Spacer(minLength: 0)
                Button(action: onClose) { Text(kv: "accounts.saved.done") }
                    .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                Button {
                    onOpenLogin(profile)
                } label: {
                    Text(kv: "accounts.login")
                }
                .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
            }
        }
    }

    // MARK: Pieces

    private func issueText(_ text: String) -> some View {
        Text(verbatim: text).font(KovanFont.interface(11.5)).foregroundStyle(KovanColor.statusFailed)
    }

    private func errorText(_ text: String) -> some View {
        Text(verbatim: text)
            .font(KovanFont.interface(12))
            .foregroundStyle(KovanColor.statusFailed)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// The look of a text field: raised surface, `line-control` outline (`status-failed` when invalid) and
/// the focus ring while it has the keyboard.
struct FieldStyle: ViewModifier {
    let isInvalid: Bool
    var isFocused = false

    func body(content: Content) -> some View {
        content
            .textFieldStyle(.plain)
            .font(KovanFont.interface(13))
            .foregroundStyle(KovanColor.inkStrong)
            .tint(KovanColor.focusRing)
            .padding(.horizontal, 12)
            .frame(height: KovanSize.controlLg)
            .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
            .overlay {
                RoundedRectangle(cornerRadius: KovanRadius.md)
                    .strokeBorder(isInvalid ? KovanColor.statusFailed : KovanColor.lineControl)
            }
            .kovanFocusRing(isFocused)
    }
}

/// A scrolling line diff: added lines green, removed lines red, gaps elided.
private struct DiffView: View {
    let lines: [DiffLine]
    let isChange: Bool

    var body: some View {
        if !isChange {
            Text(kv: "accounts.hooks.noChange")
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(KovanColor.surfaceGround, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        HStack(alignment: .top, spacing: 8) {
                            Text(verbatim: prefix(line.kind)).foregroundStyle(color(line.kind))
                            Text(verbatim: line.text).foregroundStyle(textColor(line.kind))
                            Spacer(minLength: 0)
                        }
                        .kovanText(.monoSmall)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 1)
                        .background(background(line.kind))
                    }
                }
                .padding(.vertical, 6)
            }
            .frame(height: 240)
            .background(KovanColor.surfaceGround, in: RoundedRectangle(cornerRadius: KovanRadius.md))
            .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.lineStrong) }
            .accessibilityLabel(Text(kv: "accounts.hooks.diff.a11y"))
        }
    }

    private func prefix(_ kind: DiffLine.Kind) -> String {
        switch kind {
        case .added: "+"
        case .removed: "−"
        case .context, .gap: " "
        }
    }

    private func color(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: KovanColor.diffAddInk
        case .removed: KovanColor.diffDelInk
        case .context, .gap: KovanColor.inkMuted
        }
    }

    private func textColor(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: KovanColor.diffAddInk
        case .removed: KovanColor.diffDelInk
        case .context, .gap: KovanColor.inkMuted
        }
    }

    private func background(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: KovanColor.diffAddBg
        case .removed: KovanColor.diffDelBg
        case .context, .gap: .clear
        }
    }
}
