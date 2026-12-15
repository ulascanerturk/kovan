import Testing

@testable import KovanCore

@Suite("Simulator keyboard and commands")
struct SimulatorKeyboardTests {
    @Test("letters, digits and space are the keys of a US keyboard; capitals hold shift")
    func lettersAndDigits() {
        #expect(SimulatorKeyboard.stroke(for: "a") == SimulatorKeyStroke(usage: 0x04))
        #expect(SimulatorKeyboard.stroke(for: "z") == SimulatorKeyStroke(usage: 0x1D))
        #expect(SimulatorKeyboard.stroke(for: "K") == SimulatorKeyStroke(usage: 0x0E, shift: true))
        #expect(SimulatorKeyboard.stroke(for: "1") == SimulatorKeyStroke(usage: 0x1E))
        #expect(SimulatorKeyboard.stroke(for: "9") == SimulatorKeyStroke(usage: 0x26))
        #expect(SimulatorKeyboard.stroke(for: "0") == SimulatorKeyStroke(usage: 0x27))
        #expect(SimulatorKeyboard.stroke(for: " ") == SimulatorKeyStroke(usage: 0x2C))
        #expect(SimulatorKeyboard.stroke(for: "\n") == SimulatorKeyStroke(usage: 0x28))
    }

    @Test("punctuation is typed with or without shift, as on the keyboard")
    func punctuation() {
        #expect(SimulatorKeyboard.stroke(for: "-") == SimulatorKeyStroke(usage: 0x2D))
        #expect(SimulatorKeyboard.stroke(for: "_") == SimulatorKeyStroke(usage: 0x2D, shift: true))
        #expect(SimulatorKeyboard.stroke(for: "/") == SimulatorKeyStroke(usage: 0x38))
        #expect(SimulatorKeyboard.stroke(for: "?") == SimulatorKeyStroke(usage: 0x38, shift: true))
        #expect(SimulatorKeyboard.stroke(for: "@") == SimulatorKeyStroke(usage: 0x1F, shift: true))
        #expect(SimulatorKeyboard.stroke(for: ".") == SimulatorKeyStroke(usage: 0x37))
    }

    @Test("every printable ASCII character has a key; anything else has none and is left out of a text")
    func coverage() {
        for code in UInt8(0x20)...UInt8(0x7E) {
            let character = Character(UnicodeScalar(code))
            #expect(SimulatorKeyboard.stroke(for: character) != nil, "no key for \(character)")
        }
        #expect(SimulatorKeyboard.stroke(for: "ş") == nil)
        #expect(SimulatorKeyboard.stroke(for: "é") == nil)
        #expect(SimulatorKeyboard.stroke(for: "🙂") == nil)
        #expect(
            SimulatorKeyboard.strokes(for: "aşB") == [
                SimulatorKeyStroke(usage: 0x04), SimulatorKeyStroke(usage: 0x05, shift: true),
            ])
    }

    @Test("the pane's named keys are keyboard keys, except home (a button) and recent apps (none)")
    func namedKeys() {
        #expect(SimulatorKeyboard.stroke(for: .enter) == SimulatorKeyStroke(usage: 0x28))
        #expect(SimulatorKeyboard.stroke(for: .delete) == SimulatorKeyStroke(usage: 0x2A))
        #expect(SimulatorKeyboard.stroke(for: .tab) == SimulatorKeyStroke(usage: 0x2B))
        #expect(SimulatorKeyboard.stroke(for: .back) == SimulatorKeyStroke(usage: 0x29))
        #expect(SimulatorKeyboard.stroke(for: .right) == SimulatorKeyStroke(usage: 0x4F))
        #expect(SimulatorKeyboard.stroke(for: .left) == SimulatorKeyStroke(usage: 0x50))
        #expect(SimulatorKeyboard.stroke(for: .down) == SimulatorKeyStroke(usage: 0x51))
        #expect(SimulatorKeyboard.stroke(for: .up) == SimulatorKeyStroke(usage: 0x52))
        #expect(SimulatorKeyboard.stroke(for: .home) == nil)
        #expect(SimulatorKeyboard.stroke(for: .recents) == nil)
    }

    @Test("a simulator for a device pane boots without the Simulator app and shows its boot status")
    func embeddedCommands() {
        let udid = "22222222-2222-4222-8222-222222222222"
        var simulator = LaunchableDevice(kind: .iosSimulator, identifier: udid, name: "iPhone 17")
        #expect(
            simulator.commands(embedded: true) == [
                ["xcrun", "simctl", "boot", udid], ["xcrun", "simctl", "bootstatus", udid],
            ])
        #expect(
            simulator.commands(embedded: false) == [["xcrun", "simctl", "boot", udid], ["open", "-a", "Simulator"]])
        #expect(simulator.commands == simulator.commands(embedded: false))
        #expect(simulator.shutdownCommand == nil)

        simulator.isBooted = true
        #expect(simulator.commands(embedded: true) == [["xcrun", "simctl", "bootstatus", udid]])
        #expect(simulator.commands(embedded: false) == [["open", "-a", "Simulator"]])
        #expect(simulator.shutdownCommand == ["xcrun", "simctl", "shutdown", udid])
    }

    @Test("an emulator starts the same way either way and is never shut down by a command")
    func emulatorCommands() {
        let emulator = LaunchableDevice(
            kind: .androidEmulator, identifier: "Pixel_8", name: "Pixel_8", isBooted: true, launcher: "/sdk/emulator")
        #expect(emulator.commands(embedded: true) == [["/sdk/emulator", "-avd", "Pixel_8", "-no-window"]])
        #expect(emulator.commands(embedded: true) == emulator.commands(embedded: false))
        #expect(emulator.shutdownCommand == nil)
    }

    @Test("two surface references are equal when they are the same surface")
    func surfaceReference() {
        final class Surface {}
        let first = Surface()
        let second = Surface()
        #expect(
            DeviceSurfaceReference(object: first, width: 1, height: 2)
                == DeviceSurfaceReference(object: first, width: 3, height: 4))
        #expect(
            DeviceSurfaceReference(object: first, width: 1, height: 2)
                != DeviceSurfaceReference(object: second, width: 1, height: 2))
        #expect(DeviceScreenEvent.surfaceChanged != DeviceScreenEvent.ended)
    }
}
