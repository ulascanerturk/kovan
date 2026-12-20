import KovanCore
import SwiftUI

/// The line icons of the design system, as SVG path data on a 24 × 24 grid: the 29 UI icons of
/// `Assets › UI Icons`, the 9 purpose icons of `Assets › Purpose Icons` and the pause glyph drawn the same way.
/// The path data is copied from those SVGs; every `<circle>` is written as two arcs.
public enum KovanIcon: String, CaseIterable, Sendable {
    // Purpose icons
    case code, review, test, debug, docs, deploy, refactor, research, shell
    // UI icons
    case account, bell, check, chevronDown, chevronRight, clock, close, copy, external, filter
    case folder, folderPlus, gitBranch, hive, inspector, key, model, more, play, plus, restart
    case search, send, settings, shieldAlert, sidebar, splitHorizontal, splitVertical, stop
    // Added for the autopilot's group pause (F7-UI-02), drawn like the rest
    case pause

    /// The icon of a purpose.
    public init(_ purpose: Purpose) {
        switch purpose {
        case .code: self = .code
        case .review: self = .review
        case .test: self = .test
        case .debug: self = .debug
        case .docs: self = .docs
        case .deploy: self = .deploy
        case .refactor: self = .refactor
        case .research: self = .research
        case .shell: self = .shell
        }
    }

    /// Whether the icon is drawn as filled shapes instead of strokes (`more`: three dots).
    var isFilled: Bool { self == .more }

    var pathData: String {
        switch self {
        case .code: "M8 7l-5 5 5 5M16 7l5 5-5 5M14 4l-4 16"
        case .review: "M2 12s3.5-7 10-7 10 7 10 7-3.5 7-10 7S2 12 2 12zM12 9a3 3 0 1 0 0 6a3 3 0 1 0 0-6z"
        case .test: "M9 3h6M10 3v6l-5.5 9.5A1.7 1.7 0 0 0 6 21h12a1.7 1.7 0 0 0 1.5-2.5L14 9V3M7.5 15h9"
        case .debug:
            "M8 9h8a2 2 0 0 1 2 2v3a6 6 0 0 1-12 0v-3a2 2 0 0 1 2-2zM9 9V7a3 3 0 0 1 6 0v2M12 13v7M3 13h3M18 13h3"
                + "M4 7l3 2M20 7l-3 2M4 20l3-2M20 20l-3-2"
        case .docs:
            "M5 4.5A1.5 1.5 0 0 1 6.5 3H19v15H6.5A1.5 1.5 0 0 0 5 19.5zM5 19.5A1.5 1.5 0 0 0 6.5 21H19M9 7h6M9 11h4"
        case .deploy: "M12 15V4M7 9l5-5 5 5M4 15v3a2 2 0 0 0 2 2h12a2 2 0 0 0 2-2v-3"
        case .refactor: "M4 7h13M14 4l3 3-3 3M20 17H7M10 14l-3 3 3 3"
        case .research, .search: "M11 4a7 7 0 1 0 0 14a7 7 0 1 0 0-14zM20 20l-4-4"
        case .shell: "M5 7l5 5-5 5M12 17h7"
        case .account: "M12 12a4 4 0 1 0 0-8a4 4 0 1 0 0 8zM4.5 20a7.5 7.5 0 0 1 15 0"
        case .bell: "M6 16v-5a6 6 0 0 1 12 0v5l1.5 2h-15zM10 20.5a2 2 0 0 0 4 0"
        case .check: "M5 12.5l4.5 4.5L19 7"
        case .chevronDown: "M6 9l6 6 6-6"
        case .chevronRight: "M9 6l6 6-6 6"
        case .clock: "M12 4a8 8 0 1 0 0 16a8 8 0 1 0 0-16zM12 8v4l3 2"
        case .close: "M6 6l12 12M18 6L6 18"
        case .copy: "M8 8h11v11H8zM16 8V5H5v11h3"
        case .external: "M14 4h6v6M20 4l-9 9M18 14v5H5V6h5"
        case .filter: "M4 5h16l-6 7.5V19l-4 1.5v-8z"
        case .folder: "M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2z"
        case .folderPlus: "M3 7a2 2 0 0 1 2-2h4l2 2h8a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2H5a2 2 0 0 1-2-2zM12 10v6M9 13h6"
        case .gitBranch:
            "M6 4a2 2 0 1 0 0 4a2 2 0 1 0 0-4zM6 16a2 2 0 1 0 0 4a2 2 0 1 0 0-4zM18 6a2 2 0 1 0 0 4a2 2 0 1 0 0-4z"
                + "M6 8v8M18 10v1a4 4 0 0 1-4 4H8"
        case .hive: "M12 2.8l8 4.6v9.2l-8 4.6-8-4.6V7.4z"
        case .inspector: "M4 5h16v14H4zM15 5v14"
        case .key: "M8 11a4 4 0 1 0 0 8a4 4 0 1 0 0-8zM11 12l9-9M17 6l3 3"
        case .model: "M7 7h10v10H7zM10 3v4M14 3v4M10 17v4M14 17v4M3 10h4M3 14h4M17 10h4M17 14h4"
        case .more:
            "M5 10.4a1.6 1.6 0 1 0 0 3.2a1.6 1.6 0 1 0 0-3.2zM12 10.4a1.6 1.6 0 1 0 0 3.2a1.6 1.6 0 1 0 0-3.2z"
                + "M19 10.4a1.6 1.6 0 1 0 0 3.2a1.6 1.6 0 1 0 0-3.2z"
        case .play: "M8 5.5l11 6.5-11 6.5z"
        case .plus: "M12 5v14M5 12h14"
        case .restart: "M20 12a8 8 0 1 1-2.34-5.66M20 4v5h-5"
        case .send: "M12 19V5M6 11l6-6 6 6"
        case .settings:
            "M4 6h9M17 6h3M4 12h3M11 12h9M4 18h11M19 18h1M15 4a2 2 0 1 0 0 4a2 2 0 1 0 0-4z"
                + "M9 10a2 2 0 1 0 0 4a2 2 0 1 0 0-4zM17 16a2 2 0 1 0 0 4a2 2 0 1 0 0-4z"
        case .shieldAlert: "M12 3l8 3v6c0 4.5-3.4 8-8 9-4.6-1-8-4.5-8-9V6zM12 8v5M12 16h0"
        case .sidebar: "M4 5h16v14H4zM9 5v14"
        case .splitHorizontal: "M4 5h16v14H4zM4 12h16"
        case .splitVertical: "M4 5h16v14H4zM12 5v14"
        case .stop: "M7 7h10v10H7z"
        case .pause: "M9 5v14M15 5v14"
        }
    }

