import Foundation
import KovanSimulatorWire

// Kovan's simulator helper (ADR-0034, design §15.16): an XPC service started by launchd when Kovan first
// talks to it. One `SimulatorSession` per connection; the process leaves when the last one is gone.

/// Accepts Kovan's connections and counts them.
///
/// `@unchecked Sendable`: `open` is touched only on `counting`.
final class ServiceDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    /// How long the process stays after its last connection, in case another follows at once.
    static let linger: DispatchTimeInterval = .seconds(2)

    private let counting = DispatchQueue(label: "app.kovan.simbridge.connections")
    private var open = 0

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let session = SimulatorSession(connection: connection)
        connection.exportedInterface = NSXPCInterface(with: SimulatorBridgeService.self)
        connection.exportedObject = session
        connection.remoteObjectInterface = NSXPCInterface(with: SimulatorBridgeClient.self)
        counting.async { self.open += 1 }
        connection.invalidationHandler = { [weak self] in
            session.detach()
            self?.closed()
        }
        connection.resume()
        return true
    }

    private func closed() {
        counting.async { [self] in
            open -= 1
            guard open <= 0 else { return }
            counting.asyncAfter(deadline: .now() + Self.linger) { [self] in
                if open <= 0 { exit(0) }
            }
        }
    }
}

let delegate = ServiceDelegate()
let listener = NSXPCListener.service()
listener.delegate = delegate
// Never returns.
listener.resume()
