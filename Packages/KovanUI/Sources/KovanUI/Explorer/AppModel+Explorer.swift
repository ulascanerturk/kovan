import AppKit
import Foundation
import KovanCore

extension AppModel {
    /// Shows the explorer of a session for its current root; called when the explorer tab appears and
    /// whenever the session's working directory or remote connection changes.
    public func showExplorer(of id: SessionID) {
        guard let runtime = sessions.sessions[id] else { return }
        runtime.explorer.show(runtime.explorerLocation, remoteUser: runtime.remoteUser, using: explorerService)
    }

    /// The explorer of a session left the screen.
    public func hideExplorer(of id: SessionID) {
        sessions.sessions[id]?.explorer.hide()
    }

    /// Types an entry's path into the session's terminal, quoted for the shell and followed by a space;
    /// nothing is run. Does nothing when the session has no running process.
    public func insertPath(_ path: String, into id: SessionID) {
        guard let runtime = sessions.sessions[id], let process = runtime.process else { return }
        process.write(Array((ExplorerPath.shellQuoted(path) + " ").utf8))
    }

    /// Puts an entry's path on the clipboard; a remote path as `destination:path`, the form `scp` takes.
    public func copyPath(_ path: String, of id: SessionID) {
        guard let runtime = sessions.sessions[id] else { return }
        let text: String =
            if case .remote(let target, _, _) = runtime.explorerLocation { "\(target.displayName):\(path)" } else {
                path
            }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }

    /// Shows a local entry in the Finder.
    public func revealInFinder(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    /// Opens a local file with its default application.
    public func openLocalFile(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }
}
