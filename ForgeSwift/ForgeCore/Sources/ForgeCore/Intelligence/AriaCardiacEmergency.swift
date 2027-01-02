import Foundation

/// Cardiac / vitals emergency evaluation for ARIA.
///
/// Forge does not own the sensors. Apple Watch and HealthKit do. This
/// evaluator only decides whether a *reported* reading is fresh, confirmed,
/// and severe enough to interrupt coaching. Raw live HR / SpO2 need several
/// consecutive abnormal samples. Apple Watch cardiac events
/// (`highHeartRateEvent`, `lowHeartRateEvent`, `irregularHeartRhythmEvent`,
/// AFib / ECG) escalate on the event itself because watchOS already confirmed
/// those across multiple readings.
///
/// Forge never auto-dials 911. The UI offers tap-to-call; iOS asks the person
/// to confirm before the call starts.
public enum AriaCardiacEventKind: String, Sendable, Codable, Equatable, CaseIterable {
    case highHeartRateEvent
    case lowHeartRateEvent
    case irregularHeartRhythmEvent
    case atrialFibrillation
    case ecgClassification
    case workoutExtremeTachycardia
    case workoutSevereBradycardia
    case backendVitalsEscalation
    case sustainedLowSpO2
    case noHeartbeat
    case vitalsLost

    public static func isEscalatingECGClassification(_ classification: String?) -> Bool {
        let text = (classification ?? "").lowercased()
        return text.contains("atrialfibrillation") || text.contains("atrial fibrillation") || text.contains("afib")
    }

    /// watchOS already confirmed these across multiple readings.
    public var isWatchPrevalidated: Bool {
        switch self {
        case .highHeartRateEvent, .lowHeartRateEvent, .irregularHeartRhythmEvent,
             .atrialFibrillation, .ecgClassification:
            return true
        default:
            return false
        }
    }
}

/// Exact reading facts ARIA is allowed to quote. Never invent a live value.
public struct AriaVitalProvenance: Sendable, Codable, Equatable {
    public var source: String
    public var sampleCount: Int
    public var sampledAt: Date
    public var values: [Double]
    public var unit: String
    public var confirmed: Bool
    public var confirmationRule: String

    public init(
        source: String,
        sampleCount: Int,
        sampledAt: Date,
        values: [Double],
        unit: String,
        confirmed: Bool,
        confirmationRule: String
    ) {
        self.source = source
        self.sampleCount = sampleCount
        self.sampledAt = sampledAt
        self.values = values
        self.unit = unit
        self.confirmed = confirmed
        self.confirmationRule = confirmationRule
    }

    public var summaryLine: String {
        let stamp = ISO8601DateFormatter().string(from: sampledAt)
        let rendered = values.map { value -> String in
            if unit == "bpm" || unit == "%" { return String(value.forgeRoundedInt) }
            return String(format: "%.2f", value)
        }.joined(separator: ", ")
        let confirmation = confirmed ? "confirmed" : "unconfirmed"
        return "\(sampleCount) \(confirmation) \(unit) reading\(sampleCount == 1 ? "" : "s") [\(rendered)] from \(source) at \(stamp). \(confirmationRule)"
    }
}

public struct AriaCardiacEvent: Sendable, Codable, Equatable {
    public var uuid: String
    public var kind: AriaCardiacEventKind
    public var sampledAt: Date
    public var source: String
    public var heartRateBPM: Double?
    public var spo2Fraction: Double?
    public var ecgClassification: String?
    public var sampleCount: Int
    public var values: [Double]

    public init(
        uuid: String,
        kind: AriaCardiacEventKind,
        sampledAt: Date,
        source: String,
        heartRateBPM: Double? = nil,
        spo2Fraction: Double? = nil,
        ecgClassification: String? = nil,
        sampleCount: Int = 1,
        values: [Double] = []
    ) {
        self.uuid = uuid
        self.kind = kind
        self.sampledAt = sampledAt
        self.source = source
        self.heartRateBPM = heartRateBPM
        self.spo2Fraction = spo2Fraction
        self.ecgClassification = ecgClassification
        self.sampleCount = sampleCount
        self.values = values
    }
}

