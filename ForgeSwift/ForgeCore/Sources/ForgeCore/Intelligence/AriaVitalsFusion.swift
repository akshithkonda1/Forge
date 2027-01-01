import Foundation

/// Heart-rate readings from more than one device, compared on device.
/// Nothing here averages or invents a value: the answer is always one real
/// reading, plus what the other sources said.
public enum AriaSensorKind: Int, Sendable, Equatable, CaseIterable {
    // Lower raw value is trusted first for a live heart rate.
    case chestStrap, watch, ring, band, unknown

    public static func classify(sourceName: String, productType: String?) -> AriaSensorKind {
        let name = sourceName.lowercased()
        if ["h9", "h10", "hrm", "strap", "tickr"].contains(where: { name.contains($0) }) {
            return .chestStrap
        }
        if productType?.hasPrefix("Watch") == true || name.contains("watch") { return .watch }
        if name.contains("oura") || name.contains("ultrahuman") || name.contains("ring") { return .ring }
        if ["fitbit", "whoop", "garmin", "polar", "withings"].contains(where: { name.contains($0) }) {
            return .band
        }
        return .unknown
    }

    public var howItMeasures: String {
        switch self {
        case .chestStrap: return "reads the heart's electrical signal at the chest"
        case .watch: return "reads blood flow with light at the wrist"
        case .ring: return "reads blood flow with light at the finger"
        case .band: return "is a wrist or arm band"
        case .unknown: return "uses a method Forge does not know"
        }
    }
}

/// What the person is doing, which decides what heart rate is believable.
/// The ranges are rough guides for picking between devices, not medical limits,
/// and they never decide whether an emergency alert fires.
public enum AriaActivity: String, Sendable, Equatable, CaseIterable {
    case resting, moving, hardExercise

    public var label: String {
        switch self {
        case .resting: return "Resting"
        case .moving: return "Moving around"
        case .hardExercise: return "Working out hard"
        }
    }

    public var expectedBPM: ClosedRange<Int> {
        switch self {
        case .resting: return 40...100
        case .moving: return 70...140
        case .hardExercise: return 100...200
        }
    }

    var phrase: String {
        switch self {
        case .resting: return "resting"
        case .moving: return "moving around"
        case .hardExercise: return "working out hard"
        }
    }

    /// Forge's read of one heart rate for this activity.
    public func opinion(bpm: Int) -> String {
        if expectedBPM.contains(bpm) { return "\(bpm) bpm is in the usual range while \(phrase)." }
        let side = bpm < expectedBPM.lowerBound ? "lower" : "higher"
        return "\(bpm) bpm is \(side) than usual while \(phrase). Check the fit of your device, and how you feel."
    }
}

public struct AriaHeartReading: Sendable, Equatable {
    public var bpm: Int
    public var at: Date
    public var sourceID: String
    public var sourceName: String
    public var kind: AriaSensorKind

    public init(bpm: Int, at: Date, sourceID: String, sourceName: String, kind: AriaSensorKind) {
        self.bpm = bpm
        self.at = at
        self.sourceID = sourceID
        self.sourceName = sourceName
        self.kind = kind
    }
}

public struct AriaVitalsStatus: Sendable, Equatable {
    public enum Verdict: Sendable, Equatable { case unavailable, single, agree, disagree }

    public var verdict: Verdict
    /// The reading Forge goes by. Nil only when nothing can be measured.
    public var chosen: AriaHeartReading?
    /// The newest reading from each other source.
    public var others: [AriaHeartReading]
    /// Plain-language notes: why this source, and why another may differ.
    public var notes: [String]
}

public enum AriaVitalsFusion {
    /// Outside this range a number is a sensor fault, not a heart rate.
    public static let plausibleBPM = 20...250
    /// A silence longer than this ends a run of "consecutive" readings.
    public static let maxGap: TimeInterval = 15
    /// Sources are compared only when their readings are this close in time.
    public static let liveWindow: TimeInterval = 30
    /// A source clock this far ahead of the phone is still treated as current.
    public static let futureSkew: TimeInterval = 30

    /// How many live workout readings the phone keeps for the safety check.
    public static let liveReadingLimit = 600

    /// Merge a HealthKit batch into the live buffer: drop exact repeats, sort by
    /// time, and keep the newest `limit` readings.
    public static func mergedLiveReadings(
        _ existing: [AriaHeartReading],
        incoming: [AriaHeartReading],
        limit: Int = liveReadingLimit
    ) -> [AriaHeartReading] {
        var merged = uniqued(existing + incoming)
        merged.sort {
            if $0.at != $1.at { return $0.at < $1.at }
            return $0.sourceID < $1.sourceID
        }
        if merged.count > limit {
            return Array(merged.suffix(limit))
        }
        return merged
    }

    /// One source's newest unbroken run, oldest first. Zeros are dropouts, and
    /// values above `plausibleBPM` stay sensor faults. Positive readings below
    /// that range still stay, so a confirmed fall into 1...19 can reach the
    /// safety check.
    public static func latestRun(_ readings: [AriaHeartReading]) -> [AriaHeartReading] {
        let valid = uniqued(readings.filter { $0.bpm > 0 && $0.bpm <= plausibleBPM.upperBound })
            .sorted { $0.at < $1.at }
        guard var next = valid.last else { return [] }
        var run = [next]
        for reading in valid.dropLast().reversed() {
            if next.at.timeIntervalSince(reading.at) > maxGap { break }
            run.append(reading)
            next = reading
        }
        return run.reversed()
    }

