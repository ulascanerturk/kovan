import Foundation

/// What the screen of a device sends to its pane: an Android device (ADR-0033) the parameters of an
/// H.264 stream and then its pictures, an iOS simulator (ADR-0034) a surface it draws into and then a
/// word each time the surface changed.
public enum DeviceScreenEvent: Sendable, Equatable {
    /// The size of the device's screen in its own pixels — the ones input is given in. The pictures may be
    /// smaller: a recording is scaled down so that the device's encoder keeps up.
    case size(width: Int, height: Int)
    /// The H.264 parameter sets (SPS, PPS) of the pictures that follow; sent again when a stream restarts.
    case parameters(sps: Data, pps: Data)
    /// One coded picture: a slice NAL unit without its start code.
    case frame(Data, isKeyframe: Bool)
    /// The stream ended and is being started again (Android cuts a recording after three minutes); the
    /// last picture stays on screen.
    case interrupted
    /// The device does not answer any more; nothing follows.
    case ended
    /// The surface the simulator draws its screen into; sent again when the simulator replaces it.
    case surface(DeviceSurfaceReference)
    /// What is in the surface changed.
    case surfaceChanged
    /// Something the pane tells the user beside the picture, or instead of it.
    case notice(DeviceScreenNotice)
}

/// A screen surface shared with the process that draws into it (an `IOSurface` on macOS), and its size in
/// pixels — the ones input is given in. `KovanCore` only passes it on: the pane that shows it knows what
/// it is.
///
/// `@unchecked Sendable`: the object is a system surface that is safe to use from any thread, and this
/// type never reads or changes it.
public struct DeviceSurfaceReference: @unchecked Sendable, Equatable {
    /// The surface.
    public let object: AnyObject
    /// The width of the surface in pixels.
    public let width: Int
    /// The height of the surface in pixels.
    public let height: Int

    /// Wraps a surface.
    public init(object: AnyObject, width: Int, height: Int) {
        self.object = object
        self.width = width
        self.height = height
    }

    /// Two references are equal when they are the same surface.
    public static func == (lhs: DeviceSurfaceReference, rhs: DeviceSurfaceReference) -> Bool {
        lhs.object === rhs.object
    }
}

/// What a simulator pane says beside its picture, or why it has none (ADR-0034, design §15.16).
public enum DeviceScreenNotice: Sendable, Equatable {
    /// The pane works, but with an Xcode version it was not verified with.
    case unverifiedXcode(version: String)
    /// No Xcode is selected on this Mac (or only the Command Line Tools).
    case xcodeMissing
    /// The simulator frameworks of this Xcode are not what the helper expects.
    case incompatible
    /// The helper process is not in this build, did not start, or ended.
    case helperUnavailable
}

/// A key of an Android device a pane can press (ADR-0033); the raw value is Android's key code.
public enum DeviceKey: Int, Sendable, CaseIterable {
    case home = 3
    case back = 4
    case up = 19
    case down = 20
    case left = 21
    case right = 22
    case tab = 61
    case enter = 66
    case delete = 67
    case recents = 187
}

/// What a finger does on a device's screen; the raw value is the word Android's `input motionevent`
/// takes.
public enum DeviceTouch: String, Sendable, CaseIterable {
    /// The finger comes down.
    case down = "DOWN"
    /// The finger moves while it is down.
    case move = "MOVE"
    /// The finger is lifted.
    case up = "UP"
    /// The touch is given up without being one.
    case cancel = "CANCEL"
}

/// Something the user did in a device pane, as Android's `input` command takes it (ADR-0033).
public enum DeviceInput: Sendable, Equatable {
    /// One step of a live touch at a pixel of the device: the device follows the pointer while it moves,
    /// instead of replaying the gesture after it ended.
    case touch(DeviceTouch, x: Int, y: Int)
    /// A whole touch at a pixel of the device.
    case tap(x: Int, y: Int)
    /// A drag between two pixels of the device, lasting so many milliseconds.
    case swipe(fromX: Int, fromY: Int, toX: Int, toY: Int, milliseconds: Int)
    /// Typed text. Only printable ASCII reaches the device: `input text` takes nothing else.
    case text(String)
    /// A key.
    case key(DeviceKey)

    /// The shortest and the longest a swipe may last, in milliseconds.
    public static let swipeDuration = 50...2000

