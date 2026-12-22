import KovanCore
import KovanTerminal
import SwiftUI

/// The "Gezgin" tab of the inspector: the terminal's working directory as an expandable tree, like the
/// Explorer of an editor. Follows the directory the shell reports; while an `ssh` command runs, lists
/// the remote machine once the user allowed it, as the user the remote shell switched to once the user
/// allowed that too (ADR-0016).
struct ExplorerView: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    /// What the shown tree depends on: the directory and the remote shell's user.
    private struct Key: Hashable {
        var location: ExplorerLocation
        var user: String?
    }

    var body: some View {
        VStack(spacing: 0) {
            ExplorerHeader(session: session)
            ExplorerContent(session: session)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .task(id: Key(location: session.explorerLocation, user: session.remoteUser)) {
            model.showExplorer(of: session.id)
        }
        .onDisappear { model.hideExplorer(of: session.id) }
    }
}

/// Root folder name, full path (or `destination:path`), the user a remote listing runs as and the
/// refresh button.
private struct ExplorerHeader: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    var body: some View {
        let tree = session.explorer
        let location = tree.location ?? session.explorerLocation
        HStack(alignment: .center, spacing: KovanSpace.s2) {
            IconView(.folder, size: 16).foregroundStyle(KovanColor.honeyInk)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: title(tree.rootPath))
                        .kovanText(.bodyStrong)
                        .foregroundStyle(KovanColor.inkStrong)
                        .lineLimit(1)
                    if case .remote(_, _, let access) = location {
                        badge(remoteBadge(user: tree.root.listing?.user, access: access))
                    }
                }
                Text(verbatim: subtitle(tree.rootPath, location: location))
                    .kovanText(.monoSmall)
                    .foregroundStyle(KovanColor.inkMuted)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
            Button {
                tree.refresh()
            } label: {
                IconView(.restart, size: 14)
            }
            .buttonStyle(KovanIconButtonStyle(kind: .ghost, size: .sm))
            .disabled(model.explorerService == nil || tree.needsRemoteConsent)
            .help(Text(kv: "explorer.refresh"))
            .accessibilityLabel(Text(kv: "explorer.refresh"))
        }
        .padding(.horizontal, KovanSpace.s4)
        .padding(.vertical, KovanSpace.s3)
        .overlay(alignment: .bottom) { KovanColor.lineSubtle.frame(height: 1) }
    }

    private func badge(_ text: String) -> some View {
        Text(verbatim: text)
            .kovanText(.caption)
            .foregroundStyle(KovanColor.statusDone)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(KovanColor.statusDoneSoft, in: RoundedRectangle(cornerRadius: KovanRadius.xs))
    }

    /// `SSH`, `SSH · dev`, or `SSH · root · sudo` when the listing runs through sudo.
    private func remoteBadge(user: String?, access: RemoteAccess) -> String {
        var parts = [Strings.text("explorer.remote.badge")]
        if let user = user ?? access.user { parts.append(user.explorerDisplayText) }
        if case .sudo = access { parts.append("sudo") }
        return parts.joined(separator: " · ")
    }

    private func title(_ rootPath: String?) -> String {
        guard let rootPath else { return Strings.text("explorer.remote.home") }
        return ExplorerPath.lastComponent(rootPath).explorerDisplayText
    }

    private func subtitle(_ rootPath: String?, location: ExplorerLocation) -> String {
        switch location {
        case .local:
            return URL(fileURLWithPath: rootPath ?? "/").abbreviatedPath.explorerDisplayText
        case .remote(let target, _, let access):
            let shown = if case .direct(let user) = access { target.replacingUser(user) } else { target }
            return "\(shown.displayName):\(rootPath ?? "~")".explorerDisplayText
        }
    }
}

/// The tree, or what stands in for it: the remote consent, a failure, an empty folder; above it the
/// question about the user the remote shell switched to.
private struct ExplorerContent: View {
    @Environment(AppModel.self) private var model
    let session: SessionRuntime

    var body: some View {
        let tree = session.explorer
        VStack(alignment: .leading, spacing: 0) {
            if model.explorerService == nil {
                hint(Text(kv: "explorer.unavailable")).padding(KovanSpace.s4)
            } else if tree.needsRemoteConsent, case .remote(let target, _, _)? = tree.location {
                RemoteConsentView(target: target) { tree.allowRemote() }
            } else {
                if tree.offersElevation, let grant = tree.switchedUser {
                    ElevationView(
                        tree: tree, grant: grant, loginUser: tree.loginUsers[grant.target] ?? "")
                }
                listing(tree)
            }
        }
    }

    @ViewBuilder
    private func listing(_ tree: ExplorerTree) -> some View {
        if let error = tree.root.error {
            VStack(alignment: .leading, spacing: KovanSpace.s3) {
                hint(Text(verbatim: error.explorerMessage))
                Button {
                    tree.refresh()
                } label: {
                    Text(kv: "explorer.retry")
                }
                .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            }
            .padding(KovanSpace.s4)
        } else if let listing = tree.root.listing {
            if case .remote(_, nil, _)? = tree.base {
                hint(Text(kv: "explorer.remote.noDirectory"))
                    .padding(.horizontal, KovanSpace.s4)
                    .padding(.top, KovanSpace.s3)
            }
            if listing.entries.isEmpty {
                hint(Text(kv: "explorer.empty")).padding(KovanSpace.s4)
            } else {
                ExplorerTreeList(session: session)
            }
        } else {
            HStack(spacing: KovanSpace.s2) {
                ProgressView().controlSize(.small)
                Text(kv: "explorer.loading").foregroundStyle(KovanColor.inkMuted)
            }
            .padding(KovanSpace.s4)
        }
    }

