import Foundation
import KovanUI

/// The choices of the settings screen that live in the app's preferences and in the updater (design §15.19).
@MainActor
final class SettingsServices: SettingsServicing {
    /// The preferences key of the approval sound; older versions had no other way to turn it on.
    nonisolated static let approvalSoundKey = "notifications.approvalSound"

    private let defaults: any UpdatePreferenceStore
    let updates: UpdateController
    var onChange: (@MainActor () -> Void)?

    init(defaults: any UpdatePreferenceStore, updates: UpdateController) {
        self.defaults = defaults
        self.updates = updates
        updates.onPreferenceChange = { [weak self] in self?.onChange?() }
    }

    var playsApprovalSound: Bool {
        get { defaults.bool(forKey: Self.approvalSoundKey) }
        set { defaults.set(newValue, forKey: Self.approvalSoundKey) }
    }

    var canUpdate: Bool { updates.isAvailable }

    var checksForUpdates: Bool {
        get { updates.checksAutomatically }
        set { updates.checksAutomatically = newValue }
    }

    var receivesBeta: Bool {
        get { updates.receivesBeta }
        set { updates.receivesBeta = newValue }
    }
}

/// Preferences of one launch. A development build and the demo use it, so that a choice tried there does
/// not leave a preferences file in the user's Library.
final class TransientPreferences: UpdatePreferenceStore {
    private var values: [String: Bool] = [:]

    func bool(forKey key: String) -> Bool { values[key] ?? false }
    func set(_ value: Bool, forKey key: String) { values[key] = value }
}
