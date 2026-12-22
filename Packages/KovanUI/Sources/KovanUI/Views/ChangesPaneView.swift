import KovanCore
import SwiftUI

/// The changes tab of a session (design §15.10): a header, then the files that differ from the last
/// commit, each with its changed lines. Read-only.
struct ChangesPaneView: View {
    @Environment(AppModel.self) private var model
    let pane: ChangesPane
    /// Called when a click lands on the pane (a pane of a layout gets the focus with it).
    var onClick: (@MainActor () -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            header
            content
            if !pane.comments.isEmpty || pane.commentsAreQueued { CommentsBar(pane: pane) }
        }
        .background(KovanColor.surfaceGround)
        .contentShape(Rectangle())
        .simultaneousGesture(TapGesture().onEnded { onClick?() })
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 14) {
            IconView(.gitBranch, size: 20)
                .foregroundStyle(KovanColor.inkSecondary)
                .frame(width: 38, height: 38)
                .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))
            VStack(alignment: .leading, spacing: 4) {
                Text(kv: "changes.title").kovanText(.title).foregroundStyle(KovanColor.inkStrong).lineLimit(1)
                Text(verbatim: subtitle)
                    .font(KovanFont.interface(12))
                    .foregroundStyle(KovanColor.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 8)
            if pane.phase == .loading { ProgressView().controlSize(.small) }
            ChangesModePicker()
            Button {
                model.changes.refresh(pane.id)
            } label: {
                IconView(.restart)
            }
            .buttonStyle(KovanIconButtonStyle(kind: .secondary, size: .lg))
            .help(Text(kv: "changes.refresh"))
            .accessibilityLabel(Text(kv: "changes.refresh"))
        }
        .padding(.horizontal, 20)
        .frame(height: KovanMetrics.paneHeaderHeight)
        .overlay(alignment: .bottom) { KovanColor.lineSubtle.frame(height: 1) }
    }

    /// "Checkout refactor · 4 files · +120 −31", or the session's title alone before the first read.
    private var subtitle: String {
        var parts = [model.sessions.sessions[pane.id]?.meta.title ?? ""]
        if let snapshot = pane.snapshot, !snapshot.files.isEmpty {
            parts.append(Strings.format("changes.files", snapshot.files.count))
            parts.append("+\(snapshot.additions) −\(snapshot.deletions)")
        }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if let snapshot = pane.snapshot {
            if snapshot.files.isEmpty {
                message(icon: .check, title: "changes.empty", detail: Strings.text("changes.empty.hint"))
            } else {
                ChangesFileList(pane: pane, snapshot: snapshot)
            }
        } else {
            switch pane.phase {
            case .failed(let error):
                message(
                    icon: .gitBranch, title: "changes.error.title", detail: Self.text(for: error), offersRetry: true)
            case .idle, .loading, .loaded:
                message(icon: .gitBranch, title: "changes.loading", detail: nil)
            }
        }
    }

    private func message(icon: KovanIcon, title: String, detail: String?, offersRetry: Bool = false) -> some View {
        VStack(spacing: 10) {
            IconView(icon, size: 22).foregroundStyle(KovanColor.inkMuted)
            Text(kv: title).kovanText(.title).foregroundStyle(KovanColor.inkStrong)
            if let detail {
                Text(verbatim: detail)
                    .font(KovanFont.interface(12.5))
                    .foregroundStyle(KovanColor.inkMuted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if offersRetry {
                Button {
                    model.changes.refresh(pane.id)
                } label: {
                    Text(kv: "changes.retry")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// What went wrong, in words.
    static func text(for error: WorkingTreeDiffError) -> String {
        switch error {
        case .gitNotFound: Strings.text("changes.error.gitNotFound")
        case .notARepository: Strings.text("changes.error.notRepository")
        case .timedOut: Strings.text("changes.error.timedOut")
        case .failed(let message): Strings.format("changes.error.failed", message)
        }
    }
}

/// "Birleşik / Yan yana": how the lines are laid out, for every changes pane.
private struct ChangesModePicker: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        HStack(spacing: 2) {
            ForEach(ChangesViewMode.allCases, id: \.self) { mode in
                let isSelected = model.changes.mode == mode
                Button {
                    model.changes.mode = mode
                } label: {
                    Text(kv: "changes.mode.\(mode.rawValue)")
                        .font(KovanFont.interface(12, .medium))
                        .foregroundStyle(isSelected ? KovanColor.inkStrong : KovanColor.inkMuted)
                        .padding(.horizontal, 10)
                        .frame(height: 24)
                        .background(
                            isSelected ? KovanColor.surfaceSelected : .clear,
                            in: RoundedRectangle(cornerRadius: KovanRadius.sm)
                        )
                        .contentShape(Rectangle())
                        .kovanFocusRing(radius: KovanRadius.sm, isInside: true)
                }
                .buttonStyle(.plain)
                .kovanPointerCursor()
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            }
        }
        .padding(3)
        .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.line) }
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(kv: "changes.mode.label"))
    }
}

