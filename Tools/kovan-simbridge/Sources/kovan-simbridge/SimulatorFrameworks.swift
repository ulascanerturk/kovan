import CoreGraphics
import Foundation
import KovanSimulatorWire
import SimBridgeCore

// The undocumented part (ADR-0034). Everything here was read from the frameworks of Xcode 27.3; the
// function signatures are the ones their own assertion messages print. Nothing is linked: the frameworks
// are opened at run time, and every class, method and function is looked up before it is used.

/// `objc_msgSend`, cast to the signature of each call. Looked up once; the pointer never changes.
nonisolated(unsafe) let messageSend: UnsafeMutableRawPointer = dlsym(
    UnsafeMutableRawPointer(bitPattern: -2), "objc_msgSend")!

/// `IndigoHIDMessage *IndigoHIDMessageForMouseNSEvent(CGPoint *, CGPoint *, IndigoHIDTarget, NSEventType,
/// NSSize, IndigoHIDEdge)` — the points are divided by the size; a move within 16 ms of the previous
/// message gives no message.
typealias MouseMessage =
    @convention(c) (UnsafePointer<CGPoint>, UnsafePointer<CGPoint>?, Int32, Int, Int, CGSize) ->
    UnsafeMutableRawPointer?
/// `IndigoHIDMessage *IndigoHIDMessageForButton(IndigoHIDButtonKeyCode, IndigoHIDButtonOp, IndigoHIDTarget)`.
typealias ButtonMessage = @convention(c) (Int32, Int32, Int32) -> UnsafeMutableRawPointer?
/// `IndigoHIDMessage *IndigoHIDMessageForKeyboardArbitrary(uint32_t, IndigoHIDButtonOp)`.
typealias KeyboardMessage = @convention(c) (UInt32, Int32) -> UnsafeMutableRawPointer?

/// The simulator frameworks of one Xcode, opened and checked.
struct SimulatorFrameworks: @unchecked Sendable {
    // `@unchecked Sendable`: classes and C function pointers of loaded libraries; they do not change.

    /// The touch screen as an input target.
    static let touchTarget: Int32 = 0x32
    /// The hardware buttons as an input target.
    static let buttonTarget: Int32 = 0x33
    /// Pressing a button or a key, and letting it go.
    static let pressed: Int32 = 1
    static let released: Int32 = 2
    /// The mouse events a touch is made of (`NSEvent.EventType` raw values).
    static let touchDown = 1
    static let touchUp = 2
    static let touchMove = 6

    let serviceContext: AnyClass
    let screenClass: AnyClass
    let inputClass: AnyClass
    let mouseMessage: MouseMessage
    let buttonMessage: ButtonMessage
    let keyboardMessage: KeyboardMessage

    enum Selectors {
        static let sharedContext = NSSelectorFromString("sharedServiceContextForDeveloperDir:error:")
        static let defaultDeviceSet = NSSelectorFromString("defaultDeviceSetWithError:")
        static let devicesByUDID = NSSelectorFromString("devicesByUDID")
        static let alloc = NSSelectorFromString("alloc")
        static let initScreen = NSSelectorFromString("initWithDevice:screenID:")
        static let screen = NSSelectorFromString("screen")
        static let register = NSSelectorFromString(
            "registerScreenCallbacksWithUUID:callbackQueue:frameCallback:"
                + "surfacesChangedCallback:propertiesChangedCallback:")
        static let unregister = NSSelectorFromString("unregisterScreenCallbacksWithUUID:")
        static let initInput = NSSelectorFromString("initWithDevice:error:")
        static let send = NSSelectorFromString("sendWithMessage:freeWhenDone:completionQueue:completion:")
    }

