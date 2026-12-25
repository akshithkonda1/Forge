import Foundation

/// A short, skippable cooldown after a session: a few easy holds for the
/// muscles that did the work, then slow breathing. It is a habit nudge in a
/// friend's voice. It promises nothing about soreness or injury and is not a
/// prescription.
public enum CooldownPlan {
    public typealias Area = WarmUpPlan.Area
    public typealias Move = WarmUpPlan.Move

    public static let breathing = Move(
        id: "breathe",
        title: "Slow breathing",
        detail: "In through the nose for four, out for six. Let your shoulders drop.",
        seconds: 30,
        systemImage: "wind"
    )

    /// Easy holds for the areas the session worked (most-used first), then breathing.
    public static func make(areas: [Area]) -> [Move] {
        WarmUpPlan.rankedAreas(areas).map(hold(for:)) + [breathing]
    }

    /// Holds for the areas that carried the most load, so a chest-heavy session
    /// opens on the chest even if more small muscles were used elsewhere.
    /// Loads for the same area add up; non-finite or non-positive loads are ignored.
    public static func make(loads: [(area: Area, load: Double)]) -> [Move] {
        var order: [Area] = []
        var total: [Area: Double] = [:]
        for entry in loads where entry.load.isFinite && entry.load > 0 {
            if total[entry.area] == nil { order.append(entry.area) }
            total[entry.area, default: 0] += entry.load
        }
        let ranked = order.enumerated().sorted { lhs, rhs in
            let l = total[lhs.element] ?? 0
            let r = total[rhs.element] ?? 0
            return l != r ? l > r : lhs.offset < rhs.offset
        }.map(\.element)
        guard !ranked.isEmpty else { return make(areas: []) }
        return Array(ranked.prefix(WarmUpPlan.maxAreaMoves)).map(hold(for:)) + [breathing]
    }

    public static func totalSeconds(_ moves: [Move]) -> Int { WarmUpPlan.totalSeconds(moves) }

    public static func hold(for area: Area) -> Move {
        switch area {
        case .chest:
            return Move(id: "chest", title: "Doorway chest stretch",
                        detail: "Forearm on a doorframe, turn gently away. Ease in, never force it.",
                        seconds: 30, systemImage: "figure.arms.open")
        case .shoulders:
            return Move(id: "shoulders", title: "Cross-body shoulder hold",
                        detail: "Bring one arm across your chest and hold it close. Switch halfway.",
                        seconds: 30, systemImage: "figure.mixed.cardio")
        case .back:
            return Move(id: "back", title: "Child's pose",
                        detail: "Knees wide, sit back, arms long in front of you.",
                        seconds: 30, systemImage: "figure.flexibility")
        case .arms:
            return Move(id: "arms", title: "Arm and wrist release",
                        detail: "Straighten an arm, gently draw the fingers back, then switch.",
                        seconds: 30, systemImage: "hand.raised")
        case .hips:
            return Move(id: "hips", title: "Figure-four hold",
                        detail: "Lying down, cross an ankle over the opposite knee and hold. Switch halfway.",
                        seconds: 30, systemImage: "figure.cooldown")
        case .legs:
            return Move(id: "legs", title: "Standing quad and calf hold",
                        detail: "Hold a wall for balance, draw a heel toward you, then step into a calf stretch.",
                        seconds: 30, systemImage: "figure.strengthtraining.functional")
        case .core:
            return Move(id: "core", title: "Easy cobra",
                        detail: "Lie face down, press up on your forearms, and breathe.",
                        seconds: 30, systemImage: "figure.core.training")
        case .cardio:
            return Move(id: "cardio", title: "Easy walk",
                        detail: "Walk in a slow circle until your breathing settles.",
                        seconds: 30, systemImage: "figure.walk")
        }
    }
}
