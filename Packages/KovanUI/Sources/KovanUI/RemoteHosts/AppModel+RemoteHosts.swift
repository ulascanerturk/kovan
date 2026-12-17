import Foundation
import KovanCore

/// Connecting to the remote machines of the profiles (design §15.17).
extension AppModel {
    /// Opens a tab that connects to a remote machine. A failure to start `ssh` is reported through
    /// ``lastError``; the tab stays, ended.
    /// - Parameter group: the group to open in; the active group when nil, and a new default group
    ///   when there is none.
    @discardableResult
    public func connect(to host: RemoteHost, in group: GroupID? = nil, focusing: Bool = true) -> Task<Void, Never> {
        let target =
            group ?? activeGroup?.id ?? workspace.groups.first?.id
            ?? newGroup(named: Strings.text("sidebar.group.default"))
        return Task {
            do {
                try await sessions.openRemote(host, in: target, focusing: focusing)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    /// Connects the profiles marked "connect at launch", after the workspace was restored: the tab a
    /// profile left from the last launch connects again, a profile without one gets a new tab. The tab
    /// in front stays in front.
    @discardableResult
    public func connectLaunchHosts() -> [Task<Void, Never>] {
        remoteHosts.hosts.filter(\.connectsAtLaunch).map { host in
            if let existing = sessions.sessions(of: host.id).first(where: { sessions.canRestart($0.id) }) {
                existing.awaitsRestore = false
                let id = existing.id
                return Task {
                    do {
                        try await sessions.restart(id, resume: false)
                    } catch {
                        lastError = error.localizedDescription
                    }
                }
            }
            // A tab of the profile that is already connecting or connected is left alone.
            guard sessions.sessions(of: host.id).isEmpty else { return Task {} }
            return connect(to: host, focusing: sessions.activeSessionID == nil)
        }
    }

    /// Starts the reconnect that waits in a session now.
    public func reconnectNow(_ id: SessionID) {
        Task {
            do {
                try await sessions.reconnectNow(id)
            } catch {
                lastError = error.localizedDescription
            }
        }
    }

    /// Opens the remote machines screen.
    public func openRemoteHosts() {
        onOpenRemoteHosts?()
    }
}
