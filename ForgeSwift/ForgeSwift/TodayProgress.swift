import Foundation
import ForgeCore

/// Today's Progress — how the day is filling in, not a medical score.
///
/// Outer ring + score are Home chrome (`ForgeProgressRing`). Nest stays
/// the brand mark (`AriaNestGeometry`). This snapshot is the day itself:
/// sleep, train, water, movement, habits. Readiness is vibe tint + label.
/// Motivation: almost-there is visible, misses stay forward-looking.
enum TodayProgress {
    struct Track: Identifiable, Equatable {
        let id: String
        let title: String
        let detail: String
        let icon: String
        let done: Bool
    }

    struct Snapshot: Equatable {
        var percent: Int
        var completed: Int
        var total: Int
        var tracks: [Track]
        var vibeScore: Int
        var vibeLabel: String
        var vibeLine: String

        var empty: Bool { completed == 0 }
        var remaining: Int { max(0, total - completed) }
        var almostThere: Bool {
            HomeReadinessTokens.isAlmostThere(percent: percent, remaining: remaining)
        }
        var closed: Bool { HomeReadinessTokens.isClosed(percent) }
        var closingTrackID: String? {
            guard remaining == HomeReadinessTokens.closingRemaining else { return nil }
            return tracks.first(where: { !$0.done })?.id
        }
        var nextOpenTrack: Track? { tracks.first(where: { !$0.done }) }

        private var vibeSpoken: String {
            vibeScore > 0
                ? "Readiness vibe \(vibeScore) out of 100, \(vibeLabel)."
                : "Readiness not measured yet."
        }

        var voiceOverLabel: String {
            if empty {
                return "Today's progress 0 out of 100. Nothing logged yet. \(vibeSpoken) \(vibeLine)"
            }
            if almostThere, let next = nextOpenTrack {
                return "Today's progress \(percent) out of 100. \(completed) of \(total) tracks done. One left: \(next.title). \(vibeSpoken) \(vibeLine)"
            }
            return "Today's progress \(percent) out of 100. \(completed) of \(total) tracks done. \(vibeSpoken) \(vibeLine)"
        }
    }

    struct Input: Equatable {
        var readiness: Int
        var sleepHours: Double?
        var didTrain: Bool
        var isWorkoutActive: Bool
        var hasSession: Bool
        var waterGlasses: Double
        var steps: Int
        var habitDone: Int
        var habitTotal: Int
        var hasLifeSignal: Bool
    }

    static let trackCount = 5
    static let headerTitle = "TODAY'S PROGRESS"
    static let emptyLine = "Nothing logged yet — that's fine."
    static let closedLine = "Ring closed. That's who you are."
    static let bannedPhrases = HomeReadinessTokens.bannedSurfacePhrases

    static func snapshot(_ input: Input) -> Snapshot {
        let sleep = sleepTrack(hours: input.sleepHours)
        let train = trainTrack(
            didTrain: input.didTrain,
            active: input.isWorkoutActive,
            hasSession: input.hasSession
        )
        let water = waterTrack(glasses: input.waterGlasses)
        let move = moveTrack(steps: input.steps)
        let habits = habitTrack(done: input.habitDone, total: input.habitTotal)
        let tracks = [sleep, train, water, move, habits]
        let completed = tracks.filter(\.done).count
        let percent = Int((Double(completed) / Double(tracks.count) * 100).rounded())
        let vibe = min(max(input.readiness, 0), 100)
        let remaining = max(0, tracks.count - completed)
        return Snapshot(
            percent: percent,
            completed: completed,
            total: tracks.count,
            tracks: tracks,
            vibeScore: vibe,
            vibeLabel: vibe > 0 ? HomeReadiness.label(vibe) : noScoreLabel,
            vibeLine: vibeLine(
                score: vibe,
                empty: completed == 0,
                hasLife: input.hasLifeSignal,
                remaining: remaining,
                percent: percent
            )
        )
    }

    /// Chip label when readiness was not measured — steel, never Low red.
    static let noScoreLabel = "No score"

    static func closingLine(score: Int) -> String {
        switch score {
        case 85...: return "One track left. Close the ring."
        case 70..<85: return "One track left. Finish what's open."
        default: return "One lighter track left. Closing still counts."
        }
    }

