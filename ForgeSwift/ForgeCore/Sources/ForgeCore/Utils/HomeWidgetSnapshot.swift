import Foundation
#if canImport(WidgetKit)
import WidgetKit
#endif

// ============================================================
// MARK: - Home / Lock Screen widget snapshot
// ============================================================

/// One payload every iOS Home Screen and Lock Screen widget reads.
///
/// The app writes this into the shared App Group whenever readiness, sleep,
/// hydration or cycle changes. WidgetKit providers never query HealthKit —
/// they decode this struct. That is the same contract Watch complications
/// already use, and it is why a drink logged in Forge can appear on the
/// Home Screen without the widget doing any work.
public struct HomeWidgetSnapshot: Codable, Equatable, Sendable {
    public var readiness: Int
    public var readinessLabel: String
    public var sleepHours: Double
    public var sleepScore: Int?
    public var sleepWindowTitle: String?
    /// Tonight's predicted wind-down start. Live Activity / debt widgets can follow.
    public var tonightWindDown: Date?
    /// Tonight's sleep need (hours). Optional so older App Group payloads still decode.
    public var sleepNeedHours: Double?
    /// 14-night short-stretch hours. Optional so older App Group payloads still decode.
    public var shortStretchHours: Double?
    /// Same decisive next action as in-app Tonight (Action · because…, glance-sized).
    public var tonightNextAction: String?
    public var hydrationMl: Double
    public var hydrationTargetMl: Double
    public var cyclePhase: String?
    public var cycleDay: Int?
    public var qol: Int
    public var topRecommendation: String?
    public var workoutName: String?
    public var updatedAt: Date

    public init(
        readiness: Int = 0,
        readinessLabel: String = "—",
        sleepHours: Double = 0,
        sleepScore: Int? = nil,
        sleepWindowTitle: String? = nil,
        tonightWindDown: Date? = nil,
        sleepNeedHours: Double? = nil,
        shortStretchHours: Double? = nil,
        tonightNextAction: String? = nil,
        hydrationMl: Double = 0,
        hydrationTargetMl: Double = HydrationEngine.targetMilliliters(weightKilograms: nil),
        cyclePhase: String? = nil,
        cycleDay: Int? = nil,
        qol: Int = 0,
        topRecommendation: String? = nil,
        workoutName: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.readiness = readiness
        self.readinessLabel = readinessLabel
        self.sleepHours = sleepHours
        self.sleepScore = sleepScore
        self.sleepWindowTitle = sleepWindowTitle
        self.tonightWindDown = tonightWindDown
        self.sleepNeedHours = sleepNeedHours
        self.shortStretchHours = shortStretchHours
        self.tonightNextAction = tonightNextAction
        self.hydrationMl = hydrationMl
        self.hydrationTargetMl = hydrationTargetMl
        self.cyclePhase = cyclePhase
        self.cycleDay = cycleDay
        self.qol = qol
        self.topRecommendation = topRecommendation
        self.workoutName = workoutName
        self.updatedAt = updatedAt
    }

    public var hydrationFraction: Double {
        guard hydrationTargetMl > 0 else { return 0 }
        return min(1, max(0, hydrationMl / hydrationTargetMl))
    }

    public var hydrationGlasses: Double {
        HydrationEngine.glasses(fromMilliliters: hydrationMl)
    }

    /// 0 is what the app publishes when readiness was not measured.
    public var hasReadiness: Bool { readiness > 0 }

    /// What a widget may show at `now`. A snapshot written on an earlier day
    /// keeps its slow fields (cycle, target, plan) but not that day's
    /// readiness, sleep or water: yesterday's 84 is not "today's readiness".
    public func asOf(_ now: Date, calendar: Calendar = .current) -> HomeWidgetSnapshot {
        guard !calendar.isDate(updatedAt, inSameDayAs: now) else { return self }
        var today = self
        today.readiness = 0
        today.readinessLabel = "—"
        today.sleepHours = 0
        today.sleepScore = nil
        today.hydrationMl = 0
        return today
    }