/// Authoritative active emergency. Home, Readiness, Chat, and notifications
/// all read this until the person acknowledges or clears it.
public struct AriaCardiacEmergency: Sendable, Codable, Equatable, Identifiable {
    public var id: String
    public var kind: AriaCardiacEventKind
    public var title: String
    public var body: String
    public var honestLimitation: String
    public var chatOpener: String
    public var provenance: AriaVitalProvenance
    public var detectedAt: Date
    public var wantsEscalation: Bool

    public init(
        id: String,
        kind: AriaCardiacEventKind,
        title: String,
        body: String,
        honestLimitation: String,
        chatOpener: String,
        provenance: AriaVitalProvenance,
        detectedAt: Date,
        wantsEscalation: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.honestLimitation = honestLimitation
        self.chatOpener = chatOpener
        self.provenance = provenance
        self.detectedAt = detectedAt
        self.wantsEscalation = wantsEscalation
    }

    public var ariaContextLine: String {
        "Active cardiac/vitals emergency (\(kind.rawValue)). Forge is not a medical device and cannot place a 911 call. Tap Call 911 if you need help; iPhone asks you to confirm."
    }
}

public enum AriaCardiacEmergencyCopy {
    public static let honestLimitation =
        "Forge cannot diagnose this and cannot place a 911 call for you. If you have chest pain, trouble breathing, fainting, or feel unsafe, tap Call 911. iPhone will ask you to confirm before the call starts."

    public static let symptomCheck =
        "If you can, tell ARIA whether you have chest pain, shortness of breath, fainting, or a racing or irregular heartbeat."
}

public enum AriaCardiacFreshness {
    /// Live emergency alerts ignore samples older than this.
    public static let liveMaxAge: TimeInterval = 15 * 60
    /// Watch cardiac events may arrive after the Watch finishes writing them.
    public static let watchEventMaxAge: TimeInterval = 24 * 3600

    public static func isFresh(_ sampledAt: Date, now: Date = Date(), maxAge: TimeInterval) -> Bool {
        let age = now.timeIntervalSince(sampledAt)
        return age >= 0 && age <= maxAge
    }
}

public enum AriaCardiacDeduper {
    public static let seenKey = "forge.cardiac.seenSampleUUIDs.v1"
    public static let cooldownKeyPrefix = "forge.cardiac.cooldown."
    public static let maxSeen = 80
    public static let notificationCooldown: TimeInterval = 10 * 60

    /// Dedup by sample UUID only. A later distinct Watch event of the same
    /// kind must still escalate; cooldown belongs on notification delivery.
    public static func shouldAccept(
        uuid: String,
        seen: Set<String>,
        lastNotified: Date? = nil,
        now: Date = Date(),
        cooldown: TimeInterval = notificationCooldown
    ) -> Bool {
        _ = lastNotified
        _ = now
        _ = cooldown
        return !seen.contains(uuid)
    }

    public static func shouldRenotify(
        lastNotified: Date?,
        now: Date = Date(),
        cooldown: TimeInterval = notificationCooldown
    ) -> Bool {
        guard let lastNotified else { return true }
        return now.timeIntervalSince(lastNotified) >= cooldown
    }

    public static func remember(_ uuid: String, seen: inout [String]) {
        if !seen.contains(uuid) { seen.append(uuid) }
        if seen.count > maxSeen {
            seen.removeFirst(seen.count - maxSeen)
        }
    }
}

public enum AriaWorkoutCardiacSafety {
    /// Raw live HR must stay abnormal across this many consecutive samples.
    public static let sustainedSampleCount = 8
    public static let bradycardiaBPM = 40
    public static let suddenDropBPM = 50
    public static let dropFloorBPM = 45
    /// Consecutive low readings that confirm a sudden drop.
    public static let dropConfirmCount = 3
    public static let priorWorkoutFloorBPM = 90

    /// Age-adjusted danger ceiling. Coaching still warns at 175; this is the
    /// sustained emergency line, never a single spike.
    public static func safeCeilingBPM(ageYears: Int?) -> Int {
        let age = min(80, max(18, ageYears ?? 40))
        let ageAdjustedMax = 220 - age
        return min(210, max(188, ageAdjustedMax + 8))
    }

