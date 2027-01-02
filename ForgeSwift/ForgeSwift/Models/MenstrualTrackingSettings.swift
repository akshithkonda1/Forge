import Foundation
import SwiftUI
import ForgeCore

/// Personal Cycle Health viewing mode for women / cycle owners.
/// - `.aiPowered`: Simplified AI-Powered View — ARIA-first plain-language guidance,
///   hormonal/readiness translation, expected symptoms, and next steps.
/// - `.clinical`: Full Clinical View — comprehensive physiological telemetry,
///   prediction windows with confidence intervals, BBT/HRV/symptom correlations,
///   rhythm report, and ARIA clinical rationale.
enum CyclePersonalViewMode: String, Codable, CaseIterable, Identifiable {
    case aiPowered
    case clinical

    var id: String { rawValue }

    var label: String {
        switch self {
        case .aiPowered: return "AI View"
        case .clinical:  return "Clinical"
        }
    }

    var fullTitle: String {
        switch self {
        case .aiPowered: return "Simplified AI-Powered View"
        case .clinical:  return "Full Clinical View"
        }
    }

    var subtitle: String {
        switch self {
        case .aiPowered: return "Plain-language ARIA guidance, energy & next steps"
        case .clinical:  return "Full telemetry, prediction intervals & clinical rationale"
        }
    }

    var icon: String {
        switch self {
        case .aiPowered: return "sparkles"
        case .clinical:  return "waveform.path.ecg.rectangle"
        }
    }
}

/// Customizable sections on the personal Cycle Health page so each user
/// can tailor what stays visible and hide cards they don't need.
enum CyclePersonalSection: String, Codable, CaseIterable, Identifiable, Hashable {
    case ariaForecast
    case dailyCheckIn
    case cycleTimeline
    case symptomInsights
    case biometrics
    case fertilityWindow
    case trainingGuidance
    case partnerSharing

    var id: String { rawValue }

    var label: String {
        switch self {
        case .ariaForecast:     return "ARIA Forecast"
        case .dailyCheckIn:     return "Daily Check-in"
        case .cycleTimeline:    return "Cycle Timeline"
        case .symptomInsights:  return "Symptom Patterns"
        case .biometrics:       return "BBT & Biometrics"
        case .fertilityWindow:  return "Fertile Window"
        case .trainingGuidance: return "Training Readiness"
        case .partnerSharing:   return "Partner Sharing"
        }
    }

    var subtitle: String {
        switch self {
        case .ariaForecast:     return "Predictive rhythm, confidence bands & ARIA notes"
        case .dailyCheckIn:     return "Quick flow, symptoms & daily log"
        case .cycleTimeline:    return "Cycle day calendar & upcoming period window"
        case .symptomInsights:  return "Recurring symptom trends & expected signals"
        case .biometrics:       return "Temperature, HRV & resting heart rate shifts"
        case .fertilityWindow:  return "Estimated fertile window & ovulation signals"
        case .trainingGuidance: return "Phase-aware workout volume & rest cues"
        case .partnerSharing:   return "What you choose to share with a supporter"
        }
    }

    var icon: String {
        switch self {
        case .ariaForecast:     return "sparkles"
        case .dailyCheckIn:     return "checkmark.circle.fill"
        case .cycleTimeline:    return "calendar"
        case .symptomInsights:  return "chart.bar.xaxis"
        case .biometrics:       return "thermometer.medium"
        case .fertilityWindow:  return "waveform.path.ecg"
        case .trainingGuidance: return "figure.run"
        case .partnerSharing:   return "heart.circle.fill"
        }
    }
}

/// Personal focus priority that shapes ARIA's greeting, highlight emphasis, and tone.
enum CyclePersonalFocus: String, Codable, CaseIterable, Identifiable {
    case balanced
    case energyAndTraining
    case symptomRelief
    case fertilityAwareness

    var id: String { rawValue }

