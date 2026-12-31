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

    /// One source's newest unbroken run, oldest first, without dropouts.
    public static func latestRun(_ readings: [AriaHeartReading]) -> [AriaHeartReading] {
        let valid = readings.filter { plausibleBPM.contains($0.bpm) }.sorted { $0.at < $1.at }
        guard var next = valid.last else { return [] }
        var run = [next]
        for reading in valid.dropLast().reversed() {
            if next.at.timeIntervalSince(reading.at) > maxGap { break }
            run.append(reading)
            next = reading
        }
        return run.reversed()
    }

    public static func status(
        _ readings: [AriaHeartReading],
        now: Date = Date(),
        window: TimeInterval = liveWindow
    ) -> AriaVitalsStatus {
        let valid = readings.filter { plausibleBPM.contains($0.bpm) && $0.at <= now.addingTimeInterval(1) }
        let newest = Dictionary(grouping: valid, by: \.sourceID)
            .compactMap { $0.value.max { $0.at < $1.at } }
        let current = newest.filter { now.timeIntervalSince($0.at) <= window }
        guard let chosen = current.min(by: { a, b in
            a.kind == b.kind ? a.at > b.at : a.kind.rawValue < b.kind.rawValue
        }) else {
            return AriaVitalsStatus(verdict: .unavailable, chosen: nil, others: [], notes: ["We can't measure vitals right now."])
        }
        let others = current.filter { $0.sourceID != chosen.sourceID }.sorted { $0.sourceName < $1.sourceName }
        guard !others.isEmpty else {
            return AriaVitalsStatus(verdict: .single, chosen: chosen, others: [], notes: ["Only \(chosen.sourceName) is reporting, so there is nothing to check it against."])
        }
        let tolerance = max(10, chosen.bpm / 10)
        let differing = others.filter { abs($0.bpm - chosen.bpm) > tolerance }
        guard !differing.isEmpty else {
            return AriaVitalsStatus(verdict: .agree, chosen: chosen, others: others, notes: ["Your sources agree."])
        }
        var notes = ["Going by \(chosen.sourceName), which \(chosen.kind.howItMeasures). A difference does not prove which one is wrong."]
        for other in differing {
            var note = "\(other.sourceName) says \(other.bpm) bpm and \(other.kind.howItMeasures)."
            let lag = Int(chosen.at.timeIntervalSince(other.at))
            if lag >= 5 { note += " Its reading is \(lag) seconds older." }
            notes.append(note)
        }
        return AriaVitalsStatus(verdict: .disagree, chosen: chosen, others: others, notes: notes)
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
            if let emergency = AriaWorkoutCardiacSafety.evaluate(
                history: run.map(\.bpm),
                ageYears: ageYears,
                source: last.sourceName,
                sampledAt: last.at,
                sessionID: sessionID,
                now: now
            ) {
                return emergency
            }
        }
        return nil
    }
}
