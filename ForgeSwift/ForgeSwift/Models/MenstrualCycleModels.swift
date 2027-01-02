import Foundation
import SwiftUI
import ForgeCore

enum MenstrualFlowLevel: String, Codable, CaseIterable, Identifiable {
    case unspecified, none, spotting, light, medium, heavy
    var id: String { rawValue }

    var label: String {
        switch self {
        case .unspecified: return "Unspecified"
        case .none: return "None"
        case .spotting: return "Spotting"
        case .light: return "Light"
        case .medium: return "Medium"
        case .heavy: return "Heavy"
        }
    }

    var isBleeding: Bool {
        switch self {
        case .spotting, .light, .medium, .heavy: return true
        default: return false
        }
    }

    var sortWeight: Int {
        switch self {
        case .none: return 0
        case .unspecified: return 1
        case .spotting: return 2
        case .light: return 3
        case .medium: return 4
        case .heavy: return 5
        }
    }

    static func fromHealthKitLabel(_ raw: String) -> MenstrualFlowLevel {
        let l = raw.lowercased()
        if l.contains("heavy") { return .heavy }
        if l.contains("medium") { return .medium }
        if l.contains("light") { return .light }
        if l.contains("spot") { return .spotting }
        if l.contains("none") { return .none }
        return .unspecified
    }
}

enum OvulationTestResult: String, Codable, CaseIterable {
    case negative, lhSurge, estrogenSurge, positive, indeterminate, unknown

    var indicatesNearOvulation: Bool {
        self == .lhSurge || self == .positive || self == .estrogenSurge
    }

    var label: String {
        switch self {
        case .negative: return "Negative"
        case .lhSurge: return "LH surge"
        case .estrogenSurge: return "Estrogen surge"
        case .positive: return "Positive"
        case .indeterminate: return "Indeterminate"
        case .unknown: return "Unknown"
        }
    }
}

enum CervicalMucusQuality: String, Codable, CaseIterable {
    case dry, sticky, creamy, watery, eggWhite, unknown

    /// Higher = more fertile-type mucus (Billings / standard FAM).
    var fertilityScore: Int {
        switch self {
        case .eggWhite: return 5
        case .watery: return 4
        case .creamy: return 2
        case .sticky: return 1
        case .dry, .unknown: return 0
        }
    }

    var label: String {
        switch self {
        case .dry: return "Dry"
        case .sticky: return "Sticky"
        case .creamy: return "Creamy"
        case .watery: return "Watery"
        case .eggWhite: return "Egg white"
        case .unknown: return "Unknown"
        }
    }
}

enum CycleSymptom: String, Codable, CaseIterable, Identifiable {
    case cramps, headache, bloating, fatigue, moodLow, moodHigh
    case breastTenderness, backache, acne, cravings, insomnia, nausea
    case energyHigh, libidoHigh, brainFog
    // Extended symptom set
    case hotFlash, nightSweats, anxietyHigh, spotting, libidoLow
    case pelvicPain, constipation, diarrhea, appetiteUp, appetiteDown, vaginalDryness

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cramps: return "Cramps"
        case .headache: return "Headache"
        case .bloating: return "Bloating"
        case .fatigue: return "Fatigue"
        case .moodLow: return "Low mood"
        case .moodHigh: return "High mood"
        case .breastTenderness: return "Breast tenderness"
        case .backache: return "Backache"
        case .acne: return "Acne"
        case .cravings: return "Cravings"
        case .insomnia: return "Insomnia"
        case .nausea: return "Nausea"
        case .energyHigh: return "High energy"
        case .libidoHigh: return "Higher libido"
        case .brainFog: return "Brain fog"
        case .hotFlash: return "Hot flash"
        case .nightSweats: return "Night sweats"
        case .anxietyHigh: return "Anxiety"
        case .spotting: return "Spotting"
        case .libidoLow: return "Lower libido"
        case .pelvicPain: return "Pelvic pain"
        case .constipation: return "Constipation"
        case .diarrhea: return "Diarrhea"
        case .appetiteUp: return "Increased appetite"
        case .appetiteDown: return "Decreased appetite"
        case .vaginalDryness: return "Vaginal dryness"
        }
    }

    var icon: String {
        switch self {
        case .cramps: return "bolt.heart.fill"
        case .headache: return "brain.head.profile"
        case .bloating: return "circle.hexagongrid.fill"
        case .fatigue: return "battery.25"
        case .moodLow: return "cloud.rain.fill"
        case .moodHigh: return "sun.max.fill"
        case .breastTenderness: return "heart.fill"
        case .backache: return "figure.stand"
        case .acne: return "face.dashed"
        case .cravings: return "fork.knife"
        case .insomnia: return "moon.zzz.fill"
        case .nausea: return "cross.case.fill"
        case .energyHigh: return "bolt.fill"
        case .libidoHigh: return "flame.fill"
        case .brainFog: return "aqi.medium"
        case .hotFlash: return "thermometer.sun.fill"
        case .nightSweats: return "thermometer.medium"
        case .anxietyHigh: return "waveform.path.ecg.rectangle"
        case .spotting: return "drop"
        case .libidoLow: return "flame"
        case .pelvicPain: return "bolt.heart"
        case .constipation: return "arrow.down.circle"
        case .diarrhea: return "arrow.up.circle"
        case .appetiteUp: return "plus.circle.fill"
        case .appetiteDown: return "minus.circle.fill"
        case .vaginalDryness: return "humidity"
        }
    }
}

