import Foundation
import KovanTerminal
import KovanUI

/// Gives the model what it needs for simulators and emulators (ADR-0032, ADR-0033, ADR-0034).
@MainActor
enum DeviceComposition {
    /// Lists the devices read-only and connects the device panes: Android emulators through the user's
    /// `adb`, iOS simulators through Kovan's helper process — which only a bundled app has.
    static func compose(_ model: AppModel, bundle: Bundle = .main) {
        model.devices.lister = DeviceLister()
        model.devices.screens.service = AndroidDeviceBridge()
        let simulators = SimulatorDeviceBridge(bundle: bundle)
        model.devices.screens.simulatorService = simulators
        model.devices.canEmbedSimulators = simulators.isAvailable
        model.refreshDevices()
    }
}