    /// The command for the device's shell; nil when there is nothing to send (text without a character
    /// the device takes). The text is quoted for that shell, so nothing typed can run as a command.
    public var shellCommand: String? {
        switch self {
        case .touch(let touch, let x, let y):
            return "input motionevent \(touch.rawValue) \(max(0, x)) \(max(0, y))"
        case .tap(let x, let y):
            return "input tap \(max(0, x)) \(max(0, y))"
        case .swipe(let fromX, let fromY, let toX, let toY, let milliseconds):
            let duration = min(max(milliseconds, Self.swipeDuration.lowerBound), Self.swipeDuration.upperBound)
            return "input swipe \(max(0, fromX)) \(max(0, fromY)) \(max(0, toX)) \(max(0, toY)) \(duration)"
        case .text(let text):
            let printable = String(text.unicodeScalars.filter { $0.value >= 0x20 && $0.value <= 0x7E })
            guard !printable.isEmpty else { return nil }
            // `input text` reads "%s" as a space; the single quotes keep the device's shell out of it.
            let spaced = printable.replacingOccurrences(of: " ", with: "%s")
            return "input text '" + spaced.replacingOccurrences(of: "'", with: "'\\''") + "'"
        case .key(let key):
            return "input keyevent \(key.rawValue)"
        }
    }
}

/// Splits an H.264 byte stream (Annex B: units separated by `00 00 01` or `00 00 00 01`) into NAL units,
/// as the bytes arrive (ADR-0033). A unit is handed out once the start of the next one was seen — or,
/// because a screen recording sends a picture only when the screen changed, once the stream went quiet
/// (``flushPending()``): the last picture of a change must not wait for the next change.
public struct H264AnnexBParser: Sendable {
    /// What a NAL unit is, as far as a pane cares.
    public enum Kind: Sendable, Equatable {
        case sequenceParameters
        case pictureParameters
        /// A coded picture; `isKeyframe` for one that needs no earlier picture.
        case slice(isKeyframe: Bool)
        case other
    }

    /// The most bytes kept while waiting for the end of a unit; a stream without a start code in that
    /// much is not H.264 and is dropped.
    public static let maximumUnitBytes = 8 * 1024 * 1024

    private var buffer: [UInt8] = []
    /// Where the unit being read begins in `buffer`; nil before the first start code.
    private var unitStart: Int?
    /// From where the buffer is still to be searched.
    private var scanned = 0
    /// How many bytes that belong to no unit were dropped: bytes that arrived between a unit that was
    /// handed out and the next start code. After ``flushPending()`` such bytes mean the unit was handed
    /// out before all of it had arrived — it was cut short.
    public private(set) var discardedBytes = 0

    /// Creates an empty parser.
    public init() {}

    /// Takes more bytes of the stream and returns the units that are complete now, without start codes.
    public mutating func append(_ data: Data) -> [Data] {
        buffer.append(contentsOf: data)
        var units: [Data] = []
        var index = scanned
        while index + 2 < buffer.count {
            guard buffer[index] == 0, buffer[index + 1] == 0, buffer[index + 2] == 1 else {
                index += 1
                continue
            }
            if let start = unitStart {
                if let unit = Self.unit(in: buffer, from: start, to: index) { units.append(unit) }
            } else {
                discardedBytes += buffer[0..<index].count { $0 != 0 }
            }
            unitStart = index + 3
            index += 3
        }
        scanned = max(index, unitStart ?? 0)
        compact()
        return units
    }

    /// Whether a unit is being read: bytes arrived after a start code, and no next start code yet.
    public var hasPending: Bool {
        guard let start = unitStart else { return false }
        var last = buffer.count
        while last > start, buffer[last - 1] == 0 { last -= 1 }
        return last > start
    }

    /// The bytes of the unit being read, as far as they arrived, without taking them: the unit may be
    /// whole or still be growing. Nil when no unit is being read.
    public var pendingUnit: Data? {
        guard let start = unitStart else { return nil }
        return Self.unit(in: buffer, from: start, to: buffer.count)
    }

    /// The stream went quiet: the unit being read is taken as complete and handed out. What arrives
    /// next is read from the next start code on. Zero bytes at the end stay: they may begin that code.
    public mutating func flushPending() -> Data? {
        guard let start = unitStart, let unit = Self.unit(in: buffer, from: start, to: buffer.count) else {
            return nil
        }
        var zeros = 0
        while zeros < 3, buffer.count - zeros > start, buffer[buffer.count - 1 - zeros] == 0 { zeros += 1 }
        buffer = [UInt8](repeating: 0, count: zeros)
        unitStart = nil
        scanned = 0
        return unit
    }

