import Foundation
import SwiftUI
import ForgeCore

#if DEBUG
/// Dates the demo fixtures below are pinned to. Nothing outside them calls it.
private func isoDateString(daysAgo: Int) -> String {
    let date = Date().addingTimeInterval(-86400 * Double(daysAgo))
    let formatter = ISO8601DateFormatter()
    formatter.formatOptions = [.withFullDate]
    return String(formatter.string(from: date).prefix(10))
}
#endif

// MARK: - Enums (mirrors /src/types/index.ts)

enum CoachingStyle: String, Codable, CaseIterable, Identifiable {
    case pushHard    = "push-hard"
    case balanced    = "balanced"
    case patient     = "patient"
    case dataDriven  = "data-driven"
    case ultraElite  = "athletic"
    var id: String { rawValue }

    var label: String {
        switch self {
        case .pushHard:   return "Challenge me"
        case .balanced:   return "Keep it balanced"
        case .patient:    return "Be patient with me"
        case .dataDriven: return "Data-driven & precise"
        case .ultraElite: return "Ultra elite"
        }
    }
    var description: String {
        switch self {
        case .pushHard:   return "High intensity when you're ready. Clear standards."
        case .balanced:   return "Smart training — push when ready, rest when needed."
        case .patient:    return "Encouraging, supportive, and habit-focused."
        case .dataDriven: return "Optimized by metrics. Numbers guide everything."
        case .ultraElite: return "Athlete-grade detail — numbers and personal data guide every step."
        }
    }
    
    var icon: String {
        switch self {
        case .pushHard:   return "bolt.fill"
        case .balanced:   return "chart.xyaxis.line"
        case .patient:    return "heart.fill"
        case .dataDriven: return "brain.head.profile"
        case .ultraElite: return "star.fill"
        }
    }
    
    var color: Color {
        switch self {
        case .pushHard:   return .ember
        case .balanced:   return .cyan
        case .patient:    return .green
        case .dataDriven: return .purple
        case .ultraElite: return .orange
        }
    }
}

enum UserFitnessGoal: String, Codable, CaseIterable, Identifiable {
    case buildMuscle         = "build-muscle"
    case loseFat             = "lose-fat"
    case improveEndurance    = "improve-endurance"
    case generalFitness      = "general-fitness"
    case athleticPerformance = "athletic-performance"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .buildMuscle:         return "Build Muscle"
        case .loseFat:             return "Lose Fat"
        case .improveEndurance:    return "Improve Endurance"
        case .generalFitness:      return "General Fitness"
        case .athleticPerformance: return "Athletic Performance"
        }
    }
}

enum ExperienceLevel: String, Codable, CaseIterable, Identifiable {
    case beginner, intermediate, advanced, elite
    var id: String { rawValue }
    var label: String { rawValue.capitalized }
    var description: String {
        switch self {
        case .beginner:     return "Just getting started"
        case .intermediate: return "1–3 years of consistent training"
        case .advanced:     return "3+ years, structured programming"
        case .elite:        return "Competitive / high-performance athlete"
        }
    }
}

enum TrainingEquipment: String, Codable, CaseIterable, Identifiable {
    case commercialGym = "Commercial Gym"
    case homeGym = "Home Gym"
    case industrialGym = "Industrial Gym"
    case bodyweight = "Bodyweight Only"
    case hotelGym = "Hotel / Travel"
    case crossfitBox = "CrossFit Box"
    case other = "Other"

    var id: String { rawValue }
    /// The name a person sees and the coach reads back, e.g. "Home Gym".
    var label: String { rawValue }
    var icon: String {
        switch self {
        case .commercialGym: return "building.2.fill"
        case .homeGym: return "house.fill"
        case .industrialGym: return "building.fill"
        case .bodyweight: return "figure.strengthtraining.functional"
        case .hotelGym: return "suitcase.fill"
        case .crossfitBox: return "flame.fill"
        case .other: return "ellipsis.circle.fill"
        }
    }
}

enum Gender: String, Codable, CaseIterable, Identifiable {
    case male = "Male"
    case female = "Female"
    case nonBinary = "Non-binary"
    case preferNotToSay = "Prefer not to say"
    case other = "Other"
    
    var id: String { rawValue }
    var label: String { rawValue }
    var icon: String {
        switch self {
        case .male: return "person.fill"
        case .female: return "person.fill"
        case .nonBinary: return "person.fill"
        case .preferNotToSay: return "person.fill.questionmark"
        case .other: return "person.fill"
        }
    }
}

enum MeasurementSystem: String, Codable, CaseIterable, Identifiable {
    case imperial
    case metric

    var id: String { rawValue }

    var label: String {
        switch self {
        case .imperial: return "US"
        case .metric: return "Metric"
        }
    }

    var weightLabel: String { self == .imperial ? "lbs" : "kg" }
    var heightPrimaryLabel: String { self == .imperial ? "ft" : "cm" }
    var heightSecondaryLabel: String? { self == .imperial ? "in" : nil }
}

enum BiologicalSex: String, Codable, CaseIterable, Identifiable {
    case female = "Female"
    case male = "Male"
    case intersex = "Intersex"
    case preferNotToSay = "Prefer not to say"

    var id: String { rawValue }
    var label: String { rawValue }
    /// Female and intersex users get cycle tracking auto-enabled.
    var cycleAutoEnabled: Bool { self == .female || self == .intersex }
}

enum WorkoutType: String, Codable, CaseIterable, Identifiable {
    case strength, cardio, hiit, yoga, mobility
    case sportSpecific = "sport-specific"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .sportSpecific: return "Sport-Specific"
        default: return rawValue.capitalized
        }
    }
    var color: Color {
        switch self {
        case .strength:     return .ember
        case .hiit:         return .danger
        case .cardio:       return .steel
        case .yoga:         return .success
        case .mobility:     return Color.aurora
        case .sportSpecific: return .textSecondary
        }
    }
}

