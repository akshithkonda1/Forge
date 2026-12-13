import Foundation
#if canImport(Network)
import Network
#endif

// Offline mode: ARIA keeps going without signal.
//
// The person picks where ARIA thinks (Auto, On this phone, Cloud), or tells
// ARIA ahead of time: "I'm camping at Yosemite January 7th to the 10th, run
// locally." While the phone still has signal it asks the backend for an
// offline pack (`POST /ai/offline-pack`): Python plans every day of the window
// up front, with a short ordered list of if-then rules. Offline, the phone
// only checks those rules against its own readings and takes the first match.
// Afterwards it reports which rule ran each day (`POST /ai/offline-recap`), as
// rule ids only, so Claude and Grok pick up where the phone left off.
//
// Safety never depends on any of this: AriaSafetyTriage runs on this iPhone
// before every turn, in every mode.
//
// Everything here is pure and Foundation-only so it is unit tested without a
// device. The rule evaluator is pinned to the Python one by
// shared/offline-pack-cases.json (AriaOfflinePackTests,
// backend/tests/test_offline_pack.py).

// MARK: - Where ARIA thinks

/// The person's own choice in Settings.
public enum AriaRunPreference: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Cloud when there is signal, this phone when there isn't. The default.
    case auto
    /// Always this phone, even with signal.
    case onDevice
    /// Cloud whenever it can be reached.
    case cloud

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .auto: return "Auto"
        case .onDevice: return "On this phone"
        case .cloud: return "Cloud"
        }
    }

    public var detail: String {
        switch self {
        case .auto: return "Cloud when you have signal, this phone when you don't."
        case .onDevice: return "ARIA stays on this phone, even with signal."
        case .cloud: return "ARIA uses the cloud whenever it can reach it."
        }
    }
}

/// Why ARIA is answering from this phone right now.
public enum AriaOnDeviceReason: String, Codable, Sendable {
    case userChose
    case plannedWindow
    case noSignal
    /// This build has no live backend configured (offline TestFlight builds).
    case cloudNotSet
}

public enum AriaRunDecision: Equatable, Sendable {
    case cloud
    case onDevice(AriaOnDeviceReason)

    public var isOnDevice: Bool {
        if case .onDevice = self { return true }
        return false
    }
}

public enum AriaRunResolver {
    /// One place decides, in this order: no backend in this build, the
    /// person's choice, a planned window covering today, then signal.
    public static func resolve(
        preference: AriaRunPreference,
        window: AriaOfflineWindow?,
        today: String,
        isOnline: Bool,
        cloudConfigured: Bool
    ) -> AriaRunDecision {
        if !cloudConfigured { return .onDevice(.cloudNotSet) }
        if preference == .onDevice { return .onDevice(.userChose) }
        if let window, window.contains(today) { return .onDevice(.plannedWindow) }
        if !isOnline { return .onDevice(.noSignal) }
        return .cloud
    }
}

// MARK: - The window

/// A planned stretch offline. Dates are `yyyy-MM-dd` in the person's own
/// calendar, the same form the backend takes.
public struct AriaOfflineWindow: Codable, Equatable, Sendable {
    public static let maxDays = 14
    public static let maxLeadDays = 60
    public static let maxReasonCharacters = 120

    public var start: String
    public var end: String
    public var reason: String?

    public init(start: String, end: String, reason: String? = nil) {
        self.start = start
        self.end = end
        self.reason = AriaOfflineWindow.cleanReason(reason)
    }

    /// ISO day strings compare correctly as plain strings.
    public func contains(_ day: String) -> Bool { start <= day && day <= end }
    public func isOver(today: String) -> Bool { today > end }

    public var days: Int {
        guard let s = AriaOfflineDay.date(start), let e = AriaOfflineDay.date(end) else { return 0 }
        return (AriaOfflineDay.calendar.dateComponents([.day], from: s, to: e).day ?? -1) + 1
    }

    /// Same rules as `offline_pack.parse_window`, so the phone never proposes
    /// a window the backend would refuse.
    public func validationError(today: String) -> String? {
        guard let s = AriaOfflineDay.date(start), let e = AriaOfflineDay.date(end),
              let t = AriaOfflineDay.date(today) else {
            return "I couldn't read those dates."
        }
        if e < s { return "That window ends before it starts." }
        if e < t { return "That window is already over." }
        if days > Self.maxDays { return "I can plan up to \(Self.maxDays) days offline at a time." }
        let lead = AriaOfflineDay.calendar.dateComponents([.day], from: t, to: s).day ?? 0
        if lead > Self.maxLeadDays { return "I can plan an offline stretch up to \(Self.maxLeadDays) days ahead." }
        return nil
    }

