import KovanCore
import SwiftUI

/// The "+" at the start of a line of the changes: it opens the comment field under the line. It shows
/// while the pointer is over the line.
struct CommentGutter: View {
    let isVisible: Bool
    let action: (() -> Void)?

    var body: some View {
        ZStack {
            if let action, isVisible {
                Button(action: action) {
                    IconView(.plus, size: 11)
                        .foregroundStyle(KovanColor.honeyInk)
                        .frame(width: 16, height: 16)
                        .background(KovanColor.honeySoft, in: RoundedRectangle(cornerRadius: 4))
                        .kovanFocusRing(radius: 4, isInside: true)
                }
                .buttonStyle(.plain)
                .kovanPointerCursor()
                .help(Text(kv: "changes.comment.add"))
                .accessibilityLabel(Text(kv: "changes.comment.add"))
            }
        }
        .frame(width: 22, alignment: .center)
    }
}

/// What sits under a line of the changes: the comments left on it and, when it is the line being
/// commented on, the comment field.
struct LineComments: View {
    @Environment(AppModel.self) private var model
    let pane: ChangesPane
    let path: String
    /// The lines of the row: one in the unified layout, up to two side by side.
    let lines: [ChangeLine]

    var body: some View {
        let ids = Set(lines.map(\.id))
        let comments = pane.comments.filter { $0.path == path && ids.contains($0.lineID) }
        ForEach(comments) { comment in CommentBubble(pane: pane, comment: comment, note: nil) }
        if let draft = pane.draft, draft.path == path, ids.contains(draft.line.id) {
            CommentEditor(pane: pane)
        }
    }
}

/// One comment: what the user wrote, with edit and remove while it is not waiting to be sent.
struct CommentBubble: View {
    @Environment(AppModel.self) private var model
    let pane: ChangesPane
    let comment: ChangeComment
    /// Why the comment is not under its line, if it is not.
    let note: String?

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            IconView(.send, size: 12).foregroundStyle(KovanColor.honeyInk).padding(.top, 2)
            VStack(alignment: .leading, spacing: 4) {
                if let note {
                    Text(verbatim: note).font(KovanFont.interface(11)).foregroundStyle(KovanColor.inkMuted)
                    Text(verbatim: "> " + comment.quote)
                        .font(KovanFont.mono(11))
                        .foregroundStyle(KovanColor.inkSecondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
                Text(verbatim: comment.text)
                    .font(KovanFont.interface(12.5))
                    .foregroundStyle(KovanColor.inkStrong)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !pane.commentsAreQueued {
                Button {
                    model.changes.editComment(comment.id, in: pane.id)
                } label: {
                    IconView(.settings, size: 12)
                }
                .buttonStyle(KovanIconButtonStyle(kind: .ghost, size: .sm))
                .help(Text(kv: "changes.comment.edit"))
                .accessibilityLabel(Text(kv: "changes.comment.edit"))
                Button {
                    model.changes.removeComment(comment.id, in: pane.id)
                } label: {
                    IconView(.close, size: 12)
                }
                .buttonStyle(KovanIconButtonStyle(kind: .ghost, size: .sm))
                .help(Text(kv: "changes.comment.remove"))
                .accessibilityLabel(Text(kv: "changes.comment.remove"))
            }
        }
        .padding(10)
        .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.honeyLine) }
        .padding(.leading, 22 + ChangeRowStyle.numberWidth + 8)
        .padding(.trailing, 20)
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(kv: "changes.comment.label"))
    }
}

/// The comment field: ⏎ keeps the comment, ⌥⏎ starts a new line, esc closes the field.
struct CommentEditor: View {
    @Environment(AppModel.self) private var model
    let pane: ChangesPane
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField(
                Strings.text("changes.comment.placeholder"),
                text: Binding(
                    get: { pane.draft?.text ?? "" },
                    set: { model.changes.setDraftText($0, in: pane.id) }),
                axis: .vertical
            )
            .lineLimit(1...8)
            .textFieldStyle(.plain)
            .font(KovanFont.interface(13))
            .foregroundStyle(KovanColor.inkStrong)
            .tint(KovanColor.focusRing)
            .focused($isFocused)
            .onSubmit { model.changes.commitDraft(in: pane.id) }
            .onExitCommand { model.changes.cancelDraft(in: pane.id) }
            .padding(10)
            .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
            .overlay {
                RoundedRectangle(cornerRadius: KovanRadius.md)
                    .strokeBorder(isFocused ? KovanColor.focusRing : KovanColor.lineControl)
            }
            HStack(spacing: 8) {
                Text(kv: "changes.comment.hint").font(KovanFont.interface(11)).foregroundStyle(KovanColor.inkMuted)
                Spacer(minLength: 8)
                Button {
                    model.changes.cancelDraft(in: pane.id)
                } label: {
                    Text(kv: "changes.comment.cancel")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                Button {
                    model.changes.commitDraft(in: pane.id)
                } label: {
                    Text(kv: "changes.comment.save")
                }
                .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
                .disabled((pane.draft?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.leading, 22 + ChangeRowStyle.numberWidth + 8)
        .padding(.trailing, 20)
        .padding(.vertical, 8)
        .onAppear { isFocused = true }
    }
}

/// The bar under the changes while there are comments: how many, clear, send — or, while they wait for
/// the agent's turn to end, that they wait and a way to take them back.
struct CommentsBar: View {
    @Environment(AppModel.self) private var model
    let pane: ChangesPane

    var body: some View {
        HStack(spacing: 10) {
            IconView(.send, size: 14).foregroundStyle(KovanColor.honeyInk)
            if pane.commentsAreQueued {
                Text(kv: "changes.comments.queued")
                    .font(KovanFont.interface(12.5))
                    .foregroundStyle(KovanColor.inkStrong)
                Spacer(minLength: 8)
                Button {
                    model.cancelQueuedComments(of: pane.id)
                } label: {
                    Text(kv: "changes.comments.cancelQueue")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            } else {
                Text(verbatim: Strings.format("changes.comments.count", pane.comments.count))
                    .font(KovanFont.interface(12.5, .medium))
                    .foregroundStyle(KovanColor.inkStrong)
                if !model.sessions.canSendPrompt(to: pane.id) {
                    Text(kv: "changes.comments.noAgent")
                        .font(KovanFont.interface(12))
                        .foregroundStyle(KovanColor.inkMuted)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                Button {
                    model.changes.clearComments(in: pane.id)
                } label: {
                    Text(kv: "changes.comments.clear")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                Button {
                    model.sendComments(of: pane.id)
                } label: {
                    Text(kv: "changes.comments.send")
                }
                .buttonStyle(KovanButtonStyle(kind: .primary, size: .sm))
                .disabled(!model.canSendComments(of: pane.id))
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 48)
        .background(KovanColor.surfaceChrome)
        .overlay(alignment: .top) { KovanColor.line.frame(height: 1) }
    }
}