struct CycleDayLog: Identifiable, Codable, Equatable, Hashable {
    var id: String { dayKey }
    /// yyyy-MM-dd in local calendar
    var dayKey: String
    var flow: MenstrualFlowLevel
    var symptoms: [CycleSymptom]
    var bbtCelsius: Double?
    var ovulationTest: OvulationTestResult?
    var mucus: CervicalMucusQuality?
    var notes: String?
    var source: String // "manual" | "healthkit" | "merged"
    var updatedAt: Date
    /// 0–10 pain intensity scale, used for endometriosis / pelvic pain tracking.
    var painScale: Int?

    init(
        dayKey: String,
        flow: MenstrualFlowLevel = .none,
        symptoms: [CycleSymptom] = [],
        bbtCelsius: Double? = nil,
        ovulationTest: OvulationTestResult? = nil,
        mucus: CervicalMucusQuality? = nil,
        notes: String? = nil,
        source: String = "manual",
        updatedAt: Date = Date(),
        painScale: Int? = nil
    ) {
        self.dayKey = dayKey
        self.flow = flow
        self.symptoms = symptoms
        self.bbtCelsius = bbtCelsius
        self.ovulationTest = ovulationTest
        self.mucus = mucus
        self.notes = notes
        self.source = source
        self.updatedAt = updatedAt
        self.painScale = painScale
    }

    enum CodingKeys: String, CodingKey {
        case dayKey, flow, symptoms, bbtCelsius, ovulationTest, mucus, notes, source, updatedAt, painScale
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        dayKey = try c.decode(String.self, forKey: .dayKey)
        flow = try c.decodeIfPresent(MenstrualFlowLevel.self, forKey: .flow) ?? .none
        symptoms = try c.decodeIfPresent([CycleSymptom].self, forKey: .symptoms) ?? []
        bbtCelsius = try c.decodeIfPresent(Double.self, forKey: .bbtCelsius)
        ovulationTest = try c.decodeIfPresent(OvulationTestResult.self, forKey: .ovulationTest)
        mucus = try c.decodeIfPresent(CervicalMucusQuality.self, forKey: .mucus)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "manual"
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
        painScale = try c.decodeIfPresent(Int.self, forKey: .painScale)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(dayKey, forKey: .dayKey)
        try c.encode(flow, forKey: .flow)
        try c.encode(symptoms, forKey: .symptoms)
        try c.encodeIfPresent(bbtCelsius, forKey: .bbtCelsius)
        try c.encodeIfPresent(ovulationTest, forKey: .ovulationTest)
        try c.encodeIfPresent(mucus, forKey: .mucus)
        try c.encodeIfPresent(notes, forKey: .notes)
        try c.encode(source, forKey: .source)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encodeIfPresent(painScale, forKey: .painScale)
    }
}

