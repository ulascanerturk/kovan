/// One step of a swipe: where the finger is, as fractions of the screen, and how long to wait before it.
public struct SwipeStep: Sendable, Equatable {
    /// What the finger does at a step.
    public enum Phase: Sendable, Equatable {
        case down
        case move
        case up
    }

    /// What the finger does.
    public var phase: Phase
    /// The horizontal position, 0…1.
    public var x: Double
    /// The vertical position, 0…1.
    public var y: Double
    /// The wait before this step, in milliseconds.
    public var delayMilliseconds: Int

    /// Creates a step.
    public init(phase: Phase, x: Double, y: Double, delayMilliseconds: Int) {
        self.phase = phase
        self.x = x
        self.y = y
        self.delayMilliseconds = delayMilliseconds
    }
}

/// Turns "a finger from here to there in this time" into touch events (design §15.16).
///
/// The simulator's input function gives no event for a move that follows the previous one within 16 ms,
/// so moves are spaced by ``interval``.
public enum SwipePlan {
    /// The time between two moves, in milliseconds: just over the simulator's own limit.
    public static let interval = 17
    /// The longest swipe, in milliseconds.
    public static let longest = 2000

    /// The steps of a swipe: down at the start, moves in between, up at the end.
    public static func steps(
        fromX: Double, fromY: Double, toX: Double, toY: Double, milliseconds: Int
    ) -> [SwipeStep] {
        func clamp(_ value: Double) -> Double { value.isFinite ? min(max(value, 0), 1) : 0 }
        let start = (x: clamp(fromX), y: clamp(fromY))
        let end = (x: clamp(toX), y: clamp(toY))
        let duration = min(max(milliseconds, interval), longest)
        let moves = max(duration / interval, 1)
        var steps = [SwipeStep(phase: .down, x: start.x, y: start.y, delayMilliseconds: 0)]
        for index in 1...moves {
            let part = Double(index) / Double(moves)
            steps.append(
                SwipeStep(
                    phase: .move, x: start.x + (end.x - start.x) * part, y: start.y + (end.y - start.y) * part,
                    delayMilliseconds: interval))
        }
        steps.append(SwipeStep(phase: .up, x: end.x, y: end.y, delayMilliseconds: interval))
        return steps
    }
}
