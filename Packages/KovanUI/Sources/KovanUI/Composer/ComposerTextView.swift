import AppKit
import SwiftUI

/// The multi-line input of the composer: `⏎` sends, `⇧⏎` inserts a newline, and the view grows with
/// its text up to ``KovanMetrics/composerMaxLines`` lines, then scrolls.
///
/// AppKit, not SwiftUI's `TextField`, because the send key has to be decided in `insertNewline(_:)`,
/// after the input method has had its turn: a return that commits a composition (Turkish dead keys,
/// Japanese, Chinese) must not send.
struct ComposerTextView: NSViewRepresentable {
    @Binding var text: String
    let isEnabled: Bool
    let onSend: () -> Void
    let onEscape: () -> Void

    func makeNSView(context: Context) -> ComposerScrollView {
        let scrollView = ComposerScrollView()
        scrollView.textView.delegate = context.coordinator
        scrollView.textView.onSend = { context.coordinator.parent.onSend() }
        scrollView.textView.onEscape = { context.coordinator.parent.onEscape() }
        return scrollView
    }

    func updateNSView(_ scrollView: ComposerScrollView, context: Context) {
        context.coordinator.parent = self
        let textView = scrollView.textView
        if textView.string != text {
            textView.string = text
            textView.undoManager?.removeAllActions()
        }
        textView.isEditable = isEnabled
        textView.isSelectable = isEnabled
        scrollView.invalidateIntrinsicContentSize()
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ComposerScrollView, context: Context) -> CGSize? {
        let width = proposal.width ?? 400
        return CGSize(width: width, height: nsView.fittingHeight(forWidth: width))
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerTextView

        init(_ parent: ComposerTextView) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            parent.text = textView.string
        }
    }
}

/// A scroll view around the composer's text view; it reports the height its text needs.
final class ComposerScrollView: NSScrollView {
    let textView = ComposerNSTextView(usingTextLayoutManager: false)

    private static let fontSize: CGFloat = 13
    private var lineHeight: CGFloat {
        textView.layoutManager?.defaultLineHeight(
            for: textView.font ?? .monospacedSystemFont(ofSize: 13, weight: .regular))
            ?? 17
    }
    /// Space above and below the text so that one line is as tall as the send button.
    private var verticalInset: CGFloat {
        max(0, (KovanMetrics.composerSendSize - lineHeight) / 2)
    }

    init() {
        super.init(frame: .zero)
        drawsBackground = false
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        borderType = .noBorder

        let font = NSFont(name: KovanFont.terminalFontName, size: Self.fontSize)
        textView.font = font ?? .monospacedSystemFont(ofSize: Self.fontSize, weight: .regular)
        textView.textColor = NSColor(KovanColor.ink)
        textView.insertionPointColor = NSColor(KovanColor.honey)
        textView.drawsBackground = false
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        // What goes in is a command or a prompt: no spelling, capitalization or link rewriting.
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticTextCompletionEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.enabledTextCheckingTypes = 0
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        // The container width is set from the view's own width (see `layout()` and `fittingHeight`).
        textView.textContainer?.widthTracksTextView = false
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainer?.lineFragmentPadding = 0
        textView.setAccessibilityLabel(Strings.text("composer.input.label"))
        documentView = textView
        textView.textContainerInset = NSSize(width: 0, height: verticalInset)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("ComposerScrollView is created in code")
    }

    override func layout() {
        super.layout()
        textView.textContainer?.containerSize = NSSize(
            width: max(contentSize.width, 1), height: .greatestFiniteMagnitude)
    }

    /// The height of the text at a width: one line is as tall as the send button, and the height stops
    /// growing at the largest line count.
    func fittingHeight(forWidth width: CGFloat) -> CGFloat {
        guard let container = textView.textContainer, let layout = textView.layoutManager else {
            return KovanMetrics.composerSendSize
        }
        container.containerSize = NSSize(width: max(width, 1), height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let lines = max(layout.usedRect(for: container).height, lineHeight)
        let capped = min(lines, lineHeight * CGFloat(KovanMetrics.composerMaxLines))
        return max(KovanMetrics.composerSendSize, capped + 2 * verticalInset)
    }
}

/// The text view of the composer: return sends unless shift is held, esc gives the focus back.
final class ComposerNSTextView: NSTextView {
    var onSend: (() -> Void)?
    var onEscape: (() -> Void)?

    override func insertNewline(_ sender: Any?) {
        if NSApp.currentEvent?.modifierFlags.contains(.shift) == true {
            super.insertNewline(sender)
        } else {
            onSend?()
        }
    }

    override func cancelOperation(_ sender: Any?) {
        onEscape?()
    }
}
