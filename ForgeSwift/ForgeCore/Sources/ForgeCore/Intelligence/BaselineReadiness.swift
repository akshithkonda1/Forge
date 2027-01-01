import Foundation

// Baseline-relative readiness. On device only.
//
// Oura's Readiness redesign (Dec 2–3, 2026 digest) dropped activity inputs:
// a hard day is not automatically a worse morning. This score reads how the
// body responded — heart-rate variability, resting heart rate, sleep length,
// sleep timing — against this person's own rolling 30 days. Effort is stored
// beside the score and never enters it.
//
// The center is a median and the spread is a scaled MAD, so one wild day
// does not drag the normal the way a mean does. Fewer than
// `minimumHistoryDays` real days says the baseline is still forming. No
// invented score.
//
// MARPA (arXiv 2612.04820, Dec 4 digest) is why timing stays a clock time
// and why the spoken line names the one or two signals that moved.
//
// TODO(aws): fail closed. Do not add a server twin of this series or this
// score. Health numbers stay on the phone.

public enum BaselineReadiness {

    public static let windowDays = 30
    public static let minimumHistoryDays = 7
    /// A signal has crossed when |robust z| is at least this far from the median.
    public static let crossingZ = 1.0
    public static let maxFollowUpTurns = 2
    /// Makes MAD comparable to a standard deviation for a normal spread.
    public static let madScale = 1.4826

    public enum Signal: String, Codable, Equatable, Hashable, Sendable, CaseIterable {
        case heartRateVariability
        case restingHeartRate
        case sleepDuration
        case sleepTiming

        public var displayName: String {
            switch self {
            case .heartRateVariability: return "Heart rate variability"
            case .restingHeartRate: return "Resting heart rate"
            case .sleepDuration: return "Sleep"
            case .sleepTiming: return "Bedtime"
            }
        }

        /// Spoken name. Never the token "hrv" — Dummy drops that word.
        public var spokenName: String {
            switch self {
            case .heartRateVariability: return "heart rate variability"
            case .restingHeartRate: return "resting heart rate"
            case .sleepDuration: return "sleep"
            case .sleepTiming: return "bedtime"
            }
        }
    }

    public enum Direction: String, Codable, Equatable, Sendable {
        case higher, lower, longer, shorter, later, earlier, inLine
    }

    public struct Day: Codable, Equatable, Sendable {
        public var day: Date
        public var hrvMs: Double?
        public var restingHR: Double?
        public var sleepMinutes: Double?
        /// Minutes from local midnight. Nil when the clock time was not recorded.
        public var onsetMinute: Int?
        /// What you did, in minutes. Never an input to the score.
        public var effortMinutes: Double?

        public init(
            day: Date,
            hrvMs: Double? = nil,
            restingHR: Double? = nil,
            sleepMinutes: Double? = nil,
            onsetMinute: Int? = nil,
            effortMinutes: Double? = nil
        ) {
            self.day = day
            self.hrvMs = hrvMs
            self.restingHR = restingHR
            self.sleepMinutes = sleepMinutes
            self.onsetMinute = onsetMinute
            self.effortMinutes = effortMinutes
        }
    }

    public struct Contributor: Equatable, Sendable {
        public var signal: Signal
        public var direction: Direction
        public var robustZ: Double
        public var historyDays: Int
        /// Short UI size: "40% lower", "25 beats higher", "In line".
        public var sizeText: String
        public var sentence: String
        public var crossed: Bool

        public init(
            signal: Signal,
            direction: Direction,
            robustZ: Double,
            historyDays: Int,
            sizeText: String,
            sentence: String,
            crossed: Bool
        ) {
            self.signal = signal
            self.direction = direction
            self.robustZ = robustZ
            self.historyDays = historyDays
            self.sizeText = sizeText
            self.sentence = sentence
            self.crossed = crossed
        }
    }

    public struct Effort: Equatable, Sendable {
        public var todayMinutes: Double?
        public var baselineMedianMinutes: Double?
        public var historyDays: Int

        public init(todayMinutes: Double?, baselineMedianMinutes: Double?, historyDays: Int) {
            self.todayMinutes = todayMinutes
            self.baselineMedianMinutes = baselineMedianMinutes
            self.historyDays = historyDays
        }
    }

    public enum Status: Equatable, Sendable {
        case forming(days: Int, needed: Int)
        case unmeasured
        case ready
    }

