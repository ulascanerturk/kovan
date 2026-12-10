import AppKit

/// Which command-key shortcuts the editor keeps and which go to the app's menu first (ADR-0021).
///
/// The editor keeps its editing keys (undo, clipboard, find, save, comment, multi-cursor). Everything
/// else — the palette (⌘K), tabs (⌘T, ⌘W, ⌘1…9, ⌘[ ⌘]), inspector, sidebar — reaches the menu before the
/// page, so Kovan's shortcuts work the same in an editor tab as in a terminal.
enum EditorKeyPolicy {
    /// Keys the editor handles with ⌘ alone.
    private static let command: Set<String> = ["z", "x", "c", "v", "a", "f", "g", "e", "d", "s", "/", "l"]
    /// Keys the editor handles with ⇧⌘.
    private static let shiftCommand: Set<String> = ["z", "g", "l"]
    /// Keys the editor handles with ⌥⌘.
    private static let optionCommand: Set<String> = ["f", "[", "]"]
    /// Arrow and delete keys, which move or delete by line or word with ⌘.
    private static let movement = Set(
        [NSUpArrowFunctionKey, NSDownArrowFunctionKey, NSLeftArrowFunctionKey, NSRightArrowFunctionKey].map { Int($0) })

    /// Whether the editor page should get a key equivalent before the menu.
    /// - Parameters:
    ///   - key: the key's characters ignoring modifiers, lowercased.
    ///   - modifiers: the device-independent modifier flags.
    static func editorOwns(key: String, modifiers: NSEvent.ModifierFlags) -> Bool {
        let flags = modifiers.intersection([.command, .shift, .option, .control])
        guard flags.contains(.command), !flags.contains(.control) else { return false }
        if let scalar = key.unicodeScalars.first, key.unicodeScalars.count == 1 {
            let value = Int(scalar.value)
            if movement.contains(value) {
                // ⌘ and ⇧⌘ arrows move and select; ⌥⌘ arrows belong to group navigation.
                return !flags.contains(.option)
            }
            if value == 0x7F || value == NSDeleteFunctionKey {
                return flags == .command
            }
        }
        switch flags {
        case .command: return command.contains(key)
        case [.command, .shift]: return shiftCommand.contains(key)
        case [.command, .option]: return optionCommand.contains(key)
        default: return false
        }
    }

    /// Whether the editor page should get an event before the menu.
    static func editorOwns(_ event: NSEvent) -> Bool {
        editorOwns(
            key: (event.charactersIgnoringModifiers ?? "").lowercased(),
            modifiers: event.modifierFlags.intersection(.deviceIndependentFlagsMask))
    }
}
