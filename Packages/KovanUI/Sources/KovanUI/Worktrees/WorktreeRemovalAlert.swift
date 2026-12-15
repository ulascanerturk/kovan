import AppKit
import KovanCore

/// The question before a worktree is removed (design §15.13): what goes, which tabs close, what Git will
/// say about it and — when the project has a cleanup script — its text and whether it runs.
@MainActor
public enum WorktreeRemovalAlert {
    /// Asks on the window, or in a dialog of its own without one.
    /// - Returns: the answer, or nil when the user cancelled.
    public static func ask(_ prompt: WorktreeRemovalPrompt, in window: NSWindow?) async -> WorktreeRemovalAnswer? {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = Strings.format("worktree.remove.title", prompt.directory.lastPathComponent)
        alert.informativeText = message(for: prompt)
        alert.addButton(withTitle: Strings.text("worktree.remove.action"))
        alert.addButton(withTitle: Strings.text("sidebar.confirm.cancel"))
        var checkbox: NSButton?
        if let script = prompt.cleanupScript {
            let (view, box) = accessory(script: script, isApproved: prompt.isCleanupApproved)
            alert.accessoryView = view
            checkbox = box
        }
        let response: NSApplication.ModalResponse
        if let window {
            response = await alert.beginSheetModal(for: window)
        } else {
            response = alert.runModal()
        }
        guard response == .alertFirstButtonReturn else { return nil }
        return WorktreeRemovalAnswer(runsCleanup: checkbox?.state == .on)
    }

    /// What the dialog says under its title.
    static func message(for prompt: WorktreeRemovalPrompt) -> String {
        var lines = [prompt.directory.abbreviatedPath]
        if let branch = prompt.branch { lines.append(Strings.format("worktree.remove.branchStays", branch)) }
        if !prompt.tabs.isEmpty {
            lines.append(Strings.format("worktree.remove.tabs", prompt.tabs.joined(separator: ", ")))
        }
        if !prompt.isClean { lines.append(Strings.text("worktree.remove.notClean")) }
        if !prompt.isMerged { lines.append(Strings.text("worktree.remove.notMerged")) }
        lines.append(Strings.text("worktree.remove.where"))
        return lines.joined(separator: "\n\n")
    }

    /// The cleanup script and the box that says whether it runs: ticked only for a text approved before.
    private static func accessory(script: String, isApproved: Bool) -> (NSView, NSButton) {
        let box = NSButton(
            checkboxWithTitle: Strings.format("worktree.remove.runCleanup", WorktreeScript.cleanup.path), target: nil,
            action: nil)
        box.state = isApproved ? .on : .off
        let text = NSTextView()
        text.isEditable = false
        text.string = script
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.textContainerInset = NSSize(width: 4, height: 4)
        text.autoresizingMask = [.width]
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 420, height: 110))
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        text.frame = NSRect(origin: .zero, size: scroll.contentSize)
        scroll.documentView = text
        let stack = NSStackView(views: [box, scroll])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 8
        stack.frame = NSRect(x: 0, y: 0, width: 420, height: 110 + 8 + box.fittingSize.height)
        scroll.widthAnchor.constraint(equalToConstant: 420).isActive = true
        scroll.heightAnchor.constraint(equalToConstant: 110).isActive = true
        return (stack, box)
    }
}
