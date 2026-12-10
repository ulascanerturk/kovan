import SwiftUI

/// Converts SVG path data (the `d` attribute) into a `Path`.
///
/// Supports the commands the design's icons use: `M L H V C S Q T A Z` in absolute and relative form.
/// Malformed data yields the path parsed so far; it never traps.
enum SVGPath {
    static func path(_ data: String) -> Path {
        var builder = Builder()
        var scanner = Scanner(data)
        var command: Character = "M"
        while !scanner.isAtEnd {
            if let next = scanner.command() {
                command = next
            } else if !scanner.hasNumber {
                break
            }
            guard builder.apply(command, &scanner) else { break }
            // After a move-to, further coordinate pairs are implicit line-tos.
            if command == "M" { command = "L" } else if command == "m" { command = "l" }
        }
        return builder.path
    }

    private struct Scanner {
        private let characters: [Character]
        private var index = 0

        init(_ text: String) {
            characters = Array(text)
        }

        var isAtEnd: Bool {
            mutating get {
                skipSeparators()
                return index >= characters.count
            }
        }

        var hasNumber: Bool {
            mutating get {
                skipSeparators()
                guard index < characters.count else { return false }
                let character = characters[index]
                return character.isNumber || character == "-" || character == "+" || character == "."
            }
        }

        private mutating func skipSeparators() {
            while index < characters.count,
                characters[index] == " " || characters[index] == "," || characters[index].isNewline
            {
                index += 1
            }
        }

        mutating func command() -> Character? {
            skipSeparators()
            guard index < characters.count, characters[index].isLetter, characters[index] != "e" else { return nil }
            defer { index += 1 }
            return characters[index]
        }

        mutating func number() -> CGFloat? {
            skipSeparators()
            let start = index
            if index < characters.count, characters[index] == "-" || characters[index] == "+" { index += 1 }
            var seenDot = false
            while index < characters.count {
                let character = characters[index]
                if character.isNumber {
                    index += 1
                } else if character == ".", !seenDot {
                    seenDot = true
                    index += 1
                } else {
                    break
                }
            }
            guard index > start, let value = Double(String(characters[start..<index])) else {
                index = start
                return nil
            }
            return CGFloat(value)
        }

        /// A flag of an arc command: a single `0` or `1`, possibly not separated from the next number.
        mutating func flag() -> Bool? {
            skipSeparators()
            guard index < characters.count, characters[index] == "0" || characters[index] == "1" else { return nil }
            defer { index += 1 }
            return characters[index] == "1"
        }

        mutating func point() -> CGPoint? {
            guard let x = number(), let y = number() else { return nil }
            return CGPoint(x: x, y: y)
        }
    }

    private struct Builder {
        var path = Path()
        private var current = CGPoint.zero
        private var start = CGPoint.zero
        private var lastControl: CGPoint?

        mutating func apply(_ command: Character, _ scanner: inout Scanner) -> Bool {
            let relative = command.isLowercase
            let name = Character(command.uppercased())
            if "CSQT".contains(name) {
                return applyCurve(name, relative, &scanner)
            }
            lastControl = nil
            switch name {
            case "M":
                guard let point = scanner.point() else { return false }
                current = resolve(point, relative)
                start = current
                path.move(to: current)
            case "L":
                guard let point = scanner.point() else { return false }
                current = resolve(point, relative)
                path.addLine(to: current)
            case "H":
                guard let x = scanner.number() else { return false }
                current.x = relative ? current.x + x : x
                path.addLine(to: current)
            case "V":
                guard let y = scanner.number() else { return false }
                current.y = relative ? current.y + y : y
                path.addLine(to: current)
            case "A":
                guard let radiusX = scanner.number(), let radiusY = scanner.number(), let rotation = scanner.number(),
                    let largeArc = scanner.flag(), let sweep = scanner.flag(), let end = scanner.point()
                else { return false }
                let target = resolve(end, relative)
                addArc(
                    to: target, radii: CGSize(width: radiusX, height: radiusY), rotation: rotation,
                    largeArc: largeArc, sweep: sweep)
                current = target
            case "Z":
                path.closeSubpath()
                current = start
            default:
                return false
            }
            return true
        }

