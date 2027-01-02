import Foundation
import SwiftUI

// MARK: - Quality of Life (holistic, multi-aspect score)
//
// Grades life across seven independent pillars — sleep, activity, nutrition,
// hydration, body/vitals, mind, and connection — each counted exactly once.
// A missing pillar redistributes its weight and lowers confidence instead of
// being invented, so the score is always graded on whatever aspects are known.
//
// Accuracy model (v2):
//   • Non-linear response curves. Each signal maps through a curve that reflects
//     how the underlying variable actually relates to wellbeing: diminishing
//     returns for "more is better" signals (steps, protein), and an inverted-U
//     for signals with a real optimum (sleep duration, calories, respiration).
//     Crude linear ramps over/under-credited the mid-range and the top.
//   • Physiological plausibility. Values outside human range (e.g. HRV 400 ms,
//     500k steps) are treated as unmeasured, not as a perfect score — bad data
//     lowers confidence rather than inflating the grade.
//   • Depth-aware confidence. Confidence reflects not just which pillars have
//     data but how completely each is measured (a vitals pillar backed by 1 of
//     5 signals is less certain than one backed by all 5).
//   • Weighted sub-signals. Within a pillar the more predictive signals carry
//     more weight (protein/calories over fibre; HRV/resting-HR over SpO2).
//   • Personal baselines. HRV and resting HR are scored against the person's own
//     recent baseline when known; targets personalize from body mass, age, sex.
//   • Day-to-day smoothing. `smoothed(previousOverall:)` blends yesterday's score
//     so one noisy night doesn't swing a measure that is meant to be stable.

public enum QualityOfLifePillar: String, Codable, CaseIterable, Sendable {
    case sleep
    case activity
    case nutrition
    case hydration
    case vitals
    case mind
    case social

    /// Weight in a fully-populated blend. These sum to 1.0; a pillar with no
    /// data redistributes its weight over the pillars that do.
    public var weight: Double {
        switch self {
        case .sleep:     return 0.22
        case .activity:  return 0.18
        case .nutrition: return 0.15
        case .vitals:    return 0.15
        case .mind:      return 0.12
        case .social:    return 0.10
        case .hydration: return 0.08
        }
    }

    /// Number of distinct signals the pillar can be measured from. Used to
    /// express how deeply a pillar was covered (present signals / this).
    public var maxSignals: Int {
        switch self {
        case .sleep:     return 3   // duration, deep, REM
        case .activity:  return 3   // steps, active calories, exercise minutes
        case .nutrition: return 4   // protein, calories, fibre, added sugar
        case .vitals:    return 5   // HRV, resting HR, VO2max, SpO2, respiration
        case .mind:      return 5   // mindful, stress, mood, weekly mood, work strain
        case .social:    return 3   // felt connection, meaningful interactions, calendar load
        case .hydration: return 1   // intake vs need
        }
    }

    public var title: String {
        switch self {
        case .sleep:     return "Sleep"
        case .activity:  return "Activity"
        case .nutrition: return "Nutrition"
        case .hydration: return "Hydration"
        case .vitals:    return "Body & Vitals"
        case .mind:      return "Mind & Stress"
        case .social:    return "Connection"
        }
    }
}

/// Who the person is — this remaps pillar weights so QoL grades *their* life.
/// Homebody: sleep and nutrition over activity. Outdoors: activity, vitals,
/// nutrition, then sleep. Mind and social stay first-class either way.
public enum QualityOfLifeArchetype: String, Codable, CaseIterable, Sendable {
    case unset
    case homebody
    case outdoors
    case balanced

    public var title: String {
        switch self {
        case .unset: return "Not set yet"
        case .homebody: return "Homebody"
        case .outdoors: return "Outdoors"
        case .balanced: return "Balanced"
        }
    }
}

public struct QualityOfLifePersona: Codable, Sendable, Equatable {
    public var archetype: QualityOfLifeArchetype
    public var sleepNeedPreferenceHours: Double?
    public var socialEnergy0to10: Double?
    public var workStrain0to10: Double?
    public var nutritionRelationship: String?
    /// How much food a normal day holds — not a diet diagnosis.
    public var eatingRhythm: LivingEatingRhythm?
    /// Cardio vs strength vs mix on a normal week.
    public var movementPreference: LivingMovementPreference?
    /// Closed hobby chips. Not a biography, not family.
    public var hobbies: [LivingHobby]?

    public static let balanced = QualityOfLifePersona(archetype: .balanced)

    public init(
        archetype: QualityOfLifeArchetype = .balanced,
        sleepNeedPreferenceHours: Double? = nil,
        socialEnergy0to10: Double? = nil,
        workStrain0to10: Double? = nil,
        nutritionRelationship: String? = nil,
        eatingRhythm: LivingEatingRhythm? = nil,
        movementPreference: LivingMovementPreference? = nil,
        hobbies: [LivingHobby]? = nil
    ) {
        self.archetype = archetype
        self.sleepNeedPreferenceHours = sleepNeedPreferenceHours
        self.socialEnergy0to10 = socialEnergy0to10
        self.workStrain0to10 = workStrain0to10
        self.nutritionRelationship = nutritionRelationship
        self.eatingRhythm = eatingRhythm
        self.movementPreference = movementPreference
        self.hobbies = hobbies
    }

