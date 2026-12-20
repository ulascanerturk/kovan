import Foundation
import KovanCore

/// The commands of the `kovan` CLI (design §11.5, ADR-0025). Each acts for the session that sent it:
/// a new tab opens in its group, beside it; a notification speaks for it; the purpose is its own.
extension AppModel {
    /// Carries out a command a process of `caller` sent.
    public func perform(_ command: ControlCommand, from caller: SessionID) async -> ControlOutcome {
        guard let runtime = sessions.sessions[caller] else {
            return .failed(.unavailable, message: "the session is no longer open")
        }
        if let limit = ControlRateLimiter.limit(for: command),
            !controlLimiter.admit(
                ControlRateLimiter.key(for: command), for: caller, at: sessions.dependencies.now(), limit: limit)
        {
            return .failed(.rateLimited, message: "too many \(command.name) commands; try again shortly")
        }
        switch command {
        case .status:
            return .done([
                "session": .text(caller.raw.uuidString), "title": .text(runtime.meta.title),
                "agent": .text(runtime.meta.agent.rawValue), "version": .text(appVersion),
            ])
        case .purpose(let purpose):
            sessions.setPurpose(caller, purpose)
            return .done(["purpose": .text(runtime.meta.purpose.rawValue), "automatic": .flag(purpose == nil)])
        case .notify(let title, let body):
            return notify(title: title, body: body, for: runtime)
        case .newTab(let request):
            return await openTab(request, for: runtime)
        case .browser(let action):
            return await performBrowser(action, for: runtime)
        }
    }

    // MARK: notify

    private func notify(title: String?, body: String, for runtime: SessionRuntime) -> ControlOutcome {
        let body = ControlText.clean(body, limit: ControlText.bodyLimit)
        guard !body.isEmpty else { return .failed(.badRequest, message: "notify needs a message") }
        let headline = title.map { ControlText.clean($0, limit: ControlText.titleLimit) }.flatMap {
            $0.isEmpty ? nil : $0
        }
        // The user is looking at the session: nothing to tell.
        let tab = TabRef.session(runtime.id)
        if sessions.dependencies.isAppActive(), frontTab == tab || isOnScreen(tab) {
            return .done(["shown": .flag(false)])
        }
        onScriptNotification?(
            SystemNotification(
                sessionID: runtime.id, kind: .script, title: headline ?? runtime.meta.title, body: body))
        return .done(["shown": .flag(onScriptNotification != nil)])
    }

    // MARK: new

    /// Whether `directory` is `root` or lies below it, compared by path components after standardizing (`.` and
    /// `..` gone). This is a lexical first gate only: a link inside the project may lead out of it, so a new tab's
    /// project also has to pass ``isInsideCanonically(_:of:fileSystem:)``.
    static func isInside(_ directory: URL, of root: URL?) -> Bool {
        guard let root else { return false }
        let inner = directory.standardizedFileURL.pathComponents
        let outer = root.standardizedFileURL.pathComponents
        return !outer.isEmpty && inner.count >= outer.count && Array(inner.prefix(outer.count)) == outer
    }

    /// The lexical check, and then the same with symbolic links resolved on both sides (`canonicalPath` of the
    /// rules' file system, asked off the main actor because it blocks on disk). False without a file system or when
    /// either path cannot be resolved to an absolute path.
    static func isInsideCanonically(_ directory: URL, of root: URL?, fileSystem: PolicyFileSystem?) async -> Bool {
        guard isInside(directory, of: root), let root, let fileSystem else { return false }
        let (inner, outer) = await Task.detached(priority: .userInitiated) {
            (fileSystem.canonicalPath(directory.path), fileSystem.canonicalPath(root.path))
        }.value
        guard inner.hasPrefix("/"), outer.hasPrefix("/") else { return false }
        let innerParts = URL(fileURLWithPath: inner).pathComponents
        let outerParts = URL(fileURLWithPath: outer).pathComponents
        return !outerParts.isEmpty && innerParts.count >= outerParts.count
            && Array(innerParts.prefix(outerParts.count)) == outerParts
    }

