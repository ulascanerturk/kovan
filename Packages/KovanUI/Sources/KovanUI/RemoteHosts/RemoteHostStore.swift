import Foundation
import KovanCore
import Observation

/// The remote machine profiles (ADR-0035): the list, saving and removing.
@MainActor
@Observable
public final class RemoteHostStore {
    /// Profiles in display order.
    public private(set) var hosts: [RemoteHost]

    @ObservationIgnored private var repository: (any RemoteHostRepository)?
    @ObservationIgnored private var writer: PersistenceWriter?
    /// Called before a profile is removed, so waiting reconnects of its tabs can be given up.
    @ObservationIgnored var onWillRemove: (@MainActor (RemoteHostID) -> Void)?

    /// Creates a store.
    public init(hosts: [RemoteHost] = []) {
        self.hosts = hosts.sorted { $0.sortIndex < $1.sortIndex }
    }

    /// Replaces the profiles.
    public func replaceAll(_ hosts: [RemoteHost]) {
        self.hosts = hosts.sorted { $0.sortIndex < $1.sortIndex }
    }

    /// Connects the store to its repository.
    func attach(_ repository: any RemoteHostRepository, writer: PersistenceWriter) {
        self.repository = repository
        self.writer = writer
    }

    /// The profile with an identifier.
    public func host(_ id: RemoteHostID) -> RemoteHost? {
        hosts.first { $0.id == id }
    }

    /// Adds a profile or replaces the one with the same identifier, with its texts trimmed. Returns
    /// the problems that prevent saving; an empty result means the profile was saved.
    @discardableResult
    public func save(_ host: RemoteHost) -> [RemoteHostIssue] {
        let issues = host.validationIssues(among: hosts)
        guard issues.isEmpty else { return issues }
        var saved = host.normalized
        if let index = hosts.firstIndex(where: { $0.id == host.id }) {
            saved.sortIndex = hosts[index].sortIndex
            hosts[index] = saved
        } else {
            saved.sortIndex = (hosts.map(\.sortIndex).max() ?? -1) + 1
            hosts.append(saved)
        }
        if let repository {
            let stored = saved
            writer?.write { try await repository.upsert(stored) }
        }
        return []
    }

    /// Removes a profile. Tabs opened with it stay open.
    public func remove(_ id: RemoteHostID) {
        onWillRemove?(id)
        hosts.removeAll { $0.id == id }
        guard let repository else { return }
        writer?.write { try await repository.delete(id) }
    }
}