    /// Weights always sum to 1.0. Named hobbies nudge the mix; missing hobbies
    /// never shame the grade.
    public func weight(for pillar: QualityOfLifePillar) -> Double {
        QualityOfLifePersona.weights(archetype: archetype, hobbies: hobbies)[pillar] ?? pillar.weight
    }

    public static func weights(
        archetype: QualityOfLifeArchetype,
        hobbies: [LivingHobby]?
    ) -> [QualityOfLifePillar: Double] {
        var table: [QualityOfLifePillar: Double]
        switch archetype {
        case .unset, .balanced:
            table = Dictionary(QualityOfLifePillar.allCases.map { ($0, $0.weight) }, uniquingKeysWith: { first, _ in first })
        case .homebody:
            table = [
                .sleep: 0.28, .nutrition: 0.22, .mind: 0.16, .social: 0.12,
                .vitals: 0.08, .hydration: 0.08, .activity: 0.06,
            ]
        case .outdoors:
            table = [
                .activity: 0.24, .vitals: 0.18, .nutrition: 0.16, .sleep: 0.14,
                .mind: 0.12, .social: 0.10, .hydration: 0.06,
            ]
        }
        if let hobbies, !hobbies.isEmpty {
            if hobbies.contains(.outdoors) || hobbies.contains(.gym) {
                table[.activity, default: 0] += 0.03
                table[.sleep, default: 0] -= 0.015
                table[.nutrition, default: 0] -= 0.015
            }
            if hobbies.contains(.reading) || hobbies.contains(.rest) {
                table[.mind, default: 0] += 0.02
                table[.activity, default: 0] -= 0.02
            }
            if hobbies.contains(.cooking) {
                table[.nutrition, default: 0] += 0.02
                table[.activity, default: 0] -= 0.02
            }
        }
        let sum = table.values.reduce(0, +)
        guard sum > 0 else { return table }
        return table.mapValues { $0 / sum }
    }
}

/// The score Life shows is the score ARIA uses. One snapshot, one algorithm.
public enum QualityOfLifeLivingStore: Sendable {
    public static let defaultsKey = "forge.qol.livingSnapshot.v1"
    public static let personaKey = "forge.qol.persona.v1"
    public static let interviewCompletedKey = "forge.lifestyle.interview.completed.v1"

    public struct Snapshot: Codable, Sendable, Equatable {
        public var overall: Int
        public var rawOverall: Int
        public var confidence: Double
        public var pillarScores: [String: Int]
        public var personaArchetype: String
        public var updatedAt: Date
        /// Named pillars shaping the narrative — weakest when strained, strongest when thriving.
        public var drivers: [String]
        /// Pillars with no data this pass.
        public var missingPillars: [String]
        public var band: String
        public var coaching: String

        private enum CodingKeys: String, CodingKey {
            case overall, rawOverall, confidence, pillarScores
            case personaArchetype, updatedAt, drivers, missingPillars, band, coaching
        }

        public init(
            overall: Int,
            rawOverall: Int,
            confidence: Double,
            pillarScores: [String: Int],
            personaArchetype: String,
            updatedAt: Date,
            drivers: [String] = [],
            missingPillars: [String] = [],
            band: String = "",
            coaching: String = ""
        ) {
            self.overall = overall
            self.rawOverall = rawOverall
            self.confidence = confidence
            self.pillarScores = pillarScores
            self.personaArchetype = personaArchetype
            self.updatedAt = updatedAt
            self.drivers = drivers
            self.missingPillars = missingPillars
            self.band = band.isEmpty ? QualityOfLifeBand(score: overall).rawValue : band
            self.coaching = coaching
        }

        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            overall = try c.decode(Int.self, forKey: .overall)
            rawOverall = try c.decode(Int.self, forKey: .rawOverall)
            confidence = try c.decode(Double.self, forKey: .confidence)
            pillarScores = try c.decode([String: Int].self, forKey: .pillarScores)
            personaArchetype = try c.decode(String.self, forKey: .personaArchetype)
            updatedAt = try c.decode(Date.self, forKey: .updatedAt)
            drivers = try c.decodeIfPresent([String].self, forKey: .drivers) ?? []
            missingPillars = try c.decodeIfPresent([String].self, forKey: .missingPillars) ?? []
            let decodedBand = try c.decodeIfPresent(String.self, forKey: .band) ?? ""
            band = decodedBand.isEmpty ? QualityOfLifeBand(score: overall).rawValue : decodedBand
            coaching = try c.decodeIfPresent(String.self, forKey: .coaching) ?? ""
        }

