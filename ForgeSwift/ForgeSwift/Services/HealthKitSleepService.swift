import Foundation
import HealthKit
import UIKit
import CoreGraphics
import ForgeCore

/// A logged in-bed window from Apple Health. Not a scored night.
struct InBedWindow: Equatable {
    let start: Date
    let end: Date
    var hours: Double { max(0, end.timeIntervalSince(start) / 3600) }
}

/// Chronotype-aware sleep intelligence: HealthKit ingestion, scoring, adaptive wake/sunrise, and ARIA context.
@MainActor
final class HealthKitSleepService: ObservableObject {
    static let shared = HealthKitSleepService()

    @Published var userProfile: UserSleepProfile
    @Published var currentSunriseConfig: AdaptiveSunriseConfig
    @Published private(set) var isAuthorized = false

    /// Lazy ARIA notes for the Sleep tab's cards — one per card, fired only
    /// once that card actually appears, guarded on the note already being
    /// set. Same pattern as `LifestyleViewModel`'s `refreshMealNote` family:
    /// nil means "show the local heuristic," never a fake "LIVE" badge.
    @Published var aiBedtimeNote: String?
    @Published var aiGoalsNote: String?
    @Published var aiRecommendationsNote: String?

    /// Last room read done on this iPhone. nil until a photo is analyzed
    /// locally. The photo is not uploaded.
    @Published var environmentAssessment: String?
    @Published private(set) var isAnalyzingEnvironment = false
    @Published var environmentCheckError: String?

    /// Last scored nights, so the alarm scheduler can widen/narrow the smart
    /// window from score and debt without re-querying HealthKit.
    @Published private(set) var cachedSleepData: [SleepData] = []
    /// Open in-bed clock, local until they tap I'm up and Apple Health accepts the write.
    @Published var inBedStartedAt: Date?
    /// Last in-bed window we wrote or read. Not a sleep score.
    @Published var lastInBedWindow: InBedWindow?

    /// Unusual-for-you flags from the newest scored night. Nil until a night lands.
    @Published private(set) var lastDepthResult: SleepDepthResult?

    /// Distinct HealthKit writer names discovered on this device (e.g. Watch, Oura, Garmin).
    @Published private(set) var discoveredSleepSources: [String] = []
    /// Live 2-day learning and multi-source ingestion state.
    @Published private(set) var learningStatus: SleepLearningStatus = .make(daysIngested: 0, ingestedSources: [])

    var daysIngested: Int { learningStatus.daysIngested }
    var isPredictionReady: Bool { learningStatus.isPredictionReady }
    var ingestedSources: [String] { learningStatus.ingestedSources }
    var learningProgress: Double { learningStatus.learningProgress }
    var learningHeadline: String { learningStatus.learningHeadline }
    var learningDetail: String { learningStatus.learningDetail }
    var hasManualCheckIn: Bool { lastInBedWindow != nil || inBedStartedAt != nil }

    private let healthKit = HealthKitManager.shared
    private var lastSessionFingerprint: SleepQueryFingerprint?
    private var refreshTask: Task<Void, Never>?
    private var lastRefreshAt: Date?

    nonisolated static let requiredCalibrationDays = SleepLearningStatus.defaultRequiredDays
    nonisolated static let sleepCacheMinimumDays = 14
    nonisolated static let refreshCooldownSeconds: TimeInterval = 60

    /// A days:1 readiness probe must not replace the 14-day Smart Wake / debt cache.
    nonisolated static func shouldWriteSleepCache(days: Int) -> Bool {
        days >= sleepCacheMinimumDays
    }