enum WorkoutIntensity: String, Codable {
    case low, moderate, high, max
    var label: String { rawValue.capitalized }
    var color: Color {
        switch self {
        case .max:      return .danger
        case .high:     return .ember
        case .moderate: return .warning
        case .low:      return .success
        }
    }
}

enum MessageRole: String, Codable { case trainer, user }

// MARK: - Data Models

struct UserProfile: Codable {
    var name: String
    var gender: Gender
    var fitnessGoals: [UserFitnessGoal]
    var experienceLevel: ExperienceLevel
    var preferredWorkouts: [WorkoutType]
    var coachingStyle: CoachingStyle
    var connectedDevices: [String]
    var weeklySchedule: [Int]
    /// `rotate` lets ARIA walk complementary days; `fixed` honors `weeklySplit`.
    var schedulePlanningMode: SchedulePlanningMode
    /// Sunday=0 … Saturday=6. Empty decodes as the default walking week.
    var weeklySplit: [WeeklySplitSlot]
    var trainingEquipment: TrainingEquipment
    /// Freeform gear notes. Editable in Settings; ARIA learns exact kit over time.
    var equipmentNotes: String
    
    // HealthKit-derived health metrics
    var age: Int?
    var weight: Double?  // in kg
    var height: Double?  // in cm

    /// Preferred ARIA narrative / programming style (Solo Leveling, classic, etc.).
    var trainingTheme: AriaTrainingTheme
    /// Free-time interest tags (e.g. `interest:gaming`) used when resolving themes.
    var interestTags: [String]

    /// Captured during onboarding to auto-configure cycle health features.
    var biologicalSex: BiologicalSex?
    /// Opted into My cycle even when biological sex does not auto-enable it.
    /// Males can turn this on at any time; Support remains available.
    var educationalCycleMode: Bool = false

    /// Filename of the on-device profile photo in `ProfileAvatarStore` (JPEG in Application Support).
    /// The image itself is not stored on the profile to keep UserDefaults payloads small.
    var avatarFileName: String?

    /// Adaptive training model — the person's own words, plus optional tone.
    var coachingPersonality: ForgeCoachingPersonality.Choice
    /// Whole-life weights, social/relational fields, health constraints.
    var lifestyleProfile: ForgeLifestyleProfile.Snapshot
    /// Display units for weight and height. Stored internally as kg / cm.
    var measurementSystem: MeasurementSystem

    var initials: String {
        name.split(separator: " ").compactMap { $0.first.map { String($0).uppercased() } }.joined().prefix(2).description
    }

    enum CodingKeys: String, CodingKey {
        case name, gender, fitnessGoals, experienceLevel, preferredWorkouts
        case coachingStyle, connectedDevices, weeklySchedule, trainingEquipment, equipmentNotes
        case schedulePlanningMode, weeklySplit
        case age, weight, height, trainingTheme, interestTags
        case biologicalSex, educationalCycleMode, avatarFileName
        case coachingPersonality, lifestyleProfile, measurementSystem
    }

    init(
        name: String,
        gender: Gender,
        fitnessGoals: [UserFitnessGoal],
        experienceLevel: ExperienceLevel,
        preferredWorkouts: [WorkoutType],
        coachingStyle: CoachingStyle,
        connectedDevices: [String],
        weeklySchedule: [Int],
        schedulePlanningMode: SchedulePlanningMode = .rotate,
        weeklySplit: [WeeklySplitSlot] = WeeklySplitSlot.defaultWeek,
        trainingEquipment: TrainingEquipment,
        equipmentNotes: String = "",
        age: Int? = nil,
        weight: Double? = nil,
        height: Double? = nil,
        trainingTheme: AriaTrainingTheme = .classic,
        interestTags: [String] = [],
        biologicalSex: BiologicalSex? = nil,
        educationalCycleMode: Bool = false,
        avatarFileName: String? = nil,
        coachingPersonality: ForgeCoachingPersonality.Choice = .init(),
        lifestyleProfile: ForgeLifestyleProfile.Snapshot = .init(),
        measurementSystem: MeasurementSystem = .imperial
    ) {
        self.name = name
        self.gender = gender
        self.fitnessGoals = fitnessGoals
        self.experienceLevel = experienceLevel
        self.preferredWorkouts = preferredWorkouts
        self.coachingStyle = coachingStyle
        self.connectedDevices = connectedDevices
        self.weeklySchedule = weeklySchedule
        self.schedulePlanningMode = schedulePlanningMode
        self.weeklySplit = WeeklySplit.normalized(weeklySplit)
        self.trainingEquipment = trainingEquipment
        self.equipmentNotes = equipmentNotes
        self.age = age
        self.weight = weight
        self.height = height
        self.trainingTheme = trainingTheme
        self.interestTags = interestTags
        self.biologicalSex = biologicalSex
        self.educationalCycleMode = educationalCycleMode
        self.avatarFileName = avatarFileName
        self.coachingPersonality = coachingPersonality
        self.lifestyleProfile = lifestyleProfile
        self.measurementSystem = measurementSystem
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        gender = try c.decode(Gender.self, forKey: .gender)
        fitnessGoals = try c.decode([UserFitnessGoal].self, forKey: .fitnessGoals)
        experienceLevel = try c.decode(ExperienceLevel.self, forKey: .experienceLevel)
        preferredWorkouts = try c.decode([WorkoutType].self, forKey: .preferredWorkouts)
        coachingStyle = try c.decode(CoachingStyle.self, forKey: .coachingStyle)
        connectedDevices = try c.decode([String].self, forKey: .connectedDevices)
        weeklySchedule = try c.decode([Int].self, forKey: .weeklySchedule)
        schedulePlanningMode = try c.decodeIfPresent(SchedulePlanningMode.self, forKey: .schedulePlanningMode) ?? .rotate
        weeklySplit = WeeklySplit.normalized(
            try c.decodeIfPresent([WeeklySplitSlot].self, forKey: .weeklySplit) ?? WeeklySplitSlot.defaultWeek
        )
        trainingEquipment = try c.decode(TrainingEquipment.self, forKey: .trainingEquipment)
        equipmentNotes = try c.decodeIfPresent(String.self, forKey: .equipmentNotes) ?? ""
        age = try c.decodeIfPresent(Int.self, forKey: .age)
        weight = try c.decodeIfPresent(Double.self, forKey: .weight)
        height = try c.decodeIfPresent(Double.self, forKey: .height)
        trainingTheme = try c.decodeIfPresent(AriaTrainingTheme.self, forKey: .trainingTheme) ?? .classic
        interestTags = try c.decodeIfPresent([String].self, forKey: .interestTags) ?? []
        biologicalSex = try c.decodeIfPresent(BiologicalSex.self, forKey: .biologicalSex)
        educationalCycleMode = try c.decodeIfPresent(Bool.self, forKey: .educationalCycleMode) ?? false
        avatarFileName = try c.decodeIfPresent(String.self, forKey: .avatarFileName)
        coachingPersonality = try c.decodeIfPresent(
            ForgeCoachingPersonality.Choice.self,
            forKey: .coachingPersonality
        ) ?? .init()
        lifestyleProfile = try c.decodeIfPresent(
            ForgeLifestyleProfile.Snapshot.self,
            forKey: .lifestyleProfile
        ) ?? .init()
        measurementSystem = try c.decodeIfPresent(
            MeasurementSystem.self,
            forKey: .measurementSystem
        ) ?? .imperial
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(name, forKey: .name)
        try c.encode(gender, forKey: .gender)
        try c.encode(fitnessGoals, forKey: .fitnessGoals)
        try c.encode(experienceLevel, forKey: .experienceLevel)
        try c.encode(preferredWorkouts, forKey: .preferredWorkouts)
        try c.encode(coachingStyle, forKey: .coachingStyle)
        try c.encode(connectedDevices, forKey: .connectedDevices)
        try c.encode(weeklySchedule, forKey: .weeklySchedule)
        try c.encode(schedulePlanningMode, forKey: .schedulePlanningMode)
        try c.encode(weeklySplit, forKey: .weeklySplit)
        try c.encode(trainingEquipment, forKey: .trainingEquipment)
        try c.encode(equipmentNotes, forKey: .equipmentNotes)
        try c.encodeIfPresent(age, forKey: .age)
        try c.encodeIfPresent(weight, forKey: .weight)
        try c.encodeIfPresent(height, forKey: .height)
        try c.encode(trainingTheme, forKey: .trainingTheme)
        try c.encode(interestTags, forKey: .interestTags)
        try c.encodeIfPresent(biologicalSex, forKey: .biologicalSex)
        try c.encode(educationalCycleMode, forKey: .educationalCycleMode)
        try c.encodeIfPresent(avatarFileName, forKey: .avatarFileName)
        try c.encode(coachingPersonality, forKey: .coachingPersonality)
        try c.encode(lifestyleProfile, forKey: .lifestyleProfile)
        try c.encode(measurementSystem, forKey: .measurementSystem)
    }

