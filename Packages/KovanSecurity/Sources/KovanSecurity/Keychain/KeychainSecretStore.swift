import Foundation
import KovanCore

/// `SecretStore` over the macOS Keychain (ADR-0004): `kSecClassGenericPassword`, service `app.kovan.account`,
/// account = the profile UUID.
///
/// The store keeps no copy of any value; every call goes to the backend. Values never appear in errors or in
/// ``description``.
public struct KeychainSecretStore: SecretStore, CustomStringConvertible {
    /// The Keychain service of profile secrets.
    public static let defaultService = "app.kovan.account"

    private let backend: any KeychainBackend

    /// Creates a store over a backend; the default is the real Keychain.
    public init(backend: any KeychainBackend = SystemKeychainBackend()) {
        self.backend = backend
    }

    /// A reference to the secret of an account profile (service `app.kovan.account`, account = profile UUID).
    public static func reference(for account: AccountID) -> KeychainRef {
        KeychainRef(service: defaultService, account: account.raw.uuidString)
    }

    /// Returns the secret for a reference, or `nil` when none is stored.
    public func read(_ ref: KeychainRef) throws -> String? {
        guard let data = try backend.copy(service: ref.service, account: ref.account) else { return nil }
        guard let value = String(data: data, encoding: .utf8) else { throw SecurityError.unreadableValue }
        return value
    }

    /// Stores a secret, replacing an existing one. An empty value is refused.
    public func write(_ value: String, for ref: KeychainRef) throws {
        guard !value.isEmpty else { throw SecurityError.invalidValue }
        try backend.upsert(Data(value.utf8), service: ref.service, account: ref.account)
    }

    /// Removes a secret; removing a missing one is not an error.
    public func delete(_ ref: KeychainRef) throws {
        try backend.delete(service: ref.service, account: ref.account)
    }

    /// A description that carries no secret.
    public var description: String { "KeychainSecretStore" }
}