    /// Counts distinct calendar nights ingested from scored sleep sessions and
    /// any completed manual/phone in-bed window (at least 30 minutes).
    nonisolated static func distinctIngestedDays(
        sleepData: [SleepData],
        inBedWindow: InBedWindow? = nil,
        calendar: Calendar = .current
    ) -> Int {
        var keys = Set<String>()
        for night in sleepData where night.totalHours > 0 {
            let trimmed = night.date.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                keys.insert(trimmed)
            }
        }
        if let window = inBedWindow, window.hours >= 0.5 {
            let nightDate = HomeTrendSeries.nightKey(fromBedtime: window.start, calendar: calendar)
            keys.insert(HomeTrendSeries.isoDateString(nightDate, calendar: calendar))
        }
        return keys.count
    }

    /// Pure builder for 2-day calibration status across Apple Health, connected
    /// wearables, discovered HealthKit writers, and manual check-ins.
    nonisolated static func makeLearningStatus(
        sleepData: [SleepData],
        healthConnected: Bool,
        metricSources: [String] = [],
        connectedDevices: [String] = [],
        healthKitSources: [String] = [],
        inBedWindow: InBedWindow? = nil,
        hasActiveInBed: Bool = false
    ) -> SleepLearningStatus {
        let hasCheckIn = inBedWindow != nil || hasActiveInBed
        let sourceIDs = SleepSurfacePresence.canonicalSources(
            healthConnected: healthConnected,
            metricSources: metricSources,
            connectedDevices: connectedDevices,
            healthKitSources: healthKitSources,
            hasManualCheckIn: hasCheckIn
        )
        let labels = sourceIDs.map(SleepSurfacePresence.sleepSourceLabel)
        let days = distinctIngestedDays(sleepData: sleepData, inBedWindow: inBedWindow)
        return SleepLearningStatus.make(
            daysIngested: days,
            requiredCalibrationDays: requiredCalibrationDays,
            ingestedSources: labels,
            hasManualCheckIn: hasCheckIn
        )
    }

    func canForecastPredictions(for sleepData: [SleepData]) -> Bool {
        Self.distinctIngestedDays(sleepData: sleepData, inBedWindow: lastInBedWindow) >= Self.requiredCalibrationDays
    }

    private init() {
        userProfile = Self.loadUserSleepProfile() ?? UserSleepProfile()
        currentSunriseConfig = AdaptiveSunriseConfig(
            durationMinutes: UserDefaults.standard.object(forKey: Self.sunriseDurationKey) as? Int
                ?? Chronotype.bear.baseSunriseDuration,
            colorTemp: UserDefaults.standard.object(forKey: Self.sunriseColorKey) as? Double
                ?? Chronotype.bear.baseSunriseColorTemp,
            intensity: Chronotype.bear.baseSunriseIntensity,
            rationale: "Balanced sunrise for your chronotype"
        )
        loadOpenInBed()
    }

    private static let sunriseDurationKey = "forge.sunrise.durationMinutes"
    private static let sunriseColorKey = "forge.sunrise.colorTemp"
    private static let inBedStartKey = "forge.sleep.inBedStartedAt"

    func applySunriseOverrides(durationMinutes: Int, colorTemp: Double) {
        currentSunriseConfig.durationMinutes = min(60, max(5, durationMinutes))
        currentSunriseConfig.colorTemp = min(1, max(0, colorTemp))
        UserDefaults.standard.set(currentSunriseConfig.durationMinutes, forKey: Self.sunriseDurationKey)
        UserDefaults.standard.set(currentSunriseConfig.colorTemp, forKey: Self.sunriseColorKey)
    }

    // MARK: - Authorization

    func requestAuthorization() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        if isAuthorized || healthKit.isAuthorized { return true }
        guard await healthKit.canPresentAuthorizationSheet() else {
            isAuthorized = healthKit.isAuthorized
            return isAuthorized
        }
        do {
            try await healthKit.requestAuthorization()
            isAuthorized = healthKit.isAuthorized
            return isAuthorized
        } catch {
            return false
        }
    }

    // MARK: - Fetch + Score

    /// Honest Day-tab empty copy. Connected-but-empty is not "reconnect."
    /// Routes through `SleepSurfacePresence` so header, Day, and Tonight stay in sync.
    nonisolated static func dayEmptyCopy(healthConnected: Bool) -> (title: String, message: String, cta: String) {
        let presence = SleepSurfacePresence.make(
            healthConnected: healthConnected,
            isLoading: false,
            hasScoredNight: false,
            metricSources: []
        )
        return (presence.emptyTitle, presence.emptyMessage, presence.emptyCTA)
    }

    func refreshFromAppleHealth(into store: AppStore, days: Int = 14, force: Bool = false) async {
        if let refreshTask {
            await refreshTask.value
            if !force { return }
        }
        let task = Task { @MainActor in
            await self.runRefresh(into: store, days: days, force: force)
        }
        refreshTask = task
        await task.value
        if refreshTask == task {
            refreshTask = nil
        }
    }

    private func runRefresh(into store: AppStore, days: Int, force: Bool) async {
        if !force, let last = lastRefreshAt,
           Date().timeIntervalSince(last) < Self.refreshCooldownSeconds {
            refreshLearningStatus(from: store)
            return
        }
        loadOpenInBed()
        guard await requestAuthorization() else {
            refreshLearningStatus(from: store)
            return
        }
        if force {
            lastSessionFingerprint = nil
            lastRefreshAt = nil
            SleepQueryCache.shared.invalidate()
        }
        lastRefreshAt = Date()
        async let nightsTask = fetchRecentSleepData(days: days)
        async let windowTask = healthKit.fetchLatestInBedWindow()
        async let sourcesTask = healthKit.knownHealthSources()
        let nights = await nightsTask
        store.mergeSleepDataLocally(nights)
        if let window = await windowTask {
            lastInBedWindow = InBedWindow(start: window.start, end: window.end)
        }
        let sources = await sourcesTask
        if !sources.isEmpty {
            discoveredSleepSources = sources
        }
        refreshLearningStatus(from: store)
    }

    /// Recomputes `learningStatus` from current sleep nights, Apple Health state,
    /// connected devices (`UserProfile.connectedDevices`), discovered HealthKit
    /// sources, and manual in-bed check-ins.
    func refreshLearningStatus(from store: AppStore) {
        learningStatus = Self.makeLearningStatus(
            sleepData: store.health.sleepData,
            healthConnected: store.health.healthKitLive || isAuthorized || healthKit.isAuthorized,
            metricSources: store.health.metricSources,
            connectedDevices: store.profile.userProfile.connectedDevices,
            healthKitSources: discoveredSleepSources,
            inBedWindow: lastInBedWindow,
            hasActiveInBed: inBedStartedAt != nil
        )
    }

    private func syncLocalLearningStatus() {
        learningStatus = Self.makeLearningStatus(
            sleepData: cachedSleepData,
            healthConnected: isAuthorized || healthKit.isAuthorized,
            healthKitSources: discoveredSleepSources,
            inBedWindow: lastInBedWindow,
            hasActiveInBed: inBedStartedAt != nil
        )
    }

    func beginInBed(at date: Date = Date()) {
        inBedStartedAt = date
        UserDefaults.standard.set(date, forKey: Self.inBedStartKey)
        syncLocalLearningStatus()
    }

    func cancelInBed() {
        inBedStartedAt = nil
        UserDefaults.standard.removeObject(forKey: Self.inBedStartKey)
        syncLocalLearningStatus()
    }

    @discardableResult
    func endInBed(at date: Date = Date()) async -> Bool {
        guard let start = inBedStartedAt else { return false }
        _ = await requestAuthorization()
        guard healthKit.isAuthorized else { return false }
        await healthKit.saveInBedWindow(startedAt: start, endedAt: date)
        lastInBedWindow = InBedWindow(start: start, end: max(date, start.addingTimeInterval(60)))
        cancelInBed()
        syncLocalLearningStatus()
        return true
    }

    @discardableResult
    func logInBedWindow(startedAt: Date, endedAt: Date) async -> Bool {
        _ = await requestAuthorization()
        guard healthKit.isAuthorized else { return false }
        await healthKit.saveInBedWindow(startedAt: startedAt, endedAt: endedAt)
        lastInBedWindow = InBedWindow(start: startedAt, end: max(endedAt, startedAt.addingTimeInterval(60)))
        syncLocalLearningStatus()
        return true
    }

    private func loadOpenInBed() {
        inBedStartedAt = UserDefaults.standard.object(forKey: Self.inBedStartKey) as? Date
    }

    func fetchRecentSleepData(days: Int = 14) async -> [SleepData] {
        guard isAuthorized || healthKit.isAuthorized else { return [] }
        let sessions = await healthKit.fetchRecentSleepSessions(days: days)
        let fingerprint = SleepQueryFingerprint.sessions(
            sessions.map { ($0.date, $0.totalHours, $0.wake?.timeIntervalSince1970 ?? 0) }
        )
        if Self.shouldWriteSleepCache(days: days),
           fingerprint == lastSessionFingerprint,
           !cachedSleepData.isEmpty {
            return cachedSleepData
        }
        // Public hero score is published 50/30/20 (duration vs need / consistency /
        // interruptions). Chronotype depth stays in `lastDepthResult` for ARIA
        // narrative — never a second Day-tab number.
        //
        // Need and wake consistency are computed *as of each night* (that night
        // plus older sessions only) so a new wake / long night cannot rewrite
        // historical scores, streaks, or the 7–14 day series together.
        var baselines = SleepDepthBaselineStore.load()
        let scored = sessions.enumerated().map { index, session -> (SleepData, SleepDepthResult) in
            // sessions are newest-first; suffix from this index is "this night + older".
            let historyThroughNight = Array(sessions[index...])
            let wakesThroughNight = historyThroughNight.compactMap(\.wake)
            let needHours = CircadianRhythm.sleepNeedHours(
                fromAsleepHours: historyThroughNight.map(\.totalHours).reversed()
            )
            let wakeConsistency = Self.wakeConsistencyScore(recentWakes: wakesThroughNight)
            let depth = scoreNight(
                totalHours: session.totalHours,
                deepMinutes: session.deepMinutes,
                remMinutes: session.remMinutes,
                awakeMinutes: session.awakeMinutes,
                profile: userProfile,
                recentWakes: wakesThroughNight,
                baselines: baselines
            )
            let published = SleepPublishedScore.breakdown(
                asleepHours: session.totalHours,
                needHours: needHours,
                consistency: wakeConsistency,
                awakeMinutes: Double(session.awakeMinutes)
            )
            let night = SleepData(
                date: session.date,
                totalHours: session.totalHours,
                deepMinutes: session.deepMinutes,
                remMinutes: session.remMinutes,
                lightMinutes: session.lightMinutes,
                awakeMinutes: session.awakeMinutes,
                score: published.total,
                onset: session.onset,
                wake: session.wake,
                segments: session.segments
            )
            return (night, depth)
        }
        .sorted { $0.0.date > $1.0.date }
        let scoredNights = scored.map(\.0)
        if let newest = scored.first {
            lastDepthResult = newest.1
        } else if Self.shouldWriteSleepCache(days: days) {
            lastDepthResult = nil
        }
        if Self.shouldWriteSleepCache(days: days) {
            lastSessionFingerprint = fingerprint
            rememberSleepSignals(from: scoredNights, baselines: &baselines)
            SleepDepthBaselineStore.save(baselines)
        }
        if let flag = lastDepthResult?.headline {
            AriaKnowledgeLedgerStore.file(AriaKnowledgeFact(
                category: .appleHealth,
                kind: "sleep_depth",
                summary: flag,
                source: "sleep-depth"
            ))
        }
        return scoredNights
    }

    /// Same spread→confidence map as `CircadianRhythm.phase`: a 3-hour circular
    /// SD is "no schedule". Under five wakes there is not enough signal, so
    /// keep the old neutral 80 rather than punish a new user for missing data.
    static func wakeConsistencyScore(recentWakes: [Date]) -> Double {
        guard recentWakes.count >= 5 else { return 80 }
        let spread = CircadianRhythm.circularSpread(recentWakes.map { CircadianRhythm.hourOfDay($0) })
        return max(0, min(100, (1 - spread / 3.0) * 100))
    }

    func scoreNight(
        totalHours: Double,
        deepMinutes: Int,
        remMinutes: Int,
        awakeMinutes: Int,
        profile: UserSleepProfile,
        recentWakes: [Date] = [],
        baselines: SleepDepthBaselines? = nil
    ) -> SleepDepthResult {
        let chronotype = profile.chronotype
        let consistency = Self.wakeConsistencyScore(recentWakes: recentWakes)
        let metrics = SleepNightMetrics(
            totalHours: totalHours,
            deepMinutes: Double(deepMinutes),
            remMinutes: Double(remMinutes),
            efficiencyPercent: Self.sleepEfficiencyPercent(
                asleepMinutes: totalHours * 60,
                awakeMinutes: awakeMinutes
            ),
            wakeConsistency: consistency
        )
        let targets = SleepChronotypeTargets(
            targetHours: chronotype.targetSleepHours,
            deepGoalMinutes: Double(chronotype.deepSleepGoalMinutes),
            remGoalMinutes: Double(chronotype.remSleepGoalMinutes)
        )
        return SleepDepthScorer.score(
            metrics: metrics,
            targets: targets,
            baselines: baselines ?? SleepDepthBaselineStore.load()
        )
    }

    /// Time actually asleep as a fraction of time in bed (asleep + awake).
    /// Same formula as `SleepData.efficiencyPercent` (Models.swift) — keep them
    /// consistent rather than each drifting to its own definition of "efficiency".
    static func sleepEfficiencyPercent(asleepMinutes: Double, awakeMinutes: Int) -> Double {
        let bed = asleepMinutes + Double(awakeMinutes)
        guard bed > 0 else { return 0 }
        return max(0, min(100, (asleepMinutes / bed) * 100))
    }

    // MARK: - Sleep Debt

    func rememberSleepSignals(from data: [SleepData]) {
        applySleepCache(data)
        var baselines = SleepDepthBaselineStore.load()
        rememberSleepSignals(from: cachedSleepData, baselines: &baselines)
        SleepDepthBaselineStore.save(baselines)
    }

    /// Never let a 1-night probe shrink a fortnight of Smart Wake / debt history.
    private func applySleepCache(_ data: [SleepData]) {
        if cachedSleepData.count >= Self.sleepCacheMinimumDays, data.count < Self.sleepCacheMinimumDays {
            var merged = Dictionary(cachedSleepData.map { ($0.date, $0) }, uniquingKeysWith: { _, new in new })
            for night in data { merged[night.date] = night }
            cachedSleepData = merged.values.sorted { $0.date > $1.date }
        } else {
            cachedSleepData = data
        }
        syncLocalLearningStatus()
    }

    private func rememberSleepSignals(from data: [SleepData], baselines: inout SleepDepthBaselines) {
        applySleepCache(data)
        for night in data.reversed() {
            let metrics = SleepNightMetrics(
                totalHours: night.totalHours,
                deepMinutes: Double(night.deepMinutes),
                remMinutes: Double(night.remMinutes),
                efficiencyPercent: Double(night.efficiencyPercent),
                wakeConsistency: 80
            )
            SleepDepthScorer.observe(&baselines, metrics: metrics, nightKey: night.date)
        }
    }

    func adaptiveSmartWakeMinutes(base: Int, depth: SleeperDepth = .standard) -> Int {
        var effectiveDepth = depth
        let feeling = cachedSleepData.first.flatMap { SleepFeelingStore.feeling(on: $0.date) }
        let asleep = Array(cachedSleepData.map(\.totalHours).reversed())
        let stretch: Double = {
            guard !asleep.isEmpty else { return 0 }
            let need = CircadianRhythm.sleepNeedHours(fromAsleepHours: asleep)
            let byDate = SleepDebtMeter.uniquedNightsByDate(cachedSleepData.map { ($0.date, $0.totalHours) })
            return SleepDebtMeter.make(
                nightsByDate: byDate,
                needHours: need,
                asleepHoursOldestFirst: asleep
            ).stretchHours
        }()
        let decision = SleepTonightDecision.current(
            feeling: feeling,
            shortStretchHours: stretch
        )
        if decision.softerWake {
            effectiveDepth = depth.softer
        }
        return computeSmartAlarmWindow(
            baseWindow: base,
            recentScore: cachedSleepData.first?.score,
            debt: computeSleepDebt(from: cachedSleepData),
            chronotype: userProfile.chronotype,
            depth: effectiveDepth
        )
    }

    /// Hours of short-stretch sleep over the trailing fortnight.
    ///
    /// Two things changed here relative to the obvious version, both because the
    /// obvious version reads better than it behaves:
    ///
    /// Summing a week and subtracting a target lets a surplus cancel a deficit,
    /// so a ten-hour Saturday erases two ruined weeknights and the figure says
    /// you are fine. Debt is per-night and one-directional; you cannot sleep
    /// ahead.
    ///
    /// And the target is estimated from the user's own best nights rather than
    /// read off their chronotype. A chronotype is a phase preference — when you
    /// sleep — not a quantity. Two bears do not need the same eight hours.
    func computeSleepDebt(from sleepData: [SleepData]) -> Double {
        // `sleepData` arrives newest-first; the engine's window is a suffix.
        let durations = Array(sleepData.map(\.totalHours).reversed())
        let need = CircadianRhythm.sleepNeedHours(fromAsleepHours: durations)
        return CircadianRhythm.sleepDebtHours(asleepHours: durations, need: need)
    }

    func estimatedSleepNeed(from sleepData: [SleepData]) -> Double {
        let durations = Array(sleepData.map(\.totalHours).reversed())
        let estimated = CircadianRhythm.sleepNeedHours(fromAsleepHours: durations)
        let stretch = CircadianRhythm.sleepDebtHours(asleepHours: durations, need: estimated)
        return SleepNeedParts.make(
            estimatedBaseline: estimated,
            overrideBaseline: SleepNeedBaselineStore.load() ?? userProfile.sleepNeedBaselineHours,
            debtHours: stretch
        ).totalHours
    }

    func targetSleepHours() -> Double {
        userProfile.chronotype.targetSleepHours
    }

    // MARK: - Adaptive Sunrise

    func computeAdaptiveSunrise(
        debt: Double,
        recentScore: Int?,
        profile: UserSleepProfile
    ) -> AdaptiveSunriseConfig {
        let chronotype = profile.chronotype
        var duration = chronotype.baseSunriseDuration
        var colorTemp = chronotype.baseSunriseColorTemp
        var intensity = chronotype.baseSunriseIntensity
        var rationale = "Optimized for your \(chronotype.displayName) rhythm"

        if let score = recentScore, score < 70 {
            duration += 10
            colorTemp = max(0, colorTemp - 0.15)
            intensity = max(0.2, intensity - 0.15)
            rationale = "Gentler ramp — last night scored \(score)"
        }

        if debt > 3 {
            duration += 5
            intensity = max(0.2, intensity - 0.1)
            rationale = "Softer wake — \(String(format: "%.1f", debt))h short stretch this fortnight"
        } else if debt > 1 {
            rationale = "A short stretch — slightly softer wake"
            colorTemp = max(0, colorTemp - 0.05)
        }

        let config = AdaptiveSunriseConfig(
            durationMinutes: min(60, max(5, duration)),
            colorTemp: min(1, max(0, colorTemp)),
            intensity: min(1, max(0.2, intensity)),
            rationale: rationale
        )
        currentSunriseConfig = config
        return config
    }

    // MARK: - Smart Alarm

    func computeSmartAlarmWindow(
        baseWindow: Int,
        recentScore: Int?,
        debt: Double,
        chronotype: Chronotype,
        struggleAverageSnoozes: Double? = nil,
        depth: SleeperDepth = .standard
    ) -> Int {
        SmartAlarmWindow.minutes(
            base: baseWindow,
            recentScore: recentScore,
            debtHours: debt,
            bias: smartBias(for: chronotype),
            struggleAverageSnoozes: struggleAverageSnoozes ?? WakeStruggleStore.averageSnoozes(),
            depth: depth
        )
    }

    private func smartBias(for chronotype: Chronotype) -> SmartAlarmWindow.ChronotypeBias {
        switch chronotype {
        case .lion: return .lion
        case .bear: return .bear
        case .wolf: return .wolf
        case .dolphin: return .dolphin
        }
    }

    // MARK: - Adaptive Goals

    /// Progress is last night against the goal; a days-old night is not today's progress.
    func computeAdaptiveGoals(from sleepData: [SleepData]) -> [AdaptiveSleepGoal] {
        guard let latest = SleepData.lastNight(in: sleepData) else { return [] }
        let chronotype = userProfile.chronotype
        return [
            AdaptiveSleepGoal(
                id: "total",
                title: "Total Sleep",
                current: latest.totalHours,
                target: chronotype.targetSleepHours,
                unit: "hrs",
                icon: "bed.double.fill"
            ),
            AdaptiveSleepGoal(
                id: "deep",
                title: "Deep Sleep",
                current: Double(latest.deepMinutes) / 60,
                target: Double(chronotype.deepSleepGoalMinutes) / 60,
                unit: "hrs",
                icon: "moon.zzz.fill"
            ),
            AdaptiveSleepGoal(
                id: "score",
                title: "Sleep Score",
                current: Double(latest.score),
                target: 85,
                unit: "",
                icon: "star.fill"
            ),
        ]
    }

    // MARK: - Streak

    /// Consecutive most-recent nights scoring 75+. `sleepData` arrives
    /// newest-first, so this is a straight prefix count, not a scan. A run
    /// that doesn't reach last night isn't current, so it counts as 0.
    func computeGoodSleepStreak(from sleepData: [SleepData]) -> Int {
        guard SleepData.lastNight(in: sleepData) != nil else { return 0 }
        return sleepData.prefix(while: { $0.score >= 75 }).count
    }

    // MARK: - Recommendations

    func chronotypeRecommendations(debt: Double) -> [SleepRecommendation] {
        let chronotype = userProfile.chronotype
        var recs: [SleepRecommendation] = []

        switch chronotype {
        case .lion:
            recs.append(SleepRecommendation(
                id: "lion-sun",
                icon: "sun.max.fill",
                title: "Morning Sunlight",
                description: "10–15 min outdoor light within 30 min of waking",
                priority: "High"
            ))
            recs.append(SleepRecommendation(
                id: "lion-wind",
                icon: "moon.fill",
                title: "Early Wind-Down",
                description: "Start your routine by 9:00 PM to protect deep sleep",
                priority: "High"
            ))
        case .bear:
            recs.append(SleepRecommendation(
                id: "bear-routine",
                icon: "clock.fill",
                title: "Consistent Schedule",
                description: "Keep bedtime within ±30 min of \(formatHour(chronotype.idealWakeHour - chronotype.targetSleepHours))",
                priority: "High"
            ))
            recs.append(SleepRecommendation(
                id: "bear-caffeine",
                icon: "cup.and.saucer.fill",
                title: "Caffeine Cutoff",
                description: "Last coffee by 2:00 PM for better sleep quality",
                priority: "Medium"
            ))
        case .wolf:
            recs.append(SleepRecommendation(
                id: "wolf-dim",
                icon: "lightbulb.fill",
                title: "Dim Evenings",
                description: "Lower light 90 min before bed — wolves run late but need darkness",
                priority: "High"
            ))
            recs.append(SleepRecommendation(
                id: "wolf-morning",
                icon: "sunrise.fill",
                title: "Delayed Bright Light",
                description: "Use sunrise simulation instead of harsh overhead lights",
                priority: "Medium"
            ))
        case .dolphin:
            recs.append(SleepRecommendation(
                id: "dolphin-gentle",
                icon: "leaf.fill",
                title: "Gentle mornings",
                description: "A longer sunrise ramp and a lighter session after a short night",
                priority: "High"
            ))
            recs.append(SleepRecommendation(
                id: "dolphin-noise",
                icon: "waveform",
                title: "Sound Masking",
                description: "Pink noise or a fan can keep the room steady through light sleep",
                priority: "Medium"
            ))
        }

        if debt > 2 {
            recs.insert(SleepRecommendation(
                id: "debt-stretch",
                icon: "bed.double.fill",
                title: "Add about 25 min tonight",
                description: "A short stretch over the fortnight.",
                priority: "High"
            ), at: 0)
        }

        return recs
    }

    // MARK: - ARIA notes

    /// Lazy ARIA "why tonight" note for `AISleepPredictionCard` — the numeric
    /// bedtime itself comes from `EnergySchedule` (real circadian modeling,
    /// no LLM needed); this is the natural-language reasoning layered on top.
    func refreshBedtimeNote(store: AppStore, schedule: EnergySchedule) async {
        guard aiBedtimeNote == nil else { return }
        let learning = store.sleepLearningStatus
        let prompt: String
        if learning.isPredictionReady {
            prompt = """
            Tonight's bedtime works out to \(EnergySchedule.clockLabel(schedule.phase.onsetHour)), \
            with a \(String(format: "%.1f", schedule.debtHours))h short stretch over the last \
            \(schedule.nightsUsed) nights. Speak to you as you. No scores, no HRV, no guilt. One sentence \
            about why that time fits you tonight.
            """
        } else {
            prompt = """
            Forge is on calibration Day \(learning.daysIngested) of \(learning.requiredCalibrationDays) \
            ingesting sleep data from \(learning.ingestedSources.isEmpty ? "Apple Health" : learning.ingestedSources.joined(separator: ", ")). \
            Speak to you as you. No overconfident forecast, no scores, no guilt. One calm sentence \
            explaining that tonight's starting wind-down is a gentle baseline until 2 nights land.
            """
        }
        let resp = await store.ariaInsight(prompt: prompt, agent: .sleep)
        aiBedtimeNote = resp.map { $0.proseSummary ?? $0.message }
    }

    /// Lazy ARIA coaching note for `AIPersonalizedGoalsView` — the goal
    /// progress bars are already real (`computeAdaptiveGoals`); this adds
    /// the "so what" ARIA would say about where they stand.
    func refreshGoalsNote(store: AppStore, goals: [AdaptiveSleepGoal]) async {
        guard aiGoalsNote == nil, let behind = goals.min(by: { ($0.current / max(0.01, $0.target)) < ($1.current / max(0.01, $1.target)) }) else { return }
        let prompt = """
        Of my sleep goals, \(behind.title) is furthest off — \(String(format: "%.1f", behind.current)) \
        of \(String(format: "%.1f", behind.target)) \(behind.unit). Speak as identity, not a score to \
        protect: what's the single highest-leverage change to close that gap? One sentence.
        """
        let resp = await store.ariaInsight(prompt: prompt, agent: .sleep)
        aiGoalsNote = resp.map { $0.proseSummary ?? $0.message }
    }

    /// Lazy ARIA note for `AISmartRecommendationsView` — layered on top of
    /// the real chronotype-driven `chronotypeRecommendations(debt:)` list,
    /// same "heuristic list + one ARIA sentence" shape as the goals note.
    func refreshRecommendationsNote(store: AppStore, debt: Double) async {
        guard aiRecommendationsNote == nil else { return }
        let prompt = """
        \(chronotypeInsightPrefix())and a \(String(format: "%.1f", debt))h short stretch this fortnight, \
        what's the one thing I should actually change tonight? One sentence, specific, no guilt.
        """
        let resp = await store.ariaInsight(prompt: prompt, agent: .sleep)
        aiRecommendationsNote = resp.map { $0.proseSummary ?? $0.message }
    }

    // MARK: - Environment (vision)

    /// Room photos stay on this iPhone. The local environment read is the
    /// product path — nothing is uploaded.
    func analyzeSleepEnvironment(image: UIImage) async {
        isAnalyzingEnvironment = true
        defer { isAnalyzingEnvironment = false }

        guard image.downscaledJPEG(maxDimension: 1024, quality: 0.55) != nil else {
            environmentCheckError = "Couldn't read that photo — try another."
            return
        }

        environmentAssessment = Self.localEnvironmentRead(image: image)
        environmentCheckError = nil
    }

    // MARK: - Profile

    func updateProfile(_ profile: UserSleepProfile) {
        userProfile = profile
        Self.saveUserSleepProfile(profile)
    }

    private static let profileKey = "forge.sleep.userProfile"

    /// `forge.sleep.userProfile` is one of `SecureStoreMigration.sensitiveKeys`:
    /// the migration sweeps it out of `UserDefaults` into the Keychain on every
    /// launch and deletes the plaintext copy. Reading/writing it here through
    /// anything but this same `SecureStore` would race that migration — save
    /// would resurrect a plaintext copy for the next launch to delete, and load
    /// would find nothing right after it's swept, silently resetting the profile.
    private static let secureStore: SecureStore = KeychainStore()

    static func saveUserSleepProfile(_ profile: UserSleepProfile) {
        try? secureStore.setValue(profile, forKey: profileKey)
    }

    static func loadUserSleepProfile() -> UserSleepProfile? {
        try? secureStore.value(UserSleepProfile.self, forKey: profileKey)
    }

    func chronotypeInsightPrefix() -> String {
        let chronotype = userProfile.chronotype
        return "As a \(chronotype.displayName) (\(chronotype.tagline)), "
    }

    /// On-device room read when Bedrock is off — brightness + clock, labeled as local.
    private static func localEnvironmentRead(image: UIImage) -> String {
        let hour = Calendar.current.component(.hour, from: Date())
        let dark = averageBrightness(image) < 0.30
        if hour >= 22 || hour < 5 {
            return dark
                ? "On this phone: the frame looks dim and it's late — that's a real wind-down window. Keep it that way."
                : "On this phone: it's late but the frame looks bright. Dim the space if you can."
        }
        return dark
            ? "On this phone: the room already looks dim. Protect that last hour — cooler, quieter."
            : "On this phone: I read the photo locally. Darker and quieter in the last hour helps the night land."
    }

    private static func averageBrightness(_ image: UIImage) -> CGFloat {
        guard let cg = image.cgImage else { return 0.5 }
        let width = 16, height = 16
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return 0.5 }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))
        var total: CGFloat = 0
        let count = width * height
        for i in 0..<count {
            let o = i * 4
            total += (CGFloat(pixels[o]) + CGFloat(pixels[o + 1]) + CGFloat(pixels[o + 2])) / (3 * 255)
        }
        return total / CGFloat(count)
    }

    private func formatHour(_ hour: Double) -> String {
        // Wrap into [0, 24) so a computed pre-midnight hour (e.g. 7 - 8 = -1) reads as 11 PM, not "-1 AM".
        let norm = (hour.truncatingRemainder(dividingBy: 24) + 24).truncatingRemainder(dividingBy: 24)
        let whole = norm.forgeTruncatedInt
        let h = whole % 24
        let m = ((norm - Double(whole)) * 60).forgeTruncatedInt
        let period = h >= 12 ? "PM" : "AM"
        let display = h % 12 == 0 ? 12 : h % 12
        return m > 0 ? "\(display):\(String(format: "%02d", m)) \(period)" : "\(display) \(period)"
    }
}