    var label: String {
        switch self {
        case .balanced:           return "Balanced"
        case .energyAndTraining:  return "Energy & Training"
        case .symptomRelief:      return "Symptom Relief"
        case .fertilityAwareness: return "Fertility Awareness"
        }
    }

    var icon: String {
        switch self {
        case .balanced:           return "circle.hexagongrid"
        case .energyAndTraining:  return "bolt.fill"
        case .symptomRelief:      return "heart.text.square"
        case .fertilityAwareness: return "waveform.path.ecg"
        }
    }
}

struct MenstrualTrackingSettings: Codable, Equatable {
    var enabled: Bool
    /// When true, ARIA uses cycle for training language + intensity bias (never medical claims).
    var shareWithAria: Bool
    var averageCycleOverride: Int?
    var averagePeriodOverride: Int?
    /// Typical luteal length if known (default 14).
    var typicalLutealDays: Int
    var usesHormonalContraception: Bool
    var notes: String
    /// User acknowledged cycle privacy policy before enabling share/tracking.
    var privacyAcknowledged: Bool
    /// Auto-learned day offset applied to next-period median (EMA of prediction errors).
    var calibrationOffsetDays: Double
    /// Encourages BBT/OPK + same-day confirm for sharper personal timing estimates.
    var highAccuracyMode: Bool
    /// Temporary widen when user reports still no period past the window.
    var overdueWidenDays: Int
    /// Personal luteal median learned from LH/BBT-confirmed cycles (nil = use typicalLutealDays).
    var learnedLutealDays: Double?
    // Notification preferences
    var bbtReminderEnabled: Bool
    var bbtReminderHour: Int
    var fertileWindowAlertEnabled: Bool
    var periodReminderEnabled: Bool
    /// User's stated cycle goal.
    var cycleGoal: CycleGoal
    /// Running / strength / mixed — ARIA translates this into phase-aware volume.
    var lifestyleGoal: CycleLifestyleGoal
    /// How to train while bleeding. Default easy miles, not a forced rest day.
    var periodTrainingStyle: CyclePeriodTrainingStyle
    /// Lock screen / Home / Watch: stealth, kind, or clinical.
    var discretionMode: CycleDiscretionMode
    /// Face ID (or device passcode) before Cycle Health opens.
    var cycleLockEnabled: Bool
    /// False until the owner answers the lock-screen ask. Old saves omit this.
    var discretionChosen: Bool
    /// False until the owner has seen what a supporter will and will not see.
    var supportIntroSeen: Bool
    /// Owner tapped “need extra care” on this day; digest stays thoughtfulness-only.
    var needExtraCareDayKey: String?
    /// Active health condition for personalised engine behaviour and ARIA coaching.
    var condition: CycleCondition
    /// Pregnancy, postpartum, or menopause as a tracking state. Not medical advice.
    var lifeStage: CycleLifeStage
    /// Last bleeding day the user confirmed ("Period finished"). Belongs to the current
    /// episode only; a new period start must clear it so it cannot suppress a fresh bleed.
    var confirmedPeriodEndDayKey: String?
    /// How much a support person may see. Default is Support coach — never a chart.
    var partnerShareTier: PartnerShareTier
    /// Owner-composed holistic support line for supporters — single line, 280 chars max.
    /// Vaulted. `symptoms`/`flow`/`notes` never travel; this line is explicit intent.
    var supportCardLine: String?
    /// Dual-view selection for women / cycle owners (`.aiPowered` vs `.clinical`).
    var personalViewMode: CyclePersonalViewMode
    /// Sections the owner explicitly chose to hide on their personal Cycle page.
    var hiddenSections: Set<CyclePersonalSection>
    /// Personal focus priority used to tailor greetings and emphasis on the Cycle page.
    var personalFocus: CyclePersonalFocus
    /// Optional owner-chosen display name for personal Cycle page greetings.
    var personalGreetingName: String?