    static func defaultPersonality(for style: CoachingStyle) -> ForgeCoachingPersonality.Preset {
        switch style {
        case .pushHard, .ultraElite: return .directCoach
        case .patient: return .steadyBuilder
        case .dataDriven: return .curiousExperimenter
        case .balanced: return .steadyBuilder
        }
    }
}

extension ForgeCoachingPersonality.Preset {
    var legacyCoachingStyle: CoachingStyle {
        switch self {
        case .steadyBuilder: return .patient
        case .directCoach: return .balanced
        case .curiousExperimenter: return .dataDriven
        case .playfulCompanion: return .patient
        }
    }
}

struct ReadinessData {
    var overall: Int
    var sleepQuality: Int
    var recoveryScore: Int
    var stressLevel: Int
    var energyBank: Int

    /// The calculator never lands on 0 from real data, and `emptyReadiness`
    /// is all zeros: 0 means "not measured", which is not "Low".
    var hasScore: Bool { overall > 0 }
}

struct DailyMetrics {
    var steps: Int
    var activeCalories: Int
    var hrv: Int
    var restingHR: Int
    var deepSleep: Int   // minutes
    var totalSleep: Int  // minutes
}

// Add video/3D model support to exercises
struct Exercise: Identifiable {
    var id: String
    var name: String
    var sets: Int
    var reps: String
    var weight: Int?
    var restSeconds: Int
    var notes: String?
    var videoURL: URL?
    var has3DModel: Bool = false
}

struct WorkoutPlan: Identifiable {
    var id: String
    var name: String
    var type: WorkoutType
    var duration: Int
    var intensity: WorkoutIntensity
    var exercises: [Exercise]
    /// ARIA already trimmed or nudged this plan from readiness. The user can
    /// still add a set when they feel it — auto-scale is the default, not a lock.
    var autoScaled: Bool = false
    var scaleHeadline: String? = nil
    var estimatedCalories: Int {
        // Estimate based on duration and intensity
        let baseCalories = duration * 5 // ~5 cal per minute base
        let multiplier: Double = switch intensity {
        case .low: 0.7
        case .moderate: 1.0
        case .high: 1.3
        case .max: 1.5
        }
        return Int(Double(baseCalories) * multiplier)
    }
}

/// One movement inside a workout-plan rich card.
/// A named struct (rather than a tuple) so cards survive `Codable` persistence.
struct RichCardExercise: Codable, Hashable {
    var name: String
    var sets: Int
    var reps: String

    init(name: String, sets: Int, reps: String) {
        self.name = name
        self.sets = sets
        self.reps = reps
    }
}

// Rich card attached to a chat message
struct RichCardData: Codable {
    enum CardType: String, Codable { case workoutPlan, dataChart }
    var type: CardType
    // workout-plan fields
    var workoutName: String?
    var workoutDuration: Int?
    var workoutExercises: [RichCardExercise]?
    // data-chart fields
    var chartTitle: String?
    var chartValues: [Double]?
    var chartInsight: String?
    /// Colors aren't `Codable`; the hex string is what actually persists.
    var chartColorHex: String?