        private func resolve(_ point: CGPoint, _ relative: Bool) -> CGPoint {
            relative ? CGPoint(x: current.x + point.x, y: current.y + point.y) : point
        }

        /// Cubic and quadratic curves, including the "smooth" forms that reflect the previous control point.
        private mutating func applyCurve(_ name: Character, _ relative: Bool, _ scanner: inout Scanner) -> Bool {
            let isCubic = name == "C" || name == "S"
            let isSmooth = name == "S" || name == "T"
            var first = reflectedControl()
            if !isSmooth {
                guard let point = scanner.point() else { return false }
                first = resolve(point, relative)
            }
            var second = first
            if isCubic {
                guard let point = scanner.point() else { return false }
                second = resolve(point, relative)
            }
            guard let end = scanner.point() else { return false }
            let target = resolve(end, relative)
            if isCubic {
                path.addCurve(to: target, control1: first, control2: second)
            } else {
                path.addQuadCurve(to: target, control: first)
            }
            lastControl = second
            current = target
            return true
        }

        private func reflectedControl() -> CGPoint {
            guard let lastControl else { return current }
            return CGPoint(x: 2 * current.x - lastControl.x, y: 2 * current.y - lastControl.y)
        }

        /// Elliptical arc from the current point, converted from SVG's endpoint form to cubic curves.
        private mutating func addArc(to end: CGPoint, radii: CGSize, rotation: CGFloat, largeArc: Bool, sweep: Bool) {
            var radiusX = abs(radii.width)
            var radiusY = abs(radii.height)
            guard radiusX > 0, radiusY > 0, end != current else {
                path.addLine(to: end)
                return
            }
            let phi = rotation * .pi / 180
            let (cosPhi, sinPhi) = (cos(phi), sin(phi))
            let dx = (current.x - end.x) / 2
            let dy = (current.y - end.y) / 2
            let x1 = cosPhi * dx + sinPhi * dy
            let y1 = -sinPhi * dx + cosPhi * dy
            let lambda = (x1 * x1) / (radiusX * radiusX) + (y1 * y1) / (radiusY * radiusY)
            if lambda > 1 {
                radiusX *= lambda.squareRoot()
                radiusY *= lambda.squareRoot()
            }
            let numerator =
                radiusX * radiusX * radiusY * radiusY - radiusX * radiusX * y1 * y1 - radiusY * radiusY * x1 * x1
            let denominator = radiusX * radiusX * y1 * y1 + radiusY * radiusY * x1 * x1
            var factor = denominator == 0 ? 0 : (max(numerator, 0) / denominator).squareRoot()
            if largeArc == sweep { factor = -factor }
            let centerX1 = factor * radiusX * y1 / radiusY
            let centerY1 = -factor * radiusY * x1 / radiusX
            let center = CGPoint(
                x: cosPhi * centerX1 - sinPhi * centerY1 + (current.x + end.x) / 2,
                y: sinPhi * centerX1 + cosPhi * centerY1 + (current.y + end.y) / 2
            )
            let startAngle = atan2((y1 - centerY1) / radiusY, (x1 - centerX1) / radiusX)
            var delta = atan2((-y1 - centerY1) / radiusY, (-x1 - centerX1) / radiusX) - startAngle
            if sweep, delta < 0 { delta += 2 * .pi } else if !sweep, delta > 0 { delta -= 2 * .pi }

            let segments = max(Int((abs(delta) / (.pi / 2)).rounded(.up)), 1)
            let step = delta / CGFloat(segments)
            let handle = 4 / 3 * tan(step / 4)
            var angle = startAngle
            func point(_ theta: CGFloat, _ offsetX: CGFloat = 0, _ offsetY: CGFloat = 0) -> CGPoint {
                let x = radiusX * (cos(theta) + offsetX)
                let y = radiusY * (sin(theta) + offsetY)
                return CGPoint(x: center.x + cosPhi * x - sinPhi * y, y: center.y + sinPhi * x + cosPhi * y)
            }
            for _ in 0..<segments {
                let next = angle + step
                let control1 = point(angle, -handle * sin(angle), handle * cos(angle))
                let control2 = point(next, handle * sin(next), -handle * cos(next))
                path.addCurve(to: point(next), control1: control1, control2: control2)
                angle = next
            }
        }
    }
}