        public func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(overall, forKey: .overall)
            try c.encode(rawOverall, forKey: .rawOverall)
            try c.encode(confidence, forKey: .confidence)
            try c.encode(pillarScores, forKey: .pillarScores)
            try c.encode(personaArchetype, forKey: .personaArchetype)
            try c.encode(updatedAt, forKey: .updatedAt)
            try c.encode(drivers, forKey: .drivers)
            try c.encode(missingPillars, forKey: .missingPillars)
            try c.encode(band, forKey: .band)
            try c.encode(coaching, forKey: .coaching)
        }

        public var qualityBand: QualityOfLifeBand {
            QualityOfLifeBand(rawValue: band) ?? QualityOfLifeBand(score: overall)
        }

        /// Sorted (pillar, score) ascending — empty when nothing graded.
        public var rankedPillars: [(pillar: QualityOfLifePillar, score: Int)] {
            pillarScores.compactMap { key, value in
                guard let pillar = QualityOfLifePillar(rawValue: key) else { return nil }
                return (pillar, value)
            }
            .sorted { $0.score < $1.score }
        }
    }

    public static func publish(
        _ score: QualityOfLifeScore,
        persona: QualityOfLifePersona,
        defaults: UserDefaults = .standard,
        now: Date = Date()
    ) {
        var pillars: [String: Int] = [:]
        for (pillar, value) in score.pillarScores {
            pillars[pillar.rawValue] = value
        }
        let band = score.band
        let ascending = score.pillarScores.sorted { $0.value < $1.value }
        let descending = score.pillarScores.sorted { $0.value > $1.value }
        let highlight = band == .thriving
            ? Array(descending.prefix(2))
            : Array(ascending.prefix(2))
        let drivers = highlight.map { $0.key.title }
        let missing = QualityOfLifePillar.allCases
            .filter { score.pillarScores[$0] == nil }
            .map(\.title)
        let coaching = elaboration(
            overall: score.overall,
            band: band,
            drivers: highlight.map { ($0.key, $0.value) },
            missingPillars: missing,
            persona: persona,
            confidence: score.confidence
        )
        let snap = Snapshot(
            overall: score.overall,
            rawOverall: score.rawOverall,
            confidence: score.confidence,
            pillarScores: pillars,
            personaArchetype: persona.archetype.rawValue,
            updatedAt: now,
            drivers: drivers,
            missingPillars: missing,
            band: band.rawValue,
            coaching: coaching
        )
        if let data = try? JSONEncoder().encode(snap) {
            defaults.set(data, forKey: defaultsKey)
        }
    }

    /// One paragraph Life and ARIA can both speak: grade, band, drivers, gaps.
    public static func elaboration(
        overall: Int,
        band: QualityOfLifeBand,
        drivers: [(QualityOfLifePillar, Int)],
        missingPillars: [String] = [],
        persona: QualityOfLifePersona,
        confidence: Double
    ) -> String {
        var parts: [String] = []
        parts.append("Lifestyle QoL \(overall)/100 — \(band.label.lowercased()).")
        if let first = drivers.first {
            if band == .thriving {
                if drivers.count > 1 {
                    let second = drivers[1]
                    parts.append(
                        "\(first.0.title) at \(first.1) and \(second.0.title) at \(second.1) are holding you up."
                    )
                } else {
                    parts.append("\(first.0.title) at \(first.1) is holding you up.")
                }
            } else if let second = drivers.dropFirst().first {
                parts.append(
                    "\(first.0.title) at \(first.1) and \(second.0.title) at \(second.1) are pulling the grade."
                )
            } else {
                parts.append("\(first.0.title) at \(first.1) is the main drag.")
            }
        }
        if !missingPillars.isEmpty {
            let listed = missingPillars.prefix(3).joined(separator: ", ")
            parts.append("Still unmeasured: \(listed).")
        }
        parts.append(band.supportiveDescriptor)
        if persona.archetype != .unset && persona.archetype != .balanced {
            parts.append("Graded for a \(persona.archetype.title.lowercased()) life.")
        }
        if let food = persona.nutritionRelationship?.trimmingCharacters(in: .whitespacesAndNewlines),
           !food.isEmpty {
            parts.append("Food relationship on file: \(food).")
        }
        if confidence < 0.5 {
            parts.append("Estimate — more of life still unmeasured.")
        }
        return parts.joined(separator: " ")
    }

    public static func load(defaults: UserDefaults = .standard) -> Snapshot? {
        guard let data = defaults.data(forKey: defaultsKey),
              let snap = try? JSONDecoder().decode(Snapshot.self, from: data) else {
            return nil
        }
        return snap
    }

    public static func loadPersona(defaults: UserDefaults = .standard) -> QualityOfLifePersona {
        guard let data = defaults.data(forKey: personaKey),
              let persona = try? JSONDecoder().decode(QualityOfLifePersona.self, from: data) else {
            return .balanced
        }
        return persona
    }

    public static func savePersona(_ persona: QualityOfLifePersona, defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(persona) {
            defaults.set(data, forKey: personaKey)
        }
    }

    /// ARIA talking-from-persona. Life can still grade from `loadPersona()`.
    public static func isPersonaEnabled(defaults: UserDefaults = .standard) -> Bool {
        AriaCompanionPreferencesStore.load(defaults: defaults).personaEnabled
    }

    public static func setPersonaEnabled(_ enabled: Bool, defaults: UserDefaults = .standard) {
        var prefs = AriaCompanionPreferencesStore.load(defaults: defaults)
        prefs.personaEnabled = enabled
        AriaCompanionPreferencesStore.save(prefs, defaults: defaults)
    }

    /// Forget who-you-are chips. Does not wipe the knowledge ledger.
    public static func clearPersona(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: personaKey)
        clearInterviewCompleted(defaults: defaults)
    }

    /// "Delete local data": everything "Forget who I am" clears, plus the
    /// published QoL snapshot. Its coaching line quotes the persona ("Graded
    /// for a … life", "Food relationship on file: …") and ARIA reads it, so
    /// leaving it would keep the profile alive until Lifestyle regrades.
    public static func eraseLivingProfile(defaults: UserDefaults = .standard) {
        clearPersona(defaults: defaults)
        defaults.removeObject(forKey: defaultsKey)
    }

    /// Persona ARIA may speak. Balanced when the living profile is off.
    public static func loadPersonaForCoaching(defaults: UserDefaults = .standard) -> QualityOfLifePersona {
        guard isPersonaEnabled(defaults: defaults) else { return .balanced }
        return loadPersona(defaults: defaults)
    }

    public static func coachingLine(
        defaults: UserDefaults = .standard,
        variety: Int = 0
    ) -> String {
        let index = variety < 0 ? 0 : variety
        guard let snap = load(defaults: defaults) else {
            let missing = [
                "Open Lifestyle and I'll grade QoL there — ARIA uses that same number, not a second score.",
                "I don't have a Lifestyle QoL snapshot yet. Open Lifestyle and I'll use that same grade.",
                "No Lifestyle QoL on file — open Lifestyle so ARIA can speak that number, not a second score.",
                "Lifestyle hasn't published QoL yet. Open it and I'll read the same grade Life shows.",
            ]
            return missing[index % missing.count]
        }
        if !snap.coaching.isEmpty {
            let openers = [
                "",
                "Same grade Life shows. ",
                "Reading Life's board: ",
                "I'm not minting a second score. ",
            ]
            return openers[index % openers.count] + snap.coaching
        }
        let band = snap.qualityBand.label.lowercased()
        let n = snap.overall
        let estimate = snap.confidence < 0.5 ? " That's an estimate until more of life is measured." : ""
        let driverBit: String = {
            guard let first = snap.drivers.first else { return "" }
            let thriving = snap.qualityBand == .thriving
            if snap.drivers.count > 1 {
                let join = thriving ? "are holding you up" : "are pulling it"
                return " \(first) and \(snap.drivers[1]) \(join)."
            }
            return thriving
                ? " \(first) is holding you up."
                : " \(first) is the main drag."
        }()
        let missingBit: String = {
            guard let first = snap.missingPillars.first else { return "" }
            if snap.missingPillars.count > 1 {
                return " Still unmeasured: \(first), \(snap.missingPillars[1])."
            }
            return " Still unmeasured: \(first)."
        }()
        let lines = [
            "Lifestyle QoL is \(n)/100 (\(band)).\(driverBit)\(missingBit) That's the same grade Life shows.",
            "Life still grades Lifestyle QoL at \(n)/100 — \(band).\(driverBit)\(missingBit)",
            "The Lifestyle QoL snapshot is \(n)/100 (\(band)).\(driverBit)\(missingBit) ARIA reads that same grade.",
            "Same Lifestyle QoL: \(n)/100 (\(band)).\(driverBit)\(missingBit)",
        ]
        return lines[index % lines.count] + estimate
    }

    /// Chat that is asking for the Life grade — ARIA must answer from this
    /// snapshot, never mint a parallel number.
    public static func isQuestion(_ text: String) -> Bool {
        let lower = text.lowercased()
        let phrases = [
            "quality of life",
            "qol",
            "lifestyle score",
            "lifestyle grade",
            "how's my life",
            "hows my life",
            "how is my life",
            "grade my life",
            "wellbeing score",
            "how am i living",
            "how's life",
            "hows life",
        ]
        return phrases.contains { lower.contains($0) }
    }

    public static func hasCompletedInterview(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: interviewCompletedKey)
    }

    public static func markInterviewCompleted(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: interviewCompletedKey)
    }

    /// You → What I Know can reopen the Lifestyle who-you-are interview.
    public static func clearInterviewCompleted(defaults: UserDefaults = .standard) {
        defaults.set(false, forKey: interviewCompletedKey)
    }
}