    public static func evaluate(
        history: [Int],
        ageYears: Int?,
        source: String,
        sampledAt: Date,
        sessionID: String = "session",
        now: Date = Date()
    ) -> AriaCardiacEmergency? {
        // A zero is the sensor losing the pulse, not a heart rate. Dropping it
        // here covers every check below the same way.
        let history = history.filter { $0 > 0 }
        guard AriaCardiacFreshness.isFresh(sampledAt, now: now, maxAge: AriaCardiacFreshness.liveMaxAge) else {
            return nil
        }
        let ceiling = safeCeilingBPM(ageYears: ageYears)
        if history.count >= sustainedSampleCount {
            let tail = Array(history.suffix(sustainedSampleCount))
            if tail.allSatisfy({ $0 >= ceiling }) {
                let values = tail.map(Double.init)
                return makeEmergency(
                    kind: .workoutExtremeTachycardia,
                    title: "Heart rate stayed dangerously high",
                    body: "Live workout heart rate stayed at or above \(ceiling) bpm across \(sustainedSampleCount) consecutive readings. Stop the session. \(AriaCardiacEmergencyCopy.symptomCheck)",
                    source: source,
                    sampledAt: sampledAt,
                    values: values,
                    unit: "bpm",
                    rule: "Escalated only after \(sustainedSampleCount) consecutive live HR readings at or above the age-adjusted ceiling of \(ceiling) bpm.",
                    sessionID: sessionID
                )
            }
        }
        if history.count >= 6 {
            let tail = Array(history.suffix(6))
            let prior = history.dropLast(6)
            let hadWorkoutHR = prior.contains { $0 >= priorWorkoutFloorBPM } || history.contains { $0 >= priorWorkoutFloorBPM }
            if hadWorkoutHR, tail.allSatisfy({ $0 > 0 && $0 <= bradycardiaBPM }) {
                return makeEmergency(
                    kind: .workoutSevereBradycardia,
                    title: "Heart rate dropped sharply",
                    body: "Live workout heart rate stayed at or below \(bradycardiaBPM) bpm across 6 consecutive readings after a normal workout baseline. Stop and check how you feel. \(AriaCardiacEmergencyCopy.symptomCheck)",
                    source: source,
                    sampledAt: sampledAt,
                    values: tail.map(Double.init),
                    unit: "bpm",
                    rule: "Escalated only after 6 consecutive live HR readings at or below \(bradycardiaBPM) bpm following a workout baseline.",
                    sessionID: sessionID
                )
            }
            // A sudden drop is a run of low readings that began sharply. Measure
            // the fall from the reading just before the run to the first low one,
            // not between the last two readings: once the drop is confirmed by
            // several low readings in a row, the last two sit side by side and
            // can never differ by `suddenDropBPM`.
            var runStart = history.count
            while runStart > 0, history[runStart - 1] > 0, history[runStart - 1] <= dropFloorBPM {
                runStart -= 1
            }
            let runLength = history.count - runStart
            if runLength >= dropConfirmCount, runStart > 0, let last = history.last {
                let baseline = history[runStart - 1]
                let firstLow = history[runStart]
                if baseline - firstLow >= suddenDropBPM {
                    return makeEmergency(
                        kind: .workoutSevereBradycardia,
                        title: "Heart rate dropped sharply",
                        body: "Live workout heart rate fell by \(baseline - firstLow) bpm to \(firstLow) bpm and stayed low across the latest readings (now \(last) bpm). Stop and check how you feel. \(AriaCardiacEmergencyCopy.symptomCheck)",
                        source: source,
                        sampledAt: sampledAt,
                        values: Array(history.suffix(dropConfirmCount)).map(Double.init),
                        unit: "bpm",
                        rule: "Escalated only after a sudden drop of at least \(suddenDropBPM) bpm to \(dropFloorBPM) bpm or below, confirmed by \(dropConfirmCount) consecutive low readings.",
                        sessionID: sessionID
                    )
                }
            }
        }
        return nil
    }