    public static func cleanReason(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let text = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        return String(text.prefix(maxReasonCharacters)).trimmingCharacters(in: .whitespaces)
    }

    /// "Jan 7 to Jan 10" for ARIA's lines.
    public var spokenSpan: String {
        let a = AriaOfflineDay.spoken(start)
        let b = AriaOfflineDay.spoken(end)
        return start == end ? a : "\(a) to \(b)"
    }
}

/// Day-string helpers. Gregorian, POSIX, the device's own time zone: the
/// person's calendar day, which is what the backend plans by.
public enum AriaOfflineDay {
    public static var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = .current
        return c
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = calendar.timeZone
        f.dateFormat = format
        return f
    }

    public static func string(_ date: Date) -> String { formatter("yyyy-MM-dd").string(from: date) }
    public static func date(_ day: String) -> Date? { formatter("yyyy-MM-dd").date(from: day) }

    public static func spoken(_ day: String) -> String {
        guard let d = date(day) else { return day }
        return formatter("MMM d").string(from: d)
    }

    public static func adding(_ days: Int, to day: String) -> String? {
        guard let d = date(day), let next = calendar.date(byAdding: .day, value: days, to: d) else { return nil }
        return string(next)
    }
}

// MARK: - The pack

public struct AriaOfflinePackRule: Codable, Equatable, Sendable {
    public struct Condition: Codable, Equatable, Sendable {
        public var metric: String
        public var op: String
        public var value: Double
        public init(metric: String, op: String, value: Double) {
            self.metric = metric
            self.op = op
            self.value = value
        }
    }

    public var id: String
    public var when: Condition?
    public var step: String
    public var stance: String

    public init(id: String, when: Condition?, step: String, stance: String) {
        self.id = id
        self.when = when
        self.step = step
        self.stance = stance
    }

    // `when: null` must decode as nil, not be dropped as a missing key.
    enum CodingKeys: String, CodingKey { case id, when, step, stance }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(when, forKey: .when)
        try c.encode(step, forKey: .step)
        try c.encode(stance, forKey: .stance)
    }
}

public struct AriaOfflinePackDay: Codable, Equatable, Sendable {
    public var date: String
    public var weekday: Int?
    public var isRest: Bool?
    public var rules: [AriaOfflinePackRule]

    public init(date: String, weekday: Int? = nil, isRest: Bool? = nil, rules: [AriaOfflinePackRule]) {
        self.date = date
        self.weekday = weekday
        self.isRest = isRest
        self.rules = rules
    }
}

public struct AriaOfflinePack: Codable, Equatable, Sendable {
    public struct Window: Codable, Equatable, Sendable {
        public var start: String
        public var end: String
        public var reason: String?
    }

    public var version: Int
    public var generatedAt: String?
    public var window: Window
    public var days: [AriaOfflinePackDay]
    public var remembered: Bool?

    public init(version: Int = 1, generatedAt: String? = nil, window: Window, days: [AriaOfflinePackDay], remembered: Bool? = nil) {
        self.version = version
        self.generatedAt = generatedAt
        self.window = window
        self.days = days
        self.remembered = remembered
    }

    public static let supportedVersion = 1

    public func day(_ date: String) -> AriaOfflinePackDay? { days.first { $0.date == date } }

    /// Does this pack cover the window the person confirmed?
    public func covers(_ window: AriaOfflineWindow) -> Bool {
        version == Self.supportedVersion && self.window.start == window.start && self.window.end == window.end
    }

    public static func decode(_ data: Data) throws -> AriaOfflinePack {
        try JSONDecoder().decode(AriaOfflinePack.self, from: data)
    }
}

/// What the phone measured this morning. Never sent to the backend.
public struct AriaOfflineReadings: Equatable, Sendable {
    public var sleepHours: Double?
    public var readinessScore: Double?

    public init(sleepHours: Double? = nil, readinessScore: Double? = nil) {
        self.sleepHours = sleepHours
        self.readinessScore = readinessScore
    }

    func value(_ metric: String) -> Double? {
        switch metric {
        case "sleepHours": return sleepHours.flatMap { $0.isFinite ? $0 : nil }
        case "readinessScore": return readinessScore.flatMap { $0.isFinite ? $0 : nil }
        default: return nil
        }
    }
}

