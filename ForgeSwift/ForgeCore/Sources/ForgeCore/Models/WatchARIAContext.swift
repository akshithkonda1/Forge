import Foundation

// MARK: - WatchARIAContext
//
// A deliberately lightweight subset of the iOS `ARIAContextPayload`,
// sized for the wrist: everything the on-device suggestion engine and
// the (future) `/watch/aria/suggest` backend endpoint need, nothing more.
// Field names align with the iOS payload's domains so the backend can
// share scoring/triage logic with SimRunner.

public struct WatchARIAContext: Codable, Sendable, Equatable {
    public var timestamp: Date

    // Readiness snapshot (locally calculated or synced)
    public var readinessOverall: Int?
    public var readinessConfidence: Double?
    public var tomorrowPredictedScore: Int?
    public var tomorrowPosture: String?

    // Recent HRV trend over the last 1-4h: negative = dipping.
    public var hrvRecentMs: Double?
    public var hrvTrendMs: Double?

    // Last night
    public var sleepMinutes: Double?
    public var deepSleepMinutes: Double?
    public var remSleepMinutes: Double?
    public var sleepQualityScore: Int?

    // Lifestyle context
    public var lifestyleMode: LifestyleMode?
    public var minutesInCurrentMode: Double?
    public var lifestyleProfile: LifestyleProfile?

    // Training load
    public var hoursSinceLastWorkout: Double?
    public var lastWorkoutType: String?

    // Mindfulness history (today)
    public var mindfulMinutesToday: Double?
    public var sessionsCompletedToday: Int?

    /// Most recent skip today (if any). Feeds suggestion personalization;
    /// never guilt — skipping is data.
    public var recentSkipReason: SkipReason?

    // One-tap sleep factors the user logged for last night / today.
    public var sleepFactors: [SleepFactor]?
    /// Tonight's predicted wind-down start, when the predictor has enough nights.
    public var tonightWindDown: Date?
    /// Same decisive next action as phone Tonight (glance-sized Action · because…).
    public var tonightNextAction: String?

    /// Oral / logged body temperature in °F when HealthKit has a recent sample.
    public var bodyTemperatureF: Double?
    /// Apple Watch sleeping wrist temperature: deviation from baseline in °C.
    public var wristTemperatureDeviationC: Double?

    public init(timestamp: Date = Date()) {
        self.timestamp = timestamp
    }

    public var temperatureLooksHigh: Bool {
        if let body = bodyTemperatureF, body >= AriaHealthRiskMonitor.slightlyHighBodyTempF {
            return true
        }
        if let delta = wristTemperatureDeviationC, delta >= AriaHealthRiskMonitor.wristRiseWatchC {
            return true
        }
        return false
    }

    // MARK: Convenience signals used by the suggestion engine

    public var hourOfDay: Int {
        Calendar.current.component(.hour, from: timestamp)
    }

    public var isMorning: Bool { (5..<11).contains(hourOfDay) }
    public var isEvening: Bool { hourOfDay >= 20 || hourOfDay < 4 }

    public var hrvIsDipping: Bool {
        guard let trend = hrvTrendMs else { return false }
        return trend <= -5
    }

    public var inLongDeskBlock: Bool {
        guard let mode = lifestyleMode, let minutes = minutesInCurrentMode else { return false }
        return (mode == .deskCoding || mode == .deepFocus) && minutes >= 90
    }

    public var justFinishedWorkout: Bool {
        guard let hours = hoursSinceLastWorkout else { return false }
        return hours <= 0.75
    }
}
