import Foundation

/// A calm look back at the last seven days: sleep, sessions, one thing that
/// went well and one gentle thing for next week. Built only from what Forge
/// already holds on this phone. It never mentions a streak that broke, and
/// never says a night or a week was bad.
public struct WeeklyLookBack: Equatable, Sendable {
    /// A night with Health sleep, `daysAgo` 0 being last night.
    public struct Night: Equatable, Sendable {
        public var daysAgo: Int
        public var hours: Double
        public init(daysAgo: Int, hours: Double) {
            self.daysAgo = daysAgo
            self.hours = hours
        }
    }

    /// A finished session, `daysAgo` 0 being today.
    public struct Session: Equatable, Sendable {
        public var daysAgo: Int
        public var minutes: Int
        public init(daysAgo: Int, minutes: Int) {
            self.daysAgo = daysAgo
            self.minutes = minutes
        }
    }

    /// Days in the week being looked back on (today and the six before it).
    public static let windowDays = 7
    /// Fewer nights than this and the sleep read is too thin to comment on.
    public static let nightsForSleepRead = 3

    public var nightsLogged: Int
    public var averageSleepHours: Double?
    public var previousAverageSleepHours: Double?
    public var sessions: Int
    public var previousSessions: Int
    public var activeMinutes: Int
    public var headline: String
    public var wentWell: String?
    public var nextWeek: String

    /// False until there is at least one night or one session to talk about.
    public var hasAnything: Bool { nightsLogged > 0 || sessions > 0 }

    /// Shorter than this is a nap or a fragment, not a night.
    public static let minimumNightHours = 3.0
    /// Nights are keyed by bedtime or by wake day depending on where they came
    /// from, so last night may sit at 0 or 1 day back. Looking one day further
    /// and keeping the seven most recent nights counts a full week either way.
    public static let nightLookBackDays = 8

    public static func make(nights: [Night], sessions: [Session]) -> WeeklyLookBack {
        let thisNights = nightsIn(nights, from: 0, to: nightLookBackDays - 1)
        let lastNights = nightsIn(nights, from: nightLookBackDays, to: nightLookBackDays + windowDays - 1)
        let thisSessions = sessions.filter { (0..<windowDays).contains($0.daysAgo) }
        let lastSessions = sessions.filter { (windowDays..<(windowDays * 2)).contains($0.daysAgo) }

        let average = mean(thisNights.map(\.hours), minimum: nightsForSleepRead)
        let previousAverage = mean(lastNights.map(\.hours), minimum: nightsForSleepRead)
        let minutes = thisSessions.map(\.minutes).reduce(0, +)

        var result = WeeklyLookBack(
            nightsLogged: thisNights.count,
            averageSleepHours: average,
            previousAverageSleepHours: previousAverage,
            sessions: thisSessions.count,
            previousSessions: lastSessions.count,
            activeMinutes: minutes,
            headline: "",
            wentWell: nil,
            nextWeek: ""
        )
        result.headline = result.makeHeadline()
        result.wentWell = result.makeWentWell()
        result.nextWeek = result.makeNextWeek()
        return result
    }

    /// One night per day back (the longest), real nights only, newest seven.
    private static func nightsIn(_ nights: [Night], from first: Int, to last: Int) -> [Night] {
        var longest: [Int: Night] = [:]
        for night in nights
        where night.hours.isFinite && night.hours >= minimumNightHours && (first...last).contains(night.daysAgo) {
            if let kept = longest[night.daysAgo], kept.hours >= night.hours { continue }
            longest[night.daysAgo] = night
        }
        return Array(longest.values.sorted { $0.daysAgo < $1.daysAgo }.prefix(windowDays))
    }

    public static func hoursText(_ hours: Double) -> String {
        guard hours.isFinite else { return "–" }
        let rounded = (hours * 10).rounded() / 10
        return rounded == rounded.rounded() ? "\(Int(rounded)) h" : String(format: "%.1f h", rounded)
    }

    // MARK: Words

    private func makeHeadline() -> String {
        guard hasAnything else { return "Nothing to look back on yet" }
        var parts: [String] = []
        if sessions > 0 { parts.append(ForgePlural.count(sessions, "session")) }
        if let average = averageSleepHours { parts.append("\(Self.hoursText(average)) of sleep a night") }
        if parts.isEmpty { parts.append(ForgePlural.count(nightsLogged, "night") + " of sleep logged") }
        return parts.joined(separator: " · ")
    }

    private func makeWentWell() -> String? {
        if sessions >= 3 {
            return "You trained \(ForgePlural.count(sessions, "time")) this week. That’s a real rhythm."
        }
        if previousSessions > 0, sessions > previousSessions {
            return "\(ForgePlural.count(sessions, "session")), up from \(previousSessions) the week before."
        }
        if let average = averageSleepHours, average >= 7 {
            return "Sleep averaged \(Self.hoursText(average)) a night. Your body noticed."
        }
        if let average = averageSleepHours, let previous = previousAverageSleepHours, average - previous >= 0.3 {
            return "Sleep crept up to \(Self.hoursText(average)) a night, from \(Self.hoursText(previous))."
        }
        if sessions >= 1 {
            return "You showed up \(ForgePlural.count(sessions, "time")). That counts."
        }
        if nightsLogged >= 1 {
            return "\(ForgePlural.count(nightsLogged, "night")) of sleep logged. That’s what ARIA learns from."
        }
        return nil
    }

    private func makeNextWeek() -> String {
        if nightsLogged < Self.nightsForSleepRead {
            return "Wear your watch to bed a few more nights and next week’s picture gets sharper."
        }
        if sessions == 0 {
            return "One easy session early in the week is plenty to get things moving."
        }
        if let average = averageSleepHours, average < 7 {
            return "Try winding down a little earlier on two nights. Small moves add up."
        }
        return "Keep the same rhythm. It’s working."
    }

    private static func mean(_ values: [Double], minimum: Int) -> Double? {
        guard values.count >= minimum else { return nil }
        return values.reduce(0, +) / Double(values.count)
    }
}