    /// Picks one real reading for what the person is doing. Only fresh readings
    /// compete: first those believable for the activity, then the value most
    /// sources back, then the more trusted sensor, then the newest.
    public static func status(
        _ readings: [AriaHeartReading],
        activity: AriaActivity,
        now: Date = Date(),
        window: TimeInterval = liveWindow
    ) -> AriaVitalsStatus {
        let valid = readings.filter { plausibleBPM.contains($0.bpm) && $0.at <= now.addingTimeInterval(1) }
        let bySource = Dictionary(grouping: valid, by: \.sourceID)
        let newest = bySource.compactMap { $0.value.max { $0.at < $1.at } }
            .sorted { $0.sourceName < $1.sourceName }
        let current = newest.filter { now.timeIntervalSince($0.at) <= window }
        let stale = newest.filter { now.timeIntervalSince($0.at) > window }.map { old in
            "\(old.sourceName) last read \(old.bpm) bpm \(age(now.timeIntervalSince(old.at))) ago, so it is not counted."
        }

        func close(_ a: Int, _ b: Int) -> Bool { abs(a - b) <= max(10, max(a, b) / 10) }
        func backers(_ reading: AriaHeartReading) -> Int {
            current.filter { close($0.bpm, reading.bpm) }.count
        }
        let chosen = current.min { a, b in
            let fitA = activity.expectedBPM.contains(a.bpm), fitB = activity.expectedBPM.contains(b.bpm)
            if fitA != fitB { return fitA }
            if backers(a) != backers(b) { return backers(a) > backers(b) }
            if a.kind != b.kind { return a.kind.rawValue < b.kind.rawValue }
            return a.at > b.at
        }
        guard let chosen else {
            return AriaVitalsStatus(verdict: .unavailable, chosen: nil, others: [], notes: ["We can't measure vitals right now."] + stale)
        }
        let others = current.filter { $0.sourceID != chosen.sourceID }
        var notes = [activity.opinion(bpm: chosen.bpm)]
        let differing = others.filter { !close($0.bpm, chosen.bpm) }
        let verdict: AriaVitalsStatus.Verdict
        if others.isEmpty {
            verdict = .single
            notes.append("Only \(chosen.sourceName) is reporting, so there is nothing to check it against.")
        } else if differing.isEmpty {
            verdict = .agree
            notes.append("Your sources agree.")
        } else {
            verdict = .disagree
            notes.append("Going by \(chosen.sourceName), which \(chosen.kind.howItMeasures). A difference does not prove which one is wrong.")
            for other in differing {
                notes.append(explain(other, against: chosen, activity: activity, history: bySource[other.sourceID] ?? [], now: now))
            }
        }
        return AriaVitalsStatus(verdict: verdict, chosen: chosen, others: others, notes: notes + stale)
    }

    /// Only what the data shows about why one source reads differently.
    private static func explain(
        _ other: AriaHeartReading,
        against chosen: AriaHeartReading,
        activity: AriaActivity,
        history: [AriaHeartReading],
        now: Date
    ) -> String {
        var reasons: [String] = []
        if !activity.expectedBPM.contains(other.bpm) {
            reasons.append("that is unusual while \(activity.phrase)")
        }
        let lag = Int(chosen.at.timeIntervalSince(other.at))
        if lag >= 5 { reasons.append("its reading is \(lag) seconds older") }
        let recent = history.filter { now.timeIntervalSince($0.at) <= 120 }.sorted { $0.at < $1.at }
        if recent.count >= 4, Set(recent.map(\.bpm)).count == 1 {
            reasons.append("it has not changed in its last \(recent.count) readings")
        }
        let why = reasons.isEmpty ? "Forge can't tell why it differs" : reasons.joined(separator: ", and ")
        return "\(other.sourceName) says \(other.bpm) bpm and \(other.kind.howItMeasures): \(why)."
    }

    private static func uniqued(_ readings: [AriaHeartReading]) -> [AriaHeartReading] {
        var seen = Set<String>()
        return readings.filter { reading in
            let key = "\(reading.sourceID)|\(reading.at.timeIntervalSinceReferenceDate)|\(reading.bpm)"
            return seen.insert(key).inserted
        }
    }

    private static func age(_ seconds: TimeInterval) -> String {
        let value = Int(seconds)
        if value < 90 { return "\(value) seconds" }
        if value < 5400 { return "\(value / 60) minutes" }
        return "\(value / 3600) hours"
    }

    /// Checks each source on its own, so two devices can never combine into a
    /// false drop, and one device disagreeing never silences another's alert.
    public static func emergency(
        _ readings: [AriaHeartReading],
        ageYears: Int?,
        sessionID: String,
        now: Date = Date()
    ) -> AriaCardiacEmergency? {
        let bySource = Dictionary(grouping: readings, by: \.sourceID)
        let ordered = bySource.values
            .map(latestRun)
            .filter { !$0.isEmpty }
            .sorted { $0[0].kind.rawValue < $1[0].kind.rawValue }
        for run in ordered {
            guard let last = run.last else { continue }
            // A clock slightly ahead of the phone is current. A clock far ahead
            // is left as-is, so `isFresh` still rejects it.
            let sampledAt = last.at > now && last.at.timeIntervalSince(now) <= futureSkew
                ? now
                : last.at
            if let emergency = AriaWorkoutCardiacSafety.evaluate(
                history: run.map(\.bpm),
                ageYears: ageYears,
                source: last.sourceName,
                sampledAt: sampledAt,
                sessionID: sessionID,
                now: now
            ) {
                return emergency
            }
        }
        return nil
    }
}