public enum AriaOfflinePackEvaluator {
    /// Mirror of `offline_pack.pick_rule`: first match wins, a missing
    /// reading never matches, an unknown metric or op never matches. Nil only
    /// for a malformed day with no catch-all rule.
    public static func pickRule(_ day: AriaOfflinePackDay, readings: AriaOfflineReadings) -> AriaOfflinePackRule? {
        for rule in day.rules {
            guard let when = rule.when else { return rule }
            guard let value = readings.value(when.metric) else { continue }
            if when.op == "lt", value < when.value { return rule }
        }
        return nil
    }
}

// MARK: - Understanding "run locally Jan 7 to 10, I'm camping"

public enum AriaOfflineIntent {
    private static let triggers = [
        "run locally", "run local", "go local", "stay local", "on this phone only",
        "go offline", "going offline", "be offline", "i'll be offline", "i will be offline",
        "off grid", "off-grid", "offgrid", "no signal", "no service", "without signal",
        "offline mode",
    ]

    private static let months: [(String, Int)] = [
        ("january", 1), ("february", 2), ("march", 3), ("april", 4), ("may", 5), ("june", 6),
        ("july", 7), ("august", 8), ("september", 9), ("october", 10), ("november", 11), ("december", 12),
        ("sept", 9), ("jan", 1), ("feb", 2), ("mar", 3), ("apr", 4), ("jun", 6), ("jul", 7),
        ("aug", 8), ("sep", 9), ("oct", 10), ("nov", 11), ("dec", 12),
    ]

    /// True when the message is about going offline at all.
    public static func mentionsOffline(_ text: String) -> Bool {
        let lower = text.lowercased()
        return triggers.contains { lower.contains($0) }
    }

    /// A proposed window, or nil when the message isn't asking for one or the
    /// dates can't be read. `today` is `yyyy-MM-dd`.
    public static func parse(_ text: String, today: String) -> AriaOfflineWindow? {
        guard mentionsOffline(text), let span = span(in: text, today: today) else { return nil }
        return AriaOfflineWindow(start: span.0, end: span.1, reason: reason(in: text))
    }

    private static let tripPhrases = [
        "out of town", "going away", "go away", "trip", "traveling", "travelling", "travel to",
        "vacation", "holiday", "camping", "backpacking", "hiking", "road trip", "heading to",
        "flying to", "fly to", "visiting", "cruise", "out of the country",
    ]

    /// "I'm going out of town for 4 days": a trip, said without saying
    /// whether there'll be signal. ARIA asks rather than assumes.
    public static func mentionsTrip(_ text: String) -> Bool {
        let lower = text.lowercased()
        return tripPhrases.contains { lower.contains($0) }
    }

    /// A trip that didn't say whether it's offline: the span when one can be
    /// read ("for 4 days", "Jan 7 to 10"), else a trip with no dates yet.
    /// Nil for anything else, including a message that already says offline
    /// (`parse` handles that one straight away).
    public static func trip(_ text: String, today: String) -> AriaPendingTrip? {
        guard mentionsTrip(text), !mentionsOffline(text), soundsAhead(text) else { return nil }
        let window = span(in: text, today: today).map {
            AriaOfflineWindow(start: $0.0, end: $0.1, reason: reason(in: text))
        }
        return AriaPendingTrip(window: window, reason: reason(in: text))
    }

    private static let aheadCues = [
        "going", "gonna", "i'll be", "i will be", "heading", "leaving", "next ", "tomorrow",
        "this weekend", "planning", "plan to", "will be", "about to", "upcoming", "soon",
    ]

    /// A trip still to come, not one being told about ("I went hiking").
    static func soundsAhead(_ text: String) -> Bool {
        let lower = text.lowercased().replacingOccurrences(of: "’", with: "'")
        return aheadCues.contains { lower.contains($0) }
    }

    /// Dates first, then a length ("for 4 days", "for a week") counted from
    /// today, or tomorrow when the message says so.
    static func span(in text: String, today: String) -> (String, String)? {
        if let dates = dateSpan(in: text, today: today) { return dates }
        guard let days = dayCount(in: text) else { return nil }
        let lower = text.lowercased()
        let start = lower.contains("tomorrow") ? (AriaOfflineDay.adding(1, to: today) ?? today) : today
        guard let end = AriaOfflineDay.adding(days - 1, to: start) else { return nil }
        return (start, end)
    }