    public struct Result: Equatable, Sendable {
        public var status: Status
        public var stance: ReadinessBand?
        public var score: Int?
        /// The two signals that pulled today's stance the most.
        public var contributors: [Contributor]
        public var effort: Effort
        public var headline: String
        /// Nil unless a signal crossed `crossingZ`. One sentence, one or two names.
        public var speechLine: String?
        public var followUpLines: [String]

        public init(
            status: Status,
            stance: ReadinessBand?,
            score: Int?,
            contributors: [Contributor],
            effort: Effort,
            headline: String,
            speechLine: String?,
            followUpLines: [String]
        ) {
            self.status = status
            self.stance = stance
            self.score = score
            self.contributors = contributors
            self.effort = effort
            self.headline = headline
            self.speechLine = speechLine
            self.followUpLines = followUpLines
        }
    }

    public struct NightInput: Equatable, Sendable {
        public var day: Date
        public var sleepMinutes: Double
        public var onset: Date?

        public init(day: Date, sleepMinutes: Double, onset: Date? = nil) {
            self.day = day
            self.sleepMinutes = sleepMinutes
            self.onset = onset
        }
    }

    public struct TrendInput: Equatable, Sendable {
        public var day: Date
        public var hrvMs: Double
        public var restingHR: Double

        public init(day: Date, hrvMs: Double, restingHR: Double) {
            self.day = day
            self.hrvMs = hrvMs
            self.restingHR = restingHR
        }
    }

    public struct EffortInput: Equatable, Sendable {
        public var at: Date
        public var minutes: Double
        public var hasClockTime: Bool

        public init(at: Date, minutes: Double, hasClockTime: Bool) {
            self.at = at
            self.minutes = minutes
            self.hasClockTime = hasClockTime
        }
    }

    public struct Assembled: Equatable, Sendable {
        public var days: [Day]
        public var timestamps: [Date]

        public init(days: [Day], timestamps: [Date]) {
            self.days = days
            self.timestamps = timestamps
        }
    }

    public static func assemble(
        nights: [NightInput],
        trends: [TrendInput],
        efforts: [EffortInput],
        calendar: Calendar
    ) -> Assembled {
        var buckets: [Date: Day] = [:]
        func bucket(_ date: Date) -> Date {
            calendar.startOfDay(for: date)
        }
        func edit(_ key: Date, _ body: (inout Day) -> Void) {
            var day = buckets[key] ?? Day(day: key)
            body(&day)
            buckets[key] = day
        }

        for night in nights {
            let key = bucket(night.day)
            edit(key) { day in
                if let minutes = positive(night.sleepMinutes) {
                    day.sleepMinutes = minutes
                }
                if let onset = night.onset {
                    let hour = calendar.component(.hour, from: onset)
                    let minute = calendar.component(.minute, from: onset)
                    day.onsetMinute = hour * 60 + minute
                }
            }
        }
        for trend in trends {
            let key = bucket(trend.day)
            edit(key) { day in
                if let hrv = positive(trend.hrvMs) { day.hrvMs = hrv }
                if let resting = positive(trend.restingHR) { day.restingHR = resting }
            }
        }
        var timestamps: [Date] = []
        for effort in efforts {
            guard let minutes = nonNegative(effort.minutes) else { continue }
            let key = bucket(effort.at)
            edit(key) { day in
                day.effortMinutes = (day.effortMinutes ?? 0) + minutes
            }
            if effort.hasClockTime {
                timestamps.append(effort.at)
            }
        }
        let days = buckets.values
            .map(dropEmpty)
            .compactMap { $0 }
            .sorted { $0.day < $1.day }
        return Assembled(days: days, timestamps: timestamps)
    }