/// The files of a snapshot: the ones the session's agent wrote first, then the rest; each a header with
/// its lines under it.
private struct ChangesFileList: View {
    @Environment(AppModel.self) private var model
    let pane: ChangesPane
    let snapshot: WorkingTreeSnapshot

    /// Up to this many rows the list is laid out whole; beyond it, lazily as it scrolls. A lazy stack
    /// left the rows at the lower edge blank until the next update, so the usual, small set of changes
    /// does without it.
    static let eagerRowLimit = 2500

    var body: some View {
        let sections = ChangesPresentation.sections(of: snapshot, writtenFiles: model.writtenFiles(of: pane.id))
        let shown = snapshot.files.filter { pane.isExpanded($0) }
        let rows = shown.reduce(0) { $0 + $1.lineCount + $1.hunks.count } + snapshot.files.count
        ScrollView {
            if rows <= Self.eagerRowLimit {
                VStack(alignment: .leading, spacing: 0) { list(sections) }
            } else {
                LazyVStack(alignment: .leading, spacing: 0) { list(sections) }
            }
        }
    }

    @ViewBuilder
    private func list(_ sections: (own: [ChangedFile], other: [ChangedFile])) -> some View {
        // Comments on files that are no longer among the changes stay, at the top.
        let detached = ChangesPresentation.detached(from: snapshot, among: pane.comments)
        if !detached.isEmpty {
            ForEach(detached) { comment in
                CommentBubble(
                    pane: pane, comment: comment,
                    note: Strings.format("changes.comment.detached", comment.path))
            }
            .padding(.top, 8)
        }
        if !sections.own.isEmpty {
            groupLabel("changes.section.own", count: sections.own.count)
            ForEach(sections.own) { file in fileSection(file, isOwn: true) }
            if !sections.other.isEmpty { groupLabel("changes.section.other", count: sections.other.count) }
        }
        ForEach(sections.other) { file in fileSection(file, isOwn: false) }
        if snapshot.isTruncated {
            Text(kv: "changes.truncated")
                .font(KovanFont.interface(12))
                .foregroundStyle(KovanColor.inkMuted)
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
        }
    }

    private func groupLabel(_ key: String, count: Int) -> some View {
        HStack(spacing: 6) {
            SectionLabel(key: key)
            Text(verbatim: "\(count)").font(KovanFont.mono(11)).foregroundStyle(KovanColor.inkMuted)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    private func fileSection(_ file: ChangedFile, isOwn: Bool) -> some View {
        let isExpanded = pane.isExpanded(file)
        return Section {
            // Comments whose line is gone since: the file was edited after they were written.
            ForEach(ChangesPresentation.orphans(in: file, among: pane.comments)) { comment in
                CommentBubble(pane: pane, comment: comment, note: Strings.text("changes.comment.moved"))
            }
            if isExpanded {
                ForEach(file.hunks) { hunk in
                    ChangeHunkHeader(hunk: hunk)
                    if model.changes.mode == .sideBySide {
                        ForEach(ChangesPresentation.sideRows(of: hunk)) { row in
                            SideBySideRow(row: row, onComment: commentAction(in: file))
                            LineComments(pane: pane, path: file.path, lines: [row.old, row.new].compactMap { $0 })
                        }
                    } else {
                        ForEach(hunk.lines) { line in
                            UnifiedRow(line: line, onComment: commentAction(in: file).map { open in { open(line) } })
                            LineComments(pane: pane, path: file.path, lines: [line])
                        }
                    }
                }
            } else if let note = Self.note(for: file) {
                Button {
                    model.changes.toggle(file, in: pane.id)
                } label: {
                    Text(kv: note)
                        .font(KovanFont.interface(12))
                        .foregroundStyle(KovanColor.inkMuted)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .kovanFocusRing(radius: KovanRadius.sm, isInside: true)
                }
                .buttonStyle(.plain)
                .disabled(file.hunks.isEmpty)
            }
        } header: {
            ChangedFileHeader(file: file, isOwn: isOwn, isExpanded: isExpanded) {
                model.changes.toggle(file, in: pane.id)
            }
        }
    }

    /// What the "+" of a line does: opens the comment field under it — not while comments wait to be sent.
    private func commentAction(in file: ChangedFile) -> ((ChangeLine) -> Void)? {
        guard !pane.commentsAreQueued else { return nil }
        let (store, session) = (model.changes, pane.id)
        return { line in store.beginComment(on: line, of: file, in: session) }
    }

    /// Why a folded file shows no lines: nothing to show, or too much to show unasked.
    static func note(for file: ChangedFile) -> String? {
        if file.isBinary { return "changes.file.binary" }
        if file.isOmitted { return "changes.file.omitted" }
        if file.lineCount > ChangesPane.largeFileLines { return "changes.file.large" }
        return nil
    }
}
