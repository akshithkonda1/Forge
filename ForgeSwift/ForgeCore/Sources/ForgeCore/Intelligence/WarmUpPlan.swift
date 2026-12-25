import Foundation

/// A short, skippable warm-up built from the muscles today's session uses.
/// A light pulse-raiser first, then up to three easy moves for the areas the
/// session is about. It is a habit nudge in a friend's voice: no promises
/// about injury, and nothing in it is a prescription.
public enum WarmUpPlan {
    public enum Area: String, CaseIterable, Codable, Sendable {
        case chest, shoulders, back, arms, hips, legs, core, cardio
    }

    public struct Move: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var detail: String
        public var seconds: Int
        public var systemImage: String
    }

    /// Area moves are capped so the whole thing stays about a minute and a half.
    public static let maxAreaMoves = 3
    public static let pulseRaiser = Move(
        id: "pulse",
        title: "Easy pulse raiser",
        detail: "March or jog on the spot, easy enough to talk.",
        seconds: 30,
        systemImage: "figure.walk"
    )

    /// Areas to warm up when the session names none.
    public static let fallbackAreas: [Area] = [.shoulders, .hips]

    /// Moves for a session that works these areas, most-used first. Repeats
    /// count toward "most used"; ties keep the order they were first seen in.
    public static func make(areas: [Area]) -> [Move] {
        [pulseRaiser] + rankedAreas(areas).map(move(for:))
    }

    /// The areas a session works, most-used first, at most `maxAreaMoves` of them.
    /// Falls back to `fallbackAreas` when the session names none.
    public static func rankedAreas(_ areas: [Area]) -> [Area] {
        var order: [Area] = []
        var counts: [Area: Int] = [:]
        for area in areas {
            if counts[area] == nil { order.append(area) }
            counts[area, default: 0] += 1
        }
        if order.isEmpty { order = fallbackAreas }
        let ranked = order.enumerated().sorted { lhs, rhs in
            let l = counts[lhs.element] ?? 0
            let r = counts[rhs.element] ?? 0
            return l != r ? l > r : lhs.offset < rhs.offset
        }.map(\.element)
        return Array(ranked.prefix(maxAreaMoves))
    }

    public static func totalSeconds(_ moves: [Move]) -> Int {
        moves.reduce(0) { $0 + $1.seconds }
    }

    public static func move(for area: Area) -> Move {
        switch area {
        case .chest:
            return Move(id: "chest", title: "Chest opener",
                        detail: "Arms wide, squeeze your shoulder blades together, then let go.",
                        seconds: 20, systemImage: "figure.arms.open")
        case .shoulders:
            return Move(id: "shoulders", title: "Arm circles",
                        detail: "Big, slow circles forward, then back.",
                        seconds: 20, systemImage: "figure.mixed.cardio")
        case .back:
            return Move(id: "back", title: "Cat-cow",
                        detail: "On hands and knees, round your back, then arch it. Go slowly.",
                        seconds: 20, systemImage: "figure.flexibility")
        case .arms:
            return Move(id: "arms", title: "Wrist and elbow circles",
                        detail: "Loosen up the wrists, then bend and straighten the elbows.",
                        seconds: 20, systemImage: "hand.raised")
        case .hips:
            return Move(id: "hips", title: "Hip circles",
                        detail: "Draw big, slow circles with one knee, then switch.",
                        seconds: 20, systemImage: "figure.cooldown")
        case .legs:
            return Move(id: "legs", title: "Easy squats",
                        detail: "Slow, shallow squats, only as deep as feels easy.",
                        seconds: 20, systemImage: "figure.strengthtraining.functional")
        case .core:
            return Move(id: "core", title: "Gentle twists",
                        detail: "Feet planted, turn side to side with loose arms.",
                        seconds: 20, systemImage: "figure.core.training")
        case .cardio:
            return Move(id: "cardio", title: "High-knee march",
                        detail: "Lift the knees a little higher each time.",
                        seconds: 20, systemImage: "figure.run")
        }
    }
}