public enum QualityOfLifeBand: String, Codable, CaseIterable, Sendable {
    case thriving
    case steady
    case strained
    case depleted

    public init(score: Int) {
        switch score {
        case 85...:    self = .thriving
        case 70..<85:  self = .steady
        case 50..<70:  self = .strained
        default:       self = .depleted
        }
    }

    public var label: String {
        switch self {
        case .thriving: return "Thriving"
        case .steady:   return "Steady"
        case .strained: return "Strained"
        case .depleted: return "Depleted"
        }
    }

    public var supportiveDescriptor: String {
        switch self {
        case .thriving: return "Life is in a good rhythm right now — protect what's working."
        case .steady:   return "A solid, balanced stretch. Small steady wins keep it here."
        case .strained: return "A few areas are asking for attention. Pick one to ease first."
        case .depleted: return "Several signals are low. Be gentle — rest is the work today."
        }
    }

    public var color: Color {
        switch self {
        case .thriving: return ForgePalette.success
        case .steady:   return ForgePalette.steel
        case .strained: return ForgePalette.amber
        case .depleted: return ForgePalette.aurora
        }
    }
}

/// Every signal is optional. The calculator scores whatever is present and
/// reports how much of life that covered. Personalization fields tune targets
/// and baselines; population defaults are used when they are absent.
public struct QualityOfLifeInputs: Sendable, Equatable {
    // Sleep
    public var sleepHours: Double?
    public var deepSleepMinutes: Double?
    public var remSleepMinutes: Double?
    // Activity
    public var steps: Int?
    public var activeCalories: Int?
    public var exerciseMinutes: Double?
    // Nutrition
    public var proteinGrams: Double?
    public var totalCalories: Int?
    public var fiberGrams: Double?
    public var addedSugarGrams: Double?
    // Hydration
    public var waterGlasses: Double?
    // Body / vitals
    public var hrvMs: Double?
    public var hrvBaselineMs: Double?
    public var restingHR: Double?
    public var restingHRBaseline: Double?
    public var vo2Max: Double?
    public var oxygenSaturationPercent: Double?
    public var respiratoryRate: Double?
    // Mind
    public var mindfulMinutes: Double?
    public var stressLevel0to1: Double?          // 0 = calm, 1 = maximally stressed
    public var selfReportedMood0to10: Double?
    // Connection
    public var socialConnection0to10: Double?
    public var meaningfulSocialInteractions: Int?