struct PeriodEpisode: Identifiable, Codable, Equatable {
    var id: String
    var startDayKey: String
    var endDayKey: String
    var peakFlow: MenstrualFlowLevel
    var dayCount: Int
    /// True when the user explicitly tapped "Period finished" for this episode, rather
    /// than the engine inferring the end from where bleeding logs stopped.
    var isConfirmedComplete: Bool = false

    enum CodingKeys: String, CodingKey {
        case id, startDayKey, endDayKey, peakFlow, dayCount, isConfirmedComplete
    }

    init(
        id: String,
        startDayKey: String,
        endDayKey: String,
        peakFlow: MenstrualFlowLevel,
        dayCount: Int,
        isConfirmedComplete: Bool = false
    ) {
        self.id = id
        self.startDayKey = startDayKey
        self.endDayKey = endDayKey
        self.peakFlow = peakFlow
        self.dayCount = dayCount
        self.isConfirmedComplete = isConfirmedComplete
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        startDayKey = try c.decode(String.self, forKey: .startDayKey)
        endDayKey = try c.decode(String.self, forKey: .endDayKey)
        peakFlow = try c.decodeIfPresent(MenstrualFlowLevel.self, forKey: .peakFlow) ?? .medium
        dayCount = try c.decodeIfPresent(Int.self, forKey: .dayCount) ?? 1
        isConfirmedComplete = try c.decodeIfPresent(Bool.self, forKey: .isConfirmedComplete) ?? false
    }
}

enum CycleDayKey {
    /// Gregorian in the current time zone, whatever calendar the phone shows.
    /// Keys are stored and shared (CloudKit digest), so "2026-12-01" must mean
    /// the same day on a phone set to the Buddhist or Japanese calendar.
    /// Built per call so a time zone change mid-session (travel) is honoured.
    static var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = .current
        return cal
    }

    /// Day keys are pure `yyyy-MM-dd` calendar labels. They are built from calendar
    /// components rather than a cached `DateFormatter` so a timezone change mid-session
    /// (travel, DST) can never emit a key for the wrong local day.
    static func key(for date: Date = Date()) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        guard let y = c.year, let m = c.month, let d = c.day else { return "" }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// Local **noon** of the given day. Noon (not midnight) keeps day arithmetic exact
    /// across DST transitions, including zones where 00:00 does not exist on some dates.
    static func date(from key: String) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]),
              (1...12).contains(m), (1...31).contains(d) else { return nil }
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = 12
        guard let date = calendar.date(from: comps) else { return nil }
        // Reject non-existent dates that the calendar rolled over (e.g. 2026-02-31).
        let round = calendar.dateComponents([.year, .month, .day], from: date)
        guard round.year == y, round.month == m, round.day == d else { return nil }
        return date
    }

    /// Midnight of the given day — for anything that needs a day *boundary* rather than
    /// a stable anchor (HealthKit sample windows, calendar comparisons).
    static func startOfDay(from key: String) -> Date? {
        date(from: key).map { calendar.startOfDay(for: $0) }
    }

    static func addDays(_ key: String, _ days: Int) -> String? {
        guard let d = date(from: key),
              let next = calendar.date(byAdding: .day, value: days, to: d) else { return nil }
        return self.key(for: next)
    }

    static func daysBetween(_ a: String, _ b: String) -> Int? {
        guard let da = date(from: a), let db = date(from: b) else { return nil }
        return calendar.dateComponents([.day], from: da, to: db).day
    }

    /// Whole days from today to `key` (negative = in the past).
    static func daysFromToday(to key: String) -> Int? {
        daysBetween(self.key(), key)
    }

    /// Short, locale-aware display form ("Aug 3"). Falls back to the raw key.
    static func shortDisplay(_ key: String) -> String {
        guard let d = date(from: key) else { return key }
        return d.formatted(.dateTime.month(.abbreviated).day())
    }
}

/// Local-only cycle history for testers. Never written on a physical phone pack.
enum FakeCyclePack {
    static let source = "testReady"
    static let cycleLength = FakeCycleOverlay.cycleLength
    static let periodLength = FakeCycleOverlay.periodLength
    static let cycleCount = FakeCycleOverlay.cycleCount

    /// Day-in-cycle for today, 10...16, so testers land in a named phase instead of bleeding.
    static func currentDayInCycle(seed: Int) -> Int {
        FakeCycleOverlay.currentDayInCycle(seed: seed)
    }

