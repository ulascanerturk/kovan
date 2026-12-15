import Foundation
import Testing

@testable import KovanCore

@Suite("Device screen")
struct DeviceScreenTests {
    // MARK: H.264 stream

    /// A small stream: SPS, PPS, a keyframe and a later picture, with both kinds of start code.
    private static let sps: [UInt8] = [0x67, 0x42, 0x00, 0x1F, 0xAA]
    private static let pps: [UInt8] = [0x68, 0xCE, 0x3C, 0x80]
    private static let key: [UInt8] = [0x65, 0x88, 0x84, 0x00, 0x33, 0xFF]
    private static let delta: [UInt8] = [0x41, 0x9A, 0x01, 0x02]
    private static let stream: [UInt8] =
        [0, 0, 0, 1] + sps + [0, 0, 0, 1] + pps + [0, 0, 1] + key + [0, 0, 0, 1] + delta

    @Test("units are split at both kinds of start code and handed out once the next one begins")
    func parsesWhole() {
        var parser = H264AnnexBParser()
        let units = parser.append(Data(Self.stream))
        #expect(units == [Data(Self.sps), Data(Self.pps), Data(Self.key)], "the last one is not complete yet")
        #expect(parser.finish() == [Data(Self.delta)])
        #expect(parser.finish().isEmpty)
    }

    @Test("the same units come out however the bytes are cut into pieces", arguments: [1, 2, 3, 5, 7, 64])
    func parsesInPieces(size: Int) {
        var parser = H264AnnexBParser()
        var units: [Data] = []
        var offset = 0
        while offset < Self.stream.count {
            let end = min(offset + size, Self.stream.count)
            units += parser.append(Data(Self.stream[offset..<end]))
            offset = end
        }
        units += parser.finish()
        #expect(units == [Data(Self.sps), Data(Self.pps), Data(Self.key), Data(Self.delta)])
    }

    @Test("bytes before the first start code are not a unit; bytes that never become H.264 are dropped")
    func noise() {
        var parser = H264AnnexBParser()
        #expect(parser.append(Data([0xDE, 0xAD, 0xBE, 0xEF, 0, 0])).isEmpty)
        #expect(parser.append(Data([1] + Self.sps + [0, 0, 1])) == [Data(Self.sps)])
        var other = H264AnnexBParser()
        #expect(other.append(Data(repeating: 0x55, count: 100_000)).isEmpty)
        #expect(other.finish().isEmpty)
    }

    @Test("when the stream goes quiet the unit being read is handed out, and the next one is still found")
    func flushesPending() {
        var parser = H264AnnexBParser()
        #expect(!parser.hasPending && parser.flushPending() == nil)
        #expect(parser.append(Data([0, 0, 0, 1] + Self.sps + [0, 0, 0, 1] + Self.key)) == [Data(Self.sps)])
        #expect(parser.hasPending)
        #expect(parser.flushPending() == Data(Self.key), "the last picture does not wait for the next one")
        #expect(!parser.hasPending && parser.flushPending() == nil)
        // The next unit, with its start code arriving in pieces — one of them before the flush.
        #expect(parser.append(Data([0, 0])).isEmpty)
        #expect(!parser.hasPending && parser.flushPending() == nil)
        #expect(parser.append(Data([0, 1] + Self.delta)).isEmpty)
        #expect(parser.hasPending)
        #expect(parser.flushPending() == Data(Self.delta))
        // Bytes of a unit that was taken as complete too early are dropped, not glued to the next one.
        #expect(parser.append(Data([0xAA, 0xBB, 0, 0, 1] + Self.pps + [0, 0, 1])) == [Data(Self.pps)])
    }

    @Test("a start code alone is not a unit yet")
    func nothingPending() {
        var parser = H264AnnexBParser()
        #expect(parser.append(Data([0, 0, 0, 1])).isEmpty)
        #expect(!parser.hasPending)
        #expect(parser.append(Data([0, 0])).isEmpty)
        #expect(!parser.hasPending, "zeros may be the start of the next code")
    }

    @Test("a unit says what it is by the type in its first byte")
    func kinds() {
        #expect(H264AnnexBParser.kind(of: Data(Self.sps)) == .sequenceParameters)
        #expect(H264AnnexBParser.kind(of: Data(Self.pps)) == .pictureParameters)
        #expect(H264AnnexBParser.kind(of: Data(Self.key)) == .slice(isKeyframe: true))
        #expect(H264AnnexBParser.kind(of: Data(Self.delta)) == .slice(isKeyframe: false))
        #expect(H264AnnexBParser.kind(of: Data([0x06, 0x05])) == .other)
        #expect(H264AnnexBParser.kind(of: Data()) == .other)
    }