    /// Opens the frameworks of an Xcode and looks up everything the helper uses.
    /// - Returns: the frameworks, or why they cannot be used: ``SimulatorBridgeStatus/frameworksMissing``
    ///   when one does not open, ``SimulatorBridgeStatus/incompatible`` when something is not in them.
    static func load(_ xcode: XcodeInstallation) -> Result<SimulatorFrameworks, StatusError> {
        guard dlopen(XcodeInstallation.coreSimulatorPath, RTLD_NOW) != nil,
            let kit = dlopen(xcode.simulatorKitPath, RTLD_NOW)
        else { return .failure(StatusError(status: .frameworksMissing)) }
        guard let serviceContext = NSClassFromString("SimServiceContext"),
            let screenClass = NSClassFromString("SimulatorKit.SimDeviceScreen"),
            let inputClass = NSClassFromString("SimulatorKit.SimDeviceLegacyHIDClient"),
            class_getClassMethod(serviceContext, Selectors.sharedContext) != nil,
            class_getInstanceMethod(screenClass, Selectors.initScreen) != nil,
            class_getInstanceMethod(screenClass, Selectors.screen) != nil,
            class_getInstanceMethod(inputClass, Selectors.initInput) != nil,
            class_getInstanceMethod(inputClass, Selectors.send) != nil,
            let mouse = dlsym(kit, "IndigoHIDMessageForMouseNSEvent"),
            let button = dlsym(kit, "IndigoHIDMessageForButton"),
            let keyboard = dlsym(kit, "IndigoHIDMessageForKeyboardArbitrary")
        else { return .failure(StatusError(status: .incompatible)) }
        return .success(
            SimulatorFrameworks(
                serviceContext: serviceContext, screenClass: screenClass, inputClass: inputClass,
                mouseMessage: unsafeBitCast(mouse, to: MouseMessage.self),
                buttonMessage: unsafeBitCast(button, to: ButtonMessage.self),
                keyboardMessage: unsafeBitCast(keyboard, to: KeyboardMessage.self)))
    }

    /// The booted or shut down simulator with an identifier; nil when there is none.
    func device(udid: String, developerDirectory: String) -> AnyObject? {
        typealias ContextCall =
            @convention(c) (AnyClass, Selector, NSString, UnsafeMutablePointer<NSError?>?) -> AnyObject?
        typealias SetCall = @convention(c) (AnyObject, Selector, UnsafeMutablePointer<NSError?>?) -> AnyObject?
        typealias GetCall = @convention(c) (AnyObject, Selector) -> AnyObject?
        guard let uuid = UUID(uuidString: udid),
            let context = unsafeBitCast(messageSend, to: ContextCall.self)(
                serviceContext, Selectors.sharedContext, developerDirectory as NSString, nil),
            context.responds(to: Selectors.defaultDeviceSet),
            let set = unsafeBitCast(messageSend, to: SetCall.self)(context, Selectors.defaultDeviceSet, nil),
            set.responds(to: Selectors.devicesByUDID),
            let devices = unsafeBitCast(messageSend, to: GetCall.self)(set, Selectors.devicesByUDID) as? NSDictionary
        else { return nil }
        return devices[uuid as NSUUID] as AnyObject?
    }

    /// What `alloc` gives for a class: an object its initializer consumes.
    private func allocate(_ type: AnyClass) -> Unmanaged<AnyObject>? {
        typealias AllocCall = @convention(c) (AnyClass, Selector) -> Unmanaged<AnyObject>?
        return unsafeBitCast(messageSend, to: AllocCall.self)(type, Selectors.alloc)
    }

    /// The main screen of a device (screen 1) and the object that reports its surface and frames.
    func screen(of device: AnyObject) -> (screen: AnyObject, events: AnyObject)? {
        typealias InitCall = @convention(c) (Unmanaged<AnyObject>, Selector, AnyObject, UInt32) -> Unmanaged<AnyObject>?
        typealias GetCall = @convention(c) (AnyObject, Selector) -> AnyObject?
        guard let raw = allocate(screenClass),
            let screen = unsafeBitCast(messageSend, to: InitCall.self)(raw, Selectors.initScreen, device, 1)?
                .takeRetainedValue(),
            let events = unsafeBitCast(messageSend, to: GetCall.self)(screen, Selectors.screen),
            events.responds(to: Selectors.register), events.responds(to: Selectors.unregister)
        else { return nil }
        return (screen, events)
    }

    /// The object input messages for a device are sent through.
    func input(of device: AnyObject) -> AnyObject? {
        typealias InitCall =
            @convention(c) (Unmanaged<AnyObject>, Selector, AnyObject, UnsafeMutablePointer<NSError?>?) -> Unmanaged<
                AnyObject
            >?
        guard let raw = allocate(inputClass) else { return nil }
        return unsafeBitCast(messageSend, to: InitCall.self)(raw, Selectors.initInput, device, nil)?.takeRetainedValue()
    }

    /// Hands a message to the device; the framework frees it.
    func send(_ message: UnsafeMutableRawPointer?, through input: AnyObject) {
        guard let message else { return }
        typealias SendCall =
            @convention(c) (AnyObject, Selector, UnsafeMutableRawPointer, Bool, DispatchQueue?, AnyObject?) -> Void
        unsafeBitCast(messageSend, to: SendCall.self)(input, Selectors.send, message, true, nil, nil)
    }
}

/// Why attaching failed.
struct StatusError: Error {
    var status: SimulatorBridgeStatus
}