    static func shouldApply(
        testReady: Bool,
        trackingEnabled: Bool,
        logs: [CycleDayLog],
        blockedAfterWipe: Bool,
        storedSeed: Int?,
        sessionSeed: Int,
        alreadySeeded: Bool
    ) -> Bool {
        guard testReady, trackingEnabled, !blockedAfterWipe else { return false }
        if logs.isEmpty {
            // Legacy wipe: seeded flag, empty logs, no stored seed.
            if alreadySeeded && storedSeed == nil { return false }
            return true
        }
        guard logs.allSatisfy({ $0.source == source }) else { return false }
        return storedSeed != sessionSeed
    }

    static func shouldSeed(testReady: Bool, trackingEnabled: Bool, logsEmpty: Bool, alreadySeeded: Bool) -> Bool {
        testReady && trackingEnabled && logsEmpty && !alreadySeeded
    }

    static func generate(now: Date = Date(), seed: Int) -> [CycleDayLog] {
        let todayKey = CycleDayKey.key(for: now)
        let dayInCycle = currentDayInCycle(seed: seed)
        guard let lastStart = CycleDayKey.addDays(todayKey, -(dayInCycle - 1)),
              let oldestStart = CycleDayKey.addDays(lastStart, -(cycleCount - 1) * cycleLength) else {
            return []
        }

        var logs: [CycleDayLog] = []
        var cursor = oldestStart
        while true {
            if let delta = CycleDayKey.daysBetween(cursor, todayKey), delta < 0 { break }
            let daysFromToday = CycleDayKey.daysBetween(cursor, todayKey) ?? 0
            let facts = FakeCycleOverlay.facts(offsetFromToday: daysFromToday, seed: seed)
            logs.append(log(dayKey: cursor, facts: facts, now: now))
            guard let next = CycleDayKey.addDays(cursor, 1), next <= todayKey else { break }
            cursor = next
        }
        return logs.sorted { $0.dayKey < $1.dayKey }
    }

    private static func log(dayKey: String, facts: FakeCycleDayFacts, now: Date) -> CycleDayLog {
        CycleDayLog(
            dayKey: dayKey,
            flow: MenstrualFlowLevel(rawValue: facts.flow) ?? .none,
            symptoms: facts.symptoms.compactMap { CycleSymptom(rawValue: $0) },
            bbtCelsius: facts.bbtCelsius,
            ovulationTest: facts.ovulationTest.flatMap { OvulationTestResult(rawValue: $0) },
            mucus: facts.cervicalMucus.flatMap { CervicalMucusQuality(rawValue: $0) },
            notes: nil,
            source: source,
            updatedAt: CycleDayKey.date(from: dayKey) ?? now,
            painScale: facts.painScale
        )
    }
}

// MARK: - Access Role & Strict Partner Sharing State

/// Determines how the Cycle Health page is presented for the signed-in user.
enum CycleAccessRole: String, Codable, Equatable {
    /// User tracks (or can track) their own menstrual cycle (female / intersex / opted-in).
    case personal
    /// User is in supporter / partner mode (e.g. a man in a relationship with a woman).
    /// Must ONLY ever view explicitly shared partner digest data.
    case supporter
}

/// Strict read-only state for what a male / supporter user is permitted to see
/// on the Cycle Health page. Never holds `MenstrualCycleSnapshot`, raw logs,
/// ovulation dates, fertile scores, or unshared personal predictions.
enum PartnerSharedAccessState: Equatable {
    /// She has not explicitly shared her cycle digest with this user yet (or revoked it).
    case waitingForShare
    /// She paused sharing — digest is present only as paused (`.unknown`).
    case sharingPaused(ownerName: String)
    /// She has explicitly shared her redacted digest with this user.
    case shared(
        id: String,
        ownerName: String,
        role: CycleSupportRole,
        digest: PartnerCycleDigest,
        ariaPartnerGuidance: String
    )

    var isActivelyShared: Bool {
        if case .shared = self { return true }
        return false
    }

    var activeDigest: PartnerCycleDigest? {
        if case .shared(_, _, _, let digest, _) = self { return digest }
        return nil
    }

