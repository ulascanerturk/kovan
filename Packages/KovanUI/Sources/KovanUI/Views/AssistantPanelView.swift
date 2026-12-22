import KovanAgents
import KovanCore
import SwiftUI

/// The side assistant of the inspector (ADR-0015, "Güncelleme (2026-12-11)"): a conversation of its own
/// with an account and a model chosen here, independent of the terminals — switching tabs or groups keeps
/// it. With the context switch on, every message carries the content of the tab in front.
///
/// Each message runs the account's CLI once in its non-interactive, read-only mode; the answer is shown
/// here. With the autopilot on (ADR-0027) the assistant also reads every terminal, answers the approvals
/// agents wait for and types prompts into them; what it did is listed in the transcript.
struct AssistantPanelView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let availability = model.assistantAvailability
        VStack(alignment: .leading, spacing: 0) {
            header
            if case .available = availability {
                transcript
                input
            } else {
                unavailable(availability)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        // The chosen account's CLI is asked for its models once.
        .task(id: model.assistantAccountID) { model.loadAssistantModels() }
    }

    // MARK: Header

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SectionLabel(key: "assistant.title")
                Spacer(minLength: 4)
                if !model.assistant.messages.isEmpty {
                    Button {
                        model.resetAssistant()
                    } label: {
                        Text(kv: "assistant.newChat").font(KovanFont.interface(11)).underline()
                            .kovanFocusRing(radius: KovanRadius.sm)
                    }
                    .buttonStyle(.plain)
                    .kovanPointerCursor()
                    .foregroundStyle(KovanColor.inkSecondary)
                }
            }
            HStack(spacing: 6) {
                accountMenu
                if let profile = model.assistantProfile, model.supportsAssistant(profile) {
                    modelMenu(profile)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, KovanSpace.s4)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private var accountMenu: some View {
        let profile = model.assistantProfile
        return Menu {
            if model.accounts.accounts.isEmpty {
                Text(kv: "assistant.account.none")
            }
            ForEach(model.accounts.accounts) { account in
                Button {
                    model.selectAssistantAccount(account.id)
                } label: {
                    let supported = model.supportsAssistant(account)
                    let title =
                        [account.displayName, account.planLabel, account.provider.displayName]
                        .compactMap { $0 }.joined(separator: "  ·  ")
                        + (supported ? "" : "  —  " + Strings.text("assistant.account.unsupported"))
                    if account.id == profile?.id {
                        Label(title, systemImage: "checkmark")
                    } else {
                        Text(verbatim: title)
                    }
                }
                .disabled(!model.supportsAssistant(account))
            }
            Divider()
            if profile != nil {
                Button(Strings.text("assistant.account.disconnect")) { model.selectAssistantAccount(nil) }
            }
            Button(Strings.text("assistant.account.manage")) { model.onOpenAccounts?() }
        } label: {
            HStack(spacing: 6) {
                if let profile {
                    AccountBadge(letter: profile.badgeLetter, color: KovanColor.account(profile.colorToken))
                    Text(verbatim: profile.displayName).lineLimit(1)
                } else {
                    IconView(.account, size: 13).foregroundStyle(KovanColor.inkSecondary)
                    Text(kv: "assistant.account.choose").lineLimit(1)
                }
                IconView(.chevronDown, size: 11, lineWidth: IconView.arrowLineWidth)
                    .foregroundStyle(KovanColor.inkMuted)
            }
            .compactPicker()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(kv: "assistant.account.label"))
        .accessibilityValue(profile?.displayName ?? Strings.text("assistant.account.choose"))
    }

    private func modelMenu(_ profile: AccountProfile) -> some View {
        let current = model.assistantModel
        let name = current.map {
            model.modelCatalog.shortName(id: $0.id, displayName: $0.displayName) ?? $0.displayName
        }
        return Menu {
            Button {
                model.selectAssistantModel(nil)
            } label: {
                if current == nil {
                    Label(Strings.text("assistant.defaultModel"), systemImage: "checkmark")
                } else {
                    Text(kv: "assistant.defaultModel")
                }
            }
            let models = model.assistantModels(for: profile)
            if !models.isEmpty { Divider() }
            ForEach(models) { entry in
                Button {
                    model.selectAssistantModel(entry.id)
                } label: {
                    if entry.id == current?.id {
                        Label(entry.display, systemImage: "checkmark")
                    } else {
                        Text(verbatim: entry.display)
                    }
                }
            }
        } label: {
            HStack(spacing: 6) {
                IconView(.model, size: 13).foregroundStyle(KovanColor.inkSecondary)
                Text(verbatim: name ?? Strings.text("assistant.defaultModel")).lineLimit(1)
                IconView(.chevronDown, size: 11, lineWidth: IconView.arrowLineWidth)
                    .foregroundStyle(KovanColor.inkMuted)
            }
            .compactPicker()
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(Text(kv: "assistant.model.label"))
        .accessibilityValue(name ?? Strings.text("assistant.defaultModel"))
    }

    @ViewBuilder
    private func unavailable(_ availability: AssistantAvailability) -> some View {
        let key =
            switch availability {
            case .noAccount:
                model.accounts.accounts.isEmpty ? "assistant.unavailable.noAccounts" : "assistant.unavailable.noAccount"
            case .unsupported: "assistant.unavailable.unsupported"
            case .available: "assistant.hint"
            }
        VStack(alignment: .leading, spacing: 10) {
            Text(kv: key)
                .font(KovanFont.interface(11.5))
                .lineSpacing(2)
                .foregroundStyle(KovanColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            if model.accounts.accounts.isEmpty {
                Button {
                    model.onOpenAccounts?()
                } label: {
                    Text(kv: "assistant.account.add")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            }
        }
        .padding(.horizontal, KovanSpace.s4)
    }

    // MARK: Transcript

    private var transcript: some View {
        let conversation = model.assistant
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if conversation.messages.isEmpty {
                        Text(kv: "assistant.hint")
                            .font(KovanFont.interface(11.5))
                            .lineSpacing(2)
                            .foregroundStyle(KovanColor.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(conversation.messages) { message in
                        AssistantMessageView(message: message).id(message.id)
                    }
                    if conversation.isBusy { busyRow.id("busy") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KovanSpace.s4)
                .padding(.bottom, 10)
            }
            .onChange(of: conversation.messages.count) { scrollToEnd(proxy) }
            .onChange(of: conversation.isBusy) { scrollToEnd(proxy) }
            .onAppear { scrollToEnd(proxy) }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        if model.assistant.isBusy {
            proxy.scrollTo("busy", anchor: .bottom)
        } else if let last = model.assistant.messages.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    private var busyRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            ProgressView().controlSize(.small)
            // The elapsed time and what the CLI says it is doing: a long answer is visibly at work.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Text(verbatim: busyLine(at: context.date))
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.inkSecondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 4)
            Button {
                model.cancelAssistant()
            } label: {
                Text(kv: "assistant.cancel").font(KovanFont.interface(11)).underline()
                    .kovanFocusRing(radius: KovanRadius.sm)
            }
            .buttonStyle(.plain)
            .kovanPointerCursor()
            .foregroundStyle(KovanColor.inkSecondary)
        }
    }

    private func busyLine(at date: Date) -> String {
        var line = Strings.text("assistant.busy")
        if let since = model.assistant.busySince {
            line += " " + Strings.format("assistant.elapsed", max(0, Int(date.timeIntervalSince(since))))
        }
        if let step = model.assistant.progress { line += " · " + Self.describe(step) }
        return line
    }

    /// A short line for a step of the CLI; paths are shortened to the file's name.
    static func describe(_ step: AssistantProgress) -> String {
        func name(_ path: String) -> String { URL(fileURLWithPath: path).lastPathComponent }
        switch step {
        case .thinking: return Strings.text("assistant.progress.thinking")
        case .reading(let path): return Strings.format("assistant.progress.reading", name(path))
        case .searching(let pattern): return Strings.format("assistant.progress.searching", pattern)
        case .running(let command): return Strings.format("assistant.progress.running", command)
        case .tool(let tool): return Strings.format("assistant.progress.tool", tool)
        case .answering: return Strings.text("assistant.progress.answering")
        }
    }

    // MARK: Input

    private var input: some View {
        let conversation = model.assistant
        let canSend =
            !conversation.isBusy && !conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ContextToggle()
                AutopilotToggle()
                Spacer(minLength: 0)
            }
            HStack(alignment: .bottom, spacing: 8) {
                ComposerTextView(
                    text: Binding(get: { conversation.draft }, set: { conversation.draft = $0 }),
                    isEnabled: true,
                    maxLines: KovanMetrics.assistantInputMaxLines,
                    onSend: { model.sendToAssistant() },
                    onEscape: { focusFrontTab() }
                )
                .overlay(alignment: .topLeading) {
                    if conversation.draft.isEmpty {
                        Text(kv: "assistant.placeholder")
                            .font(KovanFont.interface(12.5))
                            .foregroundStyle(KovanColor.inkMuted)
                            .padding(.top, 1)
                            .allowsHitTesting(false)
                    }
                }
                Button {
                    model.sendToAssistant()
                } label: {
                    IconView(.send)
                }
                // The send button is the assistant composer's primary (IconButton "primary").
                .buttonStyle(KovanIconButtonStyle(kind: .primary, size: .sm))
                .disabled(!canSend)
                .accessibilityLabel(Text(kv: "assistant.send"))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.lg))
            .overlay { RoundedRectangle(cornerRadius: KovanRadius.lg).strokeBorder(KovanColor.lineControl) }
            Text(kv: model.autopilot.isOn ? "assistant.autopilot.footnote" : "assistant.footnote")
                .font(KovanFont.interface(10.5))
                .foregroundStyle(model.autopilot.isOn ? KovanColor.statusWaiting : KovanColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            DecisionLogLink()
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .overlay(alignment: .top) { KovanColor.lineSubtle.frame(height: 1) }
    }

    /// `esc` in the input gives the keyboard back to the tab in front: the terminal or the editor.
    private func focusFrontTab() {
        if model.editors.activeEditorID != nil {
            model.editors.focusActive()
        } else if let session = model.sessions.activeSession {
            let view = session.surface.view
            view.window?.makeFirstResponder(view)
        }
    }
}

/// The switch above the input: whether messages carry the content of the tab in front, and which tab
/// that is.
private struct ContextToggle: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false

    var body: some View {
        let isOn = model.assistantIncludesContext
        let source = model.assistantContextSource
        let label =
            if !isOn {
                Strings.text("assistant.context.off")
            } else if let source {
                Strings.format("assistant.context.on", source.title)
            } else {
                Strings.text("assistant.context.noTab")
            }
        Button {
            model.assistantIncludesContext.toggle()
        } label: {
            HStack(spacing: 6) {
                IconView(icon(for: source?.kind, isOn: isOn), size: 12)
                Text(verbatim: label).lineLimit(1).truncationMode(.middle)
            }
            .font(KovanFont.interface(11))
            .foregroundStyle(isOn && source != nil ? KovanColor.ink : KovanColor.inkMuted)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(
                isOn ? KovanColor.surfaceSelected : (hovering ? KovanColor.surfaceHover : .clear),
                in: RoundedRectangle(cornerRadius: KovanRadius.sm)
            )
            .overlay {
                RoundedRectangle(cornerRadius: KovanRadius.sm)
                    .strokeBorder(isOn ? KovanColor.lineStrong : KovanColor.lineSubtle)
            }
            .contentShape(RoundedRectangle(cornerRadius: KovanRadius.sm))
            .kovanFocusRing(radius: KovanRadius.sm)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .kovanPointerCursor()
        .help(Strings.text("assistant.context.help"))
        .accessibilityLabel(Text(kv: "assistant.context.label"))
        .accessibilityValue(Text(verbatim: label))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
    }

    private func icon(for kind: AssistantContext.Kind?, isOn: Bool) -> KovanIcon {
        guard isOn, let kind else { return .close }
        switch kind {
        case .document: return .docs
        case .changes: return .gitBranch
        case .browser: return .review
        case .agentTerminal, .terminal, .remoteTerminal: return .shell
        }
    }
}

/// The switch beside it: the autopilot (ADR-0027). Turning it on hands the assistant the user's authority
/// over the terminals, so it asks first; it is off again at every launch.
private struct AutopilotToggle: View {
    @Environment(AppModel.self) private var model
    @State private var hovering = false
    @State private var confirming = false

    var body: some View {
        let isOn = model.autopilot.isOn
        let label = Strings.text(isOn ? "assistant.autopilot.on" : "assistant.autopilot.off")
        Button {
            if isOn { model.setAutopilot(false) } else { confirming = true }
        } label: {
            HStack(spacing: 6) {
                IconView(isOn ? .shieldAlert : .play, size: 12)
                Text(verbatim: label).lineLimit(1)
            }
            .font(KovanFont.interface(11))
            .foregroundStyle(isOn ? KovanColor.statusWaiting : KovanColor.inkMuted)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(
                isOn ? KovanColor.statusWaitingSoft : (hovering ? KovanColor.surfaceHover : .clear),
                in: RoundedRectangle(cornerRadius: KovanRadius.sm)
            )
            .overlay {
                RoundedRectangle(cornerRadius: KovanRadius.sm)
                    .strokeBorder(isOn ? KovanColor.statusWaiting.opacity(0.6) : KovanColor.lineSubtle)
            }
            .contentShape(RoundedRectangle(cornerRadius: KovanRadius.sm))
            .kovanFocusRing(radius: KovanRadius.sm)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .kovanPointerCursor()
        .fixedSize()
        .help(Strings.text("assistant.autopilot.help"))
        .accessibilityLabel(Text(kv: "assistant.autopilot.label"))
        .accessibilityValue(Text(verbatim: label))
        .accessibilityAddTraits(isOn ? [.isSelected] : [])
        .alert(Text(kv: "assistant.autopilot.confirm.title"), isPresented: $confirming) {
            Button(Strings.text("assistant.autopilot.confirm.turnOn")) { model.setAutopilot(true) }
            if !model.keepsAutopilotDecisions {
                Button(Strings.text("assistant.autopilot.confirm.turnOnAndKeep")) {
                    model.setKeepsAutopilotDecisions(true)
                    model.setAutopilot(true)
                }
            }
            Button(Strings.text("assistant.autopilot.confirm.cancel"), role: .cancel) {}
        } message: {
            Text(verbatim: model.autopilotConfirmationMessage())
        }
    }
}

/// The small link beside the autopilot chip that opens the decision log screen (F7-CORE-02).
private struct DecisionLogLink: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Button {
            model.openAutopilotDecisions()
        } label: {
            Text(kv: "assistant.autopilot.decisionsLink")
                .font(KovanFont.interface(11))
                .underline()
                .foregroundStyle(KovanColor.inkMuted)
                .kovanFocusRing(radius: KovanRadius.sm)
        }
        .buttonStyle(.plain)
        .kovanPointerCursor()
        .help(Strings.text("autopilot.decisions.title"))
        .accessibilityLabel(Text(kv: "autopilot.decisions.title"))
    }
}

