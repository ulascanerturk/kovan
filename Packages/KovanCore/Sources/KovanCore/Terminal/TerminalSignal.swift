import Foundation

/// Out-of-band information a terminal engine extracts from program output (OSC sequences and the bell).
///
/// Signals are the second-priority source of session state, after agent hooks and before heuristics.
public enum TerminalSignal: Sendable, Equatable {
    /// The program set the window title (OSC 0 / 2).
    case title(String)
    /// The shell reported its working directory (OSC 7) on this machine.
    case workingDirectory(URL)
    /// A shell on another machine reported its working directory (OSC 7 naming a host other than this
    /// one, typically a remote shell inside `ssh`). The path is not a local path and never replaces the
    /// session's local working directory.
    case remoteWorkingDirectory(host: String, path: String)
    /// A shell prompt started (OSC 133 A).
    case promptStart
    /// The user started typing a command (OSC 133 B).
    case commandStart
    /// A command began executing (OSC 133 C).
    case commandExecuted
    /// A command finished (OSC 133 D); the exit code is absent when the shell did not report it.
    case commandFinished(exitCode: Int32?)
    /// The program asked for a notification (OSC 9 / 777).
    case notification(title: String?, body: String)
    /// The program reported progress (OSC 9;4).
    case progress(state: ProgressState, percent: Int?)
    /// The terminal bell rang.
    case bell
    /// The program announced a hyperlink (OSC 8).
    case hyperlink(URL)
    /// The program asked to write to the clipboard (OSC 52); the host decides whether to allow it.
    case clipboardWrite(String)
    /// The program entered (`true`) or left (`false`) the alternate screen (DEC 47 / 1047 / 1049): a
    /// full-screen program such as vim, less or htop owns the display. Emitted once per change.
    case alternateScreen(Bool)
}

/// Progress states of the OSC 9;4 sequence.
public enum ProgressState: String, Codable, Sendable {
    /// Progress reporting ended; any indicator is removed.
    case removed
    /// Normal progress with a percentage.
    case normal
    /// The task failed.
    case error
    /// Progress is running without a known percentage.
    case indeterminate
    /// The task is paused.
    case paused
}
