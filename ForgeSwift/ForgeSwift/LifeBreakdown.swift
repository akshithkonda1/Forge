import Foundation
import ForgeCore

/// Life → Optimize: how someone's life is right now, broken into areas, each
/// with where they are and the one change that would help most. Built from
/// what ARIA already knows: the user's own targets, Apple Health, the weekly
/// plan, today's habits, ARIA's habit-loop read and the people they've named.
///
/// Pure: no stores, no clock. `LifeBreakdownInput` carries everything, so
/// every line here is testable and nothing is invented when data is missing.
enum LifeArea: String, CaseIterable, Identifiable {
    case sleep, training, food, stress, habits, people

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sleep: return "Sleep"
        case .training: return "Training"
        case .food: return "Food"
        case .stress: return "Stress"
        case .habits: return "Habits"
        case .people: return "People"
        }
    }

    var icon: String {
        switch self {
        case .sleep: return "moon.zzz.fill"
        case .training: return "figure.strengthtraining.traditional"
        case .food: return "fork.knife"
        case .stress: return "waveform.path.ecg"
        case .habits: return "checklist"
        case .people: return "person.2.fill"
        }
    }
}

/// Where an area stands. Ordered: the first is where to start.
enum LifeAreaLevel: Int, Comparable {
    case focus = 0, close, onTrack, noData

    static func < (lhs: LifeAreaLevel, rhs: LifeAreaLevel) -> Bool { lhs.rawValue < rhs.rawValue }

    /// No guilt words: an area that needs work is a focus, not a failure.
    var label: String {
        switch self {
        case .focus: return "Focus"
        case .close: return "Close"
        case .onTrack: return "On track"
        case .noData: return "No data yet"
        }
    }
}

struct LifeAreaRead: Identifiable, Equatable {
    let area: LifeArea
    let level: LifeAreaLevel
    /// Where you are, in numbers when there are numbers.
    let now: String
    /// The one change that would help most.
    let change: String

    var id: String { area.rawValue }
}

struct LifeBreakdownInput: Equatable {
    var hour: Int
    var sleepHoursLastNight: Double?
    var sleepTargetHours: Double
    var sessionsLast7Days: Int
    var plannedSessionsPerWeek: Int
    var readiness: Int?
    var stepsToday: Int?
    var proteinToday: Double?
    var proteinTarget: Int
    var waterGlassesToday: Double?
    var waterTarget: Int
    var hrv: Double?
    var habitsDone: Int
    var habitsTotal: Int
    /// ARIA's suggested habit-loop breaker, when it has read one.
    var habitBreaker: String?
    /// First names of the people the user has told ARIA about.
    var people: [String]
}

enum LifeBreakdown {

    static func read(_ input: LifeBreakdownInput) -> [LifeAreaRead] {
        LifeArea.allCases.map { area in
            switch area {
            case .sleep: return sleep(input)
            case .training: return training(input)
            case .food: return food(input)
            case .stress: return stress(input)
            case .habits: return habits(input)
            case .people: return people(input)
            }
        }
    }

    /// The area to start with: the first focus, else the first close one.
    /// nil when everything measured is on track.
    static func startHere(_ reads: [LifeAreaRead]) -> LifeAreaRead? {
        reads.filter { $0.level == .focus || $0.level == .close }.min { $0.level < $1.level }
    }

    /// "4 on track · 2 to work on" — areas without data aren't counted against you.
    static func summary(_ reads: [LifeAreaRead]) -> String {
        let onTrack = reads.filter { $0.level == .onTrack }.count
        let toWork = reads.filter { $0.level == .focus || $0.level == .close }.count
        if onTrack + toWork == 0 { return "Waiting on data" }
        if toWork == 0 { return "All \(onTrack) on track" }
        return "\(onTrack) on track · \(toWork) to work on"
    }

    /// How much of a day's intake should be in by this hour.
    static func expectedShare(hour: Int) -> Double {
        if hour < 12 { return 0.25 }
        if hour < 17 { return 0.5 }
        return 0.8
    }

    // MARK: Areas

    static func sleep(_ input: LifeBreakdownInput) -> LifeAreaRead {
        guard let hours = input.sleepHoursLastNight, hours > 0 else {
            return LifeAreaRead(
                area: .sleep, level: .noData,
                now: "No sleep from Apple Health yet",
                change: "Wear your watch to bed so ARIA can read your nights."
            )
        }
        let target = input.sleepTargetHours
        let now = "\(hoursText(hours)) last night · goal \(hoursText(target))"
        if hours >= target - 0.25 {
            return LifeAreaRead(area: .sleep, level: .onTrack, now: now,
                                change: "Keep the same bedtime tonight.")
        }
        if hours >= target - 1 {
            return LifeAreaRead(area: .sleep, level: .close, now: now,
                                change: "Get into bed 30 minutes earlier tonight.")
        }
        return LifeAreaRead(area: .sleep, level: .focus, now: now,
                            change: "Start winding down an hour earlier tonight, screens off.")
    }