    var chartColor: Color? {
        get { chartColorHex.map { Color(hex: $0) } }
        set { chartColorHex = newValue?.forgeHexString }
    }

    init(
        type: CardType,
        workoutName: String? = nil,
        workoutDuration: Int? = nil,
        workoutExercises: [RichCardExercise]? = nil,
        chartTitle: String? = nil,
        chartValues: [Double]? = nil,
        chartInsight: String? = nil,
        chartColor: Color? = nil
    ) {
        self.type = type
        self.workoutName = workoutName
        self.workoutDuration = workoutDuration
        self.workoutExercises = workoutExercises
        self.chartTitle = chartTitle
        self.chartValues = chartValues
        self.chartInsight = chartInsight
        self.chartColorHex = chartColor?.forgeHexString
    }
}

struct ChatMessage: Identifiable, Codable {
    var id: String
    var role: MessageRole
    var content: String
    var timestamp: Date
    var richCard: RichCardData?
    var toolCallsMade: [String]?
    var confidence: Double? = nil
    var suggestedActions: [String]? = nil
    var memoryReference: String? = nil
    var confidenceReason: String? = nil
    /// Which specialist answered. Optional so older transcripts still decode.
    var coachAgent: String? = nil
    /// What shaped this reply — living signals, not a model name.
    var replyShapeHeadline: String? = nil
    var replyShapeDetail: String? = nil
    /// Set only on a failed ARIA reply: the question to send again from
    /// "Try again". A failed reply is never saved to the transcript.
    var retryPrompt: String? = nil
    var retryPayload: String? = nil
}

struct SleepData: Identifiable {
    var id: String { date }
    var date: String
    var totalHours: Double
    var deepMinutes: Int
    var remMinutes: Int
    var lightMinutes: Int
    var awakeMinutes: Int
    var score: Int
    /// When sleep actually began and ended, as opposed to how much of it there
    /// was. Duration alone cannot place a circadian phase — two people sleeping
    /// seven hours, one from 22:00 and one from 03:00, have opposite days.
    ///
    /// Optional because a night can be known by duration alone: HealthKit
    /// entries written by third-party apps sometimes carry no usable stage
    /// samples. Seeded demo nights do include both, with deliberate scatter.
    var onset: Date? = nil
    var wake: Date? = nil
    /// Stage bouts in clock order, when HealthKit (or a seeded night) kept them.
    /// Empty on duration-only nights and on totals-only writers. The Night
    /// timeline draws these; it never invents bouts from minute totals.
    var segments: [SleepStageSegment] = []

    /// Staged minutes plus awake. Falls back to `totalHours` when stages were not recorded.
    var timeInBedMinutes: Int {
        let staged = deepMinutes + remMinutes + lightMinutes + awakeMinutes
        if staged > 0 { return staged }
        return Self.minutes(fromHours: totalHours)
    }

    /// Percent of time in bed that was actually sleep.
    var efficiencyPercent: Int {
        let bed = timeInBedMinutes
        guard bed > 0 else { return 0 }
        let stagedAsleep = deepMinutes + remMinutes + lightMinutes
        let asleep = stagedAsleep > 0
            ? stagedAsleep
            : max(0, Self.minutes(fromHours: totalHours) - awakeMinutes)
        let ratio = Double(min(asleep, bed)) / Double(bed) * 100
        guard ratio.isFinite else { return 0 }
        return min(100, max(0, ratio.forgeRoundedInt))
    }

    /// `Int(hours * 60)` traps on NaN / ±inf — a night with no stage data can
    /// arrive that way from HealthKit or a third-party writer.
    static func minutes(fromHours hours: Double) -> Int {
        SleepDebtMeter.minutesFromHours(hours)
    }

    /// Locale-aware clock time for onset or wake. Nights known only by duration have neither.
    func clock(_ date: Date?) -> String {
        guard let date else { return "—" }
        return date.formatted(date: .omitted, time: .shortened)
    }

    /// True when any sleep stage (deep, REM, light) was recorded. Duration-only
    /// nights have none, so efficiency, stage minutes and a hypnogram would be invented.
    var hasStages: Bool { deepMinutes + remMinutes + lightMinutes > 0 }

    /// The newest night in `nights` (newest first, as `AppStore.health.sleepData` is kept)
    /// only when it belongs to today or yesterday in the local calendar. An older
    /// night is not "last night" and callers should show their empty state instead.
    static func lastNight(in nights: [SleepData], now: Date = Date(), calendar: Calendar = .current) -> SleepData? {
        guard let night = nights.first,
              let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: now))
        else { return nil }
        let stamps = [night.wake, night.onset, ForgeDates.parse(night.date)].compactMap { $0 }
        let isRecent = stamps.contains(where: { calendar.startOfDay(for: $0) >= yesterday })
        return isRecent ? night : nil
    }
}

// MARK: - Sleep Intelligence