    /// Widget reloads key off content, not `updatedAt`.
    public func hasSameWidgetContent(as other: HomeWidgetSnapshot) -> Bool {
        readiness == other.readiness
            && readinessLabel == other.readinessLabel
            && sleepHours == other.sleepHours
            && sleepScore == other.sleepScore
            && sleepWindowTitle == other.sleepWindowTitle
            && tonightWindDown == other.tonightWindDown
            && sleepNeedHours == other.sleepNeedHours
            && shortStretchHours == other.shortStretchHours
            && tonightNextAction == other.tonightNextAction
            && hydrationMl == other.hydrationMl
            && hydrationTargetMl == other.hydrationTargetMl
            && cyclePhase == other.cyclePhase
            && cycleDay == other.cycleDay
            && qol == other.qol
            && topRecommendation == other.topRecommendation
            && workoutName == other.workoutName
    }

    public static let preview = HomeWidgetSnapshot(
        readiness: 84,
        readinessLabel: "Good",
        sleepHours: 7.4,
        sleepScore: 88,
        sleepWindowTitle: "Morning peak",
        tonightWindDown: nil,
        sleepNeedHours: 8.0,
        shortStretchHours: 1.2,
        hydrationMl: 1_420,
        hydrationTargetMl: 2_310,
        cyclePhase: "follicular",
        cycleDay: 8,
        qol: 81,
        topRecommendation: "Add 30g protein before dinner",
        workoutName: "Lower Body Strength"
    )
}

// ============================================================
// MARK: - Lifestyle widget snapshot
// ============================================================

/// Snapshot the Lifestyle Home Screen widget reads from the shared App Group.
/// `LifestyleWidgetBridge` (app target) writes it; `LifestyleProvider` (widget
/// extension) decodes it back — same struct on both ends of the App Group, so
/// keep any field change source-compatible.
public struct LifestyleWidgetSnapshot: Codable, Equatable {
    public var qol: Int
    public var topTitle: String?
    public var topCategory: String?
    public var updatedAt: Date

    public init(qol: Int, topTitle: String?, topCategory: String?, updatedAt: Date) {
        self.qol = qol
        self.topTitle = topTitle
        self.topCategory = topCategory
        self.updatedAt = updatedAt
    }

    public func hasSameWidgetContent(as other: LifestyleWidgetSnapshot) -> Bool {
        qol == other.qol && topTitle == other.topTitle && topCategory == other.topCategory
    }

    public static let preview = LifestyleWidgetSnapshot(
        qol: 82,
        topTitle: "Add 30g protein before dinner",
        topCategory: "Nutrition",
        updatedAt: Date()
    )
}

/// Empty/placeholder vs a decoded snapshot. Missing data and decode failures
/// both become `.empty` so the widget never renders a silent "0 QOL" (BH-17).
public enum LifestyleWidgetContent: Equatable {
    case empty
    case snapshot(LifestyleWidgetSnapshot)

    public static func decode(_ data: Data?) -> LifestyleWidgetContent {
        guard let data else { return .empty }
        do {
            return .snapshot(try JSONDecoder().decode(LifestyleWidgetSnapshot.self, from: data))
        } catch {
            return .empty
        }
    }

    public var snapshot: LifestyleWidgetSnapshot? {
        if case let .snapshot(value) = self { return value }
        return nil
    }
}

public enum HomeWidgetSnapshotStore {
    public static let appGroupID = WatchSnapshotStore.appGroupID
    public static let key = "forge.home.widget.snapshot.v1"
    public static let reloadDebounceSeconds: TimeInterval = 3
    /// Home / Lock Screen kinds that read this snapshot. Prefer these over
    /// `reloadAllTimelines` so Lifestyle and Watch faces are not woken.
    public static let homeWidgetKinds = [
        "ReadinessWidget",
        "SleepWidget",
        "HydrationWidget",
        "TodayWidget",
        AriaNestGeometry.StandBy.widgetKind,
    ]

