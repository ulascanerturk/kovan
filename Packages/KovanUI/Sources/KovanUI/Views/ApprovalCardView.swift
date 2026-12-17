import KovanCore
import SwiftUI

/// The card under the terminal output while a tool call waits for approval (sdd §15.5).
///
/// Today Kovan answers the hook with `ask` and the CLI shows its own prompt in the terminal, so the
/// card informs and the decision happens there; keyboard focus stays in the terminal. The footer is
/// its own view so the decision buttons can take its place when deciding from the card exists.
struct ApprovalCardView: View {
    let request: ApprovalRequest
    /// Answers the request from the card; nil when the decision is made in the terminal.
    var decide: ((ApprovalDecision) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: KovanSpace.s2) {
                IconView(.shieldAlert)
                Text(verbatim: Strings.format("approval.card.title", request.toolName))
                    .kovanText(.heading)
                    .lineLimit(1)
            }
            .foregroundStyle(KovanColor.honeyInk)

            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: request.command)
                    .kovanText(.terminal)
                    .foregroundStyle(KovanColor.inkStrong)
                    .lineLimit(1)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
            }
            .background(KovanColor.surfaceGround, in: RoundedRectangle(cornerRadius: KovanRadius.sm))
            .overlay { RoundedRectangle(cornerRadius: KovanRadius.sm).strokeBorder(KovanColor.lineStrong) }

            if let explanation = request.explanation, !explanation.isEmpty {
                Text(verbatim: explanation)
                    .kovanText(.body)
                    .foregroundStyle(KovanColor.inkSecondary)
                    .lineSpacing(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let decide {
                ApprovalDecisionButtons(decide: decide)
            } else {
                ApprovalCardFooter()
            }
        }
        .padding(EdgeInsets(top: 14, leading: 16, bottom: 14, trailing: 16))
        .frame(maxWidth: 640, alignment: .leading)
        .background(KovanColor.honeyWash, in: RoundedRectangle(cornerRadius: KovanRadius.lg))
        .overlay { RoundedRectangle(cornerRadius: KovanRadius.lg).strokeBorder(KovanColor.honeyLine) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            Text(verbatim: Strings.format("approval.card.title", request.toolName) + ", " + request.command))
    }
}

/// The bottom row of the approval card: where the decision buttons will sit. Without them it says the
/// decision is made in the terminal.
private struct ApprovalCardFooter: View {
    var body: some View {
        HStack(spacing: 8) {
            IconView(.shell, size: 14)
            Text(kv: "approval.card.waitingInTerminal").font(KovanFont.interface(12.5, .medium))
        }
        .foregroundStyle(KovanColor.inkSecondary)
    }
}

/// The decision buttons of the approval card. "Allow for this session" is not offered yet: its hook
/// output is not confirmed against a real CLI.
private struct ApprovalDecisionButtons: View {
    let decide: (ApprovalDecision) -> Void

    var body: some View {
        HStack(spacing: KovanSpace.s2) {
            // The one honey primary of the card.
            Button {
                decide(.allowOnce)
            } label: {
                Text(kv: "approval.card.allow")
            }
            .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
            Button {
                decide(.deny)
            } label: {
                Text(kv: "approval.card.deny")
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm, onWash: true))
            Spacer(minLength: 0)
        }
    }
}

/// The inline line under the terminal output of a session whose last turn failed.
struct InlineFailureView: View {
    let message: String?

    var body: some View {
        HStack(spacing: 8) {
            StatusGlyph(shape: .failed, size: 12)
            Text(verbatim: message ?? Strings.text("approval.failure.default"))
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.statusFailed)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 32)
        .background(KovanColor.statusFailedSoft, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .accessibilityElement(children: .combine)
    }
}

/// What sits between the terminal output and the composer: the approval card or the failure line.
struct SessionNoticeView: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    var body: some View {
        if let request = session.state.pendingApproval, session.status == .awaitingApproval {
            ApprovalCardView(request: request, decide: decision)
                .padding(EdgeInsets(top: 4, leading: 24, bottom: 14, trailing: 24))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if session.status == .failed {
            InlineFailureView(message: session.failureMessage)
                .padding(EdgeInsets(top: 4, leading: 24, bottom: 12, trailing: 24))
        } else if session.status == .exited, session.process == nil, !session.isStarting {
            Group {
                // A remote machine's tab offers to connect, or counts down to its next attempt.
                if session.meta.remoteHostID != nil {
                    RemoteEndedSessionView(session: session)
                } else {
                    EndedSessionView(session: session)
                }
            }
            .padding(EdgeInsets(top: 4, leading: 24, bottom: 12, trailing: 24))
        }
    }
}

extension SessionNoticeView {
    /// The way to answer from the card, while the hook that asked still waits.
    fileprivate var decision: ((ApprovalDecision) -> Void)? {
        guard session.decisionDeadline != nil, let request = session.state.pendingApproval?.id else { return nil }
        let id = session.id
        return { [model] decision in model.sessions.resolveApproval(id, decision, request: request) }
    }
}

/// The line under the terminal output of a session whose process has ended: says so and offers to
/// start it again in the same tab — for an agent, continuing its conversation when the CLI can.
struct EndedSessionView: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    var body: some View {
        HStack(spacing: 10) {
            StatusGlyph(shape: .idle, size: 12)
            Text(kv: session.meta.agent == .none ? "ended.shell" : "ended.agent")
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if model.sessions.canResume(session.id) {
                button("ended.resume", resume: true, prominent: true)
                button("ended.startNew", resume: false, prominent: false)
            } else {
                button("ended.restart", resume: false, prominent: true)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.lineStrong) }
    }

    private func button(_ key: String, resume: Bool, prominent: Bool) -> some View {
        Button {
            model.restartSession(session.id, resume: resume)
        } label: {
            Text(kv: key)
        }
        .buttonStyle(KovanButtonStyle(kind: prominent ? .secondary : .ghost, size: .sm))
    }
}