enum Chronotype: String, CaseIterable, Codable, Identifiable {
    case lion, bear, wolf, dolphin

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .lion: return "Lion"
        case .bear: return "Bear"
        case .wolf: return "Wolf"
        case .dolphin: return "Dolphin"
        }
    }

    var icon: String {
        switch self {
        case .lion: return "sunrise.fill"
        case .bear: return "moon.zzz.fill"
        case .wolf: return "moon.stars.fill"
        case .dolphin: return "waveform.path.ecg"
        }
    }

    var tagline: String {
        switch self {
        case .lion: return "Early riser — peak energy before noon"
        case .bear: return "Solar-aligned — steady 8-hour rhythm"
        case .wolf: return "Night owl — creative after dark"
        case .dolphin: return "Light sleeper — needs gentle rest"
        }
    }

    var targetSleepHours: Double {
        switch self {
        case .lion: return 7.5
        case .bear: return 8.0
        case .wolf: return 8.5
        case .dolphin: return 7.0
        }
    }

    var deepSleepGoalMinutes: Int {
        switch self {
        case .lion: return 75
        case .bear: return 90
        case .wolf: return 85
        case .dolphin: return 60
        }
    }

    var remSleepGoalMinutes: Int {
        switch self {
        case .lion: return 80
        case .bear: return 90
        case .wolf: return 95
        case .dolphin: return 85
        }
    }

    var idealWakeHour: Double {
        switch self {
        case .lion: return 6.0
        case .bear: return 7.0
        case .wolf: return 8.5
        case .dolphin: return 7.5
        }
    }

    var baseSunriseDuration: Int {
        switch self {
        case .lion: return 15
        case .bear: return 20
        case .wolf: return 25
        case .dolphin: return 30
        }
    }

    var baseSunriseColorTemp: Double {
        switch self {
        case .lion: return 0.65
        case .bear: return 0.5
        case .wolf: return 0.35
        case .dolphin: return 0.25
        }
    }

    var baseSunriseIntensity: Double {
        switch self {
        case .lion: return 0.8
        case .bear: return 0.7
        case .wolf: return 0.6
        case .dolphin: return 0.45
        }
    }
}

struct UserSleepProfile: Codable, Equatable {
    var chronotype: Chronotype = .bear
    var personality: String = ""
    var notes: String = ""
    var bedtimeGoalHour: Double?
    var wakeGoalHour: Double?
    /// User-overridable sleep-need baseline, clamped 7–9 h. Nil means estimate.
    var sleepNeedBaselineHours: Double?
}

struct AdaptiveSunriseConfig: Equatable {
    var durationMinutes: Int
    var colorTemp: Double
    var intensity: Double
    var rationale: String
}

struct AdaptiveSleepGoal: Identifiable, Equatable {
    var id: String
    var title: String
    var current: Double
    var target: Double
    var unit: String
    var icon: String
}

struct SleepRecommendation: Identifiable, Equatable {
    var id: String
    var icon: String
    var title: String
    var description: String
    var priority: String
}

struct WorkoutHistory: Identifiable {
    var id: String
    var date: String
    var name: String
    var type: WorkoutType
    var duration: Int
    var volume: Int
    var intensity: WorkoutIntensity
}

/// Calendar-day window for `workoutsCompleted30d`. HealthKit merge, the
/// Test-Ready pack, and demo fixtures store `yyyy-MM-dd`; in-app finishes
/// store a full ISO-8601 instant. A default `ISO8601DateFormatter` parses
/// only the latter, so the 30-day count used to drop almost every session.
enum WorkoutHistoryWindow {
    static let days = 30

    // Parsers are built once. Progress, the load timeline and the readiness loops
    // call `parseDate` for every workout on every render, and building two
    // ISO8601 formatters and a DateFormatter per call dominated the cost.
    // Formatters are safe to share across threads for parsing.
    private static let fractionalInstantParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let instantParser: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// One `yyyy-MM-dd` parser per time zone.
    private static let dayParsers = NSCache<NSString, DateFormatter>()

    private static func dayParser(for calendar: Calendar) -> DateFormatter {
        let key = calendar.timeZone.identifier as NSString
        if let parser = dayParsers.object(forKey: key) { return parser }
        let day = DateFormatter()
        day.calendar = calendar.dayKeyCalendar
        day.timeZone = calendar.timeZone
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        dayParsers.setObject(day, forKey: key)
        return day
    }

    /// Instant for a full ISO-8601 string; local start-of-day for `yyyy-MM-dd`.
    /// Never UTC-only `yyyy-MM-dd` — that shifts the day west of UTC.
    static func parseDate(_ raw: String, calendar: Calendar = .current) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        if trimmed.contains("T") {
            if let date = fractionalInstantParser.date(from: trimmed) ?? instantParser.date(from: trimmed) {
                return date
            }
        }

        if let date = dayParser(for: calendar).date(from: String(trimmed.prefix(10))) {
            return calendar.startOfDay(for: date)
        }
        return nil
    }

    /// Inclusive last `days` local calendar days ending on `now`'s day.
    /// `days: 30` is today plus the previous 29 days — not `now - 30` with
    /// an exclusive `>` (that window is one day short and time-of-day biased).
    static func completedCount(
        in history: [WorkoutHistory],
        days: Int = WorkoutHistoryWindow.days,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Int {
        guard days > 0 else { return 0 }
        let today = calendar.startOfDay(for: now)
        guard let start = calendar.date(byAdding: .day, value: -(days - 1), to: today) else {
            return 0
        }
        return history.reduce(0) { count, item in
            guard let parsed = parseDate(item.date, calendar: calendar) else { return count }
            let day = calendar.startOfDay(for: parsed)
            guard day >= start, day <= today else { return count }
            return count + 1
        }
    }
}

struct PersonalRecord: Identifiable {
    var id: String { exercise }
    var exercise: String
    var value: Double
    var unit: String
    var date: String

    var formattedValue: String {
        if unit == "min" {
            let minutes = Int(value)
            let seconds = ((value - Double(minutes)) * 100).forgeRoundedInt
            return String(format: "%d:%02d", minutes, seconds)
        }
        if value == value.rounded() { return String(Int(value)) }
        return String(format: "%.2f", value)
    }
}

// MARK: - Empty defaults (production / pre-load state)

let emptyProfile = UserProfile(
    name: "",
    gender: .preferNotToSay,
    fitnessGoals: [],
    experienceLevel: .beginner,
    preferredWorkouts: [],
    coachingStyle: .balanced,
    connectedDevices: [],
    weeklySchedule: [],
    trainingEquipment: .commercialGym
)

let emptyReadiness = ReadinessData(
    overall: 0,
    sleepQuality: 0,
    recoveryScore: 0,
    stressLevel: 0,
    energyBank: 0
)

let emptyMetrics = DailyMetrics(
    steps: 0,
    activeCalories: 0,
    hrv: 0,
    restingHR: 0,
    deepSleep: 0,
    totalSleep: 0
)