    enum CodingKeys: String, CodingKey {
        case enabled, shareWithAria, averageCycleOverride, averagePeriodOverride
        case typicalLutealDays, usesHormonalContraception, notes
        case privacyAcknowledged, calibrationOffsetDays, highAccuracyMode, overdueWidenDays
        case learnedLutealDays
        case bbtReminderEnabled, bbtReminderHour, fertileWindowAlertEnabled, periodReminderEnabled
        case cycleGoal, lifestyleGoal, periodTrainingStyle, discretionMode, cycleLockEnabled, needExtraCareDayKey
        case discretionChosen, supportIntroSeen
        case condition, lifeStage, confirmedPeriodEndDayKey, partnerShareTier, supportCardLine
        case personalViewMode, hiddenSections, personalFocus, personalGreetingName
    }

    static let `default` = MenstrualTrackingSettings(
        enabled: false,
        shareWithAria: false,
        averageCycleOverride: nil,
        averagePeriodOverride: nil,
        typicalLutealDays: 14,
        usesHormonalContraception: false,
        notes: "",
        privacyAcknowledged: false,
        calibrationOffsetDays: 0,
        highAccuracyMode: false,
        overdueWidenDays: 0,
        learnedLutealDays: nil,
        cycleGoal: .general,
        condition: .none,
        confirmedPeriodEndDayKey: nil
    )

