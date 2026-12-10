import Foundation

/// Who and where a remote shell is, as its prompt reports it in the window title.
///
/// OSC 7 names no user, and a user switch inside `ssh` (`su`, `sudo -i`) changes nothing on this Mac.
/// The default shell configuration of Debian / Ubuntu (`~/.bashrc`) and RHEL / Fedora (`/etc/bashrc`)
/// sets the title at every prompt to `user@host: dir` or `user@host:dir`, which carries both
/// (ADR-0016 "Kullanıcı geçişi").
public struct RemotePromptIdentity: Sendable, Equatable {
    /// The user the shell runs as.
    public var user: String
    /// The host name the prompt shows (a short name, not necessarily the ssh destination).
    public var host: String
    /// The directory: absolute, or `~user[/…]` when the prompt abbreviated the home directory.
    public var directory: String

    /// Creates an identity.
    public init(user: String, host: String, directory: String) {
        self.user = user
        self.host = host
        self.directory = directory
    }
}

/// Reads prompt titles.
public enum RemotePrompt {
    /// The identity a title reports, or nil when the title is not a prompt title (a program's own title,
    /// a command name, a user name Kovan would not pass on).
    public static func identity(fromTitle title: String) -> RemotePromptIdentity? {
        var text = Substring(title.trimmingCharacters(in: .whitespaces))
        guard text.count <= 1024 else { return nil }
        // Debian's `(chroot)` prefix.
        if text.hasPrefix("("), let close = text.firstIndex(of: ")") {
            text = text[text.index(after: close)...]
        }
        guard let at = text.firstIndex(of: "@") else { return nil }
        let user = String(text[..<at])
        let afterAt = text[text.index(after: at)...]
        guard let colon = afterAt.firstIndex(of: ":") else { return nil }
        let host = String(afterAt[..<colon])
        var directory = afterAt[afterAt.index(after: colon)...]
        if directory.hasPrefix(" ") { directory = directory.dropFirst() }
        guard SSHTarget.isValidUserName(user), isHostName(host), let path = resolve(String(directory), user: user)
        else { return nil }
        return RemotePromptIdentity(user: user, host: host, directory: path)
    }

    /// `~` and `~/x` become `~user` and `~user/x`; `~other…` and absolute paths stay; anything else is not
    /// a directory.
    static func resolve(_ directory: String, user: String) -> String? {
        guard !directory.isEmpty, !directory.contains(where: \.isNewline) else { return nil }
        if directory == "~" { return "~" + user }
        if directory.hasPrefix("~/") { return "~" + user + directory.dropFirst() }
        if directory.hasPrefix("~") {
            let name = directory.dropFirst().prefix { $0 != "/" }
            return SSHTarget.isValidUserName(String(name)) ? directory : nil
        }
        return directory.hasPrefix("/") ? directory : nil
    }

    static func isHostName(_ host: String) -> Bool {
        !host.isEmpty && host.count <= 253
            && host.unicodeScalars.allSatisfy {
                $0.isASCII && (CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "." || $0 == "_")
            }
    }
}