    private func openTab(_ request: NewTabRequest, for caller: SessionRuntime) async -> ControlOutcome {
        let path = request.workingDirectory ?? caller.newTabDirectory.path
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return .failed(.noSuchDirectory, message: "no such directory: \(path)")
        }
        let cwd = URL(fileURLWithPath: path, isDirectory: true)
        // The caller names the directory, so the caller cannot name a new project: the tab opens where it was
        // asked to, but it has a project (what the autopilot's rules measure paths against) only when that is
        // inside the caller's own. Without one every approval of the tab asks.
        let hasProject = await Self.isInsideCanonically(
            cwd, of: caller.launchDirectory, fileSystem: policyFileSystem)
        var profile: AccountProfile?
        var model: ModelRef?
        if let name = request.profile {
            switch resolveProfile(name) {
            case .found(let found): profile = found
            case .refused(let outcome): return outcome
            }
        }
        if let name = request.model, let profile {
            guard let found = resolveModel(name, for: profile) else {
                return .failed(.noSuchModel, message: "no model \(name) for \(profile.displayName)")
            }
            model = found
        }
        let group = caller.meta.groupID
        let callerTab = TabRef.session(caller.id)
        // The new tab comes forward only when the user is looking at the tab that asked.
        let callerInFront = frontTab == callerTab
        let toFront = callerInFront && !request.background
        let room = (paneLayouts[group]?.root.count ?? 1) < PaneLayout.maxPanes
        let split = request.split.flatMap { direction -> SplitAxis? in
            guard room, callerInFront || isOnScreen(callerTab) else { return nil }
            return direction == .right ? .sideBySide : .stacked
        }
        if let split, toFront {
            // As ⌘D does: the tab comes to the front while it starts and `syncPanes` puts it beside the caller.
            pendingPane = PendingPane(group: group, target: callerTab, axis: split, known: Set(tabs(in: group)))
        }
        let id: SessionID
        do {
            if let profile {
                id = try await sessions.openAgent(
                    profile: profile, model: model, in: group, cwd: cwd, focusing: toFront, hasProject: hasProject)
            } else {
                id = try await sessions.openShell(in: group, cwd: cwd, focusing: toFront, hasProject: hasProject)
            }
        } catch {
            if pendingPane?.target == callerTab { pendingPane = nil }
            return .failed(.unavailable, message: error.localizedDescription)
        }
        if pendingPane?.target == callerTab { pendingPane = nil }
        if let split, !toFront {
            addPane(.session(id), beside: callerTab, axis: split, in: group)
            syncPanes()
        }
        let placed = paneLayouts[group]?.contains(.session(id)) == true
        return .done(["session": .text(id.raw.uuidString), "split": .flag(placed), "front": .flag(toFront)])
    }

    /// The profile a name means: its identifier, or its display name folded the way the palette folds.
    func resolveProfile(_ name: String) -> ProfileLookup {
        if let uuid = UUID(uuidString: name), let found = accounts.account(AccountID(raw: uuid)) {
            return .found(found)
        }
        let key = ControlText.fold(name)
        let matches = accounts.accounts.filter { ControlText.fold($0.displayName) == key }
        let names = accounts.accounts.map(\.displayName).joined(separator: ", ")
        switch matches.count {
        case 1: return .found(matches[0])
        case 0: return .refused(.failed(.noSuchProfile, message: "no profile \(name); profiles: \(names)"))
        default: return .refused(.failed(.ambiguousProfile, message: "more than one profile is called \(name)"))
        }
    }

    /// The model a name means for a profile: a catalog identifier, a short or display name, else the first
    /// catalog model (newest first) whose identifier or short name contains it. A local server's models
    /// are not in the catalog: the name is taken as given.
    func resolveModel(_ name: String, for profile: AccountProfile) -> ModelRef? {
        if profile.localServer != nil { return ModelRef(id: name, displayName: name, provider: profile.provider) }
        let models = modelCatalog.models(for: profile.provider)
        let key = ControlText.fold(name)
        let found =
            models.first { $0.id == name }
            ?? models.first { ControlText.fold($0.short) == key || ControlText.fold($0.display) == key }
            ?? models.first { ControlText.fold($0.id).contains(key) || ControlText.fold($0.short).contains(key) }
        return found.map { ModelRef(id: $0.id, displayName: $0.display, provider: profile.provider) }
    }
}

/// What a profile name of `kovan new` means.
enum ProfileLookup {
    case found(AccountProfile)
    case refused(ControlOutcome)
}

/// Sliding-window limits on the commands that act on the window (design §11.5).
struct ControlRateLimiter {
    struct Limit: Equatable {
        var count: Int
        var window: TimeInterval
    }

    static func limit(for command: ControlCommand) -> Limit? {
        switch command {
        case .newTab: Limit(count: 5, window: 30)
        case .notify: Limit(count: 10, window: 60)
        // Opening moves the window; reading and driving a page comes in quick runs (ADR-0029).
        case .browser(.open): Limit(count: 10, window: 30)
        case .browser: Limit(count: 240, window: 60)
        case .purpose, .status: nil
        }
    }

    /// What a command is counted under: its name; opening the browser apart from its other actions.
    static func key(for command: ControlCommand) -> String {
        if case .browser(.open) = command { return "browser open" }
        return command.name
    }

    private var history: [SessionID: [String: [Date]]] = [:]

    /// Records a command when it is within the limit; false when it is not.
    mutating func admit(_ name: String, for session: SessionID, at now: Date, limit: Limit) -> Bool {
        var recent = (history[session]?[name] ?? []).filter { now.timeIntervalSince($0) < limit.window }
        guard recent.count < limit.count else {
            history[session, default: [:]][name] = recent
            return false
        }
        recent.append(now)
        history[session, default: [:]][name] = recent
        return true
    }
}

/// Text that comes from a session's process: untrusted, bounded, one line.
enum ControlText {
    static let titleLimit = 80
    static let bodyLimit = 200

    /// Control and format characters dropped, line breaks and tabs made spaces, cut to `limit` characters.
    static func clean(_ text: String, limit: Int) -> String {
        var out = ""
        for scalar in text.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control:
                if scalar == "\n" || scalar == "\r" || scalar == "\t" { out.unicodeScalars.append(" ") }
            case .format, .lineSeparator, .paragraphSeparator:
                continue
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        let trimmed = out.trimmingCharacters(in: .whitespaces)
        return trimmed.count > limit ? String(trimmed.prefix(limit - 1)) + "…" : trimmed
    }

    /// A name for comparison: trimmed and folded like the palette (`Şirket` → `sirket`).
    static func fold(_ text: String) -> String {
        String(
            String.UnicodeScalarView(
                text.trimmingCharacters(in: .whitespacesAndNewlines).compactMap {
                    Unicode.Scalar(PaletteFolding.fold($0))
                }))
    }
}