    public static func evaluate(
        days: [Day],
        today: Date,
        calendar: Calendar = .current
    ) -> Result {
        let todayStart = calendar.startOfDay(for: today)
        let windowStart = calendar.date(byAdding: .day, value: -windowDays, to: todayStart) ?? todayStart
        let collapsed = collapse(days, calendar: calendar).filter { day in
            day.day >= windowStart && day.day <= todayStart
        }
        let history = collapsed.filter { $0.day < todayStart }
        let todayRow = collapsed.first { $0.day == todayStart }

        let effortValues = history.compactMap(\.effortMinutes)
        let effort = Effort(
            todayMinutes: todayRow?.effortMinutes,
            baselineMedianMinutes: median(effortValues),
            historyDays: effortValues.count
        )

        var scored: [Scored] = []
        if let item = scoreHRV(history: history, today: todayRow?.hrvMs) { scored.append(item) }
        if let item = scoreResting(history: history, today: todayRow?.restingHR) { scored.append(item) }
        if let item = scoreSleep(history: history, today: todayRow?.sleepMinutes) { scored.append(item) }
        if let item = scoreTiming(history: history, today: todayRow?.onsetMinute) { scored.append(item) }

        let hrvDays = count(history, \.hrvMs)
        let restingDays = count(history, \.restingHR)
        let sleepDays = count(history, \.sleepMinutes)
        let timingDays = history.filter { $0.onsetMinute != nil }.count
        let bestHistory = max(hrvDays, restingDays, sleepDays, timingDays)

        var sawToday = false
        var todayHistory = 0
        if positive(todayRow?.hrvMs) != nil {
            sawToday = true
            todayHistory = max(todayHistory, hrvDays)
        }
        if positive(todayRow?.restingHR) != nil {
            sawToday = true
            todayHistory = max(todayHistory, restingDays)
        }
        if positive(todayRow?.sleepMinutes) != nil {
            sawToday = true
            todayHistory = max(todayHistory, sleepDays)
        }
        if todayRow?.onsetMinute != nil {
            sawToday = true
            todayHistory = max(todayHistory, timingDays)
        }

        guard !scored.isEmpty else {
            // A reading we cannot compare yet is still forming, not "nothing measured".
            let daysIn = sawToday ? todayHistory : bestHistory
            if daysIn < minimumHistoryDays {
                return quiet(
                    status: .forming(days: daysIn, needed: minimumHistoryDays),
                    effort: effort,
                    headline: "Your baseline is still forming. \(daysIn) of \(minimumHistoryDays) days are in."
                )
            }
            return quiet(
                status: .unmeasured,
                effort: effort,
                headline: "Nothing measured yet today."
            )
        }

        let weight = scored.reduce(0) { $0 + $1.weight }
        let overall = scored.reduce(0) { $0 + $1.component * $1.weight } / weight
        let score = overall.forgeRoundedInt
        let ranked = scored.sorted { lhs, rhs in
            if lhs.influence != rhs.influence { return lhs.influence > rhs.influence }
            return lhs.contributor.signal.sortOrder < rhs.contributor.signal.sortOrder
        }
        let contributors = Array(ranked.prefix(2)).map(\.contributor)
        let crossed = ranked.filter(\.contributor.crossed).map(\.contributor)
        let named = Array(crossed.prefix(2))
        let speech = named.isEmpty ? nil : opening(named.map(\.sentence))
        let follow = followUps(for: named)
        let headline = speech ?? "You're in line with your usual."
        return Result(
            status: .ready,
            stance: ReadinessBand(score: score),
            score: score,
            contributors: contributors,
            effort: effort,
            headline: headline,
            speechLine: speech,
            followUpLines: follow
        )
    }

    // MARK: - Signals

    private struct Scored {
        var weight: Double
        var component: Double
        var influence: Double
        var contributor: Contributor
    }

    private static func scoreHRV(history: [Day], today: Double?) -> Scored? {
        let series = history.compactMap { positive($0.hrvMs) }
        guard let today = positive(today), series.count >= minimumHistoryDays else { return nil }
        let logs = series.map { log($0) }
        guard let center = median(logs) else { return nil }
        let spread = scaledMAD(logs.map { abs($0 - center) }, floor: 0.08, ceiling: 0.6)
        let z = (log(today) - center) / spread
        let component = clamp(75 + 20 * z, 0, 100)
        let geometric = exp(center)
        let percent = (abs(today / geometric - 1) * 100).forgeRoundedInt
        let direction = direction(z: z, up: .higher, down: .lower)
        let size = direction == .inLine ? "In line" : "\(percent)% \(direction == .higher ? "higher" : "lower")"
        let sentence: String
        if direction == .inLine {
            sentence = "Heart rate variability is in line with your usual"
        } else {
            let word = direction == .higher ? "higher" : "lower"
            sentence = "Heart rate variability is about \(percent)% \(word) than your usual"
        }
        return pack(
            signal: .heartRateVariability,
            weight: 0.35,
            component: component,
            z: z,
            historyDays: series.count,
            direction: direction,
            sizeText: size,
            sentence: sentence
        )
    }