    static func training(_ input: LifeBreakdownInput) -> LifeAreaRead {
        let planned = max(input.plannedSessionsPerWeek, 1)
        let done = max(input.sessionsLast7Days, 0)
        var now = "\(done) of \(planned) sessions in the last 7 days"
        if let steps = input.stepsToday, steps > 0 {
            now += " · \(steps.formatted()) steps today"
        }
        let lowReadiness = (input.readiness ?? 100) < 50
        if done >= planned {
            return LifeAreaRead(area: .training, level: .onTrack, now: now,
                                change: "Keep your rest days as planned.")
        }
        if done >= planned - 1 {
            return LifeAreaRead(
                area: .training, level: .close, now: now,
                change: lowReadiness
                    ? "Readiness is low, so make the next session an easy one."
                    : "One more session this week completes your plan."
            )
        }
        return LifeAreaRead(
            area: .training, level: .focus, now: now,
            change: lowReadiness
                ? "Start with two short, easy sessions this week. 20 minutes counts."
                : "Put two 30-minute sessions in your calendar this week."
        )
    }

    static func food(_ input: LifeBreakdownInput) -> LifeAreaRead {
        guard let protein = input.proteinToday else {
            return LifeAreaRead(
                area: .food, level: .noData,
                now: "No meals in Apple Health today",
                change: "Log a meal in Nutrition so ARIA can read your food."
            )
        }
        let target = max(input.proteinTarget, 1)
        var now = "\(protein.forgeRoundedInt) of \(target) g protein"
        if let water = input.waterGlassesToday {
            now += " · \(water.forgeRoundedInt) of \(input.waterTarget) glasses water"
        }
        let expected = expectedShare(hour: input.hour)
        let proteinShare = protein / Double(target)
        let gap = max(target - protein.forgeRoundedInt, 0)
        let waterBehind = input.waterGlassesToday.map {
            $0 < Double(input.waterTarget) * expected
        } ?? false

        if proteinShare >= expected {
            return LifeAreaRead(
                area: .food, level: waterBehind ? .close : .onTrack, now: now,
                change: waterBehind
                    ? "Drink two glasses of water before your next meal."
                    : "Keep protein in every meal."
            )
        }
        let level: LifeAreaLevel = proteinShare >= expected * 0.6 ? .close : .focus
        return LifeAreaRead(
            area: .food, level: level, now: now,
            change: "Add about \(gap) g protein. Greek yogurt or a chicken breast covers 25–30 g."
        )
    }

    static func stress(_ input: LifeBreakdownInput) -> LifeAreaRead {
        // No HRV, no stress read: never default to "medium".
        guard let hrv = input.hrv, hrv > 0 else {
            return LifeAreaRead(
                area: .stress, level: .noData,
                now: "No heart rate variability today",
                change: "Wear your watch today so ARIA can read stress."
            )
        }
        let now = "HRV \(hrv.forgeRoundedInt) ms"
        if hrv < 30 {
            return LifeAreaRead(area: .stress, level: .focus, now: now + " · stress reads high",
                                change: "Drop one commitment today and take a 10-minute walk outside.")
        }
        if hrv < 50 {
            return LifeAreaRead(area: .stress, level: .close, now: now + " · stress reads moderate",
                                change: "Take 5 minutes of slow breathing this afternoon.")
        }
        return LifeAreaRead(area: .stress, level: .onTrack, now: now + " · stress reads low",
                            change: "Keep what's working. A short walk keeps it there.")
    }

    static func habits(_ input: LifeBreakdownInput) -> LifeAreaRead {
        guard input.habitsTotal > 0 else {
            return LifeAreaRead(
                area: .habits, level: .noData,
                now: "No daily habits set",
                change: "Pick one small daily habit in Wellbeing."
            )
        }
        let done = min(max(input.habitsDone, 0), input.habitsTotal)
        let total = input.habitsTotal
        let breaker = input.habitBreaker.flatMap { $0.isEmpty ? nil : $0 }
        if done == total {
            return LifeAreaRead(area: .habits, level: .onTrack, now: "All \(total) habits done today",
                                change: breaker.map { "Next, try: \($0)" } ?? "Same again tomorrow.")
        }
        let now = "\(done) of \(total) habits done today"
        // Morning: an unticked list is normal, not a focus.
        let level: LifeAreaLevel = (input.hour < 12 || done * 2 >= total) ? .close : .focus
        return LifeAreaRead(
            area: .habits, level: level, now: now,
            change: breaker.map { "Try this: \($0)" }
                ?? (done == 0 ? "Start with the easiest habit on your list." : "Tick off one more before bed.")
        )
    }

    static func people(_ input: LifeBreakdownInput) -> LifeAreaRead {
        let names = input.people.filter { !$0.isEmpty }
        guard let first = names.first else {
            return LifeAreaRead(
                area: .people, level: .noData,
                now: "ARIA doesn't know who matters yet",
                change: "Add the people you train or live with in Wellbeing, so plans fit around them."
            )
        }
        let shown = names.prefix(3).joined(separator: ", ")
        let more = names.count > 3 ? " +\(names.count - 3)" : ""
        return LifeAreaRead(
            area: .people, level: .onTrack,
            now: "\(names.count) \(names.count == 1 ? "person" : "people"): \(shown)\(more)",
            change: "Plan one thing with \(first) this week."
        )
    }

    private static func hoursText(_ hours: Double) -> String {
        String(format: "%.1f h", hours)
    }
}
