import KovanCore
import SwiftUI

/// The content area of an editor tab: header, a notice when one is due, and the editor (design §15.9).
struct EditorPaneView: View {
    @Environment(AppModel.self) private var model
    let document: EditorDocument
    /// Called when a click lands on the editor (a split's pane gets the focus with it).
    var onClick: (@MainActor () -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            EditorHeaderView(document: document)
            if let notice = document.notice {
                EditorNoticeView(document: document, notice: notice)
                    .padding(EdgeInsets(top: 10, leading: 24, bottom: 4, trailing: 24))
            }
            switch document.phase {
            case .ready:
                EditorHostView(display: model.editors.display, onClick: onClick)
                    .background(KovanColor.surfaceGround)
            case .loading:
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                EditorFailureView(document: document, error: error)
            }
        }
    }
}

/// The 64-point header of an editor tab: file icon, name, directory, language and cursor, save.
private struct EditorHeaderView: View {
    @Environment(AppModel.self) private var model
    let document: EditorDocument

    var body: some View {
        HStack(spacing: 14) {
            IconView(.code, size: 20)
                .foregroundStyle(KovanColor.purpose(.code))
                .frame(width: 38, height: 38)
                .background(KovanColor.surfaceTile, in: RoundedRectangle(cornerRadius: KovanRadius.md))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 10) {
                    Text(verbatim: document.title)
                        .kovanText(.title)
                        .foregroundStyle(KovanColor.inkStrong)
                        .lineLimit(1)
                    if document.isDirty {
                        Text(kv: "editor.unsaved")
                            .kovanText(.caption)
                            .foregroundStyle(KovanColor.honeyInk)
                    }
                }
                Text(verbatim: document.directoryLine)
                    .kovanText(.monoSmall)
                    .foregroundStyle(KovanColor.inkSecondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 0)

            if document.phase == .ready, document.supportsPreview {
                PreviewModePicker(document: document)
            }

            if document.phase == .ready {
                HStack(spacing: 12) {
                    if let language = document.language, !language.isEmpty {
                        Text(verbatim: language)
                    }
                    Text(verbatim: Strings.format("editor.cursor", document.cursor.line, document.cursor.column))
                        .monospacedDigit()
                }
                .kovanText(.caption)
                .foregroundStyle(KovanColor.inkMuted)

                Button {
                    model.editors.save(document.id)
                } label: {
                    HStack(spacing: KovanSpace.s2) {
                        Text(kv: "editor.save")
                        ButtonKbd(text: "⌘S")
                    }
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                .disabled(!document.isDirty || document.isSaving)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: KovanMetrics.paneHeaderHeight)
        .background(KovanColor.surfaceGround)
        .overlay(alignment: .bottom) { KovanColor.lineSubtle.frame(height: 1) }
    }
}

/// "Düzenle | Bölünmüş | Önizleme" for a Markdown file (⇧⌘V switches between the first and the last).
private struct PreviewModePicker: View {
    @Environment(AppModel.self) private var model
    let document: EditorDocument

    var body: some View {
        HStack(spacing: 2) {
            ForEach(EditorPreviewMode.allCases, id: \.self) { mode in
                let isSelected = document.previewMode == mode
                Button {
                    model.editors.setPreviewMode(document.id, mode)
                } label: {
                    Text(kv: "editor.preview.\(mode.rawValue)")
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
        .help(Strings.text("editor.preview.help"))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(kv: "editor.preview.label"))
    }
}

/// The line above the editor that says what happened on saving and what can be done about it.
private struct EditorNoticeView: View {
    @Environment(AppModel.self) private var model
    let document: EditorDocument
    let notice: EditorDocument.Notice

    var body: some View {
        HStack(spacing: 10) {
            StatusGlyph(shape: notice == .changedOnDisk ? .waiting : .failed, size: 12)
            Text(verbatim: message)
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkSecondary)
                .lineLimit(2)
            Spacer(minLength: 8)
            switch notice {
            case .changedOnDisk:
                button("editor.notice.overwrite", prominent: true) { model.editors.overwrite(document.id) }
                button("editor.notice.reload", prominent: false) { model.editors.reload(document.id) }
            case .saveFailed, .editorRestarted:
                button("editor.notice.dismiss", prominent: false) { model.editors.dismissNotice(document.id) }
            }
        }
        .padding(.horizontal, 12)
        .frame(minHeight: 40)
        .background(KovanColor.surfaceRaised, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .overlay { RoundedRectangle(cornerRadius: KovanRadius.md).strokeBorder(KovanColor.lineStrong) }
    }

    private var message: String {
        switch notice {
        case .changedOnDisk: Strings.text("editor.notice.changedOnDisk")
        case .saveFailed(let reason): Strings.format("editor.notice.saveFailed", reason)
        case .editorRestarted: Strings.text("editor.notice.restarted")
        }
    }

    private func button(_ key: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(kv: key)
        }
        .buttonStyle(KovanButtonStyle(kind: prominent ? .secondary : .ghost, size: .sm))
    }
}

/// Shown instead of the editor when the file cannot be opened.
private struct EditorFailureView: View {
    @Environment(AppModel.self) private var model
    let document: EditorDocument
    let error: TextFileError

    var body: some View {
        VStack(spacing: 14) {
            IconView(.docs, size: 28)
                .foregroundStyle(KovanColor.inkMuted)
            Text(kv: "editor.failed.title")
                .kovanText(.title)
                .foregroundStyle(KovanColor.inkStrong)
            Text(verbatim: EditorStore.describe(error))
                .font(KovanFont.interface(12.5))
                .foregroundStyle(KovanColor.inkMuted)
                .multilineTextAlignment(.center)
            HStack(spacing: KovanSpace.s2) {
                if error != .notFound {
                    Button {
                        model.editors.openWithDefaultApplication(document.id)
                    } label: {
                        Text(kv: "editor.failed.openDefault")
                    }
                    .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
                }
                Button {
                    model.editors.close(document.id)
                } label: {
                    Text(kv: "editor.failed.close")
                }
                .buttonStyle(KovanButtonStyle(kind: .ghost, size: .sm))
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
