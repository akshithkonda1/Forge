import Foundation

/// Lifetime's long-term habits: how sleep, training and food have moved over
/// the last six months, month by month, with one plain sentence each.
///
/// Pure: inputs are plain dates and numbers from Apple Health, the clock is a
/// parameter, and a month with no data stays empty instead of reading as zero.
enum LongTermMetric: String, CaseIterable, Identifiable {
    case sleep, training, food

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sleep: return "Sleep"
        case .training: return "Training"
        case .food: return "Protein"
        }
    }

    var icon: String {
        switch self {
        case .sleep: return "moon.zzz.fill"
        case .training: return "figure.strengthtraining.traditional"
        case .food: return "fork.knife"
        }
    }
}

struct LongTermMonth: Equatable {
    let start: Date
    /// nil when the month has no data, never 0.
    let value: Double?
}

enum LongTermDirection: Equatable {
    case up, steady, down, unknown
}

struct LongTermTrend: Equatable, Identifiable {
    let metric: LongTermMetric
    /// Oldest first; the last is this month.
    let months: [LongTermMonth]
    let direction: LongTermDirection
    let sentence: String

    var id: String { metric.rawValue }
    var current: Double? { months.last?.value }
}

enum LongTermHabits {
    static let monthCount = 6

    /// Movement smaller than this reads as steady.
    static let sleepStepHours = 0.25
    static let trainingStepPerWeek = 0.5
    static let proteinStepGrams = 10.0

    /// First day of each of the last `count` months, oldest first, this month last.
    static func monthStarts(endingAt now: Date, count: Int = monthCount, calendar: Calendar) -> [Date] {
        guard let thisMonth = calendar.dateInterval(of: .month, for: now)?.start else { return [] }
        return (0..<count).reversed().compactMap {
            calendar.date(byAdding: .month, value: -$0, to: thisMonth)
        }
    }

    /// Days back to the first day of the oldest month shown.
    static func lookbackDays(now: Date, calendar: Calendar) -> Int {
        guard let first = monthStarts(endingAt: now, calendar: calendar).first else { return 186 }
        let days = calendar.dateComponents([.day], from: first, to: now).day ?? 186
        return max(days + 1, 1)
    }

    // MARK: Sleep

    /// One slice of asleep time from one source.
    struct SleepSlice: Equatable {
        let end: Date
        let seconds: Double
        let source: String
    }

    /// Hours asleep per night, keyed by the wake day. When several sources
    /// wrote the same night (iPhone and Watch), the night is the largest
    /// single source's total, never their sum.
    static func nightlyHours(from slices: [SleepSlice], calendar: Calendar) -> [Date: Double] {
        var bySource: [Date: [String: Double]] = [:]
        for slice in slices where slice.seconds > 0 {
            let day = calendar.startOfDay(for: slice.end)
            bySource[day, default: [:]][slice.source, default: 0] += slice.seconds
        }
        return bySource.compactMapValues { sources in
            guard let best = sources.values.max(), best > 0 else { return nil }
            return best / 3600
        }
    }

    static func sleep(nightly: [Date: Double], now: Date, calendar: Calendar) -> LongTermTrend {
        let months = monthStarts(endingAt: now, calendar: calendar).map { start in
            let nights = values(in: nightly, monthStart: start, calendar: calendar).filter { $0 > 0 }
            return LongTermMonth(start: start, value: nights.isEmpty ? nil : nights.reduce(0, +) / Double(nights.count))
        }
        let (direction, before) = trend(months, step: sleepStepHours)
        let sentence: String
        switch (months.last?.value, before) {
        case (nil, _):
            sentence = nightly.isEmpty
                ? "No sleep history yet. Nights with your watch on build this picture."
                : "No nights recorded this month yet."
        case let (current?, nil):
            sentence = "\(hours(current)) a night this month. More months will show the trend."
        case let (current?, previous?):
            let diff = abs(current - previous)
            switch direction {
            case .up: sentence = "\(hours(current)) a night this month, \(hours(diff)) more than the months before."
            case .down: sentence = "\(hours(current)) a night this month, \(hours(diff)) less than the months before."
            default: sentence = "\(hours(current)) a night this month, about the same as the months before."
            }
        }
        return LongTermTrend(metric: .sleep, months: months, direction: direction, sentence: sentence)
    }

    // MARK: Training

