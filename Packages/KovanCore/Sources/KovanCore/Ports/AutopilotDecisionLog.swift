import Foundation

/// The decision log's store (a port; `KovanPersistence.GRDBAutopilotDecisionLog` implements it).
public protocol AutopilotDecisionLog: Sendable {
    /// Appends a row.
    func append(_ record: AutopilotDecisionRecord) async throws
    /// Every readable row, newest first. A row this version cannot read is left out.
    func records() async throws -> [AutopilotDecisionRecord]
    /// The number of rows, readable or not.
    func count() async throws -> Int
    /// Deletes every row.
    func deleteAll() async throws
    /// Deletes the rows older than `cutoff` and returns how many it deleted.
    func purge(olderThan cutoff: Date) async throws -> Int
}
