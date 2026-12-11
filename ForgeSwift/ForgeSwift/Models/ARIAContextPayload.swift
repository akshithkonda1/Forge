import Foundation

/// Full v1.1 ARIA context — mirrors `shared/api-contracts.ts` / `aria_engine.py`.
struct ARIAContextPayload: Codable, Equatable {
    var timestamp: String
    var sleep: SleepDomain
    var readiness: ReadinessDomain
    var training: TrainingDomain
    var activity: ActivityDomain
    var chronotype: ChronotypeDomain
    var body: BodyDomain
    var nutrition: NutritionDomain
    var profile: ProfileDomain
    var progress: ProgressDomain
    var lifestyle: LifestyleDomain
    var aging: AgingDomain? = nil
    /// Structured Health records (Non PHI). Names only. Notes never included.
    var clinicalData: ClinicalDataDomain? = nil
    /// Federal pharmacy context: Health/saved meds plus names mentioned this
    /// turn, each resolved to brand, generic, archetype, and disease.
    var medicationLayer: MedicationContextLayer? = nil
    /// Token-efficient conversational memory: a handful of verbatim recent
    /// turns plus compressed anchors for everything older. Optional so older
    /// backends that don't know the field simply ignore it.
    var conversation: ConversationDomain? = nil

    struct SleepDomain: Codable, Equatable {
        var durationMinutes: Double? = nil
        var efficiency: Double? = nil
        var remMinutes: Double? = nil
        var deepMinutes: Double? = nil
        var hrv: Double? = nil
        var restingHR: Double? = nil
        var nightsAvailable: Int? = nil
        /// Decisive tonight coach — same Action · because… as Day/Tonight/Wake.
        var tonightPrimary: String? = nil
        var tonightAction: String? = nil
        var tonightBecause: String? = nil
        var tonightReceipt: String? = nil
        var softerWake: Bool? = nil
    }

    struct ReadinessDomain: Codable, Equatable {
        var hrv7DayTrend: Double? = nil
        var hrv30DayBaseline: Double? = nil
        var recoveryScore: Double? = nil
        var hrvDaysAvailable: Int? = nil
        var tomorrowPredictedScore: Double? = nil
        var tomorrowPosture: String? = nil
        var tomorrowConfidence: String? = nil
        var tomorrowRecommendation: String? = nil
    }

    struct TrainingDomain: Codable, Equatable {
        var lastWorkoutType: String? = nil
        var lastWorkoutName: String? = nil
        var lastWorkoutDurationMinutes: Double? = nil
        var hoursSinceLastWorkout: Double? = nil
        var weeklyLoadScore: Double? = nil
        var schedulePlanningMode: String? = nil
        var weeklySplit: [WeeklySplitSlot]? = nil
        var sun0Weekday: Int? = nil
    }

    struct ActivityDomain: Codable, Equatable {
        var steps3DayAvg: Double? = nil
        var activeCalories3DayAvg: Double? = nil
    }

    struct ChronotypeDomain: Codable, Equatable {
        var typicalSleepOnset: String? = nil
        var typicalWakeTime: String? = nil
        var consistencyScore: Double? = nil
    }

    struct BodyDomain: Codable, Equatable {
        var weightKg: Double? = nil
        var weightTrendKg: Double? = nil
        var bodyFatPct: Double? = nil
        var vo2Max: Double? = nil
    }

    struct NutritionDomain: Codable, Equatable {
        var caloriesIn3DayAvg: Double? = nil
        var proteinG3DayAvg: Double? = nil
        var hydrationMl3DayAvg: Double? = nil
        var calorieTarget: Double? = nil
    }

    struct ProfileDomain: Codable, Equatable {
        var primaryGoal: String? = nil
        var experienceLevel: String? = nil
        var coachingStyle: String? = nil
        var constraints: [String] = []
        /// Person's own-words training style. Mindset and method only.
        var adaptiveTrainingModel: String? = nil
    }