    var ownerName: String? {
        switch self {
        case .waitingForShare: return nil
        case .sharingPaused(let name): return name
        case .shared(_, let name, _, _, _): return name
        }
    }

    var ariaPartnerGuidance: String? {
        if case .shared(_, _, _, _, let guidance) = self { return guidance }
        return nil
    }
}

// MARK: - Predictive Modeling Bridge (POST /cycle/predict)

struct CyclePredictBiometrics: Encodable, Equatable {
    var restingHrDeltaBpm: Double?
    var hrvDeltaPct: Double?
    var tempDeltaC: Double?
}

/// Request payload for `POST /cycle/predict` (stateless; never persisted server-side).
struct CyclePredictRequest: Encodable, Equatable {
    var audience: String = "personal"
    var cycleLengths: [Double]?
    var bleedDurations: [Double]?
    var dayInCycle: Int?
    var lastPeriodStart: String?
    var asOfDate: String?
    var symptoms: [String]?
    var moods: [String]?
    var biometrics: CyclePredictBiometrics?
    var ovulationTest: String?
    var mucusQuality: String?
    var isBleeding: Bool?
    var hormonalContraception: Bool = false
    var newestFirst: Bool = false
}

struct CyclePredictedPeriodWindow: Codable, Equatable {
    var earliestDay: Int
    var likelyDay: Int
    var latestDay: Int
    var earliestDaysRemaining: Int?
    var likelyDaysRemaining: Int?
    var latestDaysRemaining: Int?
    var earliestDate: String?
    var likelyDate: String?
    var latestDate: String?
    var isOverdue: Bool

    var displayRange: String {
        if let early = earliestDate, let late = latestDate {
            return "\(CycleDayKey.shortDisplay(early)) – \(CycleDayKey.shortDisplay(late))"
        }
        return "Day \(earliestDay)–\(latestDay)"
    }

    var likelyDateDisplay: String? {
        likelyDate.map { CycleDayKey.shortDisplay($0) }
    }
}

struct CyclePredictedFertileWindow: Codable, Equatable {
    var startDay: Int
    var peakDay: Int
    var endDay: Int
    var startDate: String?
    var peakDate: String?
    var endDate: String?
    var uncertaintyDays: Double
    var confidence: Double
    var method: String

    var displayRange: String {
        if let start = startDate, let end = endDate {
            return "\(CycleDayKey.shortDisplay(start)) – \(CycleDayKey.shortDisplay(end))"
        }
        return "Day \(startDay)–\(endDay)"
    }
}

struct CyclePredictedOvulationEstimate: Codable, Equatable {
    var day: Int
    var date: String?
    var confidence: Double
    var uncertaintyDays: Double?
    var method: String

    var dateDisplay: String? {
        date.map { CycleDayKey.shortDisplay($0) }
    }
}

struct CycleExpectedSymptomSignal: Codable, Equatable, Identifiable {
    var id: String { signal }
    var signal: String
    var label: String
    var likelihood: String // "low" | "moderate" | "elevated"
    var direction: String  // "up" | "down" | "variable"
    var rationale: String

    var icon: String {
        switch signal {
        case "energy_dip":        return "battery.25"
        case "cramp_sensitivity": return "bolt.heart.fill"
        case "hydration_need":    return "drop.fill"
        case "hrv_shift":         return "waveform.path.ecg"
        case "recovery_rebound":  return "arrow.up.heart.fill"
        case "strength_window":   return "bolt.fill"
        case "temp_elevation":    return "thermometer.high"
        case "sleep_sensitivity": return "moon.zzz.fill"
        case "mood_sensitivity":  return "cloud.sun.fill"
        default:
            switch direction {
            case "up":   return "arrow.up.right"
            case "down": return "arrow.down.right"
            default:     return "waveform.path"
            }
        }
    }
}