    private static var pendingReload: DispatchWorkItem?

    public static func load() -> HomeWidgetSnapshot? {
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let data = defaults.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(HomeWidgetSnapshot.self, from: data)
    }

    /// What a widget or the in-app board may render.
    ///
    /// `HomeWidgetSnapshot.preview` is the gallery sample (84 readiness,
    /// 7.4 h of sleep). A missing save on a real Home Screen, StandBy face,
    /// or pinned Home card is an empty snapshot — never those sample numbers.
    public static func displaySnapshot(loaded: HomeWidgetSnapshot?, isPreview: Bool) -> HomeWidgetSnapshot {
        if let loaded { return loaded }
        return isPreview ? .preview : HomeWidgetSnapshot()
    }

    public static func save(_ snapshot: HomeWidgetSnapshot, reloadWidgets: Bool = true) {
        // Same content on the same day: skip the write and the reload. A new
        // day still writes, so `updatedAt` says the numbers are today's.
        if let existing = load(), existing.hasSameWidgetContent(as: snapshot),
           Calendar.current.isDate(existing.updatedAt, inSameDayAs: snapshot.updatedAt) {
            return
        }
        guard let defaults = UserDefaults(suiteName: appGroupID),
              let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: key)
        #if canImport(WidgetKit)
        if reloadWidgets {
            scheduleHomeKindReload()
        }
        #endif
    }

    public static func scheduleHomeKindReload() {
        #if canImport(WidgetKit)
        pendingReload?.cancel()
        let work = DispatchWorkItem {
            for kind in homeWidgetKinds {
                WidgetCenter.shared.reloadTimelines(ofKind: kind)
            }
        }
        pendingReload = work
        DispatchQueue.main.asyncAfter(deadline: .now() + reloadDebounceSeconds, execute: work)
        #endif
    }

    public static func update(reloadWidgets: Bool = true, _ mutate: (inout HomeWidgetSnapshot) -> Void) {
        let now = Date()
        // Carrying yesterday's water forward would add today's glass to it.
        var snapshot = (load() ?? HomeWidgetSnapshot()).asOf(now)
        mutate(&snapshot)
        snapshot.updatedAt = now
        save(snapshot, reloadWidgets: reloadWidgets)
    }
}

// ============================================================
// MARK: - Pending water (widget → app → HealthKit)
// ============================================================

/// Glasses logged from a widget cannot write HealthKit themselves. They
/// enqueue milliliters here; the app drains the queue on the next launch
/// or refresh and writes the sample for real.
public enum PendingWaterLog {
    public static let key = "forge.pending.water.ml"

    public static func enqueue(_ milliliters: Double) {
        guard milliliters > 0,
              let defaults = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID) else { return }
        defaults.set(defaults.double(forKey: key) + milliliters, forKey: key)
    }

    @discardableResult
    public static func drain() -> Double {
        guard let defaults = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID) else { return 0 }
        let value = defaults.double(forKey: key)
        defaults.set(0, forKey: key)
        return value
    }
}

// ============================================================
// MARK: - In-app Home widget board
// ============================================================