    // Life context — weekly mood, calendar load, work strain, sleep preference
    public var calendarBusyness0to1: Double?
    public var weeklyMood0to10: Double?
    public var sleepNeedPreferenceHours: Double?
    public var workStrain0to10: Double?
    /// Free-day hobbies that landed this week. Presence can lift connection;
    /// absence never lowers the grade.
    public var hobbyEngagedThisWeek: Int?

    // Personalization (optional; population defaults when absent)
    public var bodyMassKg: Double?
    public var age: Int?
    public var biologicalSexFemale: Bool?

    public init(
        sleepHours: Double? = nil,
        deepSleepMinutes: Double? = nil,
        remSleepMinutes: Double? = nil,
        steps: Int? = nil,
        activeCalories: Int? = nil,
        exerciseMinutes: Double? = nil,
        proteinGrams: Double? = nil,
        totalCalories: Int? = nil,
        fiberGrams: Double? = nil,
        addedSugarGrams: Double? = nil,
        waterGlasses: Double? = nil,
        hrvMs: Double? = nil,
        hrvBaselineMs: Double? = nil,
        restingHR: Double? = nil,
        restingHRBaseline: Double? = nil,
        vo2Max: Double? = nil,
        oxygenSaturationPercent: Double? = nil,
        respiratoryRate: Double? = nil,
        mindfulMinutes: Double? = nil,
        stressLevel0to1: Double? = nil,
        selfReportedMood0to10: Double? = nil,
        socialConnection0to10: Double? = nil,
        meaningfulSocialInteractions: Int? = nil,
        calendarBusyness0to1: Double? = nil,
        weeklyMood0to10: Double? = nil,
        sleepNeedPreferenceHours: Double? = nil,
        workStrain0to10: Double? = nil,
        hobbyEngagedThisWeek: Int? = nil,
        bodyMassKg: Double? = nil,
        age: Int? = nil,
        biologicalSexFemale: Bool? = nil
    ) {
        self.sleepHours = sleepHours
        self.deepSleepMinutes = deepSleepMinutes
        self.remSleepMinutes = remSleepMinutes
        self.steps = steps
        self.activeCalories = activeCalories
        self.exerciseMinutes = exerciseMinutes
        self.proteinGrams = proteinGrams
        self.totalCalories = totalCalories
        self.fiberGrams = fiberGrams
        self.addedSugarGrams = addedSugarGrams
        self.waterGlasses = waterGlasses
        self.hrvMs = hrvMs
        self.hrvBaselineMs = hrvBaselineMs
        self.restingHR = restingHR
        self.restingHRBaseline = restingHRBaseline
        self.vo2Max = vo2Max
        self.oxygenSaturationPercent = oxygenSaturationPercent
        self.respiratoryRate = respiratoryRate
        self.mindfulMinutes = mindfulMinutes
        self.stressLevel0to1 = stressLevel0to1
        self.selfReportedMood0to10 = selfReportedMood0to10
        self.socialConnection0to10 = socialConnection0to10
        self.meaningfulSocialInteractions = meaningfulSocialInteractions
        self.calendarBusyness0to1 = calendarBusyness0to1
        self.weeklyMood0to10 = weeklyMood0to10
        self.sleepNeedPreferenceHours = sleepNeedPreferenceHours
        self.workStrain0to10 = workStrain0to10
        self.hobbyEngagedThisWeek = hobbyEngagedThisWeek
        self.bodyMassKg = bodyMassKg
        self.age = age
        self.biologicalSexFemale = biologicalSexFemale
    }
}

