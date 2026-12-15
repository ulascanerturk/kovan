import Foundation
import Testing

@testable import SimBridgeCore

@Suite("Xcode installation")
struct XcodeInstallationTests {
    @Test("only an Xcode's developer directory is taken")
    func developerDirectory() {
        #expect(XcodeInstallation(developerDirectory: "/Applications/Xcode.app/Contents/Developer") != nil)
        #expect(XcodeInstallation(developerDirectory: "/Volumes/Disk/Xcode beta.app/Contents/Developer") != nil)
        #expect(XcodeInstallation(developerDirectory: "/Library/Developer/CommandLineTools") == nil)
        #expect(XcodeInstallation(developerDirectory: "Xcode.app/Contents/Developer") == nil)
        #expect(XcodeInstallation(developerDirectory: "/tmp/../Applications/Xcode.app/Contents/Developer") == nil)
        #expect(XcodeInstallation(developerDirectory: "/tmp/./x.app/Contents/Developer") == nil)
        #expect(XcodeInstallation(developerDirectory: "") == nil)
    }

    @Test("the framework and the version file are inside that Xcode")
    func paths() throws {
        let xcode = try #require(XcodeInstallation(developerDirectory: "/Applications/Xcode.app/Contents/Developer"))
        #expect(xcode.contentsDirectory == "/Applications/Xcode.app/Contents")
        #expect(
            xcode.simulatorKitPath
                == "/Applications/Xcode.app/Contents/SharedFrameworks/SimulatorKit.framework/SimulatorKit")
        #expect(xcode.versionFile == "/Applications/Xcode.app/Contents/version.plist")
    }

    @Test("the version is read from version.plist; an unreadable file gives none")
    func version() throws {
        let xcode = try #require(XcodeInstallation(developerDirectory: "/Applications/Xcode.app/Contents/Developer"))
        let plist = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "27.3", "ProductBuildVersion": "27C47"], format: .xml,
            options: 0)
        #expect(xcode.version { $0 == xcode.versionFile ? plist : nil } == "27.3")
        #expect(xcode.version { _ in nil } == "")
        #expect(xcode.version { _ in Data("not a plist".utf8) } == "")
    }

    @Test("a patch release of a verified version counts as verified; anything else does not")
    func verified() {
        #expect(XcodeInstallation.isVerified("27.3"))
        #expect(XcodeInstallation.isVerified("27.3.1"))
        #expect(!XcodeInstallation.isVerified("27.4"))
        #expect(!XcodeInstallation.isVerified("28.0"))
        #expect(!XcodeInstallation.isVerified(""))
    }
}

@Suite("Swipe plan")
struct SwipePlanTests {
    @Test("a swipe is down, evenly spaced moves, up — never faster than the simulator takes")
    func steps() {
        let steps = SwipePlan.steps(fromX: 0.5, fromY: 0.8, toX: 0.5, toY: 0.2, milliseconds: 100)
        #expect(steps.first == SwipeStep(phase: .down, x: 0.5, y: 0.8, delayMilliseconds: 0))
        #expect(steps.last == SwipeStep(phase: .up, x: 0.5, y: 0.2, delayMilliseconds: SwipePlan.interval))
        let moves = steps.filter { $0.phase == .move }
        #expect(moves.count == 100 / SwipePlan.interval)
        #expect(moves.allSatisfy { $0.delayMilliseconds >= 17 })
        #expect(moves.last.map { abs($0.y - 0.2) < 1e-9 } == true)
        #expect(zip(moves, moves.dropFirst()).allSatisfy { $0.y > $1.y })
    }

    @Test("positions are kept on the screen and durations within bounds")
    func bounds() {
        let steps = SwipePlan.steps(fromX: -1, fromY: 2, toX: .nan, toY: .infinity, milliseconds: 1_000_000)
        #expect(steps.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        #expect(steps.filter { $0.phase == .move }.count == SwipePlan.longest / SwipePlan.interval)
        let short = SwipePlan.steps(fromX: 0, fromY: 0, toX: 1, toY: 1, milliseconds: 0)
        #expect(short.map(\.phase) == [.down, .move, .up])
    }
}