    private static func scoreResting(history: [Day], today: Double?) -> Scored? {
        let series = history.compactMap { positive($0.restingHR) }
        guard let today = positive(today), series.count >= minimumHistoryDays,
              let center = median(series) else { return nil }
        let spread = scaledMAD(series.map { abs($0 - center) }, floor: 1.5, ceiling: 8)
        let z = (today - center) / spread
        let component = clamp(80 - 12 * z, 0, 100)
        let beats = (abs(today - center)).forgeRoundedInt
        let direction = direction(z: z, up: .higher, down: .lower)
        let size = direction == .inLine ? "In line" : "\(beats) beats \(direction == .higher ? "higher" : "lower")"
        let sentence: String
        if direction == .inLine {
            sentence = "Resting heart rate is in line with your usual"
        } else {
            let word = direction == .higher ? "higher" : "lower"
            sentence = "Resting heart rate is about \(beats) beats \(word) than your usual"
        }
        return pack(
            signal: .restingHeartRate,
            weight: 0.20,
            component: component,
            z: z,
            historyDays: series.count,
            direction: direction,
            sizeText: size,
            sentence: sentence
        )
    }

    private static func scoreSleep(history: [Day], today: Double?) -> Scored? {
        let series = history.compactMap { positive($0.sleepMinutes) }
        guard let today = positive(today), series.count >= minimumHistoryDays,
              let center = median(series) else { return nil }
        let spread = scaledMAD(series.map { abs($0 - center) }, floor: 15, ceiling: 90)
        let z = (today - center) / spread
        // Longer than your own usual does not raise the score. A short night does.
        let component = z >= 0 ? 80 : clamp(80 + 18 * z, 0, 100)
        let minutes = (abs(today - center)).forgeRoundedInt
        let direction = direction(z: z, up: .longer, down: .shorter)
        let size = direction == .inLine ? "In line" : "\(minutes) min \(direction == .longer ? "longer" : "shorter")"
        let sentence: String
        switch direction {
        case .longer:
            sentence = "Sleep ran about \(minutes) minutes longer than your usual"
        case .shorter:
            sentence = "Sleep ran about \(minutes) minutes short of your usual"
        default:
            sentence = "Sleep is in line with your usual"
        }
        return pack(
            signal: .sleepDuration,
            weight: 0.30,
            component: component,
            z: z,
            historyDays: series.count,
            direction: direction,
            sizeText: size,
            sentence: sentence
        )
    }

    private static func scoreTiming(history: [Day], today: Int?) -> Scored? {
        let series = history.compactMap(\.onsetMinute)
        guard let today, series.count >= minimumHistoryDays,
              let center = circularMedianMinutes(series) else { return nil }
        let distances = series.map { abs(circularDelta(from: center, to: $0)) }
        let spread = scaledMAD(distances.map(Double.init), floor: 20, ceiling: 120)
        let delta = circularDelta(from: center, to: today)
        let z = Double(delta) / spread
        let component = clamp(80 - 15 * abs(z), 0, 100)
        let minutes = abs(delta)
        let direction = direction(z: z, up: .later, down: .earlier)
        let size = direction == .inLine ? "In line" : "\(minutes) min \(direction == .later ? "later" : "earlier")"
        let sentence: String
        switch direction {
        case .later:
            sentence = "Bedtime was about \(minutes) minutes later than your usual"
        case .earlier:
            sentence = "Bedtime was about \(minutes) minutes earlier than your usual"
        default:
            sentence = "Bedtime is in line with your usual"
        }
        return pack(
            signal: .sleepTiming,
            weight: 0.15,
            component: component,
            z: z,
            historyDays: series.count,
            direction: direction,
            sizeText: size,
            sentence: sentence
        )
    }

    private static func pack(
        signal: Signal,
        weight: Double,
        component: Double,
        z: Double,
        historyDays: Int,
        direction: Direction,
        sizeText: String,
        sentence: String
    ) -> Scored {
        let contributor = Contributor(
            signal: signal,
            direction: direction,
            robustZ: z,
            historyDays: historyDays,
            sizeText: sizeText,
            sentence: sentence,
            crossed: abs(z) >= crossingZ
        )
        return Scored(
            weight: weight,
            component: component,
            influence: weight * abs(component - 75),
            contributor: contributor
        )
    }

