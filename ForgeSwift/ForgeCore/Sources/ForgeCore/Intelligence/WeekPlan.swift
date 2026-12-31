import Foundation

/// The training week at a glance: which days have a session planned, which
/// are done, and where today sits. Days that passed without a session are
/// just left plain. Nothing here counts or names a miss.
public struct WeekPlan: Equatable, Sendable {
    public enum State: String, Sendable {
        /// A rest day.
        case rest
        /// A planned session already done.
        case done
        /// Today's planned session, not done yet.
        case today
        /// A planned session still ahead this week.
        case coming
        /// A planned day that passed without a session. Shown plain.
        case passed
    }

    public struct Day: Equatable, Sendable {
        /// 0 = Sunday ... 6 = Saturday.
        public var weekday: Int
        public var isRest: Bool
        public init(weekday: Int, isRest: Bool) {
            self.weekday = weekday
            self.isRest = isRest
        }
    }

    public struct Row: Equatable, Sendable, Identifiable {
        public var weekday: Int
        public var state: State
        public var id: Int { weekday }
    }

    public var rows: [Row]
    public var planned: Int
    public var done: Int

    /// "2 of 4 sessions done", or a cheer when the week is full, or nothing
    /// when no session is planned.
    public var summary: String {
        guard planned > 0 else { return "" }
        if done >= planned { return "All \(planned) done. Nice week." }
        return "\(done) of \(ForgePlural.count(planned, "session")) done"
    }

    public static func make(days: [Day], doneWeekdays: Set<Int>, todayWeekday: Int) -> WeekPlan {
        var rows: [Row] = []
        var planned = 0
        var done = 0
        for day in days.sorted(by: { $0.weekday < $1.weekday }) {
            let state: State
            if day.isRest {
                state = .rest
            } else {
                planned += 1
                if doneWeekdays.contains(day.weekday) {
                    state = .done
                    done += 1
                } else if day.weekday == todayWeekday {
                    state = .today
                } else if day.weekday > todayWeekday {
                    state = .coming
                } else {
                    state = .passed
                }
            }
            rows.append(Row(weekday: day.weekday, state: state))
        }
        return WeekPlan(rows: rows, planned: planned, done: done)
    }
}
