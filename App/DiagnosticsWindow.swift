import AppKit
import KovanUI
import UniformTypeIdentifiers

/// The diagnostic bundle in the app (design §23.1): gives the model what it reads below the UI and owns
/// the window that shows a bundle, made when it is first asked for.
@MainActor
final class DiagnosticsComposition {
    private let model: AppModel
    private var window: DiagnosticsWindowController?
    /// The window's texts are in the language it was made in; after a change it is made anew.
    private var isOutdated = false

    init(model: AppModel, profiles: ProfileServices, agents: AgentServices?, timing: SpawnTiming) {
        self.model = model
        model.diagnostics.services = DiagnosticsServices(
            profiles: profiles, bridgeCounters: { agents?.bridgeDiagnostics }, spawnTimes: { timing.recent })
        model.diagnostics.onOpen = { [weak self] in self?.present() }
    }

    /// Shows the window with a fresh bundle (Help menu, palette).
    func present() {
        if isOutdated {
            window?.close()
            window = nil
            isOutdated = false
        }
        let window = window ?? DiagnosticsWindowController(model: model)
        self.window = window
        window.present()
    }

    /// The next request shows a window in the new language.
    func languageChanged() {
        isOutdated = window != nil
    }
}

/// The window that shows a diagnostic bundle (design §23.1): the whole text, to be read before it is
/// shared, and the two ways to take it away — the clipboard and a file. Kovan sends it nowhere.
@MainActor
final class DiagnosticsWindowController: NSWindowController {
    private let model: AppModel
    private let textView = NSTextView()
    private let copyButton = NSButton()
    private let saveButton = NSButton()
    /// The bundle's text; empty while it is being gathered.
    private var text = ""
    private var gathering: Task<Void, Never>?

    init(model: AppModel) {
        self.model = model
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 780, height: 620),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: true)
        window.title = KovanStrings.text("diagnostics.window.title")
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 520, height: 360)
        super.init(window: window)
        window.contentView = makeContent()
        window.center()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not used")
    }

    /// Shows the window and gathers a fresh bundle.
    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        refresh()
    }

    private func refresh() {
        gathering?.cancel()
        text = ""
        textView.string = KovanStrings.text("diagnostics.preparing")
        copyButton.isEnabled = false
        saveButton.isEnabled = false
        copyButton.title = KovanStrings.text("diagnostics.copy")
        gathering = Task { [weak self, model] in
            let gathered = await model.diagnosticText()
            guard !Task.isCancelled, let self else { return }
            self.text = gathered
            self.textView.string = gathered
            self.copyButton.isEnabled = true
            self.saveButton.isEnabled = true
        }
    }

    // MARK: Content

    private func makeContent() -> NSView {
        textView.isEditable = false
        textView.isSelectable = true
        textView.font = .monospacedSystemFont(ofSize: 11.5, weight: .regular)
        textView.textContainerInset = NSSize(width: 10, height: 10)
        textView.autoresizingMask = [.width]
        textView.isVerticallyResizable = true
        textView.setAccessibilityLabel(KovanStrings.text("diagnostics.window.title"))
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.borderType = .noBorder
        scroll.documentView = textView

        let hint = NSTextField(wrappingLabelWithString: KovanStrings.text("diagnostics.hint"))
        hint.font = .systemFont(ofSize: 11.5)
        hint.textColor = .secondaryLabelColor
        hint.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        configure(copyButton, "diagnostics.copy", #selector(copyText))
        configure(saveButton, "diagnostics.save", #selector(saveText))
        let closeButton = NSButton()
        configure(closeButton, "diagnostics.close", #selector(closeWindow))
        closeButton.keyEquivalent = "\u{1b}"
        saveButton.keyEquivalent = "\r"

        let bar = NSStackView(views: [hint, copyButton, saveButton, closeButton])
        bar.orientation = .horizontal
        bar.alignment = .centerY
        bar.spacing = 10
        bar.edgeInsets = NSEdgeInsets(top: 10, left: 14, bottom: 12, right: 14)

        let separator = NSBox()
        separator.boxType = .separator
        let content = NSStackView(views: [scroll, separator, bar])
        content.orientation = .vertical
        content.spacing = 0
        content.alignment = .leading
        for view in [scroll, separator, bar] {
            view.translatesAutoresizingMaskIntoConstraints = false
            view.widthAnchor.constraint(equalTo: content.widthAnchor).isActive = true
        }
        return content
    }

    private func configure(_ button: NSButton, _ key: String, _ action: Selector) {
        button.title = KovanStrings.text(key)
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        button.setContentHuggingPriority(.required, for: .horizontal)
    }

    // MARK: Actions

    @objc private func copyText() {
        guard !text.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copyButton.title = KovanStrings.text("diagnostics.copied")
    }

    @objc private func saveText() {
        guard !text.isEmpty, let window else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = Self.fileName(at: Date())
        if let markdown = UTType(filenameExtension: "md") { panel.allowedContentTypes = [markdown] }
        let content = text
        panel.beginSheetModal(for: window) { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try Data(content.utf8).write(to: url, options: .atomic)
            } catch {
                NSAlert(error: error).beginSheetModal(for: window)
            }
        }
    }

    @objc private func closeWindow() {
        gathering?.cancel()
        close()
    }

    /// `kovan-diagnostics-20261215-1430.md`.
    static func fileName(at date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmm"
        return "kovan-diagnostics-\(formatter.string(from: date)).md"
    }
}