public struct QualityOfLifeScore: Codable, Sendable, Equatable {
    /// The reported score (smoothed against prior days when available).
    public var overall: Int
    /// Today's score before any day-to-day smoothing.
    public var rawOverall: Int
    /// 0...1 — coverage × depth: how much of life's weighted pillars had data,
    /// and how completely each was measured. Below ~0.5 the UI should present
    /// the number as an estimate, never as fact.
    public var confidence: Double
    /// Per-pillar 0...100 scores, only for pillars that had a backing signal.
    public var pillarScores: [QualityOfLifePillar: Int]

    public init(overall: Int, rawOverall: Int, confidence: Double, pillarScores: [QualityOfLifePillar: Int]) {
        self.overall = overall
        self.rawOverall = rawOverall
        self.confidence = confidence
        self.pillarScores = pillarScores
    }

    public var band: QualityOfLifeBand { QualityOfLifeBand(score: overall) }
    public var isEstimate: Bool { confidence < 0.5 }
    public var gradedAspects: Int { pillarScores.count }

    public func score(for pillar: QualityOfLifePillar) -> Int? { pillarScores[pillar] }

    /// Blend with a previous day's overall so a single noisy day doesn't swing
    /// the score. `alpha` is the weight on today (0.6 → 60% today / 40% history).
    /// Smoothing is scaled by confidence: a low-confidence day moves the trend
    /// less. No previous value → returned unchanged.
    public func smoothed(previousOverall: Int?, alpha: Double = 0.6) -> QualityOfLifeScore {
        guard let previous = previousOverall else { return self }
        let effectiveAlpha = min(1, max(0, alpha)) * max(0.35, confidence)
        let blended = Double(rawOverall) * effectiveAlpha + Double(previous) * (1 - effectiveAlpha)
        var copy = self
        copy.overall = blended.forgeRoundedInt
        return copy
    }
}

public enum QualityOfLifeCalculator {

    /// Blend every pillar that has data, weighting each by its share and
    /// renormalizing over what is present. Absence of a signal lowers confidence,
    /// never the score.
    public static func score(
        from inputs: QualityOfLifeInputs,
        persona: QualityOfLifePersona = .balanced
    ) -> QualityOfLifeScore {
        var scores: [QualityOfLifePillar: Double] = [:]
        var depths: [QualityOfLifePillar: Double] = [:]

        func add(_ pillar: QualityOfLifePillar, _ result: PillarResult?) {
            guard let result else { return }
            scores[pillar] = clamp(result.score, 0, 100)
            depths[pillar] = clamp(result.depth, 0, 1)
        }

        add(.sleep, sleepPillar(inputs))
        add(.activity, activityPillar(inputs))
        add(.nutrition, nutritionPillar(inputs))
        add(.hydration, hydrationPillar(inputs))
        add(.vitals, vitalsPillar(inputs))
        add(.mind, mindPillar(inputs))
        add(.social, socialPillar(inputs))

        let coverage = scores.keys.reduce(0.0) { $0 + persona.weight(for: $1) }
        guard coverage > 0 else {
            // Nothing measured yet — reported honestly, never fabricated.
            return QualityOfLifeScore(overall: 0, rawOverall: 0, confidence: 0, pillarScores: [:])
        }

        let blended = scores.reduce(0.0) { $0 + $1.value * persona.weight(for: $1.key) } / coverage
        // Confidence rewards both breadth (which pillars) and depth (how fully
        // each was measured). A pillar with any signal is already informative,
        // so presence earns 60% of its weight and full depth earns the rest —
        // shallow coverage still reads as an estimate without being punitive.
        let confidence = scores.keys.reduce(0.0) { total, pillar in
            total + persona.weight(for: pillar) * (0.6 + 0.4 * (depths[pillar] ?? 0))
        }

        var rounded: [QualityOfLifePillar: Int] = [:]
        for (pillar, value) in scores { rounded[pillar] = value.forgeRoundedInt }

        let overall = (clamp(blended, 0, 100)).forgeRoundedInt
        return QualityOfLifeScore(
            overall: overall,
            rawOverall: overall,
            confidence: clamp(confidence, 0, 1),
            pillarScores: rounded
        )
    }