    private static let numberWords: [String: Int] = [
        "a": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7,
        "eight": 8, "nine": 9, "ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14,
        "couple": 2, "few": 3,
    ]

    /// "4 days", "four days", "a week", "two weeks", "the weekend".
    static func dayCount(in text: String) -> Int? {
        let tokens = tokenize(text.lowercased())
        if tokens.contains("weekend") { return 2 }
        for (index, token) in tokens.enumerated() where index > 0 {
            let unit: Int
            switch token {
            case "day", "days", "night", "nights": unit = 1
            case "week", "weeks": unit = 7
            default: continue
            }
            var prior = tokens[index - 1]
            if prior == "of", index > 1 { prior = tokens[index - 2] }  // "a couple of days"
            if let n = Int(prior) ?? numberWords[prior], n > 0 { return n * unit }
        }
        return nil
    }

    /// Finds "January 7th to the 10th", "Jan 7 - Jan 10", "1/7 to 1/10",
    /// "2027-01-07 to 2027-01-10", or a single day.
    static func dateSpan(in text: String, today: String) -> (String, String)? {
        let lower = text.lowercased()
        guard let todayDate = AriaOfflineDay.date(today) else { return nil }
        let year = AriaOfflineDay.calendar.component(.year, from: todayDate)

        var found: [(month: Int?, day: Int, year: Int?)] = []
        let tokens = tokenize(lower)
        var i = 0
        var lastMonth: Int?
        while i < tokens.count {
            let tok = tokens[i]
            if let iso = isoDate(tok) {
                found.append((iso.1, iso.2, iso.0)); lastMonth = iso.1
            } else if let slash = slashDate(tok) {
                found.append((slash.0, slash.1, nil)); lastMonth = slash.0
            } else if let month = month(tok) {
                if i + 1 < tokens.count, let d = dayNumber(tokens[i + 1]) {
                    found.append((month, d, nil)); lastMonth = month; i += 1
                } else {
                    lastMonth = month
                }
            } else if let d = dayNumber(tok), lastMonth != nil, !found.isEmpty,
                      isOrdinal(tok) || (i > 0 && ["to", "through", "thru", "until", "till", "-", "and"].contains(tokens[i - 1]))
                        || (i > 1 && tokens[i - 1] == "the") {
                found.append((nil, d, nil))
            }
            i += 1
            if found.count == 2 { break }
        }
        guard let first = found.first, let firstMonth = first.month else { return nil }
        let second = found.count > 1 ? found[1] : first
        let secondMonth = second.month ?? firstMonth

        func make(_ y: Int, _ m: Int, _ d: Int) -> String? {
            var comps = DateComponents()
            comps.year = y; comps.month = m; comps.day = d
            guard let date = AriaOfflineDay.calendar.date(from: comps),
                  AriaOfflineDay.calendar.component(.day, from: date) == d else { return nil }
            return AriaOfflineDay.string(date)
        }

        // The end rolls into next year when its month comes first ("Dec 28
        // through Jan 2"); a span already past means next year ("January 7th"
        // said in December).
        func span(_ startYear: Int) -> (String, String)? {
            var endYear = second.year ?? startYear
            if second.year == nil, secondMonth < firstMonth { endYear += 1 }
            guard let s = make(startYear, firstMonth, first.day), let e = make(endYear, secondMonth, second.day) else {
                return nil
            }
            return (s, e)
        }
        guard var result = span(first.year ?? year) else { return nil }
        if first.year == nil, result.1 < today {
            guard let next = span(year + 1) else { return nil }
            result = next
        }
        let (start, end) = result
        return (start, end)
    }

    static func reason(in text: String) -> String? {
        let lower = text.lowercased()
        let markers = ["because ", "since i'm ", "since i am ", "i'm going ", "i am going ",
                       "i'm ", "i'll be ", "i will be ", "for "]
        for marker in markers {
            guard let range = lower.range(of: marker) else { continue }
            var tail = String(text[range.upperBound...])
            if marker == "for ", let first = tail.first, first.isNumber { continue }
            if let stop = tail.firstIndex(where: { ".!?\n".contains($0) }) { tail = String(tail[..<stop]) }
            let cleaned = stripDates(tail)
            let lowered = cleaned.lowercased()
            let aboutMode = ["offline", "local", "signal", "grid", "service", "phone"].contains { lowered.contains($0) }
            if cleaned.count >= 3, !aboutMode { return AriaOfflineWindow.cleanReason(cleaned) }
        }
        return nil
    }

