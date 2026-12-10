import KovanCore
import SwiftUI

/// The side assistant of the inspector (ADR-0015): a conversation of its own with the model of the
/// active session, next to — not inside — the terminal.
///
/// It is active when the session has a model connected through an account profile. Each message runs
/// the account's CLI once in its non-interactive, read-only mode; the answer is shown here.
struct AssistantPanelView: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    var body: some View {
        let availability = model.assistantAvailability(for: session.id)
        VStack(alignment: .leading, spacing: 0) {
            header(availability)
            if case .available = availability {
                transcript
                input
            } else {
                unavailable(availability)
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }

    // MARK: Header

    private func header(_ availability: AssistantAvailability) -> some View {
        HStack(spacing: 8) {
            SectionLabel(key: "assistant.title")
            if case .available(let profile) = availability {
                AccountBadge(letter: profile.badgeLetter, color: KovanColor.account(profile.colorToken))
                Text(verbatim: session.meta.shortModelName ?? Strings.text("assistant.defaultModel"))
                    .font(KovanFont.interface(11))
                    .foregroundStyle(KovanColor.inkSecondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            if !session.assistant.messages.isEmpty {
                Button {
                    model.resetAssistant(session.id)
                } label: {
                    Text(kv: "assistant.newChat").font(KovanFont.interface(11)).underline()
                }
                .buttonStyle(.plain)
                .kovanPointerCursor()
                .foregroundStyle(KovanColor.inkSecondary)
            }
        }
        .padding(.horizontal, KovanSpace.s4)
        .padding(.top, 16)
        .padding(.bottom, 10)
    }

    private func unavailable(_ availability: AssistantAvailability) -> some View {
        let key =
            switch availability {
            case .noModel, .noSession: "assistant.unavailable.noModel"
            case .noAccount: "assistant.unavailable.noAccount"
            case .unsupported: "assistant.unavailable.unsupported"
            case .available: "assistant.hint"
            }
        return Text(kv: key)
            .font(KovanFont.interface(11.5))
            .lineSpacing(2)
            .foregroundStyle(KovanColor.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, KovanSpace.s4)
    }

    // MARK: Transcript

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if session.assistant.messages.isEmpty {
                        Text(kv: "assistant.hint")
                            .font(KovanFont.interface(11.5))
                            .lineSpacing(2)
                            .foregroundStyle(KovanColor.inkMuted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(session.assistant.messages) { message in
                        AssistantMessageView(message: message).id(message.id)
                    }
                    if session.assistant.isBusy { busyRow.id("busy") }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KovanSpace.s4)
                .padding(.bottom, 10)
            }
            .onChange(of: session.assistant.messages.count) { scrollToEnd(proxy) }
            .onChange(of: session.assistant.isBusy) { scrollToEnd(proxy) }
        }
    }

    private func scrollToEnd(_ proxy: ScrollViewProxy) {
        if session.assistant.isBusy {
            proxy.scrollTo("busy", anchor: .bottom)
        } else if let last = session.assistant.messages.last {
            proxy.scrollTo(last.id, anchor: .bottom)
        }
    }

    private var busyRow: some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(kv: "assistant.busy").font(KovanFont.interface(11.5)).foregroundStyle(KovanColor.inkSecondary)
            Spacer(minLength: 4)
            Button {
                model.cancelAssistant(session.id)
            } label: {
                Text(kv: "assistant.cancel").font(KovanFont.interface(11)).underline()
            }
            .buttonStyle(.plain)
            .kovanPointerCursor()
            .foregroundStyle(KovanColor.inkSecondary)
        }
    }

    // MARK: Input

    private var input: some View {
        let conversation = session.assistant
        let canSend =
            !conversation.isBusy && !conversation.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .bottom, spacing: 8) {
                ComposerTextView(
                    text: Binding(get: { conversation.draft }, set: { conversation.draft = $0 }),
                    isEnabled: true,
                    onSend: { model.sendToAssistant(session.id) },
                    onEscape: { focusTerminal() }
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
                    model.sendToAssistant(session.id)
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
            Text(kv: "assistant.footnote")
                .font(KovanFont.interface(10.5))
                .foregroundStyle(KovanColor.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14)
        .padding(.top, 8)
        .padding(.bottom, 12)
        .overlay(alignment: .top) { KovanColor.lineSubtle.frame(height: 1) }
    }

    /// `esc` in the input gives the keyboard back to the terminal.
    private func focusTerminal() {
        let view = session.surface.view
        view.window?.makeFirstResponder(view)
    }
}

/// One entry of the assistant's transcript.
private struct AssistantMessageView: View {
    let message: AssistantConversation.Message

    var body: some View {
        switch message.role {
        case .user:
            Text(verbatim: message.text)
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkStrong)
                .textSelection(.enabled)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(KovanColor.surfaceSelected, in: RoundedRectangle(cornerRadius: KovanRadius.md))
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
        }
    }

    /// Inline Markdown (bold, code, links) of an answer, with its line breaks kept; the plain text
    /// when it does not parse.
    static func formatted(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}