    // MARK: Input

    @Test("touches, drags and keys become Android's input commands")
    func inputCommands() {
        #expect(DeviceInput.tap(x: 540, y: 1200).shellCommand == "input tap 540 1200")
        #expect(DeviceInput.touch(.down, x: 540, y: 1200).shellCommand == "input motionevent DOWN 540 1200")
        #expect(DeviceInput.touch(.move, x: 541, y: 1100).shellCommand == "input motionevent MOVE 541 1100")
        #expect(DeviceInput.touch(.up, x: -1, y: 900).shellCommand == "input motionevent UP 0 900")
        #expect(DeviceInput.touch(.cancel, x: 1, y: 2).shellCommand == "input motionevent CANCEL 1 2")
        #expect(DeviceInput.tap(x: -3, y: 4).shellCommand == "input tap 0 4")
        #expect(
            DeviceInput.swipe(fromX: 1, fromY: 2, toX: 3, toY: 4, milliseconds: 300).shellCommand
                == "input swipe 1 2 3 4 300")
        #expect(
            DeviceInput.swipe(fromX: 1, fromY: 2, toX: 3, toY: 4, milliseconds: 1).shellCommand
                == "input swipe 1 2 3 4 50", "never shorter than a swipe can be")
        #expect(
            DeviceInput.swipe(fromX: 1, fromY: 2, toX: 3, toY: 4, milliseconds: 99_999).shellCommand
                == "input swipe 1 2 3 4 2000")
        #expect(DeviceInput.key(.back).shellCommand == "input keyevent 4")
        #expect(DeviceInput.key(.home).shellCommand == "input keyevent 3")
        #expect(DeviceInput.key(.recents).shellCommand == "input keyevent 187")
        #expect(DeviceInput.key(.enter).shellCommand == "input keyevent 66")
    }

    @Test("typed text is quoted for the device's shell, so nothing typed can run there")
    func textCommands() {
        #expect(DeviceInput.text("abc").shellCommand == "input text 'abc'")
        #expect(DeviceInput.text("two words").shellCommand == "input text 'two%swords'")
        #expect(DeviceInput.text("it's").shellCommand == #"input text 'it'\''s'"#)
        #expect(DeviceInput.text("$(reboot); `id` && x").shellCommand == "input text '$(reboot);%s`id`%s&&%sx'")
        // Only printable ASCII reaches the device.
        #expect(DeviceInput.text("çay 1\n").shellCommand == "input text 'ay%s1'")
        #expect(DeviceInput.text("ğüş").shellCommand == nil)
        #expect(DeviceInput.text("").shellCommand == nil)
    }

    // MARK: Geometry

    @Test("the picture is fitted into the view with its proportions kept")
    func fitted() throws {
        let tall = try #require(
            DeviceGeometry(videoWidth: 1080, videoHeight: 2400, viewWidth: 600, viewHeight: 800).fittedRect)
        #expect(tall == DeviceGeometry.Rect(x: 120, y: 0, width: 360, height: 800))
        let wide = try #require(
            DeviceGeometry(videoWidth: 2560, videoHeight: 1600, viewWidth: 800, viewHeight: 800).fittedRect)
        #expect(wide == DeviceGeometry.Rect(x: 0, y: 150, width: 800, height: 500))
        #expect(DeviceGeometry(videoWidth: 0, videoHeight: 10, viewWidth: 5, viewHeight: 5).fittedRect == nil)
        #expect(DeviceGeometry(videoWidth: 10, videoHeight: 10, viewWidth: 0, viewHeight: 5).fittedRect == nil)
    }

    @Test("a point of the view is a pixel of the device; beside the picture it is nothing")
    func devicePoint() throws {
        let geometry = DeviceGeometry(videoWidth: 1080, videoHeight: 2400, viewWidth: 600, viewHeight: 800)
        let corner = try #require(geometry.devicePoint(x: 120, y: 0))
        #expect(corner.x == 0 && corner.y == 0)
        let middle = try #require(geometry.devicePoint(x: 300, y: 400))
        #expect(middle.x == 540 && middle.y == 1200)
        let far = try #require(geometry.devicePoint(x: 480, y: 800))
        #expect(far.x == 1079 && far.y == 2399, "the last pixel, never one past it")
        #expect(geometry.devicePoint(x: 60, y: 400) == nil, "left of the picture")
        #expect(geometry.devicePoint(x: 500, y: 400) == nil, "right of the picture")
        #expect(geometry.devicePoint(x: 300, y: -1) == nil)
    }
}