    // MARK: - Pillars (independent; each counted once)

    private static func sleepPillar(_ i: QualityOfLifeInputs) -> PillarResult? {
        guard let hours = i.sleepHours, hours > 0, hours <= 16 else { return nil }
        let need = sleepNeedHours(age: i.age, preference: i.sleepNeedPreferenceHours)
        var signals = [Signal(optimum(hours / need, sigma: 0.16), 0.70)]  // duration has a real optimum
        if let deep = i.deepSleepMinutes, deep >= 0, deep <= 360 {
            signals.append(Signal(rising(deep / 60.0), 0.15))
        }
        if let rem = i.remSleepMinutes, rem >= 0, rem <= 360 {
            signals.append(Signal(rising(rem / 90.0), 0.15))
        }
        return combine(signals, maxSignals: QualityOfLifePillar.sleep.maxSignals)
    }

    private static func activityPillar(_ i: QualityOfLifeInputs) -> PillarResult? {
        var signals: [Signal] = []
        if let steps = i.steps, steps >= 0, steps <= 80_000 {
            signals.append(Signal(rising(Double(steps) / 8_000.0), 1))
        }
        if let active = i.activeCalories, active >= 0, active <= 5_000 {
            signals.append(Signal(rising(Double(active) / 500.0), 1))
        }
        if let minutes = i.exerciseMinutes, minutes >= 0, minutes <= 600 {
            signals.append(Signal(rising(minutes / 30.0), 1))
        }
        return combine(signals, maxSignals: QualityOfLifePillar.activity.maxSignals)
    }

    private static func nutritionPillar(_ i: QualityOfLifeInputs) -> PillarResult? {
        var signals: [Signal] = []
        if let protein = i.proteinGrams, protein >= 0, protein <= 500 {
            signals.append(Signal(rising(protein / proteinTargetGrams(bodyMassKg: i.bodyMassKg)), 0.35))
        }
        if let calories = i.totalCalories, calories > 0, calories <= 12_000 {
            let target = calorieTarget(bodyMassKg: i.bodyMassKg, sexFemale: i.biologicalSexFemale)
            signals.append(Signal(optimum(Double(calories) / target, sigma: 0.22), 0.35))  // adequacy, not "more"
        }
        if let fiber = i.fiberGrams, fiber >= 0, fiber <= 150 {
            signals.append(Signal(rising(fiber / 30.0), 0.15))
        }
        if let sugar = i.addedSugarGrams, sugar >= 0, sugar <= 500 {
            signals.append(Signal(descending(sugar, zeroAt: 60), 0.15))  // less is better
        }
        return combine(signals, maxSignals: QualityOfLifePillar.nutrition.maxSignals)
    }

    private static func hydrationPillar(_ i: QualityOfLifeInputs) -> PillarResult? {
        guard let glasses = i.waterGlasses, glasses >= 0, glasses <= 40 else { return nil }
        let needGlasses = max(1.0, HydrationEngine.glasses(
            fromMilliliters: HydrationEngine.targetMilliliters(weightKilograms: i.bodyMassKg)
        ))
        return combine([Signal(rising(glasses / needGlasses), 1)],
                       maxSignals: QualityOfLifePillar.hydration.maxSignals)
    }

    private static func vitalsPillar(_ i: QualityOfLifeInputs) -> PillarResult? {
        var signals: [Signal] = []
        if let hrv = i.hrvMs, hrv > 0, hrv <= 250 {
            if let base = i.hrvBaselineMs, base > 0 {
                // Scored against the person's own baseline: ±30% → 50...100.
                signals.append(Signal(clamp(75 + (hrv / base - 1.0) / 0.30 * 25, 0, 100), 0.30))
            } else {
                signals.append(Signal(rising(hrv / 55.0), 0.30))
            }
        }
        if let rhr = i.restingHR, rhr >= 25, rhr <= 150 {
            if let base = i.restingHRBaseline, base > 0 {
                signals.append(Signal(clamp(80 - (rhr - base) / base / 0.15 * 30, 0, 100), 0.30))
            } else {
                // Age-graded expectation: a resting HR near ~55 is excellent.
                signals.append(Signal(descending(max(0, rhr - 45), zeroAt: 55), 0.30))
            }
        }
        if let vo2 = i.vo2Max, vo2 > 0, vo2 <= 90 {
            signals.append(Signal(rising((vo2 - 20) / (55 - 20)), 0.18))
        }
        if let spo2 = i.oxygenSaturationPercent, spo2 >= 50, spo2 <= 100 {
            signals.append(Signal(clamp((spo2 - 90) / (99 - 90), 0, 1) * 100, 0.12))
        }
        if let rr = i.respiratoryRate, rr >= 4, rr <= 40 {
            signals.append(Signal(optimum(rr / 15.0, sigma: 0.20), 0.10))  // ~15 breaths/min optimum
        }
        return combine(signals, maxSignals: QualityOfLifePillar.vitals.maxSignals)
    }

