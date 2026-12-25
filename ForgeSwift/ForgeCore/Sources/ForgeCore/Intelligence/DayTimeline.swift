import Foundation

/// Today in order: sleep, meals and sessions the phone already holds, on one
/// line of time. Built only from rows with a date. It never judges the day or
/// lists what was not done.
public struct DayTimeline: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case sleep, session, meal
    }

    public struct Entry: Equatable, Sendable, Identifiable {
        public var id: String
        public var kind: Kind
        public var title: String
        public var detail: String
        public var date: Date
        /// False when the source only knows the day, not the time of day.
        public var hasTime: Bool

        public init(id: String, kind: Kind, title: String, detail: String, date: Date, hasTime: Bool) {
            self.id = id
            self.kind = kind
            self.title = title
            self.detail = detail
            self.date = date
            self.hasTime = hasTime
        }
    }

    public var entries: [Entry]
    public var isEmpty: Bool { entries.isEmpty }

    /// Keeps the entries that fall on `now`'s calendar day, day-only rows first,
    /// then by time. Equal times keep a steady order by title and id.
    public static func make(entries: [Entry], now: Date, calendar: Calendar) -> DayTimeline {
        let day = calendar.startOfDay(for: now)
        let kept = entries.filter { calendar.startOfDay(for: $0.date) == day }
        let sorted = kept.sorted { lhs, rhs in
            if lhs.hasTime != rhs.hasTime { return !lhs.hasTime }
            if lhs.date != rhs.date { return lhs.date < rhs.date }
            return lhs.title != rhs.title ? lhs.title < rhs.title : lhs.id < rhs.id
        }
        return DayTimeline(entries: sorted)
    }

    /// "2 meals · 1 session": a count of what happened, nothing about what did not.
    public var summary: String {
        let meals = entries.filter { $0.kind == .meal }.count
        let sessions = entries.filter { $0.kind == .session }.count
        let slept = entries.contains { $0.kind == .sleep }
        var parts: [String] = []
        if slept { parts.append("slept") }
        if sessions > 0 { parts.append(ForgePlural.count(sessions, "session")) }
        if meals > 0 { parts.append(ForgePlural.count(meals, "meal")) }
        return parts.joined(separator: " · ")
    }
}