// MARK: - Mock Data
//
// Demo fixtures: one invented person's name, devices, biometrics and lifts.
// The header said "DEBUG fallback only" long before anything enforced it, and
// mockChatMessages was in fact reachable from a release build. Gated for real
// now, so a shipping binary does not even carry the strings.
#if DEBUG

let mockProfile = UserProfile(
    name: "Akshith",
    gender: Gender.male,
    fitnessGoals: [UserFitnessGoal.buildMuscle],
    experienceLevel: ExperienceLevel.intermediate,
    preferredWorkouts: [WorkoutType.strength, WorkoutType.hiit],
    coachingStyle: CoachingStyle.pushHard,
    connectedDevices: ["Apple Watch", "Oura Ring"],
    weeklySchedule: [1, 3, 5],
    trainingEquipment: .commercialGym
)

let mockReadiness = ReadinessData(
    overall: 82,
    sleepQuality: 88,
    recoveryScore: 79,
    stressLevel: 24,
    energyBank: 76
)

let mockMetrics = DailyMetrics(
    steps: 3241,
    activeCalories: 186,
    hrv: 52,
    restingHR: 58,
    deepSleep: 102,
    totalSleep: 432
)

let mockWorkout = WorkoutPlan(
    id: "w1",
    name: "Upper Body Power",
    type: WorkoutType.strength,
    duration: 55,
    intensity: WorkoutIntensity.high,
    exercises: [
        Exercise(id:"e1", name:"Barbell Bench Press",    sets:4, reps:"6-8",   weight:185, restSeconds:120, notes:"Focus on controlled eccentric", videoURL: URL(string: "https://example.com/bench-press.mp4")),
        Exercise(id:"e2", name:"Weighted Pull-Ups",       sets:4, reps:"6-8",   weight:25,  restSeconds:120, videoURL: URL(string: "https://example.com/pullups.mp4")),
        Exercise(id:"e3", name:"Overhead Press",          sets:3, reps:"8-10",  weight:115, restSeconds:90, videoURL: URL(string: "https://example.com/ohp.mp4")),
        Exercise(id:"e4", name:"Barbell Rows",            sets:3, reps:"8-10",  weight:155, restSeconds:90, videoURL: URL(string: "https://example.com/rows.mp4")),
        Exercise(id:"e5", name:"Incline Dumbbell Press",  sets:3, reps:"10-12", weight:65,  restSeconds:60, videoURL: URL(string: "https://example.com/incline.mp4")),
        Exercise(id:"e6", name:"Face Pulls",              sets:3, reps:"15-20", weight:30,  restSeconds:60, videoURL: URL(string: "https://example.com/facepulls.mp4")),
    ]
)

// Lazy loading for expensive mock data
let mockChatMessages: [ChatMessage] = {
    let now = Date()
    let d2 = now.addingTimeInterval(-86400 * 2)
    let d1 = now.addingTimeInterval(-86400)
    let h1 = now.addingTimeInterval(-3600)
    return [
        ChatMessage(id:"m1",  role: MessageRole.trainer, content:"Hey Akshith, welcome to Forge. I'm your AI training partner. I've synced up with your Apple Watch and Oura Ring — already pulling in your biometrics. Let's build something serious together.", timestamp: d2),
        ChatMessage(id:"m2",  role: MessageRole.user,    content:"Excited to get started. I've been training for about 2 years but feel like I've plateaued.", timestamp: d2.addingTimeInterval(60)),
        ChatMessage(id:"m3",  role: MessageRole.trainer, content:"Plateaus are normal — and breakable. Your training history shows solid consistency but your programming might need periodization. I'll structure progressive overload cycles and track how you recharge so we push at the right times. First things first: let's establish your baseline this week.", timestamp: d2.addingTimeInterval(120)),
        ChatMessage(id:"m4",  role: MessageRole.user,    content:"Sounds good. What should I focus on today?", timestamp: d1.addingTimeInterval(30)),
        ChatMessage(id:"m5",  role: MessageRole.trainer, content:"Yesterday was a rest day and your HRV bounced back nicely — 48ms up to 52ms. Deep sleep hit 1hr 42min which is solid for restoring. I'd say you're primed for a strength session. How about lower body? Your squat has been progressing well.", timestamp: d1.addingTimeInterval(90)),
        ChatMessage(id:"m6",  role: MessageRole.user,    content:"Actually I'm a bit sore from the hike over the weekend. Can we do upper body instead?", timestamp: d1.addingTimeInterval(150)),
        ChatMessage(id:"m7",  role: MessageRole.trainer, content:"Smart call — listening to your body is part of the game. I'll slot in Upper Body Power today and shift legs to Wednesday when you'll be fully recharged. Your bench has been stuck at 225 — today we're going to attack that with heavy triples and back-off sets.", timestamp: d1.addingTimeInterval(210)),
        ChatMessage(id:"m8",  role: MessageRole.user,    content:"Let's do it. Also, I've been waking up at like 3am lately. Any idea why?", timestamp: d1.addingTimeInterval(270)),
        ChatMessage(id:"m9",  role: MessageRole.trainer, content:"I noticed that in your Oura data — you've had 3 wake-ups between 2–4am this week. A few things could cause this: cortisol spikes from late training, screen time before bed, or caffeine after 2pm. Your deep sleep is still decent but your awake time has crept up 40% this week. Try cutting screens 45 min before bed and see if it helps. I'll track the trend.", timestamp: d1.addingTimeInterval(330)),
        ChatMessage(id:"m10", role: MessageRole.user,    content:"Good catch. I have been scrolling before bed more lately.", timestamp: d1.addingTimeInterval(390)),
        ChatMessage(id:"m11", role: MessageRole.trainer, content:"There it is. Small habit, big impact on how you restore. Your muscles literally rebuild during deep sleep — protecting that window is as important as the workout itself. I'll check in on this next week to see if the numbers improve.", timestamp: d1.addingTimeInterval(450)),
        ChatMessage(id:"m12", role: MessageRole.trainer, content:"Morning Akshith! Your deep sleep was solid last night — 1hr 42min. HRV is up 12% from yesterday. You're primed for a heavy session today. Ready to hit upper body?", timestamp: h1),
        ChatMessage(id:"m13", role: MessageRole.user,    content:"Yeah I'm feeling good today. What's the plan?", timestamp: h1.addingTimeInterval(100)),
        ChatMessage(
            id:"m14", role: MessageRole.trainer,
            content:"Love the energy. I've got an Upper Body Power session lined up — bench press, weighted pull-ups, OHP, rows. About 55 minutes, high intensity. Your recharge numbers say you can handle it. Want me to break down the full workout?",
            timestamp: h1.addingTimeInterval(200),
            richCard: RichCardData(
                type: .workoutPlan,
                workoutName: "Upper Body Power",
                workoutDuration: 55,
                workoutExercises: [
                    RichCardExercise(name: "Barbell Bench Press", sets: 4, reps: "6-8"),
                    RichCardExercise(name: "Weighted Pull-Ups", sets: 4, reps: "6-8"),
                    RichCardExercise(name: "Overhead Press", sets: 3, reps: "8-10"),
                    RichCardExercise(name: "Barbell Rows", sets: 3, reps: "8-10"),
                    RichCardExercise(name: "Incline DB Press", sets: 3, reps: "10-12"),
                    RichCardExercise(name: "Face Pulls", sets: 3, reps: "15-20"),
                ]
            )
        ),
        ChatMessage(id:"m15", role: MessageRole.user, content:"Looks perfect. Let's go!", timestamp: h1.addingTimeInterval(300)),
    ]
}()