    /// Sessions a week, month by month: distinct training days over the weeks
    /// in the month (or the weeks so far, this month).
    static func training(workoutDays: [Date], now: Date, calendar: Calendar) -> LongTermTrend {
        let days = Set(workoutDays.map { calendar.startOfDay(for: $0) })
        let starts = monthStarts(endingAt: now, calendar: calendar)
        let months = starts.enumerated().map { index, start -> LongTermMonth in
            guard let interval = calendar.dateInterval(of: .month, for: start) else {
                return LongTermMonth(start: start, value: nil)
            }
            let isThisMonth = index == starts.count - 1
            let end = isThisMonth ? now : interval.end
            let count = days.filter { $0 >= interval.start && $0 < end }.count
            let elapsedDays = max(calendar.dateComponents([.day], from: interval.start, to: end).day ?? 0, 1)
            let weeks = max(Double(elapsedDays) / 7, 1)
            // A month before the first recorded workout has no data, not zero sessions.
            let beforeHistory = days.min().map { interval.end <= $0 } ?? true
            return LongTermMonth(start: start, value: beforeHistory ? nil : Double(count) / weeks)
        }
        let (direction, before) = trend(months, step: trainingStepPerWeek)
        let sentence: String
        switch (months.last?.value, before) {
        case (nil, _):
            sentence = "No workouts in Apple Health in the last 6 months."
        case let (current?, nil):
            sentence = "\(perWeek(current)) a week this month. More months will show the trend."
        case let (current?, previous?):
            switch direction {
            case .up: sentence = "\(perWeek(current)) a week this month, up from \(perWeek(previous))."
            case .down: sentence = "\(perWeek(current)) a week this month, down from \(perWeek(previous))."
            default: sentence = "Steady at about \(perWeek(current)) a week."
            }
        }
        return LongTermTrend(metric: .training, months: months, direction: direction, sentence: sentence)
    }

    // MARK: Food

    /// Protein a day, averaged over the days something was logged.
    static func food(dailyProtein: [Date: Double], now: Date, calendar: Calendar) -> LongTermTrend {
        let starts = monthStarts(endingAt: now, calendar: calendar)
        let months = starts.map { start in
            let logged = values(in: dailyProtein, monthStart: start, calendar: calendar).filter { $0 > 0 }
            return LongTermMonth(start: start, value: logged.isEmpty ? nil : logged.reduce(0, +) / Double(logged.count))
        }
        let loggedThisMonth = starts.last.map {
            values(in: dailyProtein, monthStart: $0, calendar: calendar).filter { $0 > 0 }.count
        } ?? 0
        let (direction, before) = trend(months, step: proteinStepGrams)
        let sentence: String
        switch (months.last?.value, before) {
        case (nil, _):
            sentence = dailyProtein.isEmpty
                ? "No meals logged in Apple Health yet. Log meals to see this trend."
                : "No meals logged this month yet."
        case let (current?, nil):
            sentence = "\(grams(current)) a day on the \(days(loggedThisMonth)) you logged this month."
        case let (current?, previous?):
            switch direction {
            case .up: sentence = "\(grams(current)) a day on the \(days(loggedThisMonth)) you logged this month, up from \(grams(previous))."
            case .down: sentence = "\(grams(current)) a day on the \(days(loggedThisMonth)) you logged this month, down from \(grams(previous))."
            default: sentence = "\(grams(current)) a day on the \(days(loggedThisMonth)) you logged this month, about the same as before."
            }
        }
        return LongTermTrend(metric: .food, months: months, direction: direction, sentence: sentence)
    }

    // MARK: Helpers

    /// This month against the average of the earlier months that have data.
    static func trend(_ months: [LongTermMonth], step: Double) -> (LongTermDirection, Double?) {
        let earlier = months.dropLast().compactMap(\.value)
        guard let current = months.last?.value else { return (.unknown, nil) }
        guard !earlier.isEmpty else { return (.unknown, nil) }
        let before = earlier.reduce(0, +) / Double(earlier.count)
        if current - before >= step { return (.up, before) }
        if before - current >= step { return (.down, before) }
        return (.steady, before)
    }

    private static func values(in byDay: [Date: Double], monthStart: Date, calendar: Calendar) -> [Double] {
        guard let interval = calendar.dateInterval(of: .month, for: monthStart) else { return [] }
        // Half-open: DateInterval.contains includes `end`, which is the next month's first day.
        return byDay.compactMap { day, value in (day >= interval.start && day < interval.end) ? value : nil }
    }

    private static func hours(_ value: Double) -> String { String(format: "%.1f h", value) }
    private static func perWeek(_ value: Double) -> String {
        let text = String(format: "%.1f", value)
        return "\(text) session\(text == "1.0" ? "" : "s")"
    }
    private static func grams(_ value: Double) -> String { "\(Int(value.rounded())) g protein" }
    private static func days(_ count: Int) -> String { "\(count) day\(count == 1 ? "" : "s")" }
}