    struct ProgressDomain: Codable, Equatable {
        var workoutsCompleted30d: Int? = nil
        var newPersonalRecords: Int? = nil
        var trainingLoadTrend: String? = nil
        var recoveryConsistencyDelta: Double? = nil
    }

    struct AgingDomain: Codable, Equatable {
        var chronologicalAgeYears: Double? = nil
        var biologicalAgeYears: Double? = nil
        var fitnessAgeYears: Double? = nil
        var vascularAgeYears: Double? = nil
        var autonomicAgeYears: Double? = nil
        var deltaYears: Double? = nil
        var confidence: Double? = nil
        var sources: [String] = []
        var state: String? = nil
    }

    struct LifestyleDomain: Codable, Equatable {
        var tags: [String] = []
        var recentPatterns: [String] = []
        var goals: [String] = []
        /// Biology-grounded coaching text for the user's current cycle phase.
        /// Local ARIA may read this. Remote Claude/Grok must not — stripped
        /// by `AriaOnDeviceHealthPolicy` before `/ai/chat`.
        var cyclePhaseDirective: String? = nil
    }

    /// Allergies, meds, conditions, immunizations, labs, procedures.
    /// Display names only — never notes, coverage, or FHIR.
    struct ClinicalDataDomain: Codable, Equatable {
        var allergies: [String]
        var medications: [String]
        var conditions: [String]
        var immunizations: [String]
        var labResults: [String]
        var procedures: [String]
        var vitalSigns: [String] = []

        var isEmpty: Bool {
            allergies.isEmpty && medications.isEmpty && conditions.isEmpty
                && immunizations.isEmpty && labResults.isEmpty && procedures.isEmpty
                && vitalSigns.isEmpty
        }
    }

    struct ConversationDomain: Codable, Equatable {
        /// Verbatim recent turns, oldest first.
        var recentTurns: [Turn]
        /// Compressed anchors for turns older than the recent window.
        var summary: String?
        /// Turns exchanged in total, including the compressed ones.
        var totalTurns: Int

        struct Turn: Codable, Equatable {
            var role: String
            var content: String
        }
    }
}

/// Health sample for POST /ai/observe.
struct HealthSamplePayload: Codable, Equatable {
    var metric: String?
    var value: Double
    var unit: String?
    var timestamp: String?
    var source: String?
}

struct ObserveRequestPayload: Codable {
    let userId: String
    var samples: [HealthSamplePayload]?
    var includeStored: Bool?
    var ageYears: Int?
    var permissions: [String: Bool]?
    var message: String?
    var voiceMode: Bool?

    enum CodingKeys: String, CodingKey {
        case userId = "user_id"
        case samples
        case includeStored = "include_stored"
        case ageYears = "age_years"
        case permissions
        case message
        case voiceMode = "voice_mode"
    }
}

struct ObserveResponsePayload: Codable, Equatable {
    var ariaContext: ARIAContextPayload?
    var restrictedDomains: [String]?
    var missingFields: [String]?
    var dailyStory: DailyStoryPayload? = nil

    enum CodingKeys: String, CodingKey {
        case ariaContext = "aria_context"
        case restrictedDomains = "restricted_domains"
        case missingFields = "missing_fields"
        case dailyStory = "daily_story"
    }
}

/// ARIA's rolling story: a short narrative plus a handful of actionable
/// insights, fused server-side from whatever domains `/ai/observe` already
/// has (readiness/aging/activity/sleep today; a connected vendor source
/// slots in later without any client-side change — see `daily_story.py`).
/// Rotates every 18-24h, not on a calendar-day reset: unchanged between
/// calls until the backend decides a new one is due, so it is safe to just
/// display whatever is present.
struct DailyStoryPayload: Codable, Equatable {
    var generatedAt: String
    var narrative: String
    var insights: [DailyStoryInsight]
    var sources: [String]

    enum CodingKeys: String, CodingKey {
        case generatedAt = "generated_at"
        case narrative
        case insights
        case sources
    }
}

struct DailyStoryInsight: Codable, Equatable {
    var text: String
    var domain: String
    var evidence: String?
}