    static func vibeLine(
        score: Int,
        empty: Bool,
        hasLife: Bool,
        remaining: Int = 5,
        percent: Int = 0
    ) -> String {
        if empty && !hasLife {
            return emptyLine
        }
        if HomeReadinessTokens.isClosed(percent) && !empty {
            return closedLine
        }
        if HomeReadinessTokens.isAlmostThere(percent: percent, remaining: remaining) && !empty {
            return closingLine(score: score)
        }
        if score <= 0 {
            return empty
                ? "No readiness read yet. The day is still open."
                : "No readiness read yet. Keep stacking the day."
        }
        switch score {
        case 85...:
            return empty
                ? "You look ready — you're someone who trains."
                : "Peak vibe. Keep the day honest."
        case 70..<85:
            return empty
                ? "Solid vibe. A real session still fits."
                : "Good vibe. Finish what's open, skip the extras."
        case 50..<70:
            return empty
                ? "Fair vibe. Keep today light and honest."
                : "Fair vibe. Protect the easy pieces."
        default:
            return empty
                ? "A lighter win still counts. The day is open."
                : "A lighter win still makes you someone who showed up."
        }
    }

    private static func sleepTrack(hours: Double?) -> Track {
        if let hours, hours > 0 {
            return Track(
                id: "sleep",
                title: "Sleep",
                detail: String(format: "%.1fh in", hours),
                icon: "moon.fill",
                done: true
            )
        }
        return Track(id: "sleep", title: "Sleep", detail: "Not in yet", icon: "moon.fill", done: false)
    }

    private static func trainTrack(didTrain: Bool, active: Bool, hasSession: Bool) -> Track {
        if didTrain {
            return Track(id: "train", title: "Train", detail: "Logged today", icon: "checkmark", done: true)
        }
        if active {
            return Track(id: "train", title: "Train", detail: "In session", icon: "figure.strengthtraining.traditional", done: true)
        }
        if hasSession {
            return Track(id: "train", title: "Train", detail: "On the board", icon: "dumbbell.fill", done: false)
        }
        return Track(id: "train", title: "Train", detail: "Not yet", icon: "dumbbell.fill", done: false)
    }

    private static func waterTrack(glasses: Double) -> Track {
        if glasses > 0 {
            return Track(
                id: "water",
                title: "Water",
                detail: String(format: "%.1f glasses", glasses),
                icon: "drop.fill",
                done: true
            )
        }
        return Track(id: "water", title: "Water", detail: "Not logged", icon: "drop.fill", done: false)
    }

    private static func moveTrack(steps: Int) -> Track {
        if steps > 0 {
            return Track(id: "move", title: "Move", detail: steps.formatted(), icon: "figure.walk", done: true)
        }
        return Track(id: "move", title: "Move", detail: "No steps yet", icon: "figure.walk", done: false)
    }

    private static func habitTrack(done: Int, total: Int) -> Track {
        if total <= 0 {
            return Track(id: "habits", title: "Habits", detail: "Open Lifestyle", icon: "leaf.fill", done: false)
        }
        if done > 0 {
            return Track(id: "habits", title: "Habits", detail: "\(done)/\(total) done", icon: "leaf.fill", done: true)
        }
        return Track(id: "habits", title: "Habits", detail: "0/\(total) done", icon: "leaf.fill", done: false)
    }
}

@MainActor
extension TodayProgress.Input {
    static func from(store: AppStore, waterGlasses: Double, habits: [DailyHabit]) -> TodayProgress.Input {
        let hours = SleepData.lastNight(in: store.health.sleepData)?.totalHours
            ?? (store.health.dailyMetrics.totalSleep > 0 ? Double(store.health.dailyMetrics.totalSleep) / 60.0 : nil)
        return TodayProgress.Input(
            readiness: store.health.readiness.overall,
            sleepHours: hours,
            didTrain: store.didTrainToday,
            isWorkoutActive: store.workout.isWorkoutActive,
            hasSession: store.workout.todayWorkout != nil,
            waterGlasses: waterGlasses,
            steps: store.health.dailyMetrics.steps,
            habitDone: habits.filter(\.done).count,
            habitTotal: habits.count,
            hasLifeSignal: store.hasMeaningfulLifeSignal
        )
    }
}
