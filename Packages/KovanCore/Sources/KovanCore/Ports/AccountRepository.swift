import Foundation

/// Storage of account profiles. Secret values are never stored here, only ``KeychainRef``s.
public protocol AccountRepository: Sendable {
    /// Returns every profile ordered by `sortIndex`.
    func loadAccounts() async throws -> [AccountProfile]

    /// Inserts or updates a profile.
    func upsert(_ account: AccountProfile) async throws

    /// Deletes a profile; sessions that used it keep running with no account (`ON DELETE SET NULL`).
    ///
    /// Deleting the Keychain items is the caller's job (see ``SecretStore``).
    func delete(_ id: AccountID) async throws

    /// Returns the limits each profile's CLI reported last, for the profiles that have a report.
    func loadUsage() async throws -> [AccountID: AccountUsage]

    /// Stores the limits a profile's CLI reported last; `nil` forgets them. A profile that does not
    /// exist is left alone.
    func saveUsage(_ usage: AccountUsage?, for id: AccountID) async throws
}
