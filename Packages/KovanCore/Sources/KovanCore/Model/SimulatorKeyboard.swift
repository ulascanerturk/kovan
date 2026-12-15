/// One key of a hardware keyboard as an iOS simulator takes it (ADR-0034): its HID usage, and whether
/// shift is held.
public struct SimulatorKeyStroke: Sendable, Equatable {
    /// The key's usage on the HID keyboard page.
    public var usage: Int
    /// Whether shift is held while the key is pressed.
    public var shift: Bool

    /// Creates a key stroke.
    public init(usage: Int, shift: Bool = false) {
        self.usage = usage
        self.shift = shift
    }
}

/// Turns what the user typed in a device pane into the keys of a US hardware keyboard (design §15.16).
/// Characters that keyboard cannot type (anything outside printable ASCII) have no key.
public enum SimulatorKeyboard {
    private static let unshifted: [Character: Int] = [
        "\n": 0x28, "\r": 0x28, "\t": 0x2B, " ": 0x2C, "-": 0x2D, "=": 0x2E, "[": 0x2F, "]": 0x30, "\\": 0x31,
        ";": 0x33, "'": 0x34, "`": 0x35, ",": 0x36, ".": 0x37, "/": 0x38,
    ]
    private static let shifted: [Character: Int] = [
        "!": 0x1E, "@": 0x1F, "#": 0x20, "$": 0x21, "%": 0x22, "^": 0x23, "&": 0x24, "*": 0x25, "(": 0x26,
        ")": 0x27, "_": 0x2D, "+": 0x2E, "{": 0x2F, "}": 0x30, "|": 0x31, ":": 0x33, "\"": 0x34, "~": 0x35,
        "<": 0x36, ">": 0x37, "?": 0x38,
    ]

    /// The key that types a character; nil when the keyboard has none for it.
    public static func stroke(for character: Character) -> SimulatorKeyStroke? {
        guard let ascii = character.asciiValue else { return nil }
        switch ascii {
        case UInt8(ascii: "a")...UInt8(ascii: "z"):
            return SimulatorKeyStroke(usage: 0x04 + Int(ascii - UInt8(ascii: "a")))
        case UInt8(ascii: "A")...UInt8(ascii: "Z"):
            return SimulatorKeyStroke(usage: 0x04 + Int(ascii - UInt8(ascii: "A")), shift: true)
        case UInt8(ascii: "1")...UInt8(ascii: "9"):
            return SimulatorKeyStroke(usage: 0x1E + Int(ascii - UInt8(ascii: "1")))
        case UInt8(ascii: "0"):
            return SimulatorKeyStroke(usage: 0x27)
        default:
            if let usage = unshifted[character] { return SimulatorKeyStroke(usage: usage) }
            if let usage = shifted[character] { return SimulatorKeyStroke(usage: usage, shift: true) }
            return nil
        }
    }

    /// The keys that type a text, in order; characters without a key are left out.
    public static func strokes(for text: String) -> [SimulatorKeyStroke] {
        text.compactMap(stroke(for:))
    }

    /// The key a pane's named key is on a simulator: "back" is what the pane makes of esc, so it is the
    /// escape key. Nil for home, which is a button there, and for recent apps, which an iPhone has no
    /// key for.
    public static func stroke(for key: DeviceKey) -> SimulatorKeyStroke? {
        switch key {
        case .enter: SimulatorKeyStroke(usage: 0x28)
        case .delete: SimulatorKeyStroke(usage: 0x2A)
        case .tab: SimulatorKeyStroke(usage: 0x2B)
        case .right: SimulatorKeyStroke(usage: 0x4F)
        case .left: SimulatorKeyStroke(usage: 0x50)
        case .down: SimulatorKeyStroke(usage: 0x51)
        case .up: SimulatorKeyStroke(usage: 0x52)
        case .back: SimulatorKeyStroke(usage: 0x29)
        case .home, .recents: nil
        }
    }
}
