import Foundation
import Security

@testable import KovanSecurity

/// A throw-away file keychain in a temporary directory, so that tests never touch the login keychain.
///
/// It is created with a random password and no UI, is unlocked from the start, and is deleted together with its
/// directory by ``destroy()``. Creation can fail on a machine where file keychains are unavailable; callers
/// then skip the real-Keychain tests instead of falling back to the login keychain.
final class TemporaryKeychain: @unchecked Sendable {
    // @unchecked Sendable: only used from one test at a time; the SecKeychain reference is immutable.
    let directory: URL
    let handle: KeychainHandle

    init() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "kovan-security-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let path = directory.appendingPathComponent("test.keychain-db").path
        let password = UUID().uuidString
        var keychain: SecKeychain?
        let status = SecKeychainCreate(path, UInt32(password.utf8.count), password, false, nil, &keychain)
        guard status == errSecSuccess, let keychain else {
            try? FileManager.default.removeItem(at: directory)
            throw SecurityError.keychain(status: status)
        }
        handle = KeychainHandle(keychain)
    }

    var backend: SystemKeychainBackend { SystemKeychainBackend(keychain: handle) }

    /// Deletes the keychain and its directory.
    func destroy() {
        SecKeychainDelete(handle.keychain)
        try? FileManager.default.removeItem(at: directory)
    }

    /// Whether a temporary keychain can be created here; probed once.
    static let isAvailable: Bool = {
        guard let probe = try? TemporaryKeychain() else { return false }
        probe.destroy()
        return true
    }()
}
