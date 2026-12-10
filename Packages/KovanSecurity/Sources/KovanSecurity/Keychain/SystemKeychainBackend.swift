import Foundation
import Security

/// The `SecItem*` layer: the only code in Kovan that calls the Keychain C API.
///
/// With no `keychain` argument it uses the default keychain search list, which is what the shipping app wants.
/// Tests bind it to a temporary file keychain (see `init(keychain:)`).
public struct SystemKeychainBackend: KeychainBackend {
    /// A keychain to restrict every operation to; `nil` means the default search list.
    private let keychain: KeychainHandle?

    /// Creates a backend over the user's default keychain search list.
    public init() {
        self.keychain = nil
    }

    /// Creates a backend bound to one keychain file, for tests.
    init(keychain: KeychainHandle) {
        self.keychain = keychain
    }

    /// Returns the data of the generic password item, or `nil` when there is none.
    public func copy(service: String, account: String) throws -> Data? {
        var query = baseQuery(service: service, account: account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw SecurityError.keychain(status: status)
        }
    }

    /// Adds the item, or replaces its data when it exists.
    public func upsert(_ data: Data, service: String, account: String) throws {
        let update = [kSecValueData as String: data]
        var status = SecItemUpdate(
            baseQuery(service: service, account: account) as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var attributes = baseQuery(service: service, account: account)
            attributes[kSecValueData as String] = data
            attributes.merge(keychain?.addAttributes ?? [:]) { current, _ in current }
            status = SecItemAdd(attributes as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw SecurityError.keychain(status: status) }
    }

    /// Removes the item; a missing item is not an error.
    public func delete(service: String, account: String) throws {
        let status = SecItemDelete(baseQuery(service: service, account: account) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw SecurityError.keychain(status: status)
        }
    }

    private func baseQuery(service: String, account: String) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        query.merge(keychain?.queryAttributes ?? [:]) { current, _ in current }
        return query
    }
}
