import Darwin
import Foundation

/// An error from installing the shell integration files.
public enum ShellIntegrationError: LocalizedError, Equatable {
    /// The scripts are missing from this package's resources.
    case resourcesMissing(String)
    /// A file could not be written below the support directory.
    case writeFailed(path: String, errno: Int32)

    /// A description of the failure.
    public var errorDescription: String? {
        switch self {
        case .resourcesMissing(let name):
            return "The shell integration resource \(name) is missing."
        case .writeFailed(let path, let code):
            return "Could not write \(path) (\(String(cString: strerror(code))))."
        }
    }
}

/// Copies the shell integration scripts into the support directory.
///
/// Every file is written to a temporary name in its own directory and renamed into place, so a shell that
/// starts while Kovan updates the scripts sees either the old or the new file, never a partial one. A file
/// whose content already matches is left untouched. Nothing is written outside `root`.
struct ShellIntegrationInstaller {
    /// Where each resource ends up, relative to the integration directory.
    static let layout: [(resource: String, installed: String)] = [
        ("kovan.zsh", "kovan.zsh"),
        ("kovan.bash", "kovan.bash"),
        ("bash-rcfile.bash", "bash-rcfile.bash"),
        // fish loads vendor_conf.d/*.fish of every entry of XDG_DATA_DIRS: .../xdg/fish/vendor_conf.d.
        ("kovan.fish", "xdg/fish/vendor_conf.d/kovan.fish"),
        // zsh reads dot files from ZDOTDIR. The resources have no leading dot so that tools keep them.
        ("zsh/zshenv", "zsh/.zshenv"),
        ("zsh/zprofile", "zsh/.zprofile"),
        ("zsh/zshrc", "zsh/.zshrc"),
        ("zsh/zlogin", "zsh/.zlogin"),
    ]

    /// The directory the resources are read from.
    let source: URL
    /// The directory the files are installed into (`<support>/shell-integration`).
    let root: URL

    /// Installs or refreshes every file; returns whether anything changed.
    @discardableResult
    func install() throws -> Bool {
        var changed = false
        for item in Self.layout {
            let from = source.appendingPathComponent(item.resource)
            guard let data = FileManager.default.contents(atPath: from.path) else {
                throw ShellIntegrationError.resourcesMissing(item.resource)
            }
            let target = root.appendingPathComponent(item.installed)
            if try write(data, to: target) { changed = true }
        }
        return changed
    }

    private func write(_ data: Data, to target: URL) throws -> Bool {
        if FileManager.default.contents(atPath: target.path) == data { return false }
        let directory = target.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        } catch {
            throw ShellIntegrationError.writeFailed(path: directory.path, errno: errno)
        }
        let temporary = directory.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
        guard
            FileManager.default.createFile(
                atPath: temporary.path, contents: data, attributes: [.posixPermissions: 0o644])
        else {
            throw ShellIntegrationError.writeFailed(path: temporary.path, errno: errno)
        }
        guard rename(temporary.path, target.path) == 0 else {
            let code = errno
            unlink(temporary.path)
            throw ShellIntegrationError.writeFailed(path: target.path, errno: code)
        }
        return true
    }
}
