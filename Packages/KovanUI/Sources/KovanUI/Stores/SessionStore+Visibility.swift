import KovanCore

/// What is on screen: the session in front and, in a split, the one beside it (design §15.4).
extension SessionStore {
    /// Sets the sessions on screen beside the tab in front. A session that leaves the set and is not
    /// the active one goes to the background; one that joins it is shown and counts as viewed.
    func setShownBeside(_ ids: Set<SessionID>) {
        let previous = shownBeside
        guard ids != previous else { return }
        shownBeside = ids
        for id in previous.subtracting(ids) where id != activeSessionID {
            if let runtime = sessions[id], runtime.isVisible { hide(runtime) }
        }
        for id in ids.subtracting(previous) where id != activeSessionID {
            if let runtime = sessions[id] { show(runtime) }
        }
    }

    /// Takes a session off the screen: it stops drawing and counts as not viewed.
    func hide(_ runtime: SessionRuntime) {
        runtime.isVisible = false
        setWatchMode(runtime)
        runtime.surface.isRenderingPaused = true
    }

    /// Puts a session on the screen and marks it as viewed; a restored shell starts again.
    func show(_ runtime: SessionRuntime) {
        let id = runtime.id
        runtime.isVisible = true
        refreshGitBranch(runtime)
        setWatchMode(runtime)
        runtime.surface.isRenderingPaused = false
        if runtime.awaitsRestore {
            // A restored shell starts again when it is first shown; a restored agent tab waits for
            // the user (the notice under the terminal offers to resume it), and so does the tab of a
            // remote machine: connecting is the user's choice or the profile's (ADR-0035).
            runtime.awaitsRestore = false
            if runtime.meta.agent == .none, runtime.meta.remoteHostID == nil {
                Task { [weak self] in try? await self?.restart(id, resume: false) }
            }
        } else {
            reduce(runtime, .viewed)
        }
        // An ended session absorbs every input, so its unread mark is cleared here.
        if runtime.status == .exited, runtime.state.hasUnreadCompletion {
            runtime.state.hasUnreadCompletion = false
            runtime.meta.hasUnreadCompletion = false
            persist(runtime)
        }
    }
}