    private static func mindPillar(_ i: QualityOfLifeInputs) -> PillarResult? {
        var signals: [Signal] = []
        if let minutes = i.mindfulMinutes, minutes >= 0, minutes <= 600 {
            signals.append(Signal(rising(minutes / 10.0), 1))
        }
        if let stress = i.stressLevel0to1 {
            signals.append(Signal(clamp(1 - stress, 0, 1) * 100, 1))
        }
        if let mood = i.selfReportedMood0to10 {
            signals.append(Signal(rising(mood / 10.0), 1))
        }
        if let weekly = i.weeklyMood0to10, weekly >= 0, weekly <= 10 {
            signals.append(Signal(rising(weekly / 10.0), 1.2))
        }
        if let strain = i.workStrain0to10, strain >= 0, strain <= 10 {
            signals.append(Signal(clamp(1 - strain / 10.0, 0, 1) * 100, 0.9))
        }
        return combine(signals, maxSignals: QualityOfLifePillar.mind.maxSignals)
    }

    private static func socialPillar(_ i: QualityOfLifeInputs) -> PillarResult? {
        var signals: [Signal] = []
        if let connection = i.socialConnection0to10 {
            signals.append(Signal(rising(connection / 10.0), 1))
        }
        if let interactions = i.meaningfulSocialInteractions, interactions >= 0 {
            signals.append(Signal(clamp(25 + Double(interactions) * 20, 0, 100), 1))
        }
        if let busy = i.calendarBusyness0to1, busy >= 0, busy <= 1 {
            // A packed week without felt connection is strain, not thriving.
            let connection = (i.socialConnection0to10 ?? 5) / 10.0
            let load = clamp(100 * (1 - busy) * (0.45 + 0.55 * connection), 0, 100)
            signals.append(Signal(load, 0.8))
        }
        if let hobbies = i.hobbyEngagedThisWeek, hobbies > 0 {
            signals.append(Signal(rising(min(1, Double(hobbies) / 3.0)), 0.7))
        }
        return combine(signals, maxSignals: QualityOfLifePillar.social.maxSignals)
    }

    // MARK: - Signal combination

    private struct Signal {
        let value: Double
        let weight: Double
        init(_ value: Double, _ weight: Double) {
            self.value = value
            self.weight = weight
        }
    }

    private struct PillarResult {
        let score: Double
        let depth: Double
    }

    private static func combine(_ signals: [Signal], maxSignals: Int) -> PillarResult? {
        guard !signals.isEmpty else { return nil }
        let totalWeight = signals.reduce(0) { $0 + $1.weight }
        guard totalWeight > 0 else { return nil }
        let score = signals.reduce(0) { $0 + $1.value * $1.weight } / totalWeight
        let depth = Double(signals.count) / Double(max(1, maxSignals))
        return PillarResult(score: score, depth: depth)
    }

    // MARK: - Response curves

    /// "More is better" with diminishing returns and a soft cap. Concave up to
    /// the target (r = 1 → 100), then a gentle penalty for gross overshoot so a
    /// data glitch or over-training does not read as perfect.
    static func rising(_ ratio: Double) -> Double {
        if ratio <= 0 { return 0 }
        if ratio <= 1 { return 100 * (1 - (1 - ratio) * (1 - ratio)) }
        return max(100 - (ratio - 1) * 20, 60)
    }

    /// Inverted-U for signals with a real optimum (sleep duration, calories,
    /// respiration): best at the target, worse on either side. Gaussian falloff.
    static func optimum(_ ratio: Double, sigma: Double) -> Double {
        let d = ratio - 1
        return clamp(100 * exp(-(d * d) / (2 * sigma * sigma)), 0, 100)
    }

    /// "Less is better": full marks at 0, zero at `zeroAt`, linear between.
    static func descending(_ value: Double, zeroAt: Double) -> Double {
        guard zeroAt > 0 else { return 0 }
        return clamp(100 * (1 - value / zeroAt), 0, 100)
    }

    // MARK: - Personalized targets

    private static func sleepNeedHours(age: Int?, preference: Double? = nil) -> Double {
        if let preference, preference >= 4, preference <= 11 { return preference }
        guard let age = age else { return 8.0 }
        if age < 18 { return 9.0 }
        if age >= 65 { return 7.5 }
        return 8.0
    }

    private static func proteinTargetGrams(bodyMassKg: Double?) -> Double {
        if let kg = bodyMassKg, kg > 0 { return max(60, 1.6 * kg) }
        return 130
    }

    private static func calorieTarget(bodyMassKg: Double?, sexFemale: Bool?) -> Double {
        if let kg = bodyMassKg, kg > 0 { return max(1_400, kg * 31) }
        return (sexFemale == true) ? 2_000 : 2_400
    }

    private static func clamp(_ value: Double, _ lower: Double, _ upper: Double) -> Double {
        min(max(value, lower), upper)
    }
}