/// Widgets the user can pin on Forge Home. Readiness is the hero card
/// and is not in this list — pinning it twice would be a second ring
/// of the same number.
public enum HomePinnedWidgetKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case hydration
    case sleep
    case cycle
    case workout
    case lifestyle

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hydration: return "Hydration"
        case .sleep:     return "Sleep"
        case .cycle:     return "Cycle"
        case .workout:   return "Workout"
        case .lifestyle: return "Lifestyle"
        }
    }

    public var subtitle: String {
        switch self {
        case .hydration: return "Today's water against your need"
        case .sleep:     return "Last night and the window you are in"
        case .cycle:     return "Phase and day"
        case .workout:   return "Today's session"
        case .lifestyle: return "Quality of life and ARIA's top note"
        }
    }

    /// Two lines for a pinned Home card. `nil` is "nothing saved yet",
    /// not the gallery preview.
    public func boardLines(from snapshot: HomeWidgetSnapshot?) -> HomePinnedWidgetLines {
        guard let snapshot else { return unmeasuredLines }
        switch self {
        case .hydration:
            return HomePinnedWidgetLines(
                primary: Self.formatMilliliters(snapshot.hydrationMl),
                secondary: "\((snapshot.hydrationFraction * 100).forgeRoundedInt)% of need"
            )
        case .sleep:
            if HomeWidgetSleepDisplay.hasHoursToShow(snapshot.sleepHours) {
                return HomePinnedWidgetLines(
                    primary: String(format: "%.1f h", snapshot.sleepHours),
                    secondary: snapshot.sleepWindowTitle ?? "Last night"
                )
            }
            if let score = snapshot.sleepScore {
                return HomePinnedWidgetLines(primary: "Score \(score)", secondary: "Last night")
            }
            return HomePinnedWidgetLines(
                primary: HomeWidgetSleepDisplay.emptyCopy,
                secondary: "Last night shows up here"
            )
        case .cycle:
            return HomePinnedWidgetLines(
                primary: snapshot.cyclePhase?.capitalized ?? "—",
                secondary: snapshot.cycleDay.map { "Day \($0)" } ?? "Nothing shared yet"
            )
        case .workout:
            let name = snapshot.workoutName
            return HomePinnedWidgetLines(
                primary: name ?? "No session yet",
                secondary: name == nil ? "Ask ARIA to build one" : "Ready when you are"
            )
        case .lifestyle:
            let note = snapshot.topRecommendation ?? "Quality of life"
            if snapshot.qol > 0 {
                return HomePinnedWidgetLines(primary: "\(snapshot.qol)", secondary: note)
            }
            return HomePinnedWidgetLines(primary: "—", secondary: note)
        }
    }

    private var unmeasuredLines: HomePinnedWidgetLines {
        switch self {
        case .hydration:
            return HomePinnedWidgetLines(primary: "—", secondary: "No water logged yet")
        case .sleep:
            return HomePinnedWidgetLines(
                primary: HomeWidgetSleepDisplay.emptyCopy,
                secondary: "Last night shows up here"
            )
        case .cycle:
            return HomePinnedWidgetLines(primary: "—", secondary: "Nothing shared yet")
        case .workout:
            return HomePinnedWidgetLines(primary: "No session yet", secondary: "Ask ARIA to build one")
        case .lifestyle:
            return HomePinnedWidgetLines(primary: "—", secondary: "Quality of life")
        }
    }

    private static func formatMilliliters(_ ml: Double) -> String {
        ml >= 1_000 ? String(format: "%.2f L", ml / 1_000) : "\(ml.forgeRoundedInt) ml"
    }

    public var systemImage: String {
        switch self {
        case .hydration: return "drop.fill"
        case .sleep:     return "moon.stars.fill"
        case .cycle:     return "heart.circle.fill"
        case .workout:   return "dumbbell.fill"
        case .lifestyle: return "leaf.fill"
        }
    }

    public static let defaultPins: [HomePinnedWidgetKind] = [.hydration, .sleep, .workout]
}

/// Primary and secondary lines on one pinned Home widget card.
public struct HomePinnedWidgetLines: Equatable, Sendable {
    public var primary: String
    public var secondary: String

    public init(primary: String, secondary: String) {
        self.primary = primary
        self.secondary = secondary
    }
}

public enum HomeWidgetBoardStore {
    public static let key = "forge.home.pinned.widgets.v1"

