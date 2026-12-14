import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

// MARK: - WatchSnapshotStore
//
// The single source of truth complications render from. The watch app
// writes a compact snapshot to the shared App Group whenever meaningful
// data changes and asks WidgetKit to reload — this is what makes the
// "< 2 seconds from data change to complication update" target real:
// providers never run queries, they just read this struct.

public struct WatchSnapshot: Codable, Sendable, Equatable {
    public var readinessOverall: Int?
    public var readinessBand: ReadinessBand?
    public var readinessConfidence: Double?
    /// Tomorrow-morning forecast. Optional so older snapshots still decode.
    public var tomorrowPredictedScore: Int?
    public var tomorrowPosture: String?

    public var sleepQualityScore: Int?
    public var sleepMinutes: Double?
    /// Tonight's need (hours). Optional so older snapshots still decode.
    public var sleepNeedHours: Double?
    /// 14-night short stretch (hours). Optional so older snapshots still decode.
    public var shortStretchHours: Double?
    /// Energy window title (e.g. Morning peak). Optional so older snapshots decode.
    public var sleepWindowTitle: String?
    /// Phone quiet-week flag. Optional so older snapshots still decode.
    public var sleepQuietWeek: Bool?
    /// Phone already scheduled tonight's wind-down. Watch is the fallback.
    public var phoneWindDownScheduled: Bool?
    /// When the phone last claimed it scheduled wind-down. Optional so older
    /// snapshots still decode; missing/stale means Watch fail-opens.
    public var phoneWindDownScheduledAt: Date?

    public var recommendedPractice: PracticeType?
    public var recommendedDuration: TimeInterval?
    public var recommendationReason: String?

    /// On-device ARIA day brief (one line) for Home + complications.
    public var dayBrief: String?

    public var mindfulMinutesToday: Double?
    /// Present only while a workout session is running (drives the
    /// ActiveWorkoutComplication). Optional so old snapshots still decode.
    public var activeWorkout: WorkoutLiveState?
    /// Tonight's suggested wind-down start (SleepQualityComplication line).
    public var tonightWindDown: Date?
    // Hydration — millilitres logged today and the target HydrationEngine
    // computed for it, so the complication can render a ring without
    // recomputing a target it has no body mass to compute from.
    public var hydrationMilliliters: Double?
    public var hydrationTargetMilliliters: Double?
    // Cycle phase fields — synced from MenstrualHealthStore.recompute()
    public var cyclePhase: String?
    public var cycleDayInCycle: Int?
    public var cycleNextPeriodDaysAway: Int?
    /// stealth | kind | clinical. Widgets must honor this or they leak.
    public var cycleDiscretion: String?
    /// Lock-safe line when discretion is `.kind`. Never a phase name.
    public var cycleLockSafeLine: String?
    /// cycling | pregnant | postpartum | menopause. Optional so older snapshots decode.
    public var cycleLifeStage: String?
    /// none | thin | thick | wrist_temperature | skin_temperature | heart.
    public var cyclePhysiologySignal: String?
    /// Merged picture is thick enough for a load increase. Optional for old snapshots.
    public var cycleStreamThick: Bool?
    /// A bleed the watch marked. The phone vaults it, then clears these.
    public var pendingBleedFlow: String?
    public var pendingBleedSymptom: String?
    public var pendingBleedDayKey: String?
    public var bodyTemperatureF: Double?
    public var wristTemperatureDeviationC: Double?
    public var updatedAt: Date

    public init(updatedAt: Date = Date()) {
        self.updatedAt = updatedAt
    }

    /// Widget reloads key off content, not `updatedAt`.
    public func hasSameWidgetContent(as other: WatchSnapshot) -> Bool {
        readinessOverall == other.readinessOverall
            && readinessBand == other.readinessBand
            && readinessConfidence == other.readinessConfidence
            && tomorrowPredictedScore == other.tomorrowPredictedScore
            && tomorrowPosture == other.tomorrowPosture
            && sleepQualityScore == other.sleepQualityScore
            && sleepMinutes == other.sleepMinutes
            && sleepNeedHours == other.sleepNeedHours
            && shortStretchHours == other.shortStretchHours
            && sleepWindowTitle == other.sleepWindowTitle
            && sleepQuietWeek == other.sleepQuietWeek
            && phoneWindDownScheduled == other.phoneWindDownScheduled
            && phoneWindDownScheduledAt == other.phoneWindDownScheduledAt
            && recommendedPractice == other.recommendedPractice
            && recommendedDuration == other.recommendedDuration
            && recommendationReason == other.recommendationReason
            && dayBrief == other.dayBrief
            && mindfulMinutesToday == other.mindfulMinutesToday
            && activeWorkout == other.activeWorkout
            && tonightWindDown == other.tonightWindDown
            && hydrationMilliliters == other.hydrationMilliliters
            && hydrationTargetMilliliters == other.hydrationTargetMilliliters
            && cyclePhase == other.cyclePhase
            && cycleDayInCycle == other.cycleDayInCycle
            && cycleNextPeriodDaysAway == other.cycleNextPeriodDaysAway
            && cycleDiscretion == other.cycleDiscretion
            && cycleLockSafeLine == other.cycleLockSafeLine
            && cycleLifeStage == other.cycleLifeStage
            && cyclePhysiologySignal == other.cyclePhysiologySignal
            && cycleStreamThick == other.cycleStreamThick
            && pendingBleedFlow == other.pendingBleedFlow
            && pendingBleedSymptom == other.pendingBleedSymptom
            && pendingBleedDayKey == other.pendingBleedDayKey
            && bodyTemperatureF == other.bodyTemperatureF
            && wristTemperatureDeviationC == other.wristTemperatureDeviationC
    }
}

public enum CycleDayStamp {
    /// Gregorian day key, same idea as the phone log, so a watch mark lands on the right day.
    public static func key(for date: Date = Date()) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}

public enum WatchSnapshotStore {
    /// Matches the group already used by ForgeWidget on iOS.
    public static let appGroupID = "group.com.forge.ForgeSwift"
    public static let key = "forge.watch.snapshot.v1"
    public static let watchWidgetKinds = [
        "ReadinessComplication",
        "MindfulnessResetComplication",
        "SleepQualityComplication",
        "ActiveWorkoutComplication",
        "SupportComplication",
        "HydrationComplication",
    ]

    public static func load() -> WatchSnapshot? {
        guard
            let defaults = UserDefaults(suiteName: appGroupID),
            let data = defaults.data(forKey: key)
        else { return nil }
        return try? JSONDecoder().decode(WatchSnapshot.self, from: data)
    }

    /// Persists the snapshot (including a fresher `updatedAt`) and nudges
    /// WidgetKit so complications refresh promptly. Equal content still writes
    /// so CycleGlanceCard is not stuck on a stale timestamp; WidgetKit reload
    /// is what we skip. `reloadWidgets` exists so unit tests can skip WidgetKit.
    public static func save(_ snapshot: WatchSnapshot, reloadWidgets: Bool = true) {
        let sameContent = load().map { $0.hasSameWidgetContent(as: snapshot) } ?? false
        guard
            let defaults = UserDefaults(suiteName: appGroupID),
            let data = try? JSONEncoder().encode(snapshot)
        else { return }
        defaults.set(data, forKey: key)
        #if canImport(WidgetKit)
        if reloadWidgets, !sameContent {
            for kind in watchWidgetKinds {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
        }
        #endif
    }

    /// Read-modify-write convenience used by managers that each own a few
    /// fields of the snapshot.
    public static func update(reloadWidgets: Bool = true, _ mutate: (inout WatchSnapshot) -> Void) {
        var snapshot = load() ?? WatchSnapshot()
        mutate(&snapshot)
        snapshot.updatedAt = Date()
        save(snapshot, reloadWidgets: reloadWidgets)
    }

    /// Quiet-week / phone-wind-down flags from the phone. Leaves `updatedAt`
    /// alone so a companion sync does not look like a health refresh.
    public static func applySleepNudgeFlags(
        quietWeek: Bool?,
        phoneWindDownScheduled: Bool?,
        phoneScheduledAt: Date? = nil,
        reloadWidgets: Bool = true
    ) {
        guard quietWeek != nil || phoneWindDownScheduled != nil || phoneScheduledAt != nil else { return }
        var snapshot = load() ?? WatchSnapshot()
        let previousQuiet = snapshot.sleepQuietWeek
        let previousPhone = snapshot.phoneWindDownScheduled
        let previousAt = snapshot.phoneWindDownScheduledAt
        if let quietWeek { snapshot.sleepQuietWeek = quietWeek }
        if let phoneWindDownScheduled {
            snapshot.phoneWindDownScheduled = phoneWindDownScheduled
            snapshot.phoneWindDownScheduledAt = phoneWindDownScheduled ? phoneScheduledAt : nil
        } else if let phoneScheduledAt {
            snapshot.phoneWindDownScheduledAt = phoneScheduledAt
        }
        if snapshot.sleepQuietWeek == previousQuiet,
           snapshot.phoneWindDownScheduled == previousPhone,
           snapshot.phoneWindDownScheduledAt == previousAt {
            return
        }
        save(snapshot, reloadWidgets: reloadWidgets)
    }
}