/// Calibrated Cycle Health predictive forecast decoded from `POST /cycle/predict`
/// or generated locally as a deterministic offline fallback.
struct CyclePredictiveForecast: Codable, Equatable {
    var schemaVersion: Int
    var source: String
    var firm: Bool
    var abstained: Bool
    var abstentionReason: String?
    var method: String
    var nCycles: Int
    var confidence: String
    var confidenceScore: Double
    var irregularityFlag: Bool
    var regimeShift: Bool
    var predictedCycleLength: Double
    var cycleLengthCIDays: Double
    var cycleLengthRange: [Double]
    var predictedBleedDuration: Double
    var dayInCycle: Int?
    var currentPhase: String
    var phaseProgress: Double
    var nextPeriodWindow: CyclePredictedPeriodWindow
    var fertileWindow: CyclePredictedFertileWindow?
    var ovulationEstimate: CyclePredictedOvulationEstimate?
    var ovulationEstimateDay: Int?
    var expectedSymptomSignals: [CycleExpectedSymptomSignal]
    var biometricSignalsUsed: [String]
    var ariaClinicalExplanation: String
    var ariaSimpleExplanation: String
    var ariaPartnerGuidance: String
    var disclaimer: String

    /// Convenience alias for UI views checking abstention state.
    var isAbstained: Bool { abstained }

    /// True when produced by the calibrated Python backend model rather than local fallback.
    var isRemoteModel: Bool { source == "aria_core.predictive" }

    var confidencePercent: Int {
        max(0, min(100, (confidenceScore * 100).forgeRoundedInt))
    }

    var confidenceLabel: String {
        switch confidence.lowercased() {
        case "high":   return "High confidence"
        case "medium": return "Moderate confidence"
        default:       return "Learning rhythm"
        }
    }

    var resolvedPhase: MenstrualPhase {
        MenstrualPhase(rawValue: currentPhase) ?? .unknown
    }

    var abstentionUserMessage: String? {
        guard abstained else { return nil }
        switch abstentionReason {
        case "no_cycle_history", "out_of_range_history":
            return "Log at least 2 completed cycles to unlock personalized cycle-length predictions."
        case "insufficient_cycle_history":
            return "1 cycle logged — log one more completed cycle to calibrate your personal timing band."
        case "high_cycle_variability":
            return "Your recent cycles varied widely, so ARIA is keeping dates as broad planning ranges."
        default:
            return "Still learning your personal rhythm — estimates stay wide until more cycles are logged."
        }
    }

    static let defaultDisclaimer =
        "Lifestyle and physiological estimate for personal planning only — not medical advice and not a contraceptive method."

    enum CodingKeys: String, CodingKey {
        case schemaVersion, source, firm, abstained, abstentionReason, method, nCycles
        case confidence, confidenceScore, irregularityFlag, regimeShift
        case predictedCycleLength, cycleLengthCIDays, cycleLengthRange, predictedBleedDuration
        case dayInCycle, currentPhase, phaseProgress, nextPeriodWindow, fertileWindow
        case ovulationEstimate, ovulationEstimateDay, expectedSymptomSignals, biometricSignalsUsed
        case ariaClinicalExplanation, ariaSimpleExplanation, ariaPartnerGuidance, disclaimer
    }

