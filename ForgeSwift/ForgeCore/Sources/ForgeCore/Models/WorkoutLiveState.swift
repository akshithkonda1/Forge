import Foundation

// MARK: - WorkoutLiveState
//
// One Codable snapshot of an in-flight workout, shared by:
//  - WatchSnapshotStore → ActiveWorkoutComplication (watch face)
//  - PhoneLinkService → WCSession payload (watch → iPhone)
//  - ForgeWorkoutActivityAttributes.ContentState (iPhone Live Activity)
// Keeping one struct means the wrist, the lock screen, and the Dynamic
// Island can never disagree about the session.

public struct WorkoutLiveState: Codable, Sendable, Equatable, Hashable {

    public enum Phase: String, Codable, Sendable {
        case countdown
        case active
        case resting
        case paused
        case ended
    }

    public var workoutType: ForgeWorkoutType
    public var phase: Phase
    public var startedAt: Date
    public var elapsedSeconds: TimeInterval
    public var heartRate: Double?
    public var zoneNumber: Int?
    public var activeCalories: Double?

    // Structured-plan cursor (nil for open workouts)
    public var currentExerciseName: String?
    public var currentExerciseIndex: Int?
    public var totalExercises: Int?
    public var currentSetIndex: Int?
    public var totalSetsInExercise: Int?
    public var restSecondsRemaining: Int?

    public init(
        workoutType: ForgeWorkoutType,
        phase: Phase,
        startedAt: Date,
        elapsedSeconds: TimeInterval = 0,
        heartRate: Double? = nil,
        zoneNumber: Int? = nil,
        activeCalories: Double? = nil,
        currentExerciseName: String? = nil,
        currentExerciseIndex: Int? = nil,
        totalExercises: Int? = nil,
        currentSetIndex: Int? = nil,
        totalSetsInExercise: Int? = nil,
        restSecondsRemaining: Int? = nil
    ) {
        self.workoutType = workoutType
        self.phase = phase
        self.startedAt = startedAt
        self.elapsedSeconds = elapsedSeconds
        self.heartRate = heartRate
        self.zoneNumber = zoneNumber
        self.activeCalories = activeCalories
        self.currentExerciseName = currentExerciseName
        self.currentExerciseIndex = currentExerciseIndex
        self.totalExercises = totalExercises
        self.currentSetIndex = currentSetIndex
        self.totalSetsInExercise = totalSetsInExercise
        self.restSecondsRemaining = restSecondsRemaining
    }

    public var elapsedLabel: String {
        let total = elapsedSeconds.forgeRoundedInt
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

/// WatchConnectivity payload keys shared by the watch's PhoneLinkService
/// and the iPhone's WorkoutActivityCoordinator — one definition, no drift.
public enum WorkoutLinkKeys {
    public static let state = "forge.workout.liveState"
    public static let ended = "forge.workout.ended"
    public static let vitals = WatchVitalsLinkKeys.snapshot
    public static let mindfulnessCompleted = "forge.mindfulness.completed"
    public static let mindfulnessPractice = "forge.mindfulness.practice"
    public static let mindfulnessMinutes = "forge.mindfulness.minutes"
    public static let sleepSample = WatchSleepLinkKeys.snapshot
    public static let ping = "forge.link.ping"
    public static let pong = "forge.link.pong"
    public static let pingSeq = "forge.link.seq"
    public static let cardiacEmergency = "forge.cardiac.emergency"
    public static let cardiacCountdownCancel = "forge.cardiac.countdown.cancel"
    public static let cardiacCountdownExpired = "forge.cardiac.countdown.expired"

    /// Application context is sticky. A new emergency must drop an earlier
    /// cancel/expiry, and a cancel must drop the emergency it closed.
    public static func mergingCardiacContext(
        _ payload: [String: Any],
        into existing: [String: Any]
    ) -> [String: Any] {
        var merged = existing
        for (key, value) in payload { merged[key] = value }
        if payload[cardiacEmergency] != nil {
            merged.removeValue(forKey: cardiacCountdownCancel)
            merged.removeValue(forKey: cardiacCountdownExpired)
        }
        if payload[cardiacCountdownCancel] != nil || payload[cardiacCountdownExpired] != nil {
            merged.removeValue(forKey: cardiacEmergency)
        }
        return merged
    }
}

/// Durable workout identity for cardiac emergency ids. View recreation
/// before the first logged set must reuse the same session clock.
public enum WorkoutCardiacSession {
    public static let storageKey = "forge.workout.cardiacSessionID"
    public static let initializedKey = "forge.workout.cardiacSessionInitialized"

    public static func begin(startedAt: Date, defaults: UserDefaults = .standard) -> String {
        let id = String(Int(startedAt.timeIntervalSince1970))
        defaults.set(id, forKey: storageKey)
        defaults.set(false, forKey: initializedKey)
        return id
    }

    public static func hasInitialized(defaults: UserDefaults = .standard) -> Bool {
        defaults.bool(forKey: initializedKey)
    }

    public static func markInitialized(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: initializedKey)
    }

    public static func current(defaults: UserDefaults = .standard) -> String? {
        defaults.string(forKey: storageKey)
    }

    public static func startedAt(defaults: UserDefaults = .standard) -> Date? {
        guard let raw = current(defaults: defaults), let seconds = TimeInterval(raw) else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    public static func clear(defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
        defaults.removeObject(forKey: initializedKey)
    }
}