    init(
        enabled: Bool,
        shareWithAria: Bool,
        averageCycleOverride: Int?,
        averagePeriodOverride: Int?,
        typicalLutealDays: Int,
        usesHormonalContraception: Bool,
        notes: String,
        privacyAcknowledged: Bool = false,
        calibrationOffsetDays: Double = 0,
        highAccuracyMode: Bool = false,
        overdueWidenDays: Int = 0,
        learnedLutealDays: Double? = nil,
        bbtReminderEnabled: Bool = false,
        bbtReminderHour: Int = 7,
        fertileWindowAlertEnabled: Bool = false,
        periodReminderEnabled: Bool = false,
        cycleGoal: CycleGoal = .general,
        lifestyleGoal: CycleLifestyleGoal = .none,
        periodTrainingStyle: CyclePeriodTrainingStyle = .easy,
        discretionMode: CycleDiscretionMode = .kind,
        cycleLockEnabled: Bool = false,
        discretionChosen: Bool = false,
        supportIntroSeen: Bool = false,
        needExtraCareDayKey: String? = nil,
        condition: CycleCondition = .none,
        lifeStage: CycleLifeStage = .cycling,
        confirmedPeriodEndDayKey: String? = nil,
        partnerShareTier: PartnerShareTier = .supportCoach,
        supportCardLine: String? = nil,
        personalViewMode: CyclePersonalViewMode = .aiPowered,
        hiddenSections: Set<CyclePersonalSection> = [],
        personalFocus: CyclePersonalFocus = .balanced,
        personalGreetingName: String? = nil
    ) {
        self.enabled = enabled
        self.shareWithAria = shareWithAria
        self.averageCycleOverride = averageCycleOverride
        self.averagePeriodOverride = averagePeriodOverride
        self.typicalLutealDays = typicalLutealDays
        self.usesHormonalContraception = usesHormonalContraception
        self.notes = notes
        self.privacyAcknowledged = privacyAcknowledged
        self.calibrationOffsetDays = calibrationOffsetDays
        self.highAccuracyMode = highAccuracyMode
        self.overdueWidenDays = overdueWidenDays
        self.learnedLutealDays = learnedLutealDays
        self.bbtReminderEnabled = bbtReminderEnabled
        self.bbtReminderHour = bbtReminderHour
        self.fertileWindowAlertEnabled = fertileWindowAlertEnabled
        self.periodReminderEnabled = periodReminderEnabled
        self.cycleGoal = cycleGoal
        self.lifestyleGoal = lifestyleGoal
        self.periodTrainingStyle = periodTrainingStyle
        self.discretionMode = discretionMode
        self.cycleLockEnabled = cycleLockEnabled
        self.discretionChosen = discretionChosen
        self.supportIntroSeen = supportIntroSeen
        self.needExtraCareDayKey = needExtraCareDayKey
        self.condition = condition
        self.lifeStage = lifeStage
        self.confirmedPeriodEndDayKey = confirmedPeriodEndDayKey
        self.partnerShareTier = partnerShareTier
        self.supportCardLine = supportCardLine
        self.personalViewMode = personalViewMode
        self.hiddenSections = hiddenSections
        self.personalFocus = personalFocus
        self.personalGreetingName = personalGreetingName
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try c.decode(Bool.self, forKey: .enabled)
        shareWithAria = try c.decodeIfPresent(Bool.self, forKey: .shareWithAria) ?? false
        averageCycleOverride = try c.decodeIfPresent(Int.self, forKey: .averageCycleOverride)
        averagePeriodOverride = try c.decodeIfPresent(Int.self, forKey: .averagePeriodOverride)
        typicalLutealDays = try c.decodeIfPresent(Int.self, forKey: .typicalLutealDays) ?? 14
        usesHormonalContraception = try c.decodeIfPresent(Bool.self, forKey: .usesHormonalContraception) ?? false
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        privacyAcknowledged = try c.decodeIfPresent(Bool.self, forKey: .privacyAcknowledged) ?? false
        calibrationOffsetDays = try c.decodeIfPresent(Double.self, forKey: .calibrationOffsetDays) ?? 0
        highAccuracyMode = try c.decodeIfPresent(Bool.self, forKey: .highAccuracyMode) ?? false
        overdueWidenDays = try c.decodeIfPresent(Int.self, forKey: .overdueWidenDays) ?? 0
        learnedLutealDays = try c.decodeIfPresent(Double.self, forKey: .learnedLutealDays)
        bbtReminderEnabled = try c.decodeIfPresent(Bool.self, forKey: .bbtReminderEnabled) ?? false
        bbtReminderHour = try c.decodeIfPresent(Int.self, forKey: .bbtReminderHour) ?? 7
        fertileWindowAlertEnabled = try c.decodeIfPresent(Bool.self, forKey: .fertileWindowAlertEnabled) ?? false
        periodReminderEnabled = try c.decodeIfPresent(Bool.self, forKey: .periodReminderEnabled) ?? false
        cycleGoal = try c.decodeIfPresent(CycleGoal.self, forKey: .cycleGoal) ?? .general
        lifestyleGoal = try c.decodeIfPresent(CycleLifestyleGoal.self, forKey: .lifestyleGoal) ?? .none
        periodTrainingStyle = try c.decodeIfPresent(CyclePeriodTrainingStyle.self, forKey: .periodTrainingStyle) ?? .easy
        discretionMode = try c.decodeIfPresent(CycleDiscretionMode.self, forKey: .discretionMode) ?? .kind
        cycleLockEnabled = try c.decodeIfPresent(Bool.self, forKey: .cycleLockEnabled) ?? false
        discretionChosen = try c.decodeIfPresent(Bool.self, forKey: .discretionChosen) ?? false
        supportIntroSeen = try c.decodeIfPresent(Bool.self, forKey: .supportIntroSeen) ?? false
        needExtraCareDayKey = try c.decodeIfPresent(String.self, forKey: .needExtraCareDayKey)
        condition = try c.decodeIfPresent(CycleCondition.self, forKey: .condition) ?? .none
        lifeStage = try c.decodeIfPresent(CycleLifeStage.self, forKey: .lifeStage) ?? .cycling
        confirmedPeriodEndDayKey = try c.decodeIfPresent(String.self, forKey: .confirmedPeriodEndDayKey)
        partnerShareTier = try c.decodeIfPresent(PartnerShareTier.self, forKey: .partnerShareTier) ?? .supportCoach
        supportCardLine = try c.decodeIfPresent(String.self, forKey: .supportCardLine)
        personalViewMode = try c.decodeIfPresent(CyclePersonalViewMode.self, forKey: .personalViewMode) ?? .aiPowered
        hiddenSections = try c.decodeIfPresent(Set<CyclePersonalSection>.self, forKey: .hiddenSections) ?? []
        personalFocus = try c.decodeIfPresent(CyclePersonalFocus.self, forKey: .personalFocus) ?? .balanced
        personalGreetingName = try c.decodeIfPresent(String.self, forKey: .personalGreetingName)
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(enabled, forKey: .enabled)
        try c.encode(shareWithAria, forKey: .shareWithAria)
        try c.encodeIfPresent(averageCycleOverride, forKey: .averageCycleOverride)
        try c.encodeIfPresent(averagePeriodOverride, forKey: .averagePeriodOverride)
        try c.encode(typicalLutealDays, forKey: .typicalLutealDays)
        try c.encode(usesHormonalContraception, forKey: .usesHormonalContraception)
        try c.encode(notes, forKey: .notes)
        try c.encode(privacyAcknowledged, forKey: .privacyAcknowledged)
        try c.encode(calibrationOffsetDays, forKey: .calibrationOffsetDays)
        try c.encode(highAccuracyMode, forKey: .highAccuracyMode)
        try c.encode(overdueWidenDays, forKey: .overdueWidenDays)
        try c.encodeIfPresent(learnedLutealDays, forKey: .learnedLutealDays)
        try c.encode(bbtReminderEnabled, forKey: .bbtReminderEnabled)
        try c.encode(bbtReminderHour, forKey: .bbtReminderHour)
        try c.encode(fertileWindowAlertEnabled, forKey: .fertileWindowAlertEnabled)
        try c.encode(periodReminderEnabled, forKey: .periodReminderEnabled)
        try c.encode(cycleGoal, forKey: .cycleGoal)
        try c.encode(lifestyleGoal, forKey: .lifestyleGoal)
        try c.encode(periodTrainingStyle, forKey: .periodTrainingStyle)
        try c.encode(discretionMode, forKey: .discretionMode)
        try c.encode(cycleLockEnabled, forKey: .cycleLockEnabled)
        try c.encode(discretionChosen, forKey: .discretionChosen)
        try c.encode(supportIntroSeen, forKey: .supportIntroSeen)
        try c.encodeIfPresent(needExtraCareDayKey, forKey: .needExtraCareDayKey)
        try c.encode(condition, forKey: .condition)
        try c.encode(lifeStage, forKey: .lifeStage)
        try c.encodeIfPresent(confirmedPeriodEndDayKey, forKey: .confirmedPeriodEndDayKey)
        try c.encode(partnerShareTier, forKey: .partnerShareTier)
        try c.encodeIfPresent(supportCardLine, forKey: .supportCardLine)
        try c.encode(personalViewMode, forKey: .personalViewMode)
        try c.encode(hiddenSections, forKey: .hiddenSections)
        try c.encode(personalFocus, forKey: .personalFocus)
        try c.encodeIfPresent(personalGreetingName, forKey: .personalGreetingName)
    }

    /// True when the owner has not hidden `section`.
    func isSectionVisible(_ section: CyclePersonalSection) -> Bool {
        !hiddenSections.contains(section)
    }

    /// Ordered sections currently enabled for the personal Cycle Health view.
    var visibleSections: [CyclePersonalSection] {
        CyclePersonalSection.allCases.filter { !hiddenSections.contains($0) }
    }

    /// Effective luteal for calendar fallback.
    var effectiveLutealDays: Int {
        if let learned = learnedLutealDays {
            return max(10, min(16, learned.forgeRoundedInt))
        }
        return max(10, min(16, typicalLutealDays))
    }

    /// Extra-care ping is live for today and yesterday — then it expires.
    func extraCareIsActive(asOf dayKey: String = CycleDayKey.key()) -> Bool {
        guard let start = needExtraCareDayKey,
              let days = CycleDayKey.daysBetween(start, dayKey) else { return false }
        return (0...1).contains(days)
    }
}
