import Foundation
import KovanCore
import Testing

@testable import KovanSecurity

/// A fake backend that counts calls and can fail, for the store logic.
private final class FakeBackend: KeychainBackend, @unchecked Sendable {
    // @unchecked Sendable: test double used from a single task.
    var items: [String: Data] = [:]
    var failure: SecurityError?

    func copy(service: String, account: String) throws -> Data? {
        if let failure { throw failure }
        return items["\(service)|\(account)"]
    }

    func upsert(_ data: Data, service: String, account: String) throws {
        if let failure { throw failure }
        items["\(service)|\(account)"] = data
    }

    func delete(service: String, account: String) throws {
        if let failure { throw failure }
        items["\(service)|\(account)"] = nil
    }
}

@Suite("Secret stores: logic")
struct SecretStoreLogicTests {
    private let ref = KeychainRef(service: "app.kovan.account", account: UUID().uuidString)

    @Test("write, read, overwrite and delete through the Keychain store")
    func keychainStoreCycle() throws {
        let store = KeychainSecretStore(backend: FakeBackend())
        #expect(try store.read(ref) == nil)
        try store.write("sk-first", for: ref)
        #expect(try store.read(ref) == "sk-first")
        try store.write("sk-second", for: ref)
        #expect(try store.read(ref) == "sk-second")
        try store.delete(ref)
        #expect(try store.read(ref) == nil)
        try store.delete(ref)
    }

    @Test("the default service and account of a profile reference")
    func profileReference() {
        let id = AccountID()
        let reference = KeychainSecretStore.reference(for: id)
        #expect(reference.service == "app.kovan.account")
        #expect(reference.account == id.raw.uuidString)
    }

    @Test("an empty secret is refused")
    func emptyRefused() {
        let store = KeychainSecretStore(backend: FakeBackend())
        #expect(throws: SecurityError.invalidValue) { try store.write("", for: ref) }
    }

    @Test("non UTF-8 data is reported as unreadable")
    func unreadable() throws {
        let backend = FakeBackend()
        backend.items["\(ref.service)|\(ref.account)"] = Data([0xFF, 0xFE])
        #expect(throws: SecurityError.unreadableValue) { try KeychainSecretStore(backend: backend).read(ref) }
    }

    @Test("errors and descriptions never contain the secret")
    func noSecretInText() throws {
        let secret = FakeKey.openAI
        let backend = FakeBackend()
        let store = KeychainSecretStore(backend: backend)
        try store.write(secret, for: ref)
        backend.failure = .keychain(status: -25293)
        let error = #expect(throws: SecurityError.self) { try store.write(secret, for: ref) }
        #expect(error?.localizedDescription.contains(secret) == false)
        #expect(String(describing: error).contains(secret) == false)
        #expect(String(describing: store).contains(secret) == false)
        #expect(String(reflecting: error).contains(secret) == false)
    }

    @Test("in-memory store round-trips and hides values in its description")
    func inMemory() throws {
        let store = InMemorySecretStore()
        #expect(try store.read(ref) == nil)
        try store.write("value-123", for: ref)
        #expect(try store.read(ref) == "value-123")
        #expect(!store.description.contains("value-123"))
        try store.delete(ref)
        #expect(try store.read(ref) == nil)
        #expect(InMemorySecretStore([ref: "x"]).description == "InMemorySecretStore(1 items)")
    }
}

/// Round trips against a real, temporary file keychain. Skipped (not failed) when one cannot be created, and
/// never falls back to the login keychain.
@Suite("Keychain: temporary keychain round trip", .enabled(if: TemporaryKeychain.isAvailable))
struct TemporaryKeychainTests {
    @Test("add, read, update and delete a generic password")
    func roundTrip() throws {
        let keychain = try TemporaryKeychain()
        defer { keychain.destroy() }
        let store = KeychainSecretStore(backend: keychain.backend)
        let ref = KeychainSecretStore.reference(for: AccountID())

        #expect(try store.read(ref) == nil)
        try store.write(FakeKey.anthropic, for: ref)
        #expect(try store.read(ref) == FakeKey.anthropic)
        try store.write("replaced-value", for: ref)
        #expect(try store.read(ref) == "replaced-value")
        try store.delete(ref)
        #expect(try store.read(ref) == nil)
        try store.delete(ref)
    }

    @Test("items with different accounts or services are independent")
    func independentItems() throws {
        let keychain = try TemporaryKeychain()
        defer { keychain.destroy() }
        let store = KeychainSecretStore(backend: keychain.backend)
        let one = KeychainRef(service: "app.kovan.account", account: "one")
        let two = KeychainRef(service: "app.kovan.account", account: "two")
        let other = KeychainRef(service: "app.kovan.other", account: "one")
        try store.write("1", for: one)
        try store.write("2", for: two)
        try store.write("3", for: other)
        try store.delete(one)
        #expect(try store.read(one) == nil)
        #expect(try store.read(two) == "2")
        #expect(try store.read(other) == "3")
    }

    @Test("non-ASCII secrets survive")
    func unicode() throws {
        let keychain = try TemporaryKeychain()
        defer { keychain.destroy() }
        let store = KeychainSecretStore(backend: keychain.backend)
        let ref = KeychainSecretStore.reference(for: AccountID())
        try store.write("şifre-ğüöç-🔑", for: ref)
        #expect(try store.read(ref) == "şifre-ğüöç-🔑")
    }
}

/// Made-up keys in the shape of real ones. Assembled at run time so that secret scanners do not take
/// this file for a leak; none of them was ever a working key.
private enum FakeKey {
    static let openAI = "sk-" + "this-must-never-appear-0123456789"
    static let anthropic = "sk-" + "ant-test-value-1234567890"
}