    private static func quiet(status: Status, effort: Effort, headline: String) -> Result {
        Result(
            status: status,
            stance: nil,
            score: nil,
            contributors: [],
            effort: effort,
            headline: headline,
            speechLine: nil,
            followUpLines: []
        )
    }

    private static func opening(_ clauses: [String]) -> String {
        guard let first = clauses.first else { return "" }
        if clauses.count == 1 { return first + "." }
        let rest = clauses.dropFirst().map { clause -> String in
            guard let head = clause.first else { return clause }
            return head.lowercased() + clause.dropFirst()
        }
        return first + ", and " + rest.joined(separator: ", and ") + "."
    }

    private static func followUps(for named: [Contributor]) -> [String] {
        guard !named.isEmpty else { return [] }
        let names = named.map(\.signal.spokenName)
        let first: String
        if names.count == 1 {
            first = "That's the one that moved: \(names[0])."
        } else {
            first = "Those two are \(names[0]) and \(names[1])."
        }
        return [first, "I'll stay quiet unless that moves past your usual again."]
    }

    private static func direction(z: Double, up: Direction, down: Direction) -> Direction {
        if abs(z) < 0.5 { return .inLine }
        return z > 0 ? up : down
    }

    // MARK: - Robust stats

    static func median(_ values: [Double]) -> Double? {
        let sorted = values.filter(\.isFinite).sorted()
        guard !sorted.isEmpty else { return nil }
        let mid = sorted.count / 2
        if sorted.count.isMultiple(of: 2) {
            return (sorted[mid - 1] + sorted[mid]) / 2
        }
        return sorted[mid]
    }

    /// Median on a 24-hour clock. A cluster around midnight stays at midnight.
    public static func circularMedianMinutes(_ samples: [Int]) -> Int? {
        let wrapped = samples.map { (($0 % 1440) + 1440) % 1440 }
        guard let first = wrapped.first else { return nil }
        if wrapped.count == 1 { return first }
        let sorted = wrapped.sorted()
        let count = sorted.count
        var bestGap = -1
        var breakAfter = 0
        for index in 0..<count {
            let gap: Int
            if index == count - 1 {
                gap = sorted[0] + 1440 - sorted[index]
            } else {
                gap = sorted[index + 1] - sorted[index]
            }
            if gap > bestGap {
                bestGap = gap
                breakAfter = index
            }
        }
        let start = (breakAfter + 1) % count
        var unwrapped: [Int] = []
        var cursor = sorted[start]
        unwrapped.append(cursor)
        if count > 1 {
            for step in 1..<count {
                let index = (start + step) % count
                var value = sorted[index]
                while value < cursor { value += 1440 }
                cursor = value
                unwrapped.append(value)
            }
        }
        let mid = count / 2
        let median: Int
        if count.isMultiple(of: 2) {
            median = (unwrapped[mid - 1] + unwrapped[mid]) / 2
        } else {
            median = unwrapped[mid]
        }
        return ((median % 1440) + 1440) % 1440
    }

    static func circularDelta(from median: Int, to value: Int) -> Int {
        let a = ((median % 1440) + 1440) % 1440
        let b = ((value % 1440) + 1440) % 1440
        var delta = b - a
        if delta > 720 { delta -= 1440 }
        if delta < -720 { delta += 1440 }
        return delta
    }

    private static func scaledMAD(_ deviations: [Double], floor: Double, ceiling: Double) -> Double {
        let mad = median(deviations) ?? 0
        return min(max(madScale * mad, floor), ceiling)
    }

    // MARK: - Collapse

    private static func collapse(_ days: [Day], calendar: Calendar) -> [Day] {
        var buckets: [Date: Day] = [:]
        for sample in days {
            let key = calendar.startOfDay(for: sample.day)
            var day = buckets[key] ?? Day(day: key)
            if let hrv = positive(sample.hrvMs) { day.hrvMs = hrv }
            if let resting = positive(sample.restingHR) { day.restingHR = resting }
            if let sleep = positive(sample.sleepMinutes) { day.sleepMinutes = sleep }
            if let onset = sample.onsetMinute { day.onsetMinute = ((onset % 1440) + 1440) % 1440 }
            if let effort = nonNegative(sample.effortMinutes) {
                day.effortMinutes = effort
            }
            buckets[key] = day
        }
        return buckets.values.compactMap(dropEmpty).sorted { $0.day < $1.day }
    }

