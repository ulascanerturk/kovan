import Foundation
import KovanCore
import Observation

/// The state of one listed directory of the explorer.
public struct ExplorerNode: Equatable, Sendable {
    /// The last listing, kept while a newer one loads.
    public var listing: ExplorerListing?
    /// Whether a listing is under way.
    public var isLoading = false
    /// Why the last listing failed; nil after a success.
    public var error: ExplorerError?
}

/// One line of the explorer as it is drawn: an entry, or a note about an expanded directory's content.
public struct ExplorerRow: Identifiable, Equatable, Sendable {
    /// What the line shows.
    public enum Content: Equatable, Sendable {
        /// A file or directory.
        case entry(ExplorerEntry, isExpanded: Bool)
        /// The directory above is being listed for the first time.
        case loading
        /// The directory above could not be listed.
        case failure(ExplorerError)
        /// The directory above is empty.
        case empty
        /// The directory above holds more entries than are shown.
        case truncated
    }

    /// Stable identity: the entry's path, or the directory's path with a suffix for a note.
    public var id: String
    /// The absolute path of the entry, or of the directory a note belongs to.
    public var path: String
    /// Nesting below the root; the root's entries have depth 0.
    public var depth: Int
    /// What the line shows.
    public var content: Content
}

/// The explorer of one session (in memory only): which directory is the root, which directories are
/// expanded and what each listed directory holds. Listings come from a ``DirectoryListing`` port.
///
/// The root follows the terminal's working directory; expanded directories below the new root stay
/// expanded when it moves. A remote root is listed only after the user allowed it for that machine in
/// this session, and as another user than the login user only after the user allowed that too
/// (ADR-0016; `ExplorerTree+Elevation.swift`). The keyboard moves a selection over the rows
/// (`ExplorerTree+Selection.swift`).
@MainActor
@Observable
public final class ExplorerTree {
    /// What is listed: the terminal's directory with the access the tree chose; nil before the explorer
    /// was first shown.
    public internal(set) var location: ExplorerLocation?
    /// The terminal's directory as the session reports it (a remote one always with `.login` access).
    public internal(set) var base: ExplorerLocation?
    /// The user the remote shell runs as now, when its prompt reports one.
    public internal(set) var remoteUser: String?
    /// The root directory's state.
    public internal(set) var root = ExplorerNode()
    /// Listed directories below the root, by absolute path.
    public internal(set) var nodes: [String: ExplorerNode] = [:]
    /// Expanded directories, by absolute path.
    public internal(set) var expanded: Set<String> = []
    /// Remote machines the user allowed the explorer to connect to in this session.
    public internal(set) var allowedTargets: Set<SSHTarget> = []
    /// The user each remote machine's connection logs in as, learned from its listings.
    public internal(set) var loginUsers: [SSHTarget: String] = [:]
    /// What became of listing as another user, per machine and user.
    public internal(set) var elevations: [RemoteGrant: ElevationState] = [:]
    /// The selected entry's path, moved by clicks and the keyboard.
    public internal(set) var selection: String?

    @ObservationIgnored var service: (any DirectoryListing)?
    /// The newest request per path ("" for the root); older answers are dropped.
    @ObservationIgnored private var requests: [String: UUID] = [:]
    /// Whether the explorer is on screen; content changes while it is hidden are picked up when it shows.
    @ObservationIgnored private var isDisplayed = false
    @ObservationIgnored private var isStale = false

    /// Creates an empty tree.
    public init() {}

    /// The absolute path of the root, once known (a remote home directory after its first listing).
    public var rootPath: String? { root.listing?.path ?? location?.path }

    /// Whether the root lies on a machine the user has not allowed yet.
    public var needsRemoteConsent: Bool {
        guard case .remote(let target, _, _) = location else { return false }
        return !allowedTargets.contains(target)
    }

    // MARK: Intents

    /// Shows the tree for a root; called when the explorer appears and whenever the root or the remote
    /// user changes. The same root is listed again (a local one every time, a remote one only when it
    /// never loaded).
    public func show(
        _ newBase: ExplorerLocation, remoteUser newUser: String? = nil, using service: (any DirectoryListing)?
    ) {
        self.service = service
        isDisplayed = true
        base = newBase
        remoteUser = newBase.isRemote ? newUser : nil
        let newLocation = listingLocation()
        guard newLocation == location else {
            moveRoot(to: newLocation)
            return
        }
        if isStale || !newLocation.isRemote || (root.listing == nil && !root.isLoading) {
            refresh()
        }
    }

    /// The explorer left the screen.
    public func hide() {
        isDisplayed = false
    }

    /// The user allowed listing the remote root's machine.
    public func allowRemote() {
        guard case .remote(let target, _, _) = location else { return }
        allowedTargets.insert(target)
        refresh()
    }

