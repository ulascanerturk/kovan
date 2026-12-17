import Foundation

/// An error from opening a session.
public enum SessionError: LocalizedError, Equatable {
    /// This build was composed without agent support.
    case agentsUnavailable
    /// A plain shell has no model to change.
    case noModelOnShell
    /// The CLI cannot change its model in a running session.
    case modelSwitchUnsupported
    /// The session has no account profile to start a new tab with.
    case noAccountProfile
    /// The session still has a running process.
    case stillRunning
    /// The session has no running agent to send a prompt to.
    case noAgentForPrompt
    /// The remote machine profile the tab was opened with has been removed.
    case noRemoteHost

    /// A description of the failure.
    public var errorDescription: String? {
        switch self {
        case .agentsUnavailable: Strings.text("error.agentsUnavailable")
        case .noModelOnShell: Strings.text("error.noModelOnShell")
        case .modelSwitchUnsupported: Strings.text("error.modelSwitchUnsupported")
        case .noAccountProfile: Strings.text("error.noAccountProfile")
        case .stillRunning: Strings.text("error.stillRunning")
        case .noAgentForPrompt: Strings.text("error.noAgentForPrompt")
        case .noRemoteHost: Strings.text("error.noRemoteHost")
        }
    }
}