    private static func stripDates(_ text: String) -> String {
        var words = text.split(separator: " ").map(String.init)
        // Drop from the first date word on: "camping at Yosemite from Jan 7".
        let cut = words.firstIndex { w in
            let l = w.lowercased().trimmingCharacters(in: .punctuationCharacters)
            return ["from", "on", "between", "starting", "for", "this", "next", "tomorrow"].contains(l) || month(l) != nil || isoDate(l) != nil || slashDate(l) != nil
        }
        if let cut { words = Array(words[..<cut]) }
        return words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: " ,;:-"))
    }

    private static func tokenize(_ text: String) -> [String] {
        var spaced = text.replacingOccurrences(of: "–", with: " - ").replacingOccurrences(of: "—", with: " - ")
        spaced = spaced.replacingOccurrences(of: ",", with: " ")
        return spaced.split(whereSeparator: { $0 == " " || $0 == "\n" }).map {
            String($0).trimmingCharacters(in: CharacterSet(charactersIn: ".!?;:()"))
        }.flatMap { tok -> [String] in
            // "7-10" or "7th-10th" without spaces.
            if tok.contains("-"), isoDate(tok) == nil {
                return tok.split(separator: "-", omittingEmptySubsequences: false).enumerated().flatMap { idx, piece in
                    idx == 0 ? [String(piece)] : ["-", String(piece)]
                }.filter { !$0.isEmpty }
            }
            return [tok]
        }
    }

    private static func month(_ tok: String) -> Int? {
        months.first { $0.0 == tok }?.1
    }

    private static func isOrdinal(_ tok: String) -> Bool {
        ["st", "nd", "rd", "th"].contains { tok.hasSuffix($0) } && tok.first?.isNumber == true
    }

    private static func dayNumber(_ tok: String) -> Int? {
        var t = tok
        for suffix in ["st", "nd", "rd", "th"] where t.hasSuffix(suffix) { t.removeLast(suffix.count) }
        guard let n = Int(t), (1...31).contains(n) else { return nil }
        return n
    }

    private static func isoDate(_ tok: String) -> (Int, Int, Int)? {
        let p = tok.split(separator: "-")
        guard p.count == 3, p[0].count == 4, let y = Int(p[0]), let m = Int(p[1]), let d = Int(p[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        return (y, m, d)
    }

    private static func slashDate(_ tok: String) -> (Int, Int)? {
        let p = tok.split(separator: "/")
        guard p.count == 2 || p.count == 3, let m = Int(p[0]), let d = Int(p[1]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        return (m, d)
    }

    // MARK: Yes / no to a proposal

    public static func isConfirmation(_ text: String) -> Bool {
        let t = normalized(text)
        return ["yes", "yeah", "yep", "yup", "sure", "confirm", "do it", "sounds right", "correct",
                "that's right", "thats right", "ok", "okay", "go ahead", "please do"].contains(t)
            || t.hasPrefix("yes ") || t.hasPrefix("yeah ")
    }

    public static func isDecline(_ text: String) -> Bool {
        let t = normalized(text)
        return ["no", "nope", "nah", "cancel", "never mind", "nevermind", "don't", "dont", "stop"].contains(t)
            || t.hasPrefix("no ") || t.hasPrefix("no,") || t.hasPrefix("nope") || t.hasPrefix("nah")
    }

    /// "I'm back", "end offline", "back online": end a window early.
    public static func isEndingEarly(_ text: String) -> Bool {
        let t = normalized(text)
        return ["i'm back", "im back", "back online", "end offline", "end offline mode",
                "stop offline mode", "cancel offline", "cancel offline mode"].contains(t)
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?,"))
            .replacingOccurrences(of: "’", with: "'")
    }
}

/// A trip mentioned without saying whether there'll be signal.
public struct AriaPendingTrip: Codable, Equatable, Sendable {
    public var window: AriaOfflineWindow?
    public var reason: String?

    public init(window: AriaOfflineWindow?, reason: String?) {
        self.window = window
        self.reason = reason
    }
}

/// What the person said back to "will you be off the grid?".
public enum AriaTripAnswer: Equatable, Sendable {
    /// These days. Propose them.
    case days(AriaOfflineWindow)
    /// Yes, the whole trip (only when the trip had dates).
    case wholeTrip(AriaOfflineWindow)
    /// Yes, but which days isn't known yet.
    case askWhichDays
    case noSignalNeeded
    /// Not an answer: they moved on.
    case unrelated

    public static func classify(_ text: String, trip: AriaPendingTrip, today: String) -> AriaTripAnswer {
        if let dates = AriaOfflineIntent.span(in: text, today: today) {
            let reason = AriaOfflineIntent.reason(in: text) ?? trip.reason
            return .days(AriaOfflineWindow(start: dates.0, end: dates.1, reason: reason))
        }
        let lower = text.lowercased()
        let partial = ["some days", "part of", "a few days", "some of", "partly", "for part"].contains { lower.contains($0) }
        let whole = ["whole", "entire", "all of it", "the trip", "every day", "all days", "the whole time"].contains { lower.contains($0) }
        if AriaOfflineIntent.isDecline(text) { return .noSignalNeeded }
        if AriaOfflineIntent.isConfirmation(text) || whole || partial || AriaOfflineIntent.mentionsOffline(text) {
            if partial { return .askWhichDays }
            if let window = trip.window { return .wholeTrip(window) }
            return .askWhichDays
        }
        return .unrelated
    }
}

// MARK: - What ARIA says

public enum AriaOfflineCopy {
    public static func proposal(_ window: AriaOfflineWindow) -> String {
        let why = window.reason.map { ", \($0)" } ?? ""
        return "Offline \(window.spokenSpan)\(why). Sound right? I'll plan those days now, while you still have signal."
    }

    public static func confirmed(_ window: AriaOfflineWindow, planned: Bool) -> String {
        if planned {
            return "Done. I've planned \(window.spokenSpan), and I'll work from this phone then. "
                + "Safety checks still work with no signal. When you're back, I'll catch up on everything."
        }
        return "Got it, I'll work from this phone \(window.spokenSpan). I couldn't reach the cloud to plan those days, "
            + "so ask me again while you have signal and I'll set them up. Safety checks still work with no signal."
    }

    public static let declined = "No problem, I'll stay as I am."

    /// The follow-up when someone mentions a trip without saying whether
    /// they'll have signal.
    public static func tripQuestion(_ trip: AriaPendingTrip) -> String {
        if let window = trip.window {
            let span = window.start == window.end ? "on \(window.spokenSpan)" : "from \(window.spokenSpan)"
            return "Sounds good. Will you be off the grid or without signal at any point \(span)? "
                + "If so, I'll plan those days now so I can keep coaching you offline."
        }
        return "Sounds good. Will you be off the grid or without signal at any point? "
            + "Tell me the days and I'll plan them now so I can keep coaching you offline."
    }

    public static let whichDays = "Which days will you be without signal?"
    public static let tripStaysOnline = "Got it, I'll stay connected as usual. If you lose signal anyway, I'll switch to this phone on my own."
    public static let endedEarly = "Welcome back. I'm off the offline plan, and I'll catch up on what happened."

    /// Leads an answer from this phone, so the person always knows why.
    public static func notice(_ reason: AriaOnDeviceReason) -> String? {
        switch reason {
        case .noSignal:
            return "You're offline, so I'm working from what's on this phone."
        case .plannedWindow:
            return "You're on your offline stretch, so I'm working from the plan we set."
        case .userChose, .cloudNotSet:
            return nil
        }
    }

    public static func todayLine(_ rule: AriaOfflinePackRule) -> String {
        "Today's plan: \(rule.step)"
    }
}

// MARK: - What the phone keeps

/// Everything offline mode stores. Health readings are never in here.
public struct AriaOfflineState: Codable, Equatable, Sendable {
    public var preference: AriaRunPreference = .auto
    public var pendingProposal: AriaOfflineWindow?
    /// A trip ARIA just asked about ("will you be off the grid?").
    public var pendingTrip: AriaPendingTrip?
    public var window: AriaOfflineWindow?
    public var pack: AriaOfflinePack?
    /// Rule id the phone followed, by day. Recapped as ids only.
    public var followed: [String: String] = [:]
    public var localTurns: Int = 0
    /// The window whose recap still has to reach the backend.
    public var recapDue: AriaOfflineWindow?

    public init() {}

    /// The window has passed (or was ended early): queue its recap and clear it.
    public mutating func closeWindow() {
        guard let window else { return }
        recapDue = window
        self.window = nil
        pack = nil
    }

    public mutating func closeWindowIfOver(today: String) {
        if let window, window.isOver(today: today) { closeWindow() }
    }

    /// Followed rule ids in date order, for the recap.
    public func followedInOrder(for window: AriaOfflineWindow) -> [String] {
        followed.filter { window.contains($0.key) }.sorted { $0.key < $1.key }.map(\.value)
    }

    public mutating func recapSent() {
        if let done = recapDue {
            followed = followed.filter { !done.contains($0.key) }
        }
        recapDue = nil
        localTurns = 0
    }
}

public final class AriaOfflineStore: @unchecked Sendable {
    public static let shared = AriaOfflineStore()

    private let defaults: UserDefaults
    private let key: String
    private let lock = NSLock()

    public init(defaults: UserDefaults = .standard, key: String = "forge.aria.offlineMode") {
        self.defaults = defaults
        self.key = key
    }

    public var state: AriaOfflineState {
        lock.lock(); defer { lock.unlock() }
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(AriaOfflineState.self, from: data) else {
            return AriaOfflineState()
        }
        return decoded
    }

    @discardableResult
    public func update(_ change: (inout AriaOfflineState) -> Void) -> AriaOfflineState {
        lock.lock(); defer { lock.unlock() }
        var current = (defaults.data(forKey: key)).flatMap { try? JSONDecoder().decode(AriaOfflineState.self, from: $0) }
            ?? AriaOfflineState()
        change(&current)
        if let data = try? JSONEncoder().encode(current) {
            defaults.set(data, forKey: key)
        }
        return current
    }
}

// MARK: - Requests the phone sends

public struct AriaOfflinePackRequest: Codable, Equatable, Sendable {
    public var start: String
    public var end: String
    public var reason: String?
    public init(_ window: AriaOfflineWindow) {
        start = window.start
        end = window.end
        reason = window.reason
    }
}

public struct AriaOfflineRecapRequest: Codable, Equatable, Sendable {
    public var start: String
    public var end: String
    public var reason: String?
    public var followed: [String]
    public var localTurns: Int
    public init(window: AriaOfflineWindow, followed: [String], localTurns: Int) {
        start = window.start
        end = window.end
        reason = window.reason
        self.followed = followed
        self.localTurns = localTurns
    }
}

// MARK: - Signal


/// Whether the phone can reach the internet right now, updated the moment
/// the path changes, so ARIA moves to this phone mid-session without waiting
/// for a request to time out.
public final class AriaConnectivity: @unchecked Sendable {
    public static let shared = AriaConnectivity()

    private let lock = NSLock()
    private var online = true
    private var handlers: [(Bool) -> Void] = []
    #if canImport(Network)
    private let monitor = NWPathMonitor()
    private let queue = DispatchQueue(label: "forge.aria.connectivity")
    #endif

    private init() {
        #if canImport(Network)
        monitor.pathUpdateHandler = { [weak self] path in
            self?.set(path.status == .satisfied)
        }
        monitor.start(queue: queue)
        #endif
    }

    /// How long a failed request counts as "no signal" when the path still
    /// says it's up (captive Wi-Fi, one bar). Then the cloud is tried again.
    public static let unreachableHold: TimeInterval = 60
    private var unreachableAt: Date?

    public var isOnline: Bool {
        lock.lock(); defer { lock.unlock() }
        if let at = unreachableAt, Date().timeIntervalSince(at) < Self.unreachableHold { return false }
        return online
    }

    /// Called on a background queue whenever signal comes or goes.
    public func onChange(_ handler: @escaping (Bool) -> Void) {
        lock.lock(); handlers.append(handler); lock.unlock()
    }

    /// The request itself failed in transport: treat it as no signal now
    /// rather than waiting for the monitor to notice.
    public func markUnreachable() {
        lock.lock()
        let wasOnline = online && unreachableAt == nil
        unreachableAt = Date()
        let current = handlers
        lock.unlock()
        if wasOnline { current.forEach { $0(false) } }
    }

    /// A cloud request just worked.
    public func markReachable() {
        lock.lock(); unreachableAt = nil; lock.unlock()
    }

    func set(_ value: Bool) {
        lock.lock()
        let changed = online != value
        online = value
        if value { unreachableAt = nil }
        let current = handlers
        lock.unlock()
        if changed { current.forEach { $0(value) } }
    }
}