/// One entry of the assistant's transcript.
private struct AssistantMessageView: View {
    let message: AssistantConversation.Message

    var body: some View {
        switch message.role {
        case .user:
            VStack(alignment: .trailing, spacing: 3) {
                Text(verbatim: message.text)
                    .font(KovanFont.interface(12.5))
                    .foregroundStyle(KovanColor.inkStrong)
                    .textSelection(.enabled)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(KovanColor.surfaceSelected, in: RoundedRectangle(cornerRadius: KovanRadius.md))
                if let label = message.contextLabel {
                    Text(verbatim: Strings.format("assistant.context.sent", label))
                        .font(KovanFont.interface(10.5))
                        .foregroundStyle(KovanColor.inkMuted)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        case .assistant:
            Text(Self.formatted(message.text))
                .font(KovanFont.interface(12.5))
                .lineSpacing(2.5)
                .foregroundStyle(KovanColor.ink)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .error:
            Text(verbatim: message.text)
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.statusFailed)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .notice:
            Text(verbatim: message.text)
                .font(KovanFont.interface(11))
                .foregroundStyle(KovanColor.inkMuted)
                .frame(maxWidth: .infinity, alignment: .center)
                .padding(.vertical, 2)
        case .action:
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                IconView(.check, size: 11).foregroundStyle(KovanColor.statusRunning)
                Text(verbatim: message.text)
                    .font(KovanFont.interface(11.5))
                    .foregroundStyle(KovanColor.inkSecondary)
                    .textSelection(.enabled)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Inline Markdown (bold, code, links) of an answer, with its line breaks kept; the plain text
    /// when it does not parse.
    static func formatted(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

extension View {
    /// A 28-point picker button: the look of the pane header's pickers, smaller for the inspector.
    fileprivate func compactPicker() -> some View {
        padding(.horizontal, 8)
            .frame(height: KovanSize.controlSm)
            .font(KovanFont.interface(11.5))
            .foregroundStyle(KovanColor.ink)
            .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.sm))
            .overlay { RoundedRectangle(cornerRadius: KovanRadius.sm).strokeBorder(KovanColor.lineStrong) }
            .kovanFocusRing(radius: KovanRadius.sm)
    }
}
