import Foundation

/// The low-level Keychain operations ``KeychainSecretStore`` is built on.
///
/// ``SystemKeychainBackend`` talks to the real Keychain; tests inject a fake or a backend bound to a temporary
/// keychain file so that the login keychain is never touched.
public protocol KeychainBackend: Sendable {
    /// Returns the data of the generic password item, or `nil` when there is none.
    func copy(service: String, account: String) throws -> Data?

    /// Adds the item, or replaces its data when it exists.
    func upsert(_ data: Data, service: String, account: String) throws

    /// Removes the item; a missing item is not an error.
    func delete(service: String, account: String) throws
}
