import Foundation

/// The best of what Forge has seen so far, beyond the lifts: the longest
/// night of sleep and the biggest sessions. Only things that went well are
/// listed. Nothing here ranks a person against anyone else.
public struct PersonalBests: Equatable, Sendable {
    public struct Night: Equatable, Sendable {
        public var date: Date
        public var hours: Double
        public init(date: Date, hours: Double) {
            self.date = date
            self.hours = hours
        }
    }

    public struct Session: Equatable, Sendable {
        public var date: Date
        public var minutes: Int
        public var volume: Int
        public init(date: Date, minutes: Int, volume: Int) {
            self.date = date
            self.minutes = minutes
            self.volume = volume
        }
    }

    public struct Best: Equatable, Sendable, Identifiable {
        public var id: String
        public var title: String
        public var value: String
        public var unit: String
        public var date: Date
        public var systemImage: String
        /// Set only for the volume best. History keeps volume in pounds, so the
        /// screen converts it to the person's units; `value` and `unit` stay empty.
        public var volumePounds: Int?
    }

    public var bests: [Best]
    public var isEmpty: Bool { bests.isEmpty }

    /// A "best" needs at least this many nights or sessions behind it, so a
    /// single data point is not called a record.
    public static let minimumSamples = 3

    public static func make(nights: [Night], sessions: [Session]) -> PersonalBests {
        var out: [Best] = []

        let sleep = oneNightPerDay(nights.filter { $0.hours.isFinite && $0.hours > 0 })
        if sleep.count >= minimumSamples, let top = latestMax(sleep, value: { $0.hours }, when: { $0.date }) {
            out.append(Best(
                id: "sleep",
                title: "Longest night of sleep",
                value: hoursText(top.hours),
                unit: "",
                date: top.date,
                systemImage: "moon.zzz",
                volumePounds: nil
            ))
        }

        let done = sessions.filter { $0.minutes > 0 }
        if done.count >= minimumSamples {
            if let top = latestMax(done, value: { Double($0.minutes) }, when: { $0.date }) {
                out.append(Best(
                    id: "longest",
                    title: "Longest session",
                    value: "\(top.minutes)",
                    unit: "min",
                    date: top.date,
                    systemImage: "timer",
                    volumePounds: nil
                ))
            }
            let loaded = done.filter { $0.volume > 0 }
            if loaded.count >= minimumSamples, let top = latestMax(loaded, value: { Double($0.volume) }, when: { $0.date }) {
                out.append(Best(
                    id: "volume",
                    title: "Most total volume",
                    value: "",
                    unit: "",
                    date: top.date,
                    systemImage: "scalemass",
                    volumePounds: top.volume
                ))
            }
        }
        return PersonalBests(bests: out)
    }

    /// Two rows on the same calendar day are one night stored twice: keep the longer.
    private static func oneNightPerDay(_ nights: [Night]) -> [Night] {
        var longest: [Date: Night] = [:]
        let calendar = Calendar.current
        for night in nights {
            let day = calendar.startOfDay(for: night.date)
            if let kept = longest[day], kept.hours >= night.hours { continue }
            longest[day] = night
        }
        return Array(longest.values)
    }

    /// The biggest value; among equals, the most recent.
    private static func latestMax<T>(_ items: [T], value: (T) -> Double, when: (T) -> Date) -> T? {
        items.max { lhs, rhs in
            let l = value(lhs), r = value(rhs)
            return l != r ? l < r : when(lhs) < when(rhs)
        }
    }

    private static func hoursText(_ hours: Double) -> String {
        guard hours.isFinite else { return "–" }
        let rounded = (hours * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded)) h" : String(format: "%.1f h", rounded)
    }
}