/// A clock time on the night filed under `daysAgo`.
///
/// A bedtime reading 22:xx or later belongs to the evening *before* the morning
/// the night is filed under; one reading 00:xx or 01:xx is already past
/// midnight and belongs to the morning itself. Getting this backwards moves a
/// bedtime by a full day, which is invisible in a duration and catastrophic in
/// a phase estimate.
private func mockClockTime(daysAgo: Int, _ time: String, previousEvening: Bool) -> Date {
    let parts = time.split(separator: ":").compactMap { Int($0) }
    let calendar = Calendar.current
    let morning = calendar.startOfDay(for: Date().addingTimeInterval(-86400 * Double(daysAgo)))
    let base = previousEvening ? (calendar.date(byAdding: .day, value: -1, to: morning) ?? morning) : morning
    let minutes = (parts.first ?? 0) * 60 + (parts.count > 1 ? parts[1] : 0)
    return calendar.date(byAdding: .minute, value: minutes, to: base) ?? base
}

private func mockOnset(_ daysAgo: Int, _ time: String) -> Date {
    let hour = Int(time.split(separator: ":").first ?? "0") ?? 0
    return mockClockTime(daysAgo: daysAgo, time, previousEvening: hour >= 12)
}

private func mockWake(_ daysAgo: Int, _ time: String) -> Date {
    mockClockTime(daysAgo: daysAgo, time, previousEvening: false)
}

/// Seeded nights, replaced by HealthKit as soon as it is authorized.
///
/// Bedtimes drift by up to an hour either side of 23:00 on purpose. A fortnight
/// of identical bedtimes renders a confidence figure no real person's data ever
/// earns, and a demo that looks more certain than the product can be is a demo
/// that sets the wrong expectation.
let mockSleepData: [SleepData] = [
    SleepData(date: isoDateString(daysAgo: 0), totalHours:7.2, deepMinutes:102, remMinutes:95,  lightMinutes:215, awakeMinutes:20, score:88,
              onset: mockOnset(0, "23:10"),  wake: mockWake(0, "07:05")),
    SleepData(date: isoDateString(daysAgo: 1), totalHours:6.8, deepMinutes:78,  remMinutes:88,  lightMinutes:225, awakeMinutes:17, score:74,
              onset: mockOnset(1, "23:45"),  wake: mockWake(1, "07:00")),
    SleepData(date: isoDateString(daysAgo: 2), totalHours:7.5, deepMinutes:110, remMinutes:100, lightMinutes:220, awakeMinutes:20, score:91,
              onset: mockOnset(2, "22:50"),  wake: mockWake(2, "07:00")),
    SleepData(date: isoDateString(daysAgo: 3), totalHours:6.2, deepMinutes:65,  remMinutes:72,  lightMinutes:210, awakeMinutes:25, score:62,
              onset: mockOnset(3, "00:20"),  wake: mockWake(3, "07:00")),
    SleepData(date: isoDateString(daysAgo: 4), totalHours:7.8, deepMinutes:115, remMinutes:105, lightMinutes:228, awakeMinutes:20, score:93,
              onset: mockOnset(4, "22:40"),  wake: mockWake(4, "07:10")),
    SleepData(date: isoDateString(daysAgo: 5), totalHours:7.0, deepMinutes:88,  remMinutes:92,  lightMinutes:218, awakeMinutes:22, score:80,
              onset: mockOnset(5, "23:15"),  wake: mockWake(5, "06:45")),
    SleepData(date: isoDateString(daysAgo: 6), totalHours:6.5, deepMinutes:72,  remMinutes:80,  lightMinutes:208, awakeMinutes:30, score:68,
              onset: mockOnset(6, "23:55"),  wake: mockWake(6, "07:00")),
    SleepData(date: isoDateString(daysAgo: 7), totalHours:7.4, deepMinutes:98,  remMinutes:96,  lightMinutes:222, awakeMinutes:18, score:85,
              onset: mockOnset(7, "22:55"),  wake: mockWake(7, "07:00")),
    SleepData(date: isoDateString(daysAgo: 8), totalHours:6.9, deepMinutes:82,  remMinutes:84,  lightMinutes:216, awakeMinutes:32, score:70,
              onset: mockOnset(8, "23:30"),  wake: mockWake(8, "07:05")),
    SleepData(date: isoDateString(daysAgo: 9), totalHours:7.6, deepMinutes:108, remMinutes:102, lightMinutes:224, awakeMinutes:22, score:90,
              onset: mockOnset(9, "22:45"),  wake: mockWake(9, "07:00")),
    SleepData(date: isoDateString(daysAgo: 10), totalHours:5.8, deepMinutes:55,  remMinutes:65,  lightMinutes:195, awakeMinutes:33, score:55,
              onset: mockOnset(10, "01:05"), wake: mockWake(10, "07:15")),
    SleepData(date: isoDateString(daysAgo: 11), totalHours:7.1, deepMinutes:95,  remMinutes:90,  lightMinutes:218, awakeMinutes:23, score:82,
              onset: mockOnset(11, "23:20"), wake: mockWake(11, "07:00")),
    SleepData(date: isoDateString(daysAgo: 12), totalHours:7.3, deepMinutes:100, remMinutes:94,  lightMinutes:220, awakeMinutes:24, score:84,
              onset: mockOnset(12, "23:05"), wake: mockWake(12, "07:00")),
    SleepData(date: isoDateString(daysAgo: 13), totalHours:6.6, deepMinutes:70,  remMinutes:78,  lightMinutes:212, awakeMinutes:36, score:65,
              onset: mockOnset(13, "23:50"), wake: mockWake(13, "07:05")),
].map { night in
    var seeded = night
    if let onset = night.onset, let wake = night.wake, night.hasStages {
        seeded.segments = mockSleepSegments(
            onset: onset,
            wake: wake,
            deep: night.deepMinutes,
            rem: night.remMinutes,
            light: night.lightMinutes,
            awake: night.awakeMinutes
        )
    }
    return seeded
}

