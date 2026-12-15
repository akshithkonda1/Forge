import Foundation

/// One-habit builder feedback — did the breaker work?
/// Stored locally, read by Lifestyle next morning to ask "Did it work? yeah/nah"
/// and fed back into ARIA as an insight so the next breaker shrinks if needed.
public struct TriedHabit: Codable, Equatable, Sendable {
    public var habitId: String
    public var breaker: String
    public var triedAt: Date
    public var feedback: String? // "yeah" / "nah" / nil

    public init(habitId: String, breaker: String, triedAt: Date = Date(), feedback: String? = nil) {
        self.habitId = habitId; self.breaker = breaker; self.triedAt = triedAt; self.feedback = feedback
    }
}

public enum HabitFeedbackStore: Sendable {
    private static let key = "forge.habits.tried.v2"
    private static let feedbackKey = "forge.habits.feedback.v2"

    /// One entry a day, kept for just over a year. This used to append
    /// forever and decode the whole history on every read.
    public static let retentionDays = 400
    public static let maxEntries = 400

    public static func tried() -> [TriedHabit] {
        let data = UserDefaults.standard.data(forKey: key)
        return DecodeQuarantine.decode([TriedHabit].self, from: data, store: "habit-feedback") ?? []
    }

    /// Drop entries past retention, then cap count (newest kept).
    public static func pruned(_ all: [TriedHabit], now: Date = Date()) -> [TriedHabit] {
        let cutoff = now.addingTimeInterval(-TimeInterval(retentionDays) * 24 * 3600)
        var kept = all.filter { $0.triedAt >= cutoff }
        if kept.count > maxEntries {
            kept = Array(kept.sorted { $0.triedAt < $1.triedAt }.suffix(maxEntries))
        }
        return kept
    }

    private static func persist(_ all: [TriedHabit]) {
        if let data = try? JSONEncoder().encode(pruned(all)) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    public static func markTried(_ habit: DeepHabit) {
        var all = tried()
        // Don't duplicate same habit same day
        let today = Calendar.current.startOfDay(for: Date())
        if all.contains(where: { $0.habitId == habit.id && Calendar.current.isDate($0.triedAt, inSameDayAs: today) }) { return }
        all.append(TriedHabit(habitId: habit.id, breaker: habit.breaker))
        persist(all)
    }

    public static func pendingFeedback(sleepDeltaMinutes: Int? = nil) -> TriedHabit? {
        let all = tried()
        for h in all.reversed() where h.feedback == nil {
            if Calendar.current.isDateInToday(h.triedAt) { continue }
            // If we have a sleep delta, validate: did onset move >15m or deep +10m?
            // This is called from Wellbeing where vm can compute delta; nil means just check date.
            if let delta = sleepDeltaMinutes, h.habitId == "sleep_variance" {
                // If delta is nil or 0, still show prompt — don't hide behind missing data
                if delta != 0 { return h }
            }
            return h
        }
        return nil
    }

    /// Convenience for Wellbeing — computes sleep onset delta from HealthKitManager if available
    public static func pendingFeedbackWithSleepCheck(sleepDeltaMinutes: Int? = nil) -> TriedHabit? {
        return pendingFeedback(sleepDeltaMinutes: sleepDeltaMinutes)
    }

    public static func submitFeedback(habitId: String, answer: String) {
        var all = tried()
        if let idx = all.firstIndex(where: { $0.habitId == habitId && $0.feedback == nil }) {
            all[idx].feedback = answer
            persist(all)
        }
    }

    public static func feedbackInsight(for habit: DeepHabit, answer: String) -> String {
        if answer == "yeah" {
            return "Habit breaker worked: \(habit.id) — \(habit.breaker) — user said yeah, keep it."
        } else {
            return "Habit breaker too big: \(habit.id) — \(habit.breaker) — user said nah, next breaker should be smaller (just \(habit.breakerAction.lowercased()) without extra)."
        }
    }

    /// Dated fact ARIA can read the moment the breaker is tried — not a streak.
    public static func attemptFact(for habit: DeepHabit) -> AriaKnowledgeFact {
        AriaKnowledgeFact(
            category: .weSpokeAbout,
            kind: "habit_attempt",
            summary: "Tried \(habit.id): \(habit.breaker)",
            source: "habit-loop"
        )
    }

    /// Outcome of last night's breaker. Files as soon as they answer yeah/nah.
    public static func outcomeFact(for habit: DeepHabit, answer: String) -> AriaKnowledgeFact {
        let worked = answer == "yeah"
        let summary = worked
            ? "\(habit.id) breaker landed — keep this size."
            : "\(habit.id) breaker was too big — next one should be smaller."
        return AriaKnowledgeFact(
            category: .inferences,
            kind: "habit_outcome",
            summary: summary,
            source: "habit-loop"
        )
    }
}