    private static func dropEmpty(_ day: Day) -> Day? {
        let hasResponse = positive(day.hrvMs) != nil
            || positive(day.restingHR) != nil
            || positive(day.sleepMinutes) != nil
            || day.onsetMinute != nil
        let hasEffort = day.effortMinutes != nil
        return (hasResponse || hasEffort) ? day : nil
    }

    private static func count(_ days: [Day], _ key: (Day) -> Double?) -> Int {
        days.reduce(0) { $0 + (positive(key($1)) == nil ? 0 : 1) }
    }

    private static func positive(_ value: Double?) -> Double? {
        guard let value, value > 0, value.isFinite else { return nil }
        return value
    }

    private static func nonNegative(_ value: Double?) -> Double? {
        guard let value, value >= 0, value.isFinite else { return nil }
        return value
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), upper)
    }
}

private extension BaselineReadiness.Signal {
    var sortOrder: Int {
        switch self {
        case .heartRateVariability: return 0
        case .restingHeartRate: return 1
        case .sleepDuration: return 2
        case .sleepTiming: return 3
        }
    }
}

// MARK: - Habit goal

/// A target taken from the days this phone has actually seen.
/// WHOOP Jumpstart (Dec 2 digest) suggests the goal from the last 30 days.
/// A short span stays "still forming" instead of a generic 10, 20, or 30.
public enum BaselineHabitGoal {

    public struct Suggestion: Equatable, Sendable {
        public var forming: Bool
        public var activeDays: Int?
        public var observedDays: Int
        public var sentence: String

        public init(forming: Bool, activeDays: Int?, observedDays: Int, sentence: String) {
            self.forming = forming
            self.activeDays = activeDays
            self.observedDays = observedDays
            self.sentence = sentence
        }
    }

    public static func suggest(
        activeDays: Set<Date>,
        earliestRecord: Date?,
        today: Date,
        calendar: Calendar
    ) -> Suggestion {
        let forming = Suggestion(
            forming: true,
            activeDays: nil,
            observedDays: 0,
            sentence: "Your habit goal is still forming."
        )
        guard let earliestRecord else { return forming }
        let todayStart = calendar.startOfDay(for: today)
        let earliest = calendar.startOfDay(for: earliestRecord)
        guard earliest <= todayStart,
              let cap = calendar.date(byAdding: .day, value: -(BaselineReadiness.windowDays - 1), to: todayStart)
        else { return forming }
        let start = max(earliest, cap)
        let span = calendar.dateComponents([.day], from: start, to: todayStart).day ?? 0
        let observed = span + 1
        guard observed >= BaselineReadiness.minimumHistoryDays else {
            return Suggestion(
                forming: true,
                activeDays: nil,
                observedDays: observed,
                sentence: "Your habit goal is still forming."
            )
        }
        let active = activeDays.reduce(0) { count, date in
            let day = calendar.startOfDay(for: date)
            return count + ((day >= start && day <= todayStart) ? 1 : 0)
        }
        return Suggestion(
            forming: false,
            activeDays: active,
            observedDays: observed,
            sentence: "\(active) active days across the last \(observed) days. That's the goal."
        )
    }
}

// MARK: - Time of day

/// When this person usually moves, from their own activity timestamps.
/// MARPA's gain came from time of day, not from a daily total (Dec 4 digest).
public enum HabitTimeSlotter {

    public static let minimumSamples = 5

    public struct Slot: Equatable, Sendable {
        public var forming: Bool
        public var hour: Int?
        public var minute: Int?
        public var sampleCount: Int
        public var sentence: String

        public init(forming: Bool, hour: Int?, minute: Int?, sampleCount: Int, sentence: String) {
            self.forming = forming
            self.hour = hour
            self.minute = minute
            self.sampleCount = sampleCount
            self.sentence = sentence
        }
    }

