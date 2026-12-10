import Foundation
import Security

/// A file keychain a ``SystemKeychainBackend`` is restricted to. Used by tests with a temporary keychain so the
/// login keychain is never read or written; the shipping app never creates one.
///
/// Keychain-file APIs are deprecated by Apple but are the only way to address a keychain other than the
/// default one from SecItem*, which is exactly what the isolated tests need.
struct KeychainHandle: @unchecked Sendable {
    // @unchecked Sendable: a SecKeychain is an immutable, thread-safe CoreFoundation reference.
    let keychain: SecKeychain

    /// Wraps a keychain created by the caller.
    init(_ keychain: SecKeychain) {
        self.keychain = keychain
    }

    /// Extra attributes that restrict lookups, updates and deletes to this keychain.
    var queryAttributes: [String: Any] { [kSecMatchSearchList as String: [keychain]] }

    /// Extra attributes that place a new item in this keychain.
    var addAttributes: [String: Any] { [kSecUseKeychain as String: keychain] }
}