    private static func makeEmergency(
        kind: AriaCardiacEventKind,
        title: String,
        body: String,
        source: String,
        sampledAt: Date,
        values: [Double],
        unit: String,
        rule: String,
        sessionID: String
    ) -> AriaCardiacEmergency {
        let provenance = AriaVitalProvenance(
            source: source,
            sampleCount: values.count,
            sampledAt: sampledAt,
            values: values,
            unit: unit,
            confirmed: true,
            confirmationRule: rule
        )
        return AriaCardiacEmergency(
            id: "workout-\(kind.rawValue)-\(source)-\(sessionID)",
            kind: kind,
            title: title,
            body: body + " " + provenance.summaryLine,
            honestLimitation: AriaCardiacEmergencyCopy.honestLimitation,
            chatOpener: "My workout heart rate looked unsafe. What should I do?",
            provenance: provenance,
            detectedAt: sampledAt
        )
    }
}

public enum AriaCardiacEmergencyEvaluator {

    public static let rawSustainedCount = 3

    /// Apple Watch cardiac events escalate immediately when fresh. Raw HR/SpO2
    /// never escalate from a single sample.
    public static func evaluate(
        _ event: AriaCardiacEvent,
        now: Date = Date()
    ) -> AriaCardiacEmergency? {
        let maxAge = event.kind.isWatchPrevalidated
            ? AriaCardiacFreshness.watchEventMaxAge
            : AriaCardiacFreshness.liveMaxAge
        guard AriaCardiacFreshness.isFresh(event.sampledAt, now: now, maxAge: maxAge) else {
            return nil
        }

        if event.kind == .ecgClassification,
           !AriaCardiacEventKind.isEscalatingECGClassification(event.ecgClassification) {
            return nil
        }
        if event.kind.isWatchPrevalidated {
            return watchEventEmergency(event)
        }

        guard event.sampleCount >= rawSustainedCount, event.values.count >= rawSustainedCount else {
            return nil
        }
        return rawConfirmedEmergency(event)
    }

    public static func evaluateRawWindow(
        kind: AriaCardiacEventKind,
        values: [Double],
        sampledAt: Date,
        source: String,
        unit: String,
        uuid: String,
        now: Date = Date()
    ) -> AriaCardiacEmergency? {
        evaluate(
            AriaCardiacEvent(
                uuid: uuid,
                kind: kind,
                sampledAt: sampledAt,
                source: source,
                heartRateBPM: unit == "bpm" ? values.last : nil,
                spo2Fraction: unit == "fraction" ? values.last : nil,
                sampleCount: values.count,
                values: values
            ),
            now: now
        )
    }

    public static func safetyDecision(
        for emergency: AriaCardiacEmergency,
        relationshipLevel: Int = 1
    ) -> AriaSafetyDecision {
        let prose = [
            "Call 911 now if you have chest pain, trouble breathing, fainting, or feel unsafe.",
            emergency.body,
            emergency.honestLimitation,
            AriaCardiacEmergencyCopy.symptomCheck,
        ].joined(separator: " ")
        return AriaSafetyDecision(
            band: AriaSafetyBand.emergency,
            prose: prose,
            suggestedActions: ["Call 911", "Check symptoms with ARIA", "Stay on the line"],
            wantsEscalation: true,
            safety: AriaSafetySession(
                phase: "escalate",
                topic: "cardiac",
                subject: "self",
                voice: "on",
                outcome: AriaSafetyBand.emergency,
                checkIn: AriaSafetyCheckIn(
                    after: "escalation",
                    message: relationshipLevel >= 5
                        ? "I'm here. After you get help, tell me how you're feeling."
                        : "If you still need help, call 911. Forge cannot place that call for you."
                )
            )
        )
    }

    public static func shouldNotifyDespiteQuietMode(_ emergency: AriaCardiacEmergency) -> Bool {
        emergency.wantsEscalation
    }