/// Demo bouts for seeded nights only. Real duration-only nights never call this.
private func mockSleepSegments(
    onset: Date,
    wake: Date,
    deep: Int,
    rem: Int,
    light: Int,
    awake: Int
) -> [SleepStageSegment] {
    let parts: [(SleepStage, Int)] = [
        (.core, max(1, light / 3)),
        (.deep, max(1, deep / 2)),
        (.core, max(1, light / 3)),
        (.rem, max(1, rem / 2)),
        (.awake, max(0, awake / 2)),
        (.core, max(1, light - 2 * max(1, light / 3))),
        (.deep, max(1, deep - max(1, deep / 2))),
        (.rem, max(1, rem - max(1, rem / 2))),
        (.awake, max(0, awake - max(0, awake / 2))),
    ].filter { $0.1 > 0 }
    let total = parts.reduce(0) { $0 + $1.1 }
    let span = max(60, wake.timeIntervalSince(onset))
    var cursor = onset
    var segments: [SleepStageSegment] = []
    for (index, part) in parts.enumerated() {
        let share = span * Double(part.1) / Double(max(1, total))
        let end = index == parts.count - 1 ? wake : cursor.addingTimeInterval(share)
        segments.append(SleepStageSegment(start: cursor, end: end, stage: part.0))
        cursor = end
    }
    return segments
}

let mockWorkoutHistory: [WorkoutHistory] = [
    WorkoutHistory(id:"h1",  date: isoDateString(daysAgo: 0), name:"Lower Body Strength",    type: WorkoutType.strength, duration:62, volume:18500, intensity: WorkoutIntensity.high),
    WorkoutHistory(id:"h2",  date: isoDateString(daysAgo: 2), name:"HIIT Conditioning",       type: WorkoutType.hiit,     duration:30, volume:0,     intensity: WorkoutIntensity.max),
    WorkoutHistory(id:"h3",  date: isoDateString(daysAgo: 3), name:"Upper Body Hypertrophy",  type: WorkoutType.strength, duration:58, volume:22400, intensity: WorkoutIntensity.moderate),
    WorkoutHistory(id:"h4",  date: isoDateString(daysAgo: 5), name:"Full Body Power",          type: WorkoutType.strength, duration:65, volume:24000, intensity: WorkoutIntensity.high),
    WorkoutHistory(id:"h5",  date: isoDateString(daysAgo: 7), name:"Cardio + Core",            type: WorkoutType.cardio,   duration:45, volume:0,     intensity: WorkoutIntensity.moderate),
    WorkoutHistory(id:"h6",  date: isoDateString(daysAgo: 9), name:"Push Day",                 type: WorkoutType.strength, duration:52, volume:19800, intensity: WorkoutIntensity.high),
    WorkoutHistory(id:"h7",  date: isoDateString(daysAgo: 10), name:"Pull Day",                 type: WorkoutType.strength, duration:55, volume:21000, intensity: WorkoutIntensity.high),
    WorkoutHistory(id:"h8",  date: isoDateString(daysAgo: 12), name:"Leg Day",                  type: WorkoutType.strength, duration:60, volume:26500, intensity: WorkoutIntensity.high),
    WorkoutHistory(id:"h9",  date: isoDateString(daysAgo: 13), name:"HIIT Sprint Intervals",    type: WorkoutType.hiit,     duration:25, volume:0,     intensity: WorkoutIntensity.max),
    WorkoutHistory(id:"h10", date: isoDateString(daysAgo: 14), name:"Mobility & Reset",      type: WorkoutType.mobility, duration:35, volume:0,     intensity: WorkoutIntensity.low),
]

let mockPersonalRecords: [PersonalRecord] = [
    PersonalRecord(exercise:"Bench Press", value:225,  unit:"lbs",  date: isoDateString(daysAgo: 13)),
    PersonalRecord(exercise:"Squat",       value:315,  unit:"lbs",  date: isoDateString(daysAgo: 9)),
    PersonalRecord(exercise:"Deadlift",    value:365,  unit:"lbs",  date: isoDateString(daysAgo: 30)),
    PersonalRecord(exercise:"Mile Run",    value:6.45, unit:"min",  date: isoDateString(daysAgo: 5)),
    PersonalRecord(exercise:"Pull-Ups",    value:18,   unit:"reps", date: isoDateString(daysAgo: 2)),
]
#endif
