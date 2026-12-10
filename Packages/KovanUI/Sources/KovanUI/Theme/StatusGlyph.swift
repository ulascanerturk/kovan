import KovanCore
import SwiftUI

/// The five status shapes of the design system (`Assets › Status`); the shape, not only the colour,
/// tells the status.
public enum StatusShape: Sendable, Equatable {
    /// Filled circle: the agent is working.
    case running
    /// Filled hexagon: the agent waits for approval or input.
    case waiting
    /// Ring: the turn finished and has not been seen.
    case done
    /// Diamond: the turn or command failed.
    case failed
    /// Small dot: nothing to report.
    case idle

    /// The shape of a session status.
    public init(_ status: SessionStatus) {
        switch status {
        case .running, .starting: self = .running
        case .awaitingApproval, .awaitingInput: self = .waiting
        case .completed: self = .done
        case .failed: self = .failed
        case .idle, .exited: self = .idle
        }
    }

    /// The `status-*` colour of the shape.
    var color: Color {
        switch self {
        case .running: KovanColor.statusRunning
        case .waiting: KovanColor.statusWaiting
        case .done: KovanColor.statusDone
        case .failed: KovanColor.statusFailed
        case .idle: KovanColor.statusIdle
        }
    }

    /// The outline on the 16-unit grid, `nil` for the circles.
    fileprivate var polygon: [CGPoint]? {
        switch self {
        case .waiting:
            [
                CGPoint(x: 8, y: 2.8), CGPoint(x: 12.5, y: 5.4), CGPoint(x: 12.5, y: 10.6),
                CGPoint(x: 8, y: 13.2), CGPoint(x: 3.5, y: 10.6), CGPoint(x: 3.5, y: 5.4),
            ]
        case .failed:
            [CGPoint(x: 8, y: 2.8), CGPoint(x: 13.2, y: 8), CGPoint(x: 8, y: 13.2), CGPoint(x: 2.8, y: 8)]
        case .running, .done, .idle: nil
        }
    }
}

/// A status glyph: the shape of the status in its colour on the design's 16-unit grid. A running
/// glyph pulses (opacity 1 → .3, 1.6 s) unless Reduce Motion is on.
struct StatusGlyph: View {
    let shape: StatusShape
    var size: CGFloat = 12
    var pulses = false

    @State private var dimmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ status: SessionStatus, size: CGFloat = 12, pulses: Bool? = nil) {
        self.init(shape: StatusShape(status), size: size, pulses: pulses ?? (status == .running))
    }

    init(shape: StatusShape, size: CGFloat = 12, pulses: Bool = false) {
        self.shape = shape
        self.size = size
        self.pulses = pulses
    }

    var body: some View {
        Canvas { context, canvasSize in
            let scale = min(canvasSize.width, canvasSize.height) / 16
            let color = shape.color
            switch shape {
            case .running:
                context.fill(circle(r: 4.5, scale: scale), with: .color(color))
            case .idle:
                context.fill(circle(r: 3, scale: scale), with: .color(color))
            case .done:
                context.stroke(circle(r: 4, scale: scale), with: .color(color), lineWidth: 2 * scale)
            case .waiting, .failed:
                guard let points = shape.polygon else { return }
                var path = Path()
                path.addLines(points.map { CGPoint(x: $0.x * scale, y: $0.y * scale) })
                path.closeSubpath()
                context.fill(path, with: .color(color))
                context.stroke(
                    path, with: .color(color),
                    style: StrokeStyle(lineWidth: (shape == .waiting ? 1.2 : 1) * scale, lineJoin: .round))
            }
        }
        .frame(width: size, height: size)
        .opacity(pulses && dimmed ? 0.3 : 1)
        .onAppear { animate() }
        .onChange(of: pulses) { animate() }
        .onChange(of: reduceMotion) { animate() }
        .accessibilityHidden(true)
    }

    private func circle(r radius: CGFloat, scale: CGFloat) -> Path {
        Path(
            ellipseIn: CGRect(
                x: (8 - radius) * scale, y: (8 - radius) * scale, width: 2 * radius * scale,
                height: 2 * radius * scale))
    }

    private func animate() {
        guard pulses, !reduceMotion else {
            withAnimation(nil) { dimmed = false }
            return
        }
        // 1.6 s cycle: 1 → .3 over the first half, back over the second.
        withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dimmed = true }
    }
}
