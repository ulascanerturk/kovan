import SwiftUI

/// The Kovan mark (`kovan-mark.svg`): a honey hexagon with the `>_` prompt in `on-honey`. Drawn on the
/// design's 64-unit grid. Never rotate, tint or shadow it; keep a clear space of a quarter of its
/// width around it and use it at 16 pt or larger.
struct LogoMark: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width, size.height) / 64
            context.drawLayer { layer in
                layer.scaleBy(x: scale, y: scale)
                LogoGeometry.drawMark(in: &layer)
            }
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The lower-case "kovan" wordmark (`kovan-wordmark-on-dark.svg`), a 138 × 46 stroke drawing in `ink`.
struct KovanWordmark: View {
    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 138, size.height / 46)
            context.drawLayer { layer in
                layer.scaleBy(x: scale, y: scale)
                LogoGeometry.drawWordmark(in: &layer)
            }
        }
        .aspectRatio(138.0 / 46.0, contentMode: .fit)
        .accessibilityHidden(true)
    }
}

/// The horizontal lockup (`kovan-lockup-on-dark.svg`, 206 × 52): mark and wordmark. The smallest
/// lockup is 80 pt wide.
struct KovanLockup: View {
    /// Smallest allowed width of the lockup.
    static let minimumWidth: CGFloat = 80

    /// Height of the mark; the wordmark and the gap follow proportionally.
    var markHeight: CGFloat = 20

    var body: some View {
        let scale = markHeight / 52
        let width = max(206 * scale, Self.minimumWidth)
        let factor = width / 206
        Canvas { context, _ in
            context.drawLayer { layer in
                layer.scaleBy(x: factor, y: factor)
                layer.drawLayer { markLayer in
                    markLayer.scaleBy(x: 0.8125, y: 0.8125)
                    LogoGeometry.drawMark(in: &markLayer)
                }
                layer.translateBy(x: 66, y: 3)
                LogoGeometry.drawWordmark(in: &layer)
            }
        }
        .frame(width: width, height: 52 * factor)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(kv: "logo.accessibility"))
    }
}

private enum LogoGeometry {
    static let hexagon = SVGPath.path("M32 5 L55.38 18.5 L55.38 45.5 L32 59 L8.62 45.5 L8.62 18.5Z")
    static let prompt = SVGPath.path("M21.5 23.5l9 8.5-9 8.5M34.5 41h9")
    static let wordmark = SVGPath.path(
        "M4 6v34M19 18L4 31M10 26l10 14 M38 18a11 11 0 1 0 0 22a11 11 0 1 0 0-22z M56 18l10 22 10-22 "
            + "M93 18a11 11 0 1 0 0 22a11 11 0 1 0 0-22z M104 18v22 M114 40V18M114 28a9 9 0 0 1 18 0v12")

    static func drawMark(in context: inout GraphicsContext) {
        let round = { (width: CGFloat) in StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round) }
        context.fill(hexagon, with: .color(KovanColor.honey))
        context.stroke(hexagon, with: .color(KovanColor.honey), style: StrokeStyle(lineWidth: 6, lineJoin: .round))
        context.stroke(prompt, with: .color(KovanColor.onHoney), style: round(5))
    }

    static func drawWordmark(in context: inout GraphicsContext) {
        context.stroke(
            wordmark, with: .color(KovanColor.ink),
            style: StrokeStyle(lineWidth: 5.5, lineCap: .round, lineJoin: .round))
    }
}
