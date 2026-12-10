import Foundation
import KovanCore

/// A remote machine and a user the explorer may list as.
public struct RemoteGrant: Hashable, Sendable {
    /// The machine, as the terminal's `ssh` reaches it.
    public var target: SSHTarget
    /// The user the remote shell switched to.
    public var user: String

    /// Creates a grant key.
    public init(target: SSHTarget, user: String) {
        self.target = target
        self.user = user
    }
}

/// What became of listing a machine as another user (ADR-0016 "Kullanıcı geçişi").
public enum ElevationState: Equatable, Sendable {
    /// The user's answer is being tried: passwordless `sudo` first, then a login as that user.
    case trying
    /// It works this way; used for the rest of the session.
    case granted(RemoteAccess)
    /// The user chose to go on as the login user.
    case declined
    /// Neither way was let in; the explorer goes on as the login user. The error is `sudo`'s answer.
    case failed(ExplorerError)
}

extension ExplorerTree {
    /// The machine and user the remote shell switched to, when that is not the login user — known only
    /// once a listing told who the login user is.
    public var switchedUser: RemoteGrant? {
        guard case .remote(let target, _, _)? = base, let remoteUser, let login = loginUsers[target],
            remoteUser != login
        else { return nil }
        return RemoteGrant(target: target, user: remoteUser)
    }

    /// Whether the explorer asks if it may list as the user the remote shell switched to.
    public var offersElevation: Bool {
        guard let grant = switchedUser, !needsRemoteConsent else { return false }
        switch elevations[grant] {
        case nil, .trying?, .failed?: return true
        case .granted?, .declined?: return false
        }
    }

    /// The user allowed listing as the user the remote shell switched to: passwordless `sudo -n` on the
    /// login connection is tried first, then a connection that logs in as that user. A way that works
    /// is kept for the session; when neither does, the explorer goes on as the login user and says why.
    public func allowElevation() {
        guard let grant = switchedUser, let service, case .remote(let target, let path, _)? = base else { return }
        elevations[grant] = .trying
        Task { [weak self] in
            let sudo = RemoteAccess.sudo(user: grant.user)
            let direct = RemoteAccess.direct(user: grant.user)
            var outcome: ElevationState
            switch await Self.probe(service, .remote(target, path: path, access: sudo)) {
            case nil:
                outcome = .granted(sudo)
            case let refused?:
                outcome =
                    await Self.probe(service, .remote(target, path: path, access: direct)) == nil
                    ? .granted(direct) : .failed(refused)
            }
            guard let self, elevations[grant] == .trying else { return }
            elevations[grant] = outcome
            moveToListingLocation()
        }
    }

    /// The user chose to go on as the login user for this machine and user.
    public func declineElevation() {
        guard let grant = switchedUser else { return }
        elevations[grant] = .declined
    }

    /// The location to list: the terminal's directory, as the user the remote shell switched to when a
    /// way to do so was granted, otherwise as the login user.
    func listingLocation() -> ExplorerLocation {
        guard let base else { return .local(path: "/") }
        guard let grant = switchedUser, case .granted(let access)? = elevations[grant],
            case .remote(let target, let path, _) = base
        else { return base }
        return .remote(target, path: path, access: access)
    }

    /// Lists again when the chosen access changed the location.
    func moveToListingLocation() {
        let newLocation = listingLocation()
        if newLocation != location { moveRoot(to: newLocation) }
    }

    /// Remembers who a login listing ran as; the switch it reveals may change nothing yet (the user has
    /// not answered), but a granted way applies at once.
    func learnLoginUser(from listing: ExplorerListing, at listed: ExplorerLocation) {
        guard case .remote(let target, _, .login) = listed, let user = listing.user, loginUsers[target] != user
        else { return }
        loginUsers[target] = user
        moveToListingLocation()
    }

    /// The root could not be listed as the login user while the remote shell runs as someone — typically
    /// the home directory of the user it switched to. The login user's own home is listed once, only to
    /// learn who the login user is, so the switch can be offered.
    func learnLoginUserFromHome(after failed: ExplorerLocation) {
        guard case .remote(let target, _, .login) = failed, remoteUser != nil, loginUsers[target] == nil,
            let service
        else { return }
        Task { [weak self] in
            let listing = try? await service.list(.remote(target, path: nil))
            guard let self, let listing, location == failed else { return }
            learnLoginUser(from: listing, at: .remote(target, path: nil))
        }
    }

    /// Nil when listing works with the access; otherwise the error that says it was not let in. Errors
    /// about the directory itself (missing, unreadable) mean the access works.
    private static func probe(_ service: any DirectoryListing, _ location: ExplorerLocation) async -> ExplorerError? {
        do throws(ExplorerError) {
            _ = try await service.list(location)
            return nil
        } catch {
            switch error {
            case .elevationFailed, .authenticationRequired, .connectionFailed, .timedOut, .failed: return error
            case .notFound, .permissionDenied: return nil
            }
        }
    }
}