    /// The outline of the icon scaled into `rect`.
    func path(in rect: CGRect) -> Path {
        let scale = min(rect.width, rect.height) / 24
        return SVGPath.path(pathData)
            .applying(CGAffineTransform(scaleX: scale, y: scale))
            .offsetBy(dx: rect.minX, dy: rect.minY)
    }
}

/// Draws a ``KovanIcon`` the way the design system draws it: 1.75 stroke on the 24 grid, round caps and
/// joins, no fill (`more` is three filled dots). The colour comes from the foreground style, so a
/// template-style tint from a token works everywhere.
public struct IconView: View {
    /// Stroke width of an icon on the 24 grid.
    public static let defaultLineWidth: CGFloat = 1.75
    /// Stroke width of the 12-point chevrons and arrows.
    public static let arrowLineWidth: CGFloat = 2.4

    private let icon: KovanIcon
    private let size: CGFloat
    private let lineWidth: CGFloat

    /// Creates an icon view.
    /// - Parameters:
    ///   - icon: the icon to draw.
    ///   - size: side length in points.
    ///   - lineWidth: stroke width on the 24-point design grid; 1.75 except 2.4 for 12-point arrows.
    public init(_ icon: KovanIcon, size: CGFloat = KovanSize.icon, lineWidth: CGFloat = IconView.defaultLineWidth) {
        self.icon = icon
        self.size = size
        self.lineWidth = lineWidth
    }

    /// The view hierarchy.
    public var body: some View {
        Group {
            if icon.isFilled {
                IconShape(icon: icon).fill()
            } else {
                IconShape(icon: icon)
                    .stroke(
                        style: StrokeStyle(lineWidth: lineWidth * size / 24, lineCap: .round, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct IconShape: Shape {
    let icon: KovanIcon

    func path(in rect: CGRect) -> Path {
        icon.path(in: rect)
    }
}