    /// The stream ended: the unit that was being read, if it has any bytes.
    public mutating func finish() -> [Data] {
        defer {
            buffer = []
            unitStart = nil
            scanned = 0
        }
        guard let start = unitStart, let unit = Self.unit(in: buffer, from: start, to: buffer.count) else { return [] }
        return [unit]
    }

    /// What a unit is, from the type in its first byte.
    public static func kind(of unit: Data) -> Kind {
        guard let first = unit.first else { return .other }
        switch first & 0x1F {
        case 7: return .sequenceParameters
        case 8: return .pictureParameters
        case 5: return .slice(isKeyframe: true)
        case 1: return .slice(isKeyframe: false)
        default: return .other
        }
    }

    /// The bytes of a unit; the zero bytes before the next start code are not part of it (a unit never
    /// ends in zero).
    private static func unit(in buffer: [UInt8], from start: Int, to end: Int) -> Data? {
        var last = end
        while last > start, buffer[last - 1] == 0 { last -= 1 }
        return last > start ? Data(buffer[start..<last]) : nil
    }

    /// Drops what was handed out, and everything when no unit ends within the limit.
    private mutating func compact() {
        if let start = unitStart, start > 0 {
            buffer.removeFirst(start)
            scanned -= start
            unitStart = 0
        } else if unitStart == nil, buffer.count > 3 {
            // No start code yet: only the last bytes can still become one.
            discardedBytes += buffer[0..<(buffer.count - 3)].count { $0 != 0 }
            buffer.removeFirst(buffer.count - 3)
            scanned = 0
        }
        if buffer.count > Self.maximumUnitBytes {
            buffer = []
            unitStart = nil
            scanned = 0
        }
    }
}

/// Where a device's picture sits in a view, and which pixel of the device a point of the view is
/// (ADR-0033). The picture is fitted into the view with its proportions kept.
public struct DeviceGeometry: Sendable, Equatable {
    /// A rectangle in the view's points.
    public struct Rect: Sendable, Equatable {
        /// The left edge, from the view's left.
        public var x: Double
        /// The top edge, from the view's top.
        public var y: Double
        /// The width.
        public var width: Double
        /// The height.
        public var height: Double
    }

    /// The width of the device's picture, in pixels.
    public var videoWidth: Int
    /// The height of the device's picture, in pixels.
    public var videoHeight: Int
    /// The width of the view, in points.
    public var viewWidth: Double
    /// The height of the view, in points.
    public var viewHeight: Double

    /// Creates the geometry of a picture in a view.
    public init(videoWidth: Int, videoHeight: Int, viewWidth: Double, viewHeight: Double) {
        self.videoWidth = videoWidth
        self.videoHeight = videoHeight
        self.viewWidth = viewWidth
        self.viewHeight = viewHeight
    }

    /// The rectangle the picture fills; nil while either has no size.
    public var fittedRect: Rect? {
        guard videoWidth > 0, videoHeight > 0, viewWidth > 0, viewHeight > 0 else { return nil }
        let scale = min(viewWidth / Double(videoWidth), viewHeight / Double(videoHeight))
        let width = Double(videoWidth) * scale
        let height = Double(videoHeight) * scale
        return Rect(x: (viewWidth - width) / 2, y: (viewHeight - height) / 2, width: width, height: height)
    }

    /// The pixel of the device under a point of the view, both measured from the top left; nil for a
    /// point beside the picture.
    public func devicePoint(x: Double, y: Double) -> (x: Int, y: Int)? {
        guard let rect = fittedRect, x >= rect.x, y >= rect.y, x <= rect.x + rect.width, y <= rect.y + rect.height
        else { return nil }
        let deviceX = Int(((x - rect.x) / rect.width * Double(videoWidth)).rounded(.down))
        let deviceY = Int(((y - rect.y) / rect.height * Double(videoHeight)).rounded(.down))
        return (min(deviceX, videoWidth - 1), min(deviceY, videoHeight - 1))
    }
}

/// Shows the screen of a running Android device and sends it the user's input (ADR-0033).
///
/// Implemented by `KovanTerminal` over the user's own `adb`. Nothing is installed on the device and no
/// picture is kept.
public protocol DeviceScreenStreaming: Sendable {
    /// The serial number of the running emulator of a virtual device, once it is online; nil until then.
    func serial(ofVirtualDevice name: String) async -> String?

    /// The device's screen as a stream that restarts by itself; it ends when the device does not answer
    /// any more, or when whoever reads it stops.
    func screen(of serial: String) -> AsyncStream<DeviceScreenEvent>

    /// Sends one input to the device; inputs arrive in the order they were sent.
    func send(_ input: DeviceInput, to serial: String) async
}
