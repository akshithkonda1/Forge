import Foundation

/// The one-move-at-a-time flow behind the warm-up and the cooldown: which move
/// is showing, how many seconds are left, and when it is done. It has no clock
/// of its own: the screen calls `tick()` once a second and `next()` when the
/// person taps Next, so every rule here can be tested without waiting.
public struct WarmUpSession: Equatable, Sendable {
    public private(set) var moves: [WarmUpPlan.Move]
    public private(set) var index: Int
    public private(set) var remaining: Int
    public private(set) var isFinished: Bool

    public init(moves: [WarmUpPlan.Move]) {
        self.moves = moves
        self.index = 0
        self.remaining = Self.seconds(of: moves.first)
        self.isFinished = moves.isEmpty
    }

    /// The move on screen, or nil when finished.
    public var current: WarmUpPlan.Move? {
        guard !isFinished, moves.indices.contains(index) else { return nil }
        return moves[index]
    }

    /// 1-based position for "2 of 4", never past the last move.
    public var position: Int { min(index + 1, max(moves.count, 1)) }

    public enum Change: Equatable, Sendable {
        /// Seconds went down; same move.
        case counting
        /// Moved on to the next move.
        case movedOn
        /// That was the last move.
        case finished
        /// Already finished, nothing changed.
        case none
    }

    /// One second passed.
    @discardableResult
    public mutating func tick() -> Change {
        guard !isFinished else { return .none }
        if remaining > 1 {
            remaining -= 1
            return .counting
        }
        return next()
    }

    /// Skip to the next move, or finish after the last one.
    @discardableResult
    public mutating func next() -> Change {
        guard !isFinished else { return .none }
        if index + 1 < moves.count {
            index += 1
            remaining = Self.seconds(of: moves[index])
            return .movedOn
        }
        isFinished = true
        remaining = 0
        return .finished
    }

    /// A move always shows for at least a second, so a zero never skips itself.
    private static func seconds(of move: WarmUpPlan.Move?) -> Int {
        max(1, move?.seconds ?? 0)
    }
}