    public static func suggest(timestamps: [Date], calendar: Calendar = .current) -> Slot {
        let minutes = timestamps.map { date -> Int in
            let hour = calendar.component(.hour, from: date)
            let minute = calendar.component(.minute, from: date)
            return hour * 60 + minute
        }
        guard minutes.count >= minimumSamples,
              let median = BaselineReadiness.circularMedianMinutes(minutes) else {
            return Slot(
                forming: true,
                hour: nil,
                minute: nil,
                sampleCount: minutes.count,
                sentence: "Not enough timed sessions yet to suggest a time."
            )
        }
        let hour = median / 60
        let minute = median % 60
        return Slot(
            forming: false,
            hour: hour,
            minute: minute,
            sampleCount: minutes.count,
            sentence: "You usually move around \(clockLabel(hour: hour, minute: minute))."
        )
    }

    public static func clockLabel(hour: Int, minute: Int) -> String {
        let wrapped = ((hour % 24) + 24) % 24
        let suffix = wrapped < 12 ? "AM" : "PM"
        let face = wrapped % 12 == 0 ? 12 : wrapped % 12
        return String(format: "%d:%02d %@", face, minute, suffix)
    }
}

// MARK: - Speak gate

/// One trigger sentence when a signal crosses, then at most two follow-ups.
/// A quiet day does not start the conversation. Local only — no model call.
public struct BaselineSpeakState: Equatable, Sendable {
    public var opened: Bool
    public var followUpsUsed: Int
    public var closed: Bool

    public init(opened: Bool = false, followUpsUsed: Int = 0, closed: Bool = false) {
        self.opened = opened
        self.followUpsUsed = followUpsUsed
        self.closed = closed
    }

    public func next(
        result: BaselineReadiness.Result,
        solicited: Bool
    ) -> (state: BaselineSpeakState, line: String?) {
        // A question and a proactive trigger share the opening. Neither speaks
        // when nothing has crossed.
        _ = solicited
        if closed { return (self, nil) }
        guard let speech = result.speechLine else { return (self, nil) }
        var state = self
        if !state.opened {
            state.opened = true
            return (state, speech)
        }
        guard state.followUpsUsed < BaselineReadiness.maxFollowUpTurns,
              state.followUpsUsed < result.followUpLines.count else {
            state.closed = true
            return (state, nil)
        }
        let line = result.followUpLines[state.followUpsUsed]
        state.followUpsUsed += 1
        if state.followUpsUsed >= BaselineReadiness.maxFollowUpTurns {
            state.closed = true
        }
        return (state, line)
    }
}

// MARK: - On-device series

/// Keeps the last 30 days of response days on this phone. A newer reading
/// replaces the same day. Older than the window is dropped. Nothing is uploaded.
public enum BaselineSeriesLedger {

    public static func merge(
        existing: [BaselineReadiness.Day],
        incoming: [BaselineReadiness.Day],
        now: Date,
        calendar: Calendar
    ) -> [BaselineReadiness.Day] {
        let today = calendar.startOfDay(for: now)
        let start = calendar.date(byAdding: .day, value: -BaselineReadiness.windowDays, to: today) ?? today
        var buckets: [Date: BaselineReadiness.Day] = [:]
        for sample in existing + incoming {
            let key = calendar.startOfDay(for: sample.day)
            guard key >= start, key <= today else { continue }
            var day = buckets[key] ?? BaselineReadiness.Day(day: key)
            if let hrv = finitePositive(sample.hrvMs) { day.hrvMs = hrv }
            if let resting = finitePositive(sample.restingHR) { day.restingHR = resting }
            if let sleep = finitePositive(sample.sleepMinutes) { day.sleepMinutes = sleep }
            if let onset = sample.onsetMinute {
                day.onsetMinute = ((onset % 1440) + 1440) % 1440
            }
            if let effort = sample.effortMinutes, effort >= 0, effort.isFinite {
                day.effortMinutes = effort
            }
            buckets[key] = day
        }
        return buckets.values.sorted { $0.day < $1.day }
    }

    private static func finitePositive(_ value: Double?) -> Double? {
        guard let value, value > 0, value.isFinite else { return nil }
        return value
    }
}

public struct BaselinePicture: Equatable, Sendable {
    public var readiness: BaselineReadiness.Result
    public var habit: BaselineHabitGoal.Suggestion
    public var timeSlot: HabitTimeSlotter.Slot

    public init(
        readiness: BaselineReadiness.Result,
        habit: BaselineHabitGoal.Suggestion,
        timeSlot: HabitTimeSlotter.Slot
    ) {
        self.readiness = readiness
        self.habit = habit
        self.timeSlot = timeSlot
    }
}