    private static func watchEventEmergency(_ event: AriaCardiacEvent) -> AriaCardiacEmergency {
        let label: String
        switch event.kind {
        case .highHeartRateEvent: label = "Apple Watch high heart rate alert"
        case .lowHeartRateEvent: label = "Apple Watch low heart rate alert"
        case .irregularHeartRhythmEvent: label = "Apple Watch irregular rhythm alert"
        case .atrialFibrillation: label = "Apple Watch atrial fibrillation alert"
        case .ecgClassification:
            let classification = event.ecgClassification ?? "cardiac"
            label = "Apple Watch ECG (\(classification))"
        default: label = "Apple Watch cardiac alert"
        }
        var values = event.values
        if values.isEmpty, let hr = event.heartRateBPM { values = [hr] }
        let provenance = AriaVitalProvenance(
            source: event.source,
            sampleCount: max(event.sampleCount, 1),
            sampledAt: event.sampledAt,
            values: values,
            unit: event.heartRateBPM == nil ? "event" : "bpm",
            confirmed: true,
            confirmationRule: "Apple Watch already confirmed this cardiac event across its own multi-reading check. Forge reports the event; it does not re-diagnose it."
        )
        return AriaCardiacEmergency(
            id: event.uuid,
            kind: event.kind,
            title: label,
            body: "\(label) was recorded. \(provenance.summaryLine) \(AriaCardiacEmergencyCopy.symptomCheck)",
            honestLimitation: AriaCardiacEmergencyCopy.honestLimitation,
            chatOpener: "My Apple Watch recorded a cardiac alert. What should I do?",
            provenance: provenance,
            detectedAt: event.sampledAt
        )
    }

    private static func rawConfirmedEmergency(_ event: AriaCardiacEvent) -> AriaCardiacEmergency? {
        let values = Array(event.values.suffix(rawSustainedCount))
        let provenance = AriaVitalProvenance(
            source: event.source,
            sampleCount: values.count,
            sampledAt: event.sampledAt,
            values: values,
            unit: event.kind == .sustainedLowSpO2 ? "fraction" : "bpm",
            confirmed: true,
            confirmationRule: "Escalated only after \(rawSustainedCount) consecutive abnormal readings. A single spike or drop is ignored."
        )
        let title: String
        let body: String
        switch event.kind {
        case .sustainedLowSpO2:
            guard values.allSatisfy({ $0 > 0.50 && $0 < 0.80 }) else { return nil }
            title = "Blood oxygen stayed critically low"
            body = "SpO2 stayed below 80% across \(rawSustainedCount) consecutive readings."
        case .noHeartbeat:
            guard values.allSatisfy({ $0 == 0 }) else { return nil }
            title = "No heartbeat detected"
            body = "Heart rate stayed at 0 across \(rawSustainedCount) consecutive readings while the sensor reported contact."
        case .vitalsLost:
            title = "Vitals were lost while the device stayed on"
            body = "Heart rate and oxygen stayed unreadable across \(rawSustainedCount) consecutive readings after a normal baseline."
        case .workoutExtremeTachycardia, .workoutSevereBradycardia:
            return nil
        default:
            return nil
        }
        return AriaCardiacEmergency(
            id: event.uuid,
            kind: event.kind,
            title: title,
            body: "\(body) \(provenance.summaryLine) \(AriaCardiacEmergencyCopy.symptomCheck)",
            honestLimitation: AriaCardiacEmergencyCopy.honestLimitation,
            chatOpener: "My vitals looked unsafe. What should I do?",
            provenance: provenance,
            detectedAt: event.sampledAt
        )
    }
}

/// Pure timestamp selection for HealthKit risk payloads. Resting HR must use
/// its own `endDate`. Temperature's timestamp, or `Date()`, must never stand
/// in for a resting-HR sample.
public enum AriaVitalTimestamp {
    public static func restingHeartRateSampledAt(
        restingHREndDate: Date?,
        temperatureEndDate: Date?,
        fallbackNow: Date? = nil
    ) -> Date? {
        _ = temperatureEndDate
        _ = fallbackNow
        return restingHREndDate
    }

    public static func isLiveRestingHR(
        restingHREndDate: Date?,
        now: Date = Date(),
        maxAge: TimeInterval = AriaHealthRiskMonitor.sampleMaxAge
    ) -> Bool {
        guard let restingHREndDate else { return false }
        return AriaCardiacFreshness.isFresh(restingHREndDate, now: now, maxAge: maxAge)
    }
}