    init(
        schemaVersion: Int = 1,
        source: String = "local_fallback",
        firm: Bool,
        abstained: Bool,
        abstentionReason: String? = nil,
        method: String,
        nCycles: Int,
        confidence: String,
        confidenceScore: Double,
        irregularityFlag: Bool = false,
        regimeShift: Bool = false,
        predictedCycleLength: Double,
        cycleLengthCIDays: Double,
        cycleLengthRange: [Double],
        predictedBleedDuration: Double,
        dayInCycle: Int? = nil,
        currentPhase: String,
        phaseProgress: Double,
        nextPeriodWindow: CyclePredictedPeriodWindow,
        fertileWindow: CyclePredictedFertileWindow? = nil,
        ovulationEstimate: CyclePredictedOvulationEstimate? = nil,
        ovulationEstimateDay: Int? = nil,
        expectedSymptomSignals: [CycleExpectedSymptomSignal] = [],
        biometricSignalsUsed: [String] = [],
        ariaClinicalExplanation: String,
        ariaSimpleExplanation: String,
        ariaPartnerGuidance: String,
        disclaimer: String = CyclePredictiveForecast.defaultDisclaimer
    ) {
        self.schemaVersion = schemaVersion
        self.source = source
        self.firm = firm
        self.abstained = abstained
        self.abstentionReason = abstentionReason
        self.method = method
        self.nCycles = nCycles
        self.confidence = confidence
        self.confidenceScore = confidenceScore
        self.irregularityFlag = irregularityFlag
        self.regimeShift = regimeShift
        self.predictedCycleLength = predictedCycleLength
        self.cycleLengthCIDays = cycleLengthCIDays
        self.cycleLengthRange = cycleLengthRange
        self.predictedBleedDuration = predictedBleedDuration
        self.dayInCycle = dayInCycle
        self.currentPhase = currentPhase
        self.phaseProgress = phaseProgress
        self.nextPeriodWindow = nextPeriodWindow
        self.fertileWindow = fertileWindow
        self.ovulationEstimate = ovulationEstimate
        self.ovulationEstimateDay = ovulationEstimateDay
        self.expectedSymptomSignals = expectedSymptomSignals
        self.biometricSignalsUsed = biometricSignalsUsed
        self.ariaClinicalExplanation = ariaClinicalExplanation
        self.ariaSimpleExplanation = ariaSimpleExplanation
        self.ariaPartnerGuidance = ariaPartnerGuidance
        self.disclaimer = disclaimer
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? "aria_core.predictive"
        firm = try c.decodeIfPresent(Bool.self, forKey: .firm) ?? false
        abstained = try c.decodeIfPresent(Bool.self, forKey: .abstained) ?? !firm
        abstentionReason = try c.decodeIfPresent(String.self, forKey: .abstentionReason)
        method = try c.decodeIfPresent(String.self, forKey: .method) ?? "population_baseline"
        nCycles = try c.decodeIfPresent(Int.self, forKey: .nCycles) ?? 0
        confidence = try c.decodeIfPresent(String.self, forKey: .confidence) ?? "low"
        confidenceScore = try c.decodeIfPresent(Double.self, forKey: .confidenceScore) ?? 0.2
        irregularityFlag = try c.decodeIfPresent(Bool.self, forKey: .irregularityFlag) ?? false
        regimeShift = try c.decodeIfPresent(Bool.self, forKey: .regimeShift) ?? false
        predictedCycleLength = try c.decodeIfPresent(Double.self, forKey: .predictedCycleLength) ?? 28.0
        cycleLengthCIDays = try c.decodeIfPresent(Double.self, forKey: .cycleLengthCIDays) ?? 4.0
        cycleLengthRange = try c.decodeIfPresent([Double].self, forKey: .cycleLengthRange)
            ?? [max(15.0, predictedCycleLength - cycleLengthCIDays), min(60.0, predictedCycleLength + cycleLengthCIDays)]
        predictedBleedDuration = try c.decodeIfPresent(Double.self, forKey: .predictedBleedDuration) ?? 5.0
        dayInCycle = try c.decodeIfPresent(Int.self, forKey: .dayInCycle)
        currentPhase = try c.decodeIfPresent(String.self, forKey: .currentPhase) ?? "unknown"
        phaseProgress = try c.decodeIfPresent(Double.self, forKey: .phaseProgress) ?? 0.0
        nextPeriodWindow = try c.decode(CyclePredictedPeriodWindow.self, forKey: .nextPeriodWindow)
        fertileWindow = try c.decodeIfPresent(CyclePredictedFertileWindow.self, forKey: .fertileWindow)
        ovulationEstimate = try c.decodeIfPresent(CyclePredictedOvulationEstimate.self, forKey: .ovulationEstimate)
        ovulationEstimateDay = try c.decodeIfPresent(Int.self, forKey: .ovulationEstimateDay) ?? ovulationEstimate?.day
        expectedSymptomSignals = try c.decodeIfPresent([CycleExpectedSymptomSignal].self, forKey: .expectedSymptomSignals) ?? []
        biometricSignalsUsed = try c.decodeIfPresent([String].self, forKey: .biometricSignalsUsed) ?? []
        ariaClinicalExplanation = try c.decodeIfPresent(String.self, forKey: .ariaClinicalExplanation) ?? ""
        ariaSimpleExplanation = try c.decodeIfPresent(String.self, forKey: .ariaSimpleExplanation) ?? ""
        ariaPartnerGuidance = try c.decodeIfPresent(String.self, forKey: .ariaPartnerGuidance) ?? ""
        disclaimer = try c.decodeIfPresent(String.self, forKey: .disclaimer) ?? Self.defaultDisclaimer
    }
}