    public static func load() -> [HomePinnedWidgetKind] {
        guard let defaults = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID),
              let data = defaults.data(forKey: key),
              let pins = try? JSONDecoder().decode([HomePinnedWidgetKind].self, from: data),
              !pins.isEmpty else {
            return HomePinnedWidgetKind.defaultPins
        }
        // Dedup while preserving order — a botched write should not
        // put two hydration cards on Home.
        var seen = Set<HomePinnedWidgetKind>()
        return pins.filter { seen.insert($0).inserted }
    }

    public static func save(_ pins: [HomePinnedWidgetKind]) {
        guard let defaults = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID),
              let data = try? JSONEncoder().encode(pins) else { return }
        defaults.set(data, forKey: key)
    }

    public static func add(_ kind: HomePinnedWidgetKind) {
        var pins = load()
        guard !pins.contains(kind) else { return }
        pins.append(kind)
        save(pins)
    }

    public static func remove(_ kind: HomePinnedWidgetKind) {
        save(load().filter { $0 != kind })
    }

    public static func availableToAdd(from pins: [HomePinnedWidgetKind] = load()) -> [HomePinnedWidgetKind] {
        HomePinnedWidgetKind.allCases.filter { !pins.contains($0) }
    }
}

// ============================================================
// MARK: - StandBy face customization
// ============================================================

/// Rows the user can toggle/reorder on the StandBy nest face. Readiness is
/// always shown (it's the hero number — same reasoning `HomePinnedWidgetKind`
/// uses to leave Readiness out of the Home board list above); only the
/// supporting rows are configurable.
public enum StandByMetricKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case sleep
    case hydration

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sleep:     return "Sleep"
        case .hydration: return "Hydration goal"
        }
    }

    public var systemImage: String {
        switch self {
        case .sleep:     return "moon.stars.fill"
        case .hydration: return "drop.fill"
        }
    }

    public static let defaultSelection: [StandByMetricKind] = [.sleep, .hydration]
}

public enum StandByMetricsStore {
    public static let key = "forge.standby.metrics.v1"

    public static func load() -> [StandByMetricKind] {
        // No `!saved.isEmpty` fallback here on purpose: unlike the Home board
        // below, "nothing but Readiness and the clock" is a real, intentional
        // choice a user can save, not a corrupt state to paper over. Only a
        // genuinely missing/undecodable save falls back to the default.
        guard let defaults = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID),
              let data = defaults.data(forKey: key),
              let saved = try? JSONDecoder().decode([StandByMetricKind].self, from: data) else {
            return StandByMetricKind.defaultSelection
        }
        var seen = Set<StandByMetricKind>()
        return saved.filter { seen.insert($0).inserted }
    }

    public static func save(_ metrics: [StandByMetricKind], reloadWidgets: Bool = true) {
        guard let defaults = UserDefaults(suiteName: HomeWidgetSnapshotStore.appGroupID),
              let data = try? JSONEncoder().encode(metrics) else { return }
        defaults.set(data, forKey: key)
        #if canImport(WidgetKit)
        if reloadWidgets {
            WidgetCenter.shared.reloadTimelines(ofKind: AriaNestGeometry.StandBy.widgetKind)
        }
        #endif
    }
}

// ============================================================
// MARK: - Deep links the widgets open
// ============================================================

public enum ForgeWidgetLink {
    public static let readiness = URL(string: "forge://home")!
    public static let hydration = URL(string: "forge://hydration")!
    public static let hydrationLog = URL(string: "forge://hydration/log")!
    public static let sleep     = URL(string: "forge://sleep")!
    public static let cycle     = URL(string: "forge://cycle")!
    public static let support   = URL(string: "forge://cycle/support")!
    public static let workout   = URL(string: "forge://workout")!
    public static let lifestyle = URL(string: "forge://lifestyle")!
    public static let today     = URL(string: "forge://home")!
    /// StandBy nest face — MagSafe landscape WidgetKit `systemSmall` slot.
    public static let standBy   = URL(string: "forge://home")!
}