    private func hint(_ text: Text) -> some View {
        text
            .font(KovanFont.interface(11.5))
            .lineSpacing(2)
            .foregroundStyle(KovanColor.inkMuted)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Asks once per machine and session before Kovan opens ssh connections of its own.
private struct RemoteConsentView: View {
    let target: SSHTarget
    let allow: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: KovanSpace.s3) {
            SectionLabel(key: "explorer.remote.consent.title")
            Text(verbatim: Strings.format("explorer.remote.consent.body", target.displayName.explorerDisplayText))
                .font(KovanFont.interface(12))
                .lineSpacing(2)
                .foregroundStyle(KovanColor.inkSecondary)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: allow) {
                HStack(spacing: KovanSpace.s2) {
                    IconView(.folder, size: 14)
                    Text(kv: "explorer.remote.consent.allow")
                }
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
        }
        .padding(KovanSpace.s4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The remote shell switched to another user: asks whether the explorer may list as that user, shows
/// the attempt and, when neither way was let in, why — the tree below goes on as the login user.
private struct ElevationView: View {
    let tree: ExplorerTree
    let grant: RemoteGrant
    let loginUser: String

    var body: some View {
        let user = grant.user.explorerDisplayText
        let login = loginUser.explorerDisplayText
        VStack(alignment: .leading, spacing: KovanSpace.s2) {
            HStack(spacing: KovanSpace.s2) {
                IconView(.shieldAlert, size: 14).foregroundStyle(KovanColor.statusWaiting)
                Text(verbatim: Strings.format("explorer.elevation.title", user))
                    .kovanText(.bodyStrong)
                    .foregroundStyle(KovanColor.ink)
            }
            switch tree.elevations[grant] {
            case .trying?:
                HStack(spacing: KovanSpace.s2) {
                    ProgressView().controlSize(.small)
                    Text(verbatim: Strings.format("explorer.elevation.trying", user))
                        .foregroundStyle(KovanColor.inkMuted)
                }
                .font(KovanFont.interface(11.5))
            case .failed(let error)?:
                paragraph(Strings.format("explorer.elevation.failed", user, login))
                paragraph(error.explorerMessage)
                buttons(allowKey: "explorer.retry", user: user, login: login)
            default:
                paragraph(Strings.format("explorer.elevation.body", user, login))
                buttons(allowKey: "explorer.elevation.allow", user: user, login: login)
            }
        }
        .padding(KovanSpace.s3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(KovanColor.statusWaitingSoft, in: RoundedRectangle(cornerRadius: KovanRadius.md))
        .padding(.horizontal, KovanSpace.s3)
        .padding(.top, KovanSpace.s3)
    }

    private func paragraph(_ text: String) -> some View {
        Text(verbatim: text)
            .font(KovanFont.interface(11.5))
            .lineSpacing(2)
            .foregroundStyle(KovanColor.inkSecondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func buttons(allowKey: String, user: String, login: String) -> some View {
        HStack(spacing: KovanSpace.s2) {
            Button {
                tree.allowElevation()
            } label: {
                Text(verbatim: Strings.format(allowKey, user))
            }
            .buttonStyle(KovanButtonStyle(kind: .secondary, size: .sm))
            Button {
                tree.declineElevation()
            } label: {
                Text(verbatim: Strings.format("explorer.elevation.decline", login))
            }
            .buttonStyle(KovanButtonStyle(kind: .ghost, size: .sm))
        }
    }
}

extension String {
    /// The text for the screen: control characters from an untrusted source (a remote listing, an
    /// odd file name) are shown as a replacement character instead of being drawn.
    var explorerDisplayText: String {
        String(
            String.UnicodeScalarView(unicodeScalars.map { $0.properties.generalCategory == .control ? "\u{FFFD}" : $0 })
        )
    }
}

extension ExplorerError {
    /// The message the explorer shows for the error, in the user's language.
    var explorerMessage: String {
        switch self {
        case .notFound: Strings.text("explorer.error.notFound")
        case .permissionDenied: Strings.text("explorer.error.permissionDenied")
        case .authenticationRequired: Strings.text("explorer.error.authenticationRequired")
        case .connectionFailed(let detail):
            [Strings.text("explorer.error.connectionFailed"), detail?.explorerDisplayText]
                .compactMap { $0 }.joined(separator: " ")
        case .timedOut: Strings.text("explorer.error.timedOut")
        case .failed(let detail):
            [Strings.text("explorer.error.failed"), detail.explorerDisplayText].joined(separator: " ")
        case .elevationFailed(let detail):
            [Strings.text("explorer.error.elevationFailed"), detail?.explorerDisplayText]
                .compactMap { $0 }.joined(separator: " ")
        }
    }
}
