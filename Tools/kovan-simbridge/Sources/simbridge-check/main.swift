import CoreImage
import Foundation
import IOSurface
import KovanCore
import KovanTerminal

// Drives Kovan's side of the simulator bridge against a booted simulator and says what it saw
// (ADR-0034). Run by `scripts/verify-simbridge.sh` from inside a bundle that holds the helper.
//
// usage: simbridge-check <simulator udid> <directory for the pictures>

/// What the check gathered from the screen's events.
actor Observation {
    var surface: DeviceSurfaceReference?
    var changes = 0
    var notices: [DeviceScreenNotice] = []
    var ended = false

    func note(_ event: DeviceScreenEvent) {
        switch event {
        case .surface(let reference): surface = reference
        case .surfaceChanged: changes += 1
        case .notice(let notice): notices.append(notice)
        case .ended: ended = true
        case .size, .parameters, .frame, .interrupted: break
        }
    }

    func resetChanges() { changes = 0 }
}

/// A fingerprint of what the surface shows now, and the picture written beside it.
func capture(_ reference: DeviceSurfaceReference, to path: String) -> Int {
    guard let surface = reference.object as? IOSurface else { return 0 }
    surface.lock(options: .readOnly, seed: nil)
    var hash = 5381
    let bytes = surface.baseAddress.assumingMemoryBound(to: UInt8.self)
    for offset in stride(from: 0, to: surface.allocationSize, by: 997) { hash = (hash &* 33) ^ Int(bytes[offset]) }
    surface.unlock(options: .readOnly, seed: nil)
    let image = CIImage(ioSurface: unsafeBitCast(surface, to: IOSurfaceRef.self))
    if let space = CGColorSpace(name: CGColorSpace.sRGB),
        let data = CIContext().pngRepresentation(of: image, format: .BGRA8, colorSpace: space)
    {
        try? data.write(to: URL(fileURLWithPath: path))
    }
    return hash
}

func drag(_ bridge: SimulatorDeviceBridge, _ udid: String, from: (Int, Int), to: (Int, Int)) async {
    await bridge.send(.touch(.down, x: from.0, y: from.1), to: udid)
    for step in 1...16 {
        try? await Task.sleep(for: .milliseconds(25))
        let x = from.0 + (to.0 - from.0) * step / 16
        let y = from.1 + (to.1 - from.1) * step / 16
        await bridge.send(.touch(.move, x: x, y: y), to: udid)
    }
    await bridge.send(.touch(.up, x: to.0, y: to.1), to: udid)
}

setvbuf(stdout, nil, _IONBF, 0)
guard CommandLine.arguments.count == 3 else {
    print("usage: simbridge-check <simulator udid> <directory for the pictures>")
    exit(2)
}
let udid = CommandLine.arguments[1]
let directory = CommandLine.arguments[2]
let bridge = SimulatorDeviceBridge()
var failures: [String] = []
@MainActor func check(_ passed: Bool, _ what: String) {
    print("\(passed ? "ok  " : "FAIL") \(what)")
    if !passed { failures.append(what) }
}

check(bridge.isAvailable, "the helper is in this bundle")
check(await bridge.serial(ofVirtualDevice: udid) == udid, "the simulator is booted")

let observation = Observation()
let reading = Task {
    for await event in bridge.screen(of: udid) { await observation.note(event) }
}
for _ in 0..<100 {
    let arrived = await observation.surface != nil
    let ended = await observation.ended
    if arrived || ended { break }
    try? await Task.sleep(for: .milliseconds(50))
}
let notices = await observation.notices
if !notices.isEmpty { print("note \(notices)") }
guard let surface = await observation.surface else {
    check(false, "the screen surface arrived")
    exit(1)
}
check(true, "the screen surface arrived: \(surface.width)x\(surface.height)")
// A simulator that has just booted ignores input for a moment.
try? await Task.sleep(for: .seconds(2))

let width = surface.width
let height = surface.height
let before = capture(surface, to: directory + "/1-before.png")
await observation.resetChanges()
await drag(bridge, udid, from: (width * 85 / 100, height * 60 / 100), to: (width * 20 / 100, height * 60 / 100))
try? await Task.sleep(for: .seconds(1))
let swiped = capture(surface, to: directory + "/2-after-drag.png")
let changes = await observation.changes
check(changes >= 10, "a drag made the screen change (\(changes) frame notices)")
check(swiped != before, "the picture after the drag differs from the one before")

await bridge.send(.key(.home), to: udid)
try? await Task.sleep(for: .seconds(1))
await bridge.send(
    .swipe(fromX: width / 2, fromY: height * 40 / 100, toX: width / 2, toY: height * 60 / 100, milliseconds: 250),
    to: udid)
try? await Task.sleep(for: .seconds(1))
let searching = capture(surface, to: directory + "/3-search.png")
await bridge.send(.text("Kovan 1"), to: udid)
try? await Task.sleep(for: .seconds(1))
let typed = capture(surface, to: directory + "/4-typed.png")
check(typed != searching, "typing changed the picture (look at 4-typed.png: the search field should say \"Kovan 1\")")
await bridge.send(.key(.home), to: udid)
try? await Task.sleep(for: .milliseconds(800))
await bridge.send(.key(.home), to: udid)
try? await Task.sleep(for: .milliseconds(800))

reading.cancel()
let ended = await observation.ended
check(!ended, "the helper stayed up")
print(failures.isEmpty ? "RESULT: PASS" : "RESULT: FAIL (\(failures.count))")
exit(failures.isEmpty ? 0 : 1)