    /// Expands a collapsed directory (listing it when needed) or collapses an expanded one. A selection
    /// inside a collapsed directory moves to the directory.
    public func toggle(_ path: String) {
        if expanded.remove(path) != nil {
            if let selection, selection != path, ExplorerPath.isWithin(selection, path) { self.selection = path }
            return
        }
        expanded.insert(path)
        if nodes[path]?.listing == nil { load(path) }
    }

    /// Lists the root and every expanded directory again.
    public func refresh() {
        isStale = false
        guard location != nil, !needsRemoteConsent else { return }
        loadRoot()
        for path in expanded where nodes[path] != nil || isBelowRoot(path) { load(path) }
    }

    /// Something in the terminal may have changed files (a command finished): a shown local tree lists
    /// again, a hidden one when it shows next. A remote tree is not listed again by itself — every
    /// listing is a connection.
    public func contentMayHaveChanged() {
        guard let location, !location.isRemote else { return }
        if isDisplayed { refresh() } else { isStale = true }
    }

    // MARK: Rows

    /// The visible lines: the root's entries and, below each expanded directory, its own.
    public var rows: [ExplorerRow] {
        guard let rootPath, let listing = root.listing else { return [] }
        var result: [ExplorerRow] = []
        append(listing, at: rootPath, depth: 0, into: &result)
        return result
    }

    func append(_ listing: ExplorerListing, at directory: String, depth: Int, into rows: inout [ExplorerRow]) {
        for entry in listing.entries {
            let path = ExplorerPath.join(directory, entry.name)
            let isOpen = entry.isDirectory && expanded.contains(path)
            rows.append(ExplorerRow(id: path, path: path, depth: depth, content: .entry(entry, isExpanded: isOpen)))
            guard isOpen else { continue }
            let node = nodes[path] ?? ExplorerNode()
            if let child = node.listing {
                append(child, at: path, depth: depth + 1, into: &rows)
                if child.entries.isEmpty { rows.append(note(.empty, for: path, depth: depth + 1)) }
            } else if let error = node.error {
                rows.append(note(.failure(error), for: path, depth: depth + 1))
            } else {
                rows.append(note(.loading, for: path, depth: depth + 1))
            }
        }
        if listing.isTruncated { rows.append(note(.truncated, for: directory, depth: depth)) }
    }

    private func note(_ content: ExplorerRow.Content, for path: String, depth: Int) -> ExplorerRow {
        let suffix =
            switch content {
            case .loading: "loading"
            case .failure: "failure"
            case .empty: "empty"
            case .truncated: "truncated"
            case .entry: "entry"
            }
        return ExplorerRow(id: path + "\u{0}" + suffix, path: path, depth: depth, content: content)
    }

    // MARK: Loading

    /// Lists a new root: the session's directory moved, or the access to it changed.
    func moveRoot(to newLocation: ExplorerLocation) {
        let previous = location
        location = newLocation
        root = ExplorerNode()
        requests = [:]
        // Directories expanded below the new root stay open on the same machine.
        let sameMachine =
            switch (previous, newLocation) {
            case (.local?, .local): true
            case (.remote(let old, _, _)?, .remote(let new, _, _)): old == new
            default: false
            }
        if sameMachine, let path = newLocation.path {
            expanded = expanded.filter { ExplorerPath.isWithin($0, path) && $0 != path }
        } else {
            expanded = []
        }
        nodes = [:]
        refresh()
    }

    private func isBelowRoot(_ path: String) -> Bool {
        guard let rootPath else { return false }
        return ExplorerPath.isWithin(path, rootPath)
    }

    private func loadRoot() {
        guard let location, let service else { return }
        let request = UUID()
        requests[""] = request
        root.isLoading = true
        Task { [weak self] in
            let result: Result<ExplorerListing, ExplorerError>
            do throws(ExplorerError) {
                result = .success(try await service.list(location))
            } catch {
                result = .failure(error)
            }
            guard let self, requests[""] == request, self.location == location else { return }
            requests[""] = nil
            root.isLoading = false
            switch result {
            case .success(let listing):
                root.listing = listing
                root.error = nil
                learnLoginUser(from: listing, at: location)
            case .failure(let error):
                root.listing = nil
                root.error = error
                learnLoginUserFromHome(after: location)
            }
        }
    }

    private func load(_ path: String) {
        guard let location, let service else { return }
        let target = location.with(path: path)
        let request = UUID()
        requests[path] = request
        nodes[path, default: ExplorerNode()].isLoading = true
        Task { [weak self] in
            let result: Result<ExplorerListing, ExplorerError>
            do throws(ExplorerError) {
                result = .success(try await service.list(target))
            } catch {
                result = .failure(error)
            }
            guard let self, requests[path] == request, self.location == location else { return }
            requests[path] = nil
            var node = nodes[path] ?? ExplorerNode()
            node.isLoading = false
            switch result {
            case .success(let listing):
                node.listing = listing
                node.error = nil
            case .failure(let error):
                node.listing = nil
                node.error = error
            }
            nodes[path] = node
        }
    }
}
