import Foundation
import Combine
import ForgeCore
#if canImport(UIKit)
import UIKit
#endif

/// Local persistent context + live domain assembly for ARIA v1.1.
@MainActor
final class AriaContextStore: ObservableObject {
    static let shared = AriaContextStore()

    @Published var context: AriaContext
    @Published private(set) var lastProactiveInsight: String?
    @Published private(set) var lastObservedContext: ARIAContextPayload?
    @Published private(set) var lastDailyStory: DailyStoryPayload?
    @Published private(set) var lastHealthScout: HealthScoutReport?
    @Published private(set) var memory: AriaContextMemory.Snapshot

    private let defaults = UserDefaults.standard
    private let storageKey = "forge.aria.userContext" // gitleaks:allow — UserDefaults key name, not a credential
    private let userIdKey = "forge.aria.userId"
    private let continuityKey = "forge.health.continuity.v1"
    /// Serial, so memory-file writes land in the order they were queued and
    /// `eraseForAccountDeletion()` can wait for every earlier write before deleting.
    private let memoryWriteQueue = DispatchQueue(label: "forge.aria.contextMemory.write", qos: .utility)
    /// Serial context writes. Encode happens here, off the main actor, and a
    /// generation stamp drops any snapshot that is no longer the latest.
    private let contextWriteQueue = DispatchQueue(label: "forge.aria.context.write", qos: .utility)
    private let contextWriteState = ContextWriteState()
    /// Short coalescing window for normal persists. Flush cancels it and writes now.
    private var contextPersistWork: DispatchWorkItem?
    private var contextWritePending = false
    private var memoryWritePending = false
    /// Bumped for every memory snapshot. A finished save clears the pending
    /// flag only when it is still the latest snapshot.
    private var memoryWriteGeneration: UInt64 = 0
    /// Last context snapshot queued for disk. Kept if a flush encode fails.
    private var lastGoodPendingContext: AriaContext?
    private static let contextPersistDebounce: TimeInterval = 0.05
    /// Launch `configure` updates memory immediately and holds the disk write
    /// until the first frame or scene activation, so that encode cannot overlap
    /// the first render. A flush before that signal still writes.
    private var launchPersistReleased = false
    private var launchPersistDeferred = false
    #if DEBUG
    nonisolated(unsafe) static var launchPersistSignalForTests: (() -> Void)?
    /// The write queue calls this hook, and the test sets it from the main actor.
    private static let contextWriteTestHookLock = NSLock()
    nonisolated(unsafe) private static var contextWriteLandedHook: (() -> Void)?
    static var contextWriteLandedForTests: (() -> Void)? {
        get {
            contextWriteTestHookLock.lock()
            defer { contextWriteTestHookLock.unlock() }
            return contextWriteLandedHook
        }
        set {
            contextWriteTestHookLock.lock()
            contextWriteLandedHook = newValue
            contextWriteTestHookLock.unlock()
        }
    }

    static func noteContextWriteLandedForTests() {
        contextWriteTestHookLock.lock()
        let hook = contextWriteLandedHook
        contextWriteTestHookLock.unlock()
        hook?()
    }

    /// Nil keeps the production debounce. Tests can lengthen the window.
    static var contextPersistDebounceForTests: TimeInterval?

    /// When true, `persist()` uses the debounced write even in the XCTest host.
    static var forceAsyncContextPersistForTests = false

    /// The memory write queue calls this hook, and the test sets it from the main actor.
    private static let memoryWriteTestHookLock = NSLock()
    nonisolated(unsafe) private static var memoryWriteLandedHook: (() -> Void)?
    static var memoryWriteLandedForTests: (() -> Void)? {
        get {
            memoryWriteTestHookLock.lock()
            defer { memoryWriteTestHookLock.unlock() }
            return memoryWriteLandedHook
        }
        set {
            memoryWriteTestHookLock.lock()
            memoryWriteLandedHook = newValue
            memoryWriteTestHookLock.unlock()
        }
    }

    static func noteMemoryWriteLandedForTests() {
        memoryWriteTestHookLock.lock()
        let hook = memoryWriteLandedHook
        memoryWriteTestHookLock.unlock()
        hook?()
    }

    /// Holds the debounced context write until the test releases it.
    /// The wait runs off `contextWriteQueue`, so a flush can still use that queue.
    private static let contextWriteHoldLock = NSCondition()
    nonisolated(unsafe) private static var contextWritesHeldForTests = false

    static func holdContextWritesForTests() {
        contextWriteHoldLock.lock()
        contextWritesHeldForTests = true
        contextWriteHoldLock.unlock()
    }

    static func releaseContextWritesForTests() {
        contextWriteHoldLock.lock()
        contextWritesHeldForTests = false
        contextWriteHoldLock.broadcast()
        contextWriteHoldLock.unlock()
    }

    static func awaitContextWriteReleaseForTests(timeout: TimeInterval) {
        contextWriteHoldLock.lock()
        let deadline = Date().addingTimeInterval(timeout)
        while contextWritesHeldForTests {
            if !contextWriteHoldLock.wait(until: deadline) { break }
        }
        contextWriteHoldLock.unlock()
    }

    var contextWritePendingForTests: Bool { contextWritePending }

    /// Puts back the in-memory payloads `eraseForAccountDeletion()` clears.
    /// Those properties are `private(set)`, so a test cannot assign them.
    func restoreErasedSessionStateForTests(
        insight: String?,
        observed: ARIAContextPayload?,
        story: DailyStoryPayload?,
        scout: HealthScoutReport?
    ) {
        lastProactiveInsight = insight
        lastObservedContext = observed
        lastDailyStory = story
        lastHealthScout = scout
    }
    #endif

    private init() {
        if let data = defaults.data(forKey: storageKey),
           let saved = try? JSONDecoder().decode(AriaContext.self, from: data) {
            context = saved
        } else {
            context = AriaContext(userId: Self.stableUserId())
        }
        memory = AriaContextMemoryStore.load()
        observeSuspensionFlush()
    }

    /// Encode stays off the main actor. A background or terminate flush writes
    /// the latest snapshot before suspension, so a kill after that point keeps it.
    private func observeSuspensionFlush() {
        #if canImport(UIKit)
        let center = NotificationCenter.default
        center.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.releaseLaunchPersistAfterFirstFrame()
        }
        center.addObserver(
            forName: UIApplication.willResignActiveNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.flushPendingContextWrites(onlyIfPending: true)
        }
        center.addObserver(
            forName: UIApplication.didEnterBackgroundNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.flushPendingContextWrites(onlyIfPending: true)
        }
        center.addObserver(
            forName: UIApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { [weak self] _ in
            self?.flushPendingContextWrites()
        }
        #endif
    }

    func flushPendingContextWrites(onlyIfPending: Bool = false) {
        if onlyIfPending, contextPersistWork == nil, !contextWritePending, !memoryWritePending {
            return
        }
        // Write the latest snapshot now. Encode stays off the main actor.
        // Keep the last good pending value until that encode succeeds, so a
        // failed flush cannot cancel the write that was already queued.
        let snapshot = lastGoodPendingContext ?? context
        let key = storageKey
        let defaults = self.defaults
        let state = contextWriteState
        var encoded: Data?
        contextWriteQueue.sync {
            encoded = try? JSONEncoder().encode(snapshot)
        }
        guard let data = encoded else {
            ReliabilityLog.noteFailure(.persistence, .ariaContextSave, kind: .encoding)
            return
        }
        contextPersistWork?.cancel()
        contextPersistWork = nil
        lastGoodPendingContext = nil
        let generation = contextWriteState.bump()
        contextWriteQueue.sync {
            guard state.isCurrent(generation) else { return }
            defaults.set(data, forKey: key)
            #if DEBUG
            Self.noteContextWriteLandedForTests()
            #endif
        }
        launchPersistDeferred = false
        contextWritePending = false
        let memorySnapshot = memory
        memoryWriteQueue.sync {
            let compacted = AriaContextMemory.compact(memorySnapshot)
            _ = AriaContextMemoryStore.save(compacted)
        }
        memoryWriteGeneration &+= 1
        memoryWritePending = false
    }

    static func stableUserId() -> String {
        if let existing = UserDefaults.standard.string(forKey: "forge.aria.userId"), !existing.isEmpty {
            return existing
        }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: "forge.aria.userId")
        return id
    }

    private static func clockLabel(_ hour: Double) -> String {
        var wrapped = hour.truncatingRemainder(dividingBy: 24)
        if wrapped < 0 { wrapped += 24 }
        let h = wrapped.forgeTruncatedInt
        let m = ((wrapped - Double(h)) * 60).forgeRoundedInt
        if m >= 60 {
            return String(format: "%02d:%02d", (h + 1) % 24, 0)
        }
        return String(format: "%02d:%02d", h, m)
    }

    /// "Delete local data": erases what ARIA has learned on this phone. That
    /// is the saved context (tags, goals, constraints, patterns, insights,
    /// relationship level, habits), the dream journal, the context-memory
    /// file, the knowledge notes, the health-continuity copy and the last
    /// observed payloads. The memory file is deleted on the write queue after
    /// every save already queued, so none of them can write the old memory back.
    func eraseForAccountDeletion() {
        contextPersistWork?.cancel()
        contextPersistWork = nil
        contextWritePending = false
        memoryWritePending = false
        memoryWriteGeneration &+= 1
        lastGoodPendingContext = nil
        contextWriteState.bump()
        launchPersistDeferred = false
        contextWriteQueue.sync {
            defaults.removeObject(forKey: storageKey)
        }
        defaults.removeObject(forKey: userIdKey)
        defaults.removeObject(forKey: continuityKey)
        defaults.removeObject(forKey: AriaDreamJournal.storageKey)
        AriaKnowledgeLedgerStore.erase()
        context = AriaContext(userId: UUID().uuidString)
        memory = AriaContextMemory.Snapshot()
        lastProactiveInsight = nil
        lastObservedContext = nil
        lastDailyStory = nil
        lastHealthScout = nil
        memoryWriteQueue.sync {
            AriaContextMemoryStore.erase()
        }
    }

    /// First ContentView appearance or scene activation. Runs once.
    func releaseLaunchPersistAfterFirstFrame() {
        guard !launchPersistReleased else { return }
        launchPersistReleased = true
        #if DEBUG
        Self.launchPersistSignalForTests?()
        #endif
        guard launchPersistDeferred else { return }
        launchPersistDeferred = false
        persist()
    }

    #if DEBUG
    func resetLaunchPersistDeferralForTests() {
        launchPersistReleased = false
        launchPersistDeferred = false
    }
    #endif

    func configure(userId: String? = nil) {
        let trimmed = userId?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolved = trimmed.isEmpty ? Self.stableUserId() : trimmed
        guard context.userId != resolved else { return }
        context.userId = resolved
        defaults.set(resolved, forKey: userIdKey)
        if launchPersistReleased {
            persist()
        } else {
            deferLaunchContextPersist()
        }
    }

    /// Keep the new user id in memory. The disk write waits for the first frame
    /// unless a background flush lands it first.
    private func deferLaunchContextPersist() {
        lastGoodPendingContext = context
        contextWritePending = true
        launchPersistDeferred = true
    }

    func buildARIAContext(from store: AppStore, query: String? = nil) -> ARIAContextPayload {
        let iso = ISO8601DateFormatter()
        let lastSleep = SleepData.lastNight(in: store.health.sleepData)
        let nights = store.health.sleepData.count

        // Cross-zone consistency: keep sleep / readiness / training / cycle tight
        // before any prompt assembly so remote + local paths share one truth.
        let zone = CrossZoneConsistency.snapshot(from: store)
        let zoneConstraints = CrossZoneConsistency.coachingConstraints(for: zone)
        context.constraints.removeAll { $0.hasPrefix("cross_zone:") }
        for c in zoneConstraints where !context.constraints.contains(c) {
            context.constraints.append(c)
        }
        // Lifestyle tags that every surface (and SimRunner-shaped payloads) can read.
        context.lifestyleTags.removeAll { $0.hasPrefix("cross_zone:") }
        context.lifestyleTags.append(contentsOf: zoneConstraints.filter { !$0.contains("directive:") })

        var patterns = context.recentPatterns
        if store.health.readiness.overall < 55, !patterns.contains("low_readiness_streak") {
            patterns.append("low_readiness_streak")
        }
        // Recomputed every build: a strong night that has gone stale must stop reaching ARIA.
        if let lastSleep, lastSleep.score >= 85 {
            if !patterns.contains("strong_sleep_recovery") { patterns.append("strong_sleep_recovery") }
        } else {
            patterns.removeAll { $0 == "strong_sleep_recovery" }
        }
        if CrossZoneConsistency.blocksHighIntensity(zone), !patterns.contains("recovery_day_signal") {
            patterns.append("recovery_day_signal")
        }
        let picture = store.predictiveCoachPicture()
        for tag in picture.ariaTags where !patterns.contains(tag) {
            patterns.append(tag)
        }
        context.recentPatterns = patterns

        let lastWorkout = store.health.workoutHistory.first
        let hoursSinceWorkout: Double? = {
            guard let lastWorkout,
                  let date = WorkoutHistoryWindow.parseDate(lastWorkout.date) else { return nil }
            return Date().timeIntervalSince(date) / 3600
        }()

        let steps3: Double? = store.health.sleepData.isEmpty ? nil : Double(store.health.dailyMetrics.steps)

        // HRV trend used to come from `/ai/observe`. That upload is gone.
        // Weekly HealthKit series + on-device BodyModel are the source now.
        let localHRV = HealthKitManager.shared.weeklyTrends.map(\.avgHRV)
        let localSleep = store.health.sleepData.map { $0.totalHours * 60 }
        let localSteps = HealthKitManager.shared.weeklyTrends.map { Double($0.steps) }
        let projection = OnDeviceBodyModel.project(
            dailyHRV: localHRV,
            dailySleepMinutes: localSleep,
            dailySteps: localSteps
        )
        let observedReadiness = lastObservedContext?.readiness
        let hrvBaseline: Double? = observedReadiness?.hrv30DayBaseline ?? projection.hrv30DayBaseline
        let hrvTrend: Double? = observedReadiness?.hrv7DayTrend ?? projection.hrv7DayTrend
        let hrvDaysAvailable: Int? = observedReadiness?.hrvDaysAvailable ?? projection.hrvDaysAvailable

        let workouts30d = WorkoutHistoryWindow.completedCount(in: store.health.workoutHistory)

        let feeling = lastSleep.flatMap { SleepFeelingStore.feeling(on: $0.date) }
        let asleepOldestFirst = Array(store.health.sleepData.map(\.totalHours).reversed())
        let stretchHours: Double = {
            guard !asleepOldestFirst.isEmpty else { return 0 }
            let need = CircadianRhythm.sleepNeedHours(fromAsleepHours: asleepOldestFirst)
            let byDate = SleepDebtMeter.uniquedNightsByDate(store.health.sleepData.map { ($0.date, $0.totalHours) })
            return SleepDebtMeter.make(
                nightsByDate: byDate,
                needHours: need,
                asleepHoursOldestFirst: asleepOldestFirst
            ).stretchHours
        }()
        let tonight = SleepTonightDecision.current(
            feeling: feeling,
            shortStretchHours: stretchHours,
            lowEnergyDay: store.health.readiness.overall < 60
        )
        context.lifestyleTags.removeAll { $0.hasPrefix("sleep_tonight:") }
        context.lifestyleTags.append(tonight.lifestyleTag)
        if tonight.softerWake, !context.lifestyleTags.contains("sleep_tonight:softer_wake") {
            context.lifestyleTags.append("sleep_tonight:softer_wake")
        }

        let sleepDomain = ARIAContextPayload.SleepDomain(
            durationMinutes: lastSleep.map { $0.totalHours * 60 },
            efficiency: lastSleep.map { min(1.0, Double($0.score) / 100.0) },
            remMinutes: lastSleep.map { Double($0.remMinutes) },
            deepMinutes: lastSleep.map { Double($0.deepMinutes) },
            hrv: store.health.dailyMetrics.hrv > 0 ? Double(store.health.dailyMetrics.hrv) : nil,
            restingHR: store.health.dailyMetrics.restingHR > 0 ? Double(store.health.dailyMetrics.restingHR) : nil,
            nightsAvailable: nights > 0 ? nights : nil,
            tonightPrimary: tonight.primary.rawValue,
            tonightAction: tonight.actionTitle,
            tonightBecause: tonight.because,
            tonightReceipt: tonight.receiptLine,
            softerWake: tonight.softerWake
        )
        let readinessDomain = ARIAContextPayload.ReadinessDomain(
            hrv7DayTrend: hrvTrend,
            hrv30DayBaseline: hrvBaseline,
            recoveryScore: Double(store.health.readiness.recoveryScore),
            hrvDaysAvailable: hrvDaysAvailable,
            tomorrowPredictedScore: Double(picture.forecast.predictedScore),
            tomorrowPosture: picture.forecast.posture.rawValue,
            tomorrowConfidence: picture.forecast.confidence.rawValue,
            tomorrowRecommendation: picture.forecast.recommendation
        )
        let weeklyLoad: Double?
        if store.health.workoutHistory.count >= 3 {
            let minutes = store.health.workoutHistory.prefix(7).reduce(0) { $0 + $1.duration }
            weeklyLoad = Double(minutes)
        } else {
            weeklyLoad = nil
        }
        let trainingDomain = ARIAContextPayload.TrainingDomain(
            lastWorkoutType: lastWorkout?.type.rawValue,
            lastWorkoutName: lastWorkout?.name,
            lastWorkoutDurationMinutes: lastWorkout.map { Double($0.duration) },
            hoursSinceLastWorkout: hoursSinceWorkout,
            weeklyLoadScore: weeklyLoad,
            schedulePlanningMode: store.profile.userProfile.schedulePlanningMode.rawValue,
            weeklySplit: WeeklySplit.normalized(store.profile.userProfile.weeklySplit),
            sun0Weekday: WeeklySplit.sun0(from: Date())
        )
        let activityCalories: Double? = store.health.dailyMetrics.activeCalories > 0
            ? Double(store.health.dailyMetrics.activeCalories)
            : nil
        let activityDomain = ARIAContextPayload.ActivityDomain(
            steps3DayAvg: steps3,
            activeCalories3DayAvg: activityCalories
        )
        let chronotypeDomain: ARIAContextPayload.ChronotypeDomain = {
            let nights = store.health.sleepData.compactMap { entry -> CircadianRhythm.Night? in
                guard let onset = entry.onset, let wake = entry.wake, wake > onset else { return nil }
                return CircadianRhythm.Night(onset: onset, wake: wake, asleepHours: entry.totalHours)
            }.sorted { $0.wake < $1.wake }
            guard let phase = CircadianRhythm.phase(from: nights) else {
                return ARIAContextPayload.ChronotypeDomain(
                    typicalSleepOnset: nil,
                    typicalWakeTime: nil,
                    consistencyScore: nil
                )
            }
            return ARIAContextPayload.ChronotypeDomain(
                typicalSleepOnset: Self.clockLabel(phase.onsetHour),
                typicalWakeTime: Self.clockLabel(phase.wakeHour),
                consistencyScore: phase.confidence
            )
        }()
        let todayStats = HealthKitManager.shared.todayStats
        let agingSnap = AgingBridge.snapshot(
            age: store.profile.userProfile.age,
            sexFemale: store.profile.userProfile.biologicalSex == .female ? true
                : store.profile.userProfile.biologicalSex == .male ? false : nil,
            stats: todayStats
        )
        let bodyDomain = ARIAContextPayload.BodyDomain(
            weightKg: store.profile.userProfile.weight,
            weightTrendKg: nil,
            bodyFatPct: nil,
            vo2Max: todayStats.flatMap { $0.vo2Max > 0 ? $0.vo2Max : nil }
        )
        let nutritionDomain = ARIAContextPayload.NutritionDomain(
            caloriesIn3DayAvg: todayStats.map { Double($0.totalCalories) },
            proteinG3DayAvg: todayStats.map { $0.protein },
            hydrationMl3DayAvg: todayStats.map { HydrationEngine.milliliters(fromGlasses: $0.water) },
            calorieTarget: 2600
        )
        let medicationLayer = applyMedicationLayer(query: query)
        let profileDomain = ARIAContextPayload.ProfileDomain(
            primaryGoal: store.profile.userProfile.fitnessGoals.first?.rawValue,
            experienceLevel: store.profile.userProfile.experienceLevel.rawValue,
            coachingStyle: store.profile.userProfile.coachingStyle.rawValue,
            constraints: context.constraints + clinicalConstraintLines(),
            adaptiveTrainingModel: {
                let model = store.profile.userProfile.coachingPersonality.adaptiveTrainingModel
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                return model.isEmpty ? nil : model
            }()
        )
        let progressDomain = ARIAContextPayload.ProgressDomain(
            workoutsCompleted30d: workouts30d > 0 ? workouts30d : nil,
            newPersonalRecords: store.health.personalRecords.isEmpty ? nil : store.health.personalRecords.count,
            trainingLoadTrend: workouts30d >= 3 ? "steady" : nil,
            recoveryConsistencyDelta: nil
        )
        let cyclePhaseDirective: String? = {
            let domain = CyclePhaseCoachingDirective.classifyDomain(from: query ?? "")
            let snap = MenstrualHealthStore.shared.snapshot
            if snap.trackingEnabled, snap.lifeStage != .cycling {
                let text = CyclePhaseCoachingDirective.directive(
                    for: snap.phase,
                    domain: domain,
                    confidence: snap.confidence,
                    ovulationMethod: nil,
                    lifeStage: snap.lifeStage,
                    physiologySignal: snap.physiologySignal
                )
                return text.isEmpty ? nil : text
            }
            guard let phaseTag = context.lifestyleTags.first(where: { $0.hasPrefix("cycle_phase:") }) else {
                return nil
            }
            let phaseRaw = String(phaseTag.dropFirst("cycle_phase:".count))
            guard let phase = MenstrualPhase(rawValue: phaseRaw), phase != .unknown else { return nil }
            let confidence: Double = {
                if snap.trackingEnabled, snap.phase == phase, snap.confidence > 0 {
                    return snap.confidence
                }
                if let tag = context.lifestyleTags.first(where: { $0.hasPrefix("cycle:confidence:") }),
                   let pct = Int(tag.dropFirst("cycle:confidence:".count)) {
                    return Double(pct) / 100.0
                }
                return 0.45
            }()
            let method = snap.trackingEnabled && snap.phase == phase ? snap.ovulationMethod : nil
            let text = CyclePhaseCoachingDirective.directive(
                for: phase,
                domain: domain,
                confidence: confidence,
                ovulationMethod: method,
                lifeStage: snap.lifeStage,
                physiologySignal: snap.physiologySignal
            )
            return text.isEmpty ? nil : text
        }()
        // Life Context — Reminders counts, shared-conversation facts, and the
        // Life Ops digest. Built fresh for this payload and never written
        // into `context`. On-device ARIA reads it; AriaOnDeviceHealthPolicy
        // strips it before /ai/chat.
        let digest = LifeOpsBoard.digest()
        let scoutTags = lastHealthScout?.ariaTags ?? []
        let lifeContextTags = RemindersManager.shared.ariaTags
            + MessageContextStore.shared.ariaTags()
            + digest.ariaTags
            + scoutTags
        var lifeContextPatterns = MessageContextStore.shared.contextBrief()
            .map { [AriaOnDeviceHealthPolicy.lifeContextBriefPrefix + $0] } ?? []
        if let ops = digest.spokenLine {
            lifeContextPatterns.append(AriaOnDeviceHealthPolicy.lifeOpsBriefPrefix + ops)
        }
        let lifestyleDomain = ARIAContextPayload.LifestyleDomain(
            tags: context.lifestyleTags + lifeContextTags,
            recentPatterns: patterns + lifeContextPatterns,
            goals: context.currentGoals,
            cyclePhaseDirective: cyclePhaseDirective
        )
        let agingDomain = ARIAContextPayload.AgingDomain(
            chronologicalAgeYears: agingSnap.chronologicalAge,
            biologicalAgeYears: agingSnap.biologicalAge,
            fitnessAgeYears: agingSnap.fitnessAge,
            vascularAgeYears: agingSnap.vascularAge,
            autonomicAgeYears: agingSnap.autonomicAge,
            deltaYears: agingSnap.deltaYears,
            confidence: agingSnap.confidence,
            sources: agingSnap.sources,
            state: agingSnap.state.rawValue
        )
        return ARIAContextPayload(
            timestamp: iso.string(from: Date()),
            sleep: sleepDomain,
            readiness: readinessDomain,
            training: trainingDomain,
            activity: activityDomain,
            chronotype: chronotypeDomain,
            body: bodyDomain,
            nutrition: nutritionDomain,
            profile: profileDomain,
            progress: progressDomain,
            lifestyle: lifestyleDomain,
            aging: agingDomain,
            clinicalData: clinicalDomain(),
            medicationLayer: medicationLayer.isEmpty ? nil : medicationLayer,
            conversation: store.conversationContextPayload()
        )
    }

    private func clinicalDomain() -> ARIAContextPayload.ClinicalDataDomain? {
        guard HealthKitManager.shared.hasStructuredRecordsAccess,
              let summary = HealthKitManager.shared.clinicalSummary,
              summary.hasData else { return nil }
        let domain = summary.ariaDomain()
        return domain.isEmpty ? nil : domain
    }

    private func clinicalConstraintLines() -> [String] {
        guard HealthKitManager.shared.hasStructuredRecordsAccess,
              let summary = HealthKitManager.shared.clinicalSummary else { return [] }
        return summary.ariaConstraintLines()
    }

    /// First-connect tags so ARIA sees Health from the start, not only Medicine.
    func applyHealthConnectTags(
        bloodType: String?,
        hasClinical: Bool,
        clinicalCount: Int
    ) {
        context.lifestyleTags = HealthKitAuthorizationPlan.healthConnectTags(
            existing: context.lifestyleTags,
            bloodType: bloodType,
            hasClinical: hasClinical,
            clinicalCount: clinicalCount
        )
    }

    /// Resolve Health + saved + mentioned names against the federal catalog.
    /// Mutates in-memory tags only — same as cross-zone. Not persisted.
    @discardableResult
    func applyMedicationLayer(query: String? = nil) -> MedicationContextLayer {
        guard MedicationPharmacy.shareWithAria else {
            context.constraints.removeAll { $0.hasPrefix("med:") }
            context.lifestyleTags.removeAll { $0.hasPrefix("med_") }
            return .empty
        }
        let healthNames: [String]
        if HealthKitManager.shared.hasStructuredRecordsAccess,
           let summary = HealthKitManager.shared.clinicalSummary {
            healthNames = summary.ariaDomain().medications
        } else {
            healthNames = []
        }
        let layer = MedicationContext.resolve(
            query: query,
            healthNames: healthNames,
            savedNames: MedicationPharmacy.savedNames()
        )
        context.constraints.removeAll { $0.hasPrefix("med:") }
        for line in layer.constraintLines where !context.constraints.contains(line) {
            context.constraints.append(line)
        }
        context.lifestyleTags.removeAll { $0.hasPrefix("med_") }
        context.lifestyleTags.append(contentsOf: layer.tags)
        context.lifestyleTags = Array(Set(context.lifestyleTags)).sorted()
        return layer
    }

    func buildRichContext(from store: AppStore) -> AriaRichContext {
        let domain = buildARIAContext(from: store)
        var metrics: [String: Double] = [
            "readiness": Double(store.health.readiness.overall),
            "hrv": Double(store.health.dailyMetrics.hrv),
            "resting_hr": Double(store.health.dailyMetrics.restingHR),
            "deep_sleep_min": Double(store.health.dailyMetrics.deepSleep),
            "recovery_score": Double(store.health.readiness.recoveryScore),
        ]
        // Omitted, not 0, when last night was not measured.
        if let night = SleepData.lastNight(in: store.health.sleepData) {
            metrics["sleep_score"] = Double(night.score)
        }
        var constraints = domain.profile.constraints
        let engagement = min(1, max(0, Double(context.relationshipLevel) / 10.0))
        constraints.append(
            AriaSoulStore.shared.liveDirective(
                experience: store.profile.userProfile.experienceLevel.rawValue,
                goals: store.profile.userProfile.fitnessGoals.map(\.rawValue) + store.profile.userProfile.fitnessGoals.map(\.label),
                engagement: engagement
            )
        )
        constraints.append(contentsOf: ForgeConditionAdaptation.constraints(
            store.profile.userProfile.lifestyleProfile.healthConstraints,
            freeform: store.profile.userProfile.lifestyleProfile.healthNote
        ))
        constraints.append(contentsOf: ForgeConditionAdaptation.coachingAcrossLife(
            store.profile.userProfile.lifestyleProfile.healthConstraints,
            freeform: store.profile.userProfile.lifestyleProfile.healthNote
        ))
        let coach = ForgeConditionAdaptation.coachLine(store.profile.userProfile.lifestyleProfile.healthConstraints)
        if !coach.isEmpty { constraints.append(coach) }
        return AriaRichContext(
            userId: context.userId,
            lifestyleTags: domain.lifestyle.tags,
            goals: domain.lifestyle.goals,
            constraints: constraints,
            recentPatterns: domain.lifestyle.recentPatterns,
            recentMetrics: metrics,
            relationshipLevel: context.relationshipLevel,
            timestamp: domain.timestamp
        )
    }

    func applyObservedContext(_ payload: ARIAContextPayload) {
        lastObservedContext = payload
    }

    /// Health Scout gap report. On-device ARIA reads it; remote strip drops
    /// every `scout_gap:` tag before `/ai/chat`.
    /// CloudKit private DB is the two-way sync for a new phone. Forge
    /// servers never see this envelope.
    func persistContinuity(learner: HealthIngestLearner, scout: HealthScoutReport) {
        let envelope = HealthContinuityEnvelope.make(learner: learner, scout: scout)
        if let data = try? JSONEncoder().encode(envelope) {
            defaults.set(data, forKey: continuityKey)
        }
        HealthContinuityCloud.save(envelope)
    }

    func applyHealthScout(_ report: HealthScoutReport) {
        lastHealthScout = report
        context.lifestyleTags.removeAll { $0.hasPrefix("scout_gap:") }
        context.lifestyleTags.append(contentsOf: report.ariaTags)
        if let line = report.ariaLine, !context.lastInsights.contains(where: { $0 == line }) {
            context.lastInsights.insert(line, at: 0)
        }
        persist()
    }

    /// Applies the latest daily story. The backend hands back the same
    /// cached story on every observe call until it actually rotates (see
    /// `DailyStoryPayload`), so insights are only filed into the knowledge
    /// ledger the first time a given `generatedAt` is seen — otherwise every
    /// app open within the 18-24h window would re-file the same facts.
    func applyDailyStory(_ payload: DailyStoryPayload) {
        let isNewStory = payload.generatedAt != lastDailyStory?.generatedAt
        lastDailyStory = payload
        guard isNewStory else { return }
        for insight in payload.insights {
            AriaKnowledgeLedgerStore.file(AriaKnowledgeFact(
                category: .inferences,
                kind: "daily_story:\(insight.domain)",
                summary: insight.text,
                source: "daily-story"
            ))
        }
    }

    func applyUpdates(_ updates: [String: Int]) {
        if let level = updates["relationship_level"] {
            context.relationshipLevel = min(10, max(1, level))
        }
        context.lastUpdated = Date()
        persist()
    }

    func addInsight(_ insight: String) {
        context.lastInsights.insert(insight, at: 0)
        if context.lastInsights.count > AriaContextMemory.Caps.sane.stm {
            context.lastInsights.removeLast()
        }
        context.lastUpdated = Date()
        memory = AriaContextMemory.ingest(memory, text: insight, source: "insight")
        persist()
    }

    /// User sent a turn: that is a reply to whatever ARIA just used, plus new context.
    func noteUserTurn(_ text: String) {
        if !memory.lastUsedIds.isEmpty {
            memory = AriaContextMemory.recordOutcome(memory, kind: .replied)
        }
        memory = AriaContextMemory.ingest(memory, text: text, source: "chat")
        persistMemory()
    }

    /// After ARIA speaks, remember which working-set items were on the table.
    func noteAriaUsedContext() {
        let ids = AriaContextMemory.workingSet(memory).map(\.id)
        memory = AriaContextMemory.markUsed(memory, itemIds: ids)
        persistMemory()
    }

    func noteMemoryOutcome(_ kind: AriaContextMemory.EngagementKind, itemId: String? = nil) {
        if let itemId {
            memory = AriaContextMemory.record(memory, itemId: itemId, kind: kind)
        } else {
            memory = AriaContextMemory.recordOutcome(memory, kind: kind)
        }
        persistMemory()
    }

    func editMemory(id: String, text: String) {
        memory = AriaContextMemory.edit(memory, id: id, text: text)
        persistMemory()
    }

    func deleteMemory(id: String) {
        memory = AriaContextMemory.delete(memory, id: id)
        persistMemory()
    }

    func updateProfile(
        goals: [String]? = nil,
        constraints: [String]? = nil,
        lifestyleTags: [String]? = nil
    ) {
        if let goals { context.currentGoals = goals }
        if let constraints { context.constraints = constraints }
        if let lifestyleTags {
            // Experience/level labels are owned here. Never replace the whole
            // tag set — Chat used to wipe cycle, voice, emotion, and theme tags
            // every time the tab appeared.
            let owned = ["experience:", "level:"]
            var next = context.lifestyleTags.filter { tag in
                !owned.contains { tag.hasPrefix($0) } && !lifestyleTags.contains(tag)
            }
            next.append(contentsOf: lifestyleTags)
            context.lifestyleTags = Array(Set(next)).sorted()
        }
        context.lastUpdated = Date()
        persist()
    }

    /// Sticky voice dials (voice:hype, voice:clinical, …) used by AriaVoiceEngine.
    func setVoicePreferenceTags(_ tags: [String]) {
        var next = context.lifestyleTags.filter { !$0.hasPrefix("voice:") }
        next.append(contentsOf: tags.filter { $0.hasPrefix("voice:") })
        context.lifestyleTags = Array(Set(next)).sorted()
        context.lastUpdated = Date()
        persist()
    }

    func clearVoicePreferenceTags() {
        context.lifestyleTags = context.lifestyleTags.filter { !$0.hasPrefix("voice:") }
        context.lastUpdated = Date()
        persist()
    }

    /// Quiet mode: ARIA should reduce unsolicited briefs and noise.
    func setQuietMode(_ on: Bool) {
        context.lifestyleTags = context.lifestyleTags.filter { !$0.hasPrefix("quiet_mode:") }
        if on {
            context.lifestyleTags.append("quiet_mode:true")
            context.constraints = Array(Set(context.constraints + ["quiet_mode:true"]))
        } else {
            context.constraints = context.constraints.filter { $0 != "quiet_mode:true" }
        }
        context.lastUpdated = Date()
        persist()
    }

    func clearCycleTags() {
        context.lifestyleTags = context.lifestyleTags.filter {
            !$0.hasPrefix("cycle:") && !$0.hasPrefix("cycle_phase:") && !$0.hasPrefix("cycle_day:")
                && !$0.hasPrefix("cycle_privacy:") && !$0.hasPrefix("cycle_prefer:")
                && !$0.hasPrefix("cycle:prefer:") && !$0.hasPrefix("cycle:period_feedback")
                && !$0.hasPrefix("cycle:recovery_pref:")
        }
        context.constraints.removeAll { $0.hasPrefix("cycle_period_learn:") }
        context.recentPatterns = context.recentPatterns.filter { !$0.hasPrefix("cycle:") }
        context.lastUpdated = Date()
        persist()
    }

    /// Inject continuously learned period-end coaching preferences for ARIA.
    func applyPeriodCoachingPreferences(_ prefs: PeriodCoachingPreferences) {
        var tags = context.lifestyleTags.filter {
            !$0.hasPrefix("cycle:prefer:")
                && !$0.hasPrefix("cycle:period_feedback")
                && !$0.hasPrefix("cycle:recovery_pref:")
        }
        tags.append(contentsOf: prefs.ariaTags)
        context.lifestyleTags = Array(Set(tags)).sorted()

        context.constraints.removeAll { $0.hasPrefix("cycle_period_learn:") }
        let directive = prefs.coachingDirective
        if !directive.isEmpty {
            context.constraints.append("cycle_period_learn:\(directive)")
        }
        context.lastUpdated = Date()
        persist()
    }

    func clearPartnerCycleTags() {
        context.lifestyleTags = context.lifestyleTags.filter {
            !$0.hasPrefix("partner_cycle:") && !$0.hasPrefix("partner_phase:") && !$0.hasPrefix("partner_day:")
                && !$0.hasPrefix("partner_name:") && !$0.hasPrefix("support_cycle:")
        }
        context.recentPatterns = context.recentPatterns.filter {
            !$0.hasPrefix("partner_cycle:") && !$0.hasPrefix("support_cycle:")
        }
        context.lastUpdated = Date()
        persist()
    }

    /// Ensure cycle privacy + ARIA analyst contract are available to the model.
    func ensureCycleAnalystDirective() {
        if !context.constraints.contains(where: { $0.hasPrefix("cycle_analyst:") }) {
            context.constraints.append("cycle_analyst:understand_evaluate_teach")
        }
        // Keep privacy directive as insight once
        if !context.lastInsights.contains(where: { $0.contains("CYCLE PRIVACY") }) {
            addInsight(CyclePrivacy.ariaDirective)
        }
        if !context.lastInsights.contains(where: { $0.contains("Understand → Evaluate → Teach") }) {
            addInsight(CycleAriaAnalyst.systemDirective)
        }
    }

    func applyCycleSnapshot(_ snap: MenstrualCycleSnapshot) {
        guard snap.trackingEnabled else {
            clearCycleTags()
            return
        }
        ensureCycleAnalystDirective()
        var tags = context.lifestyleTags.filter {
            !$0.hasPrefix("cycle:") && !$0.hasPrefix("cycle_phase:") && !$0.hasPrefix("cycle_day:")
                && !$0.hasPrefix("cycle_privacy:")
        }
        tags.append("cycle:enabled")
        tags.append("cycle_phase:\(snap.phase.rawValue)")
        if let day = snap.dayInCycle {
            tags.append("cycle_day:\(day)")
        }
        tags.append("cycle:confidence:\((snap.confidence * 100).forgeTruncatedInt)")
        tags.append("cycle:quality:\(snap.dataQuality)")
        tags.append("cycle:data_grade:\(MenstrualHealthStore.shared.lastEvaluation.qualityGrade.rawValue)")
        // Explicit privacy contract in context so any processor sees the boundary.
        tags.append("cycle_privacy:coaching_only")
        tags.append("cycle_privacy:never_sell")
        tags.append("cycle_privacy:user_controlled")
        if snap.recommendRecoveryBias {
            tags.append("cycle:recovery_bias")
        }
        if snap.isCurrentlyBleeding {
            tags.append("cycle:bleeding")
        }
        tags.append("cycle:goal:\(snap.cycleGoal?.rawValue ?? "general")")
        tags.append("cycle:lifestyle:\(MenstrualHealthStore.shared.settings.lifestyleGoal.rawValue)")
        if let tww = snap.twwDaysElapsed {
            tags.append("cycle:tww_day:\(tww)")
        }
        if let fertile = snap.fertileScore {
            tags.append("cycle:fertile_score:\(fertile)")
        }
        if let condition = snap.condition, condition != .none {
            tags.append("cycle:condition:\(condition.rawValue)")
            let guidance = condition.ariaGuidance
            if !guidance.isEmpty,
               !context.constraints.contains(where: { $0.hasPrefix("cycle_condition_context:") }) {
                context.constraints.append("cycle_condition_context:\(guidance)")
            }
        } else {
            context.constraints.removeAll { $0.hasPrefix("cycle_condition_context:") }
        }
        context.lifestyleTags = Array(Set(tags)).sorted()

        var patterns = context.recentPatterns.filter { !$0.hasPrefix("cycle:") }
        patterns.append("cycle:\(snap.phase.rawValue)")
        if let note = snap.insights.first {
            context.lastInsights.insert("Cycle: \(note)", at: 0)
            if context.lastInsights.count > 15 {
                context.lastInsights = Array(context.lastInsights.prefix(15))
            }
        }
        context.recentPatterns = Array(patterns.suffix(12))
        context.lastUpdated = Date()
        persist()
    }

    func applyPartnerCycleSnapshot(
        _ snap: MenstrualCycleSnapshot,
        partnerName: String,
        relationshipLabel: String,
        role: CycleSupportRole = .other
    ) {
        var settings = PartnerCycleSettings.default
        settings.enabled = true
        settings.consentAcknowledged = true
        settings.shareWithAria = false
        settings.partnerName = partnerName
        settings.relationshipLabel = relationshipLabel
        settings.supportRole = role
        applySupportedPeople([(SupportedPerson.make(settings: settings), snap)])
    }

    /// Each consented person ARIA may mention, with their own role.
    /// Never flattens a daughter through a partner lens.
    func applySupportedPeople(_ people: [(SupportedPerson, MenstrualCycleSnapshot)]) {
        var tags = context.lifestyleTags.filter {
            !$0.hasPrefix("partner_cycle:") && !$0.hasPrefix("partner_phase:") && !$0.hasPrefix("partner_day:")
                && !$0.hasPrefix("partner_name:") && !$0.hasPrefix("support_cycle:")
        }
        guard !people.isEmpty else {
            clearPartnerCycleTags()
            return
        }

        tags.append("support_cycle:count:\(people.count)")
        for (index, pair) in people.enumerated() {
            let person = pair.0
            let snap = pair.1
            let role = person.role
            let name = person.displayName
            let safeName = name
                .lowercased()
                .replacingOccurrences(of: " ", with: "_")
                .prefix(24)
            tags.append("support_cycle:\(index):role:\(role.rawValue)")
            tags.append("support_cycle:\(index):phase:\(snap.phase.rawValue)")
            tags.append("support_cycle:\(index):stage:\(snap.stage.rawValue)")
            if !safeName.isEmpty {
                tags.append("support_cycle:\(index):name:\(safeName)")
            }
            tags.append("support_cycle:\(index):rel:\(person.settings.relationshipLabel.lowercased().replacingOccurrences(of: " ", with: "_"))")
            if snap.periodEndConfirmed {
                tags.append("support_cycle:\(index):period_confirmed_finished")
            }
        }

        // Active / most relevant person keeps the legacy partner_cycle:* tags
        // so older prompt paths still see one current human without inventing
        // a romantic frame for everyone.
        let active = people.first(where: { $0.0.id == MenstrualHealthStore.shared.selectedPersonId }) ?? people[0]
        let snap = active.1
        let role = active.0.role
        let partnerName = active.0.displayName
        tags.append("partner_cycle:enabled")
        tags.append("partner_phase:\(snap.phase.rawValue)")
        if let day = snap.dayInCycle {
            tags.append("partner_day:\(day)")
        }
        let safeName = partnerName
            .lowercased()
            .replacingOccurrences(of: " ", with: "_")
            .prefix(24)
        if !safeName.isEmpty {
            tags.append("partner_name:\(safeName)")
        }
        tags.append("partner_cycle:rel:\(active.0.settings.relationshipLabel.lowercased().replacingOccurrences(of: " ", with: "_"))")
        tags.append("partner_cycle:role:\(role.rawValue)")
        tags.append("partner_cycle:confidence:\((snap.confidence * 100).forgeTruncatedInt)")
        tags.append("partner_cycle:stage:\(snap.stage.rawValue)")
        if snap.periodEndConfirmed {
            tags.append("partner_cycle:period_confirmed_finished")
        }
        if let since = snap.daysSincePeriodEnd, since <= 3 {
            tags.append("partner_cycle:days_since_period_end:\(since)")
        }
        context.lifestyleTags = Array(Set(tags)).sorted()

        var patterns = context.recentPatterns.filter {
            !$0.hasPrefix("partner_cycle:") && !$0.hasPrefix("support_cycle:")
        }
        patterns.append("partner_cycle:\(snap.phase.rawValue)")
        if people.count > 1 {
            patterns.append("support_cycle:multi:\(people.count)")
        }
        context.recentPatterns = Array(patterns.suffix(12))

        let roster = people.map { pair in
            let who: String = {
                switch pair.0.role {
                case .child: return "Daughter/child"
                case .romantic: return "Partner"
                case .family: return "Family member"
                case .friend: return "Friend"
                case .other: return "Supported person"
                }
            }()
            return "\(who) (\(pair.0.displayName)) cycle phase: \(pair.1.phase.label)"
                + (pair.1.dayInCycle.map { " day \($0)" } ?? "")
        }.joined(separator: ". ")
        context.lastInsights.insert(roster + ".", at: 0)
        if context.lastInsights.count > 15 {
            context.lastInsights = Array(context.lastInsights.prefix(15))
        }
        context.lastUpdated = Date()
        persist()
    }

    /// Persists preferred narrative training theme on lifestyle tags.
    func setTrainingTheme(_ theme: AriaTrainingTheme) {
        var tags = context.lifestyleTags.filter { !$0.hasPrefix("training_theme:") }
        tags.append(theme.lifestyleTag)
        context.lifestyleTags = Array(Set(tags)).sorted()
        if theme != .classic {
            context.recentPatterns = context.recentPatterns.filter { !$0.hasPrefix("theme:") }
            context.recentPatterns.append("theme:\(theme.rawValue)")
            if context.recentPatterns.count > 12 {
                context.recentPatterns = Array(context.recentPatterns.suffix(12))
            }
        }
        context.lastUpdated = Date()
        persist()
    }

    var trainingTheme: AriaTrainingTheme {
        AriaThemeResolver.detectFromTags(context.lifestyleTags) ?? .classic
    }

    func replaceMemory(_ snap: AriaContextMemory.Snapshot) {
        memory = snap
        persistMemory()
    }

    /// Seeds ARIA's living model from the finished onboarding interview.
    /// Answers land in the on-device context store so Settings can show them.
    func seedFromOnboarding(
        name: String,
        goals: [String],
        experienceLevel: String,
        preferredWorkouts: [String],
        coachingStyle: String,
        healthConnected: Bool,
        lifestyleTags: [String] = [],
        constraints: [String] = [],
        trainingTheme: AriaTrainingTheme = .classic,
        sleepNote: String? = nil,
        hobbyNotes: [String] = [],
        peopleNote: String? = nil,
        moodNote: String? = nil
    ) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        context.currentGoals = goals
        var tags: [String] = [
            "onboarding:complete",
            "experience:\(experienceLevel)",
            "coach:\(coachingStyle)",
            healthConnected ? "healthkit:connected" : "healthkit:pending",
        ]
        tags.append(contentsOf: preferredWorkouts.prefix(4).map { "likes:\($0)" })
        tags.append(contentsOf: lifestyleTags)
        tags.append(trainingTheme.lifestyleTag)
        context.lifestyleTags = Array(Set(tags)).sorted()
        context.constraints = constraints
        context.recentPatterns = ["first_session_setup"]
        if trainingTheme != .classic {
            context.recentPatterns.append("theme:\(trainingTheme.rawValue)")
        }
        if constraints.contains(where: { $0.contains("guidance_only") }) {
            context.recentPatterns.append("guidance_only_coaching")
        }
        if !trimmed.isEmpty {
            var insight = "Met \(trimmed) during onboarding interview — coaching style \(coachingStyle), focus on \(goals.first ?? "general fitness")."
            if trainingTheme != .classic {
                insight += " Training theme: \(trainingTheme.label)."
            }
            context.lastInsights = [insight]
        } else {
            context.lastInsights = [
                "First connection established — coaching style \(coachingStyle)."
            ]
        }
        if !constraints.isEmpty {
            context.lastInsights.insert(
                "Coach boundaries set from onboarding: \(constraints.prefix(4).joined(separator: ", ")).",
                at: 0
            )
        }
        context.relationshipLevel = max(context.relationshipLevel, 2)
        context.lastUpdated = Date()
        ingestOnboardingMemory(
            goals: goals,
            sleepNote: sleepNote,
            hobbyNotes: hobbyNotes,
            peopleNote: peopleNote,
            moodNote: moodNote,
            workouts: preferredWorkouts
        )
        persist()
    }

    private func ingestOnboardingMemory(
        goals: [String],
        sleepNote: String?,
        hobbyNotes: [String],
        peopleNote: String?,
        moodNote: String?,
        workouts: [String]
    ) {
        var snap = memory
        for goal in goals where !goal.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            snap = AriaContextMemory.ingest(
                snap,
                text: "Goal: \(goal)",
                source: "onboarding",
                domainOverride: .goals
            )
        }
        if let sleepNote, !sleepNote.isEmpty {
            snap = AriaContextMemory.ingest(
                snap,
                text: sleepNote,
                source: "onboarding",
                domainOverride: .sleepDreams
            )
        }
        for hobby in hobbyNotes where !hobby.isEmpty {
            snap = AriaContextMemory.ingest(
                snap,
                text: "Hobby: \(hobby)",
                source: "onboarding",
                domainOverride: .lifestyleHobbies
            )
        }
        for workout in workouts.prefix(4) where !workout.isEmpty {
            snap = AriaContextMemory.ingest(
                snap,
                text: "Likes training: \(workout)",
                source: "onboarding",
                domainOverride: .lifestyleHobbies
            )
        }
        if let peopleNote, !peopleNote.isEmpty {
            snap = AriaContextMemory.ingest(
                snap,
                text: peopleNote,
                source: "onboarding",
                domainOverride: .people
            )
        }
        if let moodNote, !moodNote.isEmpty {
            snap = AriaContextMemory.ingest(
                snap,
                text: moodNote,
                source: "onboarding",
                domainOverride: .moodMentality
            )
        }
        memory = snap
    }

    /// Pushes live Lifestyle tab signals + deep habits into ARIA's living context.
    /// DeepHabits are the companion layer: cue → routine → cost, derived from
    /// the same signals Lifestyle renders, so ARIA and the page tell one story.
    func syncLifestyleSignals(
        metrics: LifestyleMetrics,
        stats: DailyHealthStats?,
        recommendations: [AIRecommendation],
        loggedMeals: [MealLog],
        markers: [FakeLifestyleMarker] = [],
        social: [FakeSocialEvent] = [],
        sleepNights: [SleepData] = []
    ) {
        var tags: [String] = [
            "qol:\(metrics.qualityOfLifeScore)",
            "stress:\(metrics.stressLevel.rawValue.lowercased())",
            "nutrition_score:\(metrics.nutritionScore)",
        ]
        // 0 is the "no sleep pillar" fallback, not a measured score.
        if metrics.sleepQuality > 0 {
            tags.append("sleep_quality:\(metrics.sleepQuality)")
        }
        if let snap = QualityOfLifeLivingStore.load() {
            tags.append("qol:band:\(snap.qualityBand.rawValue)")
            if snap.confidence > 0 {
                tags.append(String(format: "qolconf:%.2f", snap.confidence))
            }
            for driver in snap.drivers.prefix(2) {
                let slug = driver.lowercased().replacingOccurrences(of: " ", with: "_")
                tags.append("qol:driver:\(slug)")
            }
            for missing in snap.missingPillars.prefix(3) {
                let slug = missing.lowercased().replacingOccurrences(of: " ", with: "_")
                tags.append("qol:missing:\(slug)")
            }
            for (key, value) in snap.pillarScores {
                tags.append("qol:pillar:\(key):\(value)")
            }
        }
        tags.append(contentsOf: QualityOfLifeLivingStore.livingTags())
        tags.append(contentsOf: PeopleDirectoryStore.load().ariaTags)

        if let stats {
            tags.append("protein:\(stats.protein.forgeTruncatedInt)g")
            tags.append("steps:\(stats.steps)")
            let glasses = stats.water.forgeRoundedInt
            let need = HydrationEngine.glasses(
                fromMilliliters: HydrationEngine.targetMilliliters(weightKilograms: nil)
            ).forgeRoundedInt
            tags.append("hydration:\(glasses)/\(need)")
            if stats.hrv > 0, stats.hrv < 40 { tags.append("recovery:low") }
            if stats.protein < 120 { tags.append("protein:deficit") }
            if stats.sleepHours < 7 { tags.append("sleep:deficit") }
            if stats.steps < 6000 { tags.append("movement:low") }
        }
        if !loggedMeals.isEmpty {
            tags.append("meals_logged:\(loggedMeals.count)")
        }

        var patterns = context.recentPatterns.filter { !$0.hasPrefix("lifestyle:") }
        for rec in recommendations.prefix(3) {
            patterns.append("lifestyle:\(rec.title)")
        }
        // Deep habit → ARIA: keep the top habit's loop in tags/patterns so Bedrock sees it,
        // and store the full structs for the local human companion path.
        // Sleep nights live on AppStore, not HealthKitManager. Callers that have
        // them pass `sleepNights`; otherwise HabitEngine still has sleepAverage.
        let sleepVariance: Int? = {
            guard sleepNights.count >= 3 else { return nil }
            let hours = sleepNights.prefix(7).map { $0.totalHours }
            guard let maxH = hours.max(), let minH = hours.min() else { return nil }
            return ((maxH - minH) * 60).forgeTruncatedInt
        }()
        let habitSignals = HabitSignals(
            sleepAverage: metrics.sleepAverage,
            sleepVarianceMinutes: sleepVariance,
            hrv: stats?.hrv,
            hrvBaseline: lastObservedContext?.readiness.hrv30DayBaseline,
            steps: stats?.steps ?? metrics.dailySteps,
            protein: stats?.protein ?? 0,
            waterGlasses: stats?.water ?? 0,
            totalCalories: stats?.totalCalories ?? 0,
            markers: markers,
            social: social,
            nightsAvailable: sleepNights.count,
            qualityOfLifeScore: metrics.qualityOfLifeScore
        )
        let habits = HabitEngine.analyze(habitSignals)
        context.deepHabits = habits
        tags.append(contentsOf: HabitEngine.lifestyleTags(for: habits))
        patterns.append(contentsOf: habits.map { "habit_loop:\($0.id):\($0.cue) → \($0.cost)" })
        if AriaGuidancePolicy.shouldRemindOnOrdinaryTurn(turnIndex: lastObservedContext?.conversation?.totalTurns ?? 0),
           let line = HabitEngine.companionLine(for: habits) {
            context.lastInsights.insert(line, at: 0)
            if context.lastInsights.count > 15 { context.lastInsights = Array(context.lastInsights.prefix(15)) }
        }
        let habitConstraints = HabitEngine.constraints(for: habits)
        context.recentPatterns = Array(patterns.suffix(12))
        let owned = ["qol:", "stress:", "nutrition_score:", "sleep_quality:", "protein:", "steps:", "hydration:", "recovery:", "sleep:", "movement:", "meals_logged:", "habit_", "living:", "people:"]
        var merged = context.lifestyleTags.filter { tag in
            !owned.contains { tag.hasPrefix($0) }
        }
        merged.append(contentsOf: tags)
        context.lifestyleTags = Array(Set(merged)).sorted()
        context.constraints.removeAll { $0.hasPrefix("habit:") }
        for hc in habitConstraints where !context.constraints.contains(hc) {
            context.constraints.append(hc)
        }
        if context.constraints.count > 40 {
            context.constraints = Array(context.constraints.suffix(40))
        }
        context.lastUpdated = Date()
        persist()
    }

    func shouldBeProactive() -> Bool {
        context.relationshipLevel >= 2
    }

    /// Interview / What I Know living character → ARIA tags. Closed chips only.
    /// Replaces the `living:` family so Dummy can answer who they are without a model call.
    func applyLivingCharacterTags(_ incoming: [String]) {
        let next = incoming.filter { $0.hasPrefix("living:") }
        var merged = context.lifestyleTags.filter { !$0.hasPrefix("living:") }
        merged.append(contentsOf: next)
        context.lifestyleTags = Array(Set(merged)).sorted()
        if let note = QualityOfLifePersona.livingDecisionNote(from: next) {
            context.lastInsights.insert(note, at: 0)
            if context.lastInsights.count > 15 {
                context.lastInsights = Array(context.lastInsights.prefix(15))
            }
        }
        context.lastUpdated = Date()
        persist()
    }

    /// Merge lifestyle history tags, replacing the whole family each time.
    ///
    /// Follows the filter-then-merge shape every other tag writer in this file
    /// uses: drop the prefixes we own, append the new set, dedupe, sort. Without
    /// a single owner per prefix these accumulate — a month of `place:` tags
    /// from every refresh, and ARIA reading a history that never forgets.
    /// Busy windows + classified kinds only. Drops anything that looks like a
    /// title, attendee, or notes leak before it can reach ARIA or a remote prompt.
    func applyCalendarIngestTags(_ incoming: [String]) {
        let nextIncoming = FakeCalendarPack.sanitizeTags(incoming)
        var tags = context.lifestyleTags.filter { !$0.hasPrefix("calendar:") }
        tags.append(contentsOf: nextIncoming)
        context.lifestyleTags = Array(Set(tags)).sorted()
        context.lastUpdated = Date()
        persist()
        fileCalendarFacts(nextIncoming)
    }

    /// File sortable lifestyle assets into the Events vault. Summaries are
    /// structured (kind + when). Titles and places never leave the asset.
    func applyLifestyleAssets(_ assets: [LifestyleAsset]) {
        let headlines = LifestyleAssetIndex.sort(assets.filter(\.isHeadline))
        let facts = headlines.prefix(12).map { asset in
            AriaKnowledgeFact(
                category: .events,
                kind: asset.kind.rawValue,
                summary: asset.structuredSummary,
                source: "calendar"
            )
        }
        AriaKnowledgeLedgerStore.replace(category: .events, source: "calendar", with: facts)
    }

    func fileSpoken(_ text: String, source: String = "chat") {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        AriaKnowledgeLedgerStore.file(AriaKnowledgeFact(
            category: .weSpokeAbout,
            kind: "chat",
            summary: "You said: \(trimmed)",
            source: source
        ))
        if let days = SpokenEventParser.daysUntilWedding(in: trimmed) {
            AriaKnowledgeLedgerStore.file(AriaKnowledgeFact(
                category: .weSpokeAbout,
                kind: "wedding",
                summary: "Wedding in \(days) day\(days == 1 ? "" : "s") — you told me.",
                source: source
            ))
            let plan = EventTrainingPolicy.weddingPlan(daysUntil: days)
            AriaKnowledgeLedgerStore.file(AriaKnowledgeFact(
                category: .inferences,
                kind: "wedding_training",
                summary: plan.reason,
                source: source
            ))
            var tags = context.lifestyleTags.filter { !$0.hasPrefix("calendar:horizon:wedding:") }
            tags.append("calendar:horizon:wedding:\(days)")
            context.lifestyleTags = FakeCalendarPack.sanitizeTags(tags)
            persist()
        }
    }

    private func fileCalendarFacts(_ tags: [String]) {
        let kinds = FakeCalendarPack.kinds(fromTags: tags)
        let horizon = EventTrainingPolicy.parseHorizon(tags)
        var facts: [AriaKnowledgeFact] = []
        if !kinds.isEmpty {
            facts.append(AriaKnowledgeFact(
                category: .otherData,
                kind: "calendar_week",
                summary: "This week: \(kinds.map(\.spokenLabel).joined(separator: ", ")).",
                source: "calendar"
            ))
        }
        for item in horizon {
            facts.append(AriaKnowledgeFact(
                category: .otherData,
                kind: "calendar_horizon",
                summary: "Upcoming \(item.kind) in \(item.days) day\(item.days == 1 ? "" : "s").",
                source: "calendar"
            ))
        }
        if let wedding = horizon.first(where: { $0.kind == "wedding" }) {
            facts.append(AriaKnowledgeFact(
                category: .inferences,
                kind: "wedding_training",
                summary: EventTrainingPolicy.weddingPlan(daysUntil: wedding.days).reason,
                source: "calendar"
            ))
        }
        // Always replace so a cleared week does not leave stale other-data facts.
        AriaKnowledgeLedgerStore.replace(
            category: .otherData,
            source: "calendar",
            with: facts.filter { $0.category == .otherData }
        )
        for fact in facts where fact.category == .inferences {
            AriaKnowledgeLedgerStore.file(fact)
        }
    }

    func applyLifestyleHistoryTags(_ incoming: [String]) {
        let owned = ["place:", "social:", "lastnight:", "routine:", "persona:", "felt:", "story:"]
        var tags = context.lifestyleTags.filter { tag in
            !owned.contains { tag.hasPrefix($0) }
        }
        tags.append(contentsOf: incoming)
        context.lifestyleTags = Array(Set(tags)).sorted()
    }

    func refreshProactiveInsight(from store: AppStore) {
        guard shouldBeProactive() else {
            lastProactiveInsight = nil
            return
        }
        let readiness = store.health.readiness.overall
        let cycleStore = MenstrualHealthStore.shared
        let day = Calendar.current.ordinality(of: .day, in: .year, for: Date()) ?? 1
        let salt = UInt64(day * 31 + readiness + context.relationshipLevel * 7)

        // Emotional continuity: if last turn was emotional, check in humanly.
        if let emotionTag = context.lifestyleTags.first(where: { $0.hasPrefix("emotion:") && $0 != "emotion:about_other" }),
           salt % 2 == 0 {
            let raw = emotionTag.replacingOccurrences(of: "emotion:", with: "")
            if let need = AriaEmotionalNeed(rawValue: raw), need != .crisis {
                lastProactiveInsight = need == .parentingStress || context.lifestyleTags.contains("emotion:about_other")
                    ? "Still thinking about how you're supporting them — want a softer script or just a check-in?"
                    : "Last time felt heavy (\(need.label.lowercased())). Want to vent another minute, or shift to something steady?"
                return
            }
        }

        // Human relational check-ins (partner / daughter) interleave with training prompts.
        if let relational = AriaRelationalCoach.proactiveQuestion(
            userGender: store.profile.userProfile.gender,
            people: cycleStore.consentedPeople.map {
                ($0.settings, cycleStore.personSnapshots[$0.id])
            },
            readiness: readiness,
            salt: salt
        ), salt % 3 != 0 || readiness >= 60 {
            if !cycleStore.consentedPeople.isEmpty || salt % 2 == 0 {
                lastProactiveInsight = relational
                return
            }
        }

        if readiness < 55 {
            lastProactiveInsight = "You’re run down. Want an easy session today?"
        } else if readiness >= 85 {
            lastProactiveInsight = "You look ready. Want a session that uses that?"
        } else if let insight = context.lastInsights.first {
            lastProactiveInsight = "Building on last time: \(insight)"
        } else {
            lastProactiveInsight = "I've been tracking your patterns — tap to check in with ARIA."
        }
    }

    func memoryReference(for input: String) -> String? {
        guard context.relationshipLevel >= 2,
              let insight = context.lastInsights.first(where: { !$0.isEmpty }) else { return nil }
        let lower = input.lowercased()
        if lower.contains("tired") || lower.contains("recovery") || lower.contains("sleep") {
            return "Last time you felt like this, we focused on rest — \(insight)"
        }
        return nil
    }

    func persist() {
        launchPersistDeferred = false
        let generation = contextWriteState.bump()
        let snapshot = context
        lastGoodPendingContext = snapshot
        let key = storageKey
        let defaults = self.defaults
        let state = contextWriteState
        let write = {
            guard let data = try? JSONEncoder().encode(snapshot) else {
                DispatchQueue.main.async {
                    ReliabilityLog.noteFailure(.persistence, .ariaContextSave, kind: .encoding)
                }
                return
            }
            // A newer persist, or an erase, owns the file. Drop this snapshot
            // rather than writing a torn or stale copy over it.
            guard state.isCurrent(generation) else { return }
            defaults.set(data, forKey: key)
            #if DEBUG
            Self.noteContextWriteLandedForTests()
            #endif
            DispatchQueue.main.async { [weak self] in
                // A newer persist owns the pending flag. An older completion
                // must not make a background flush think nothing is waiting.
                guard let self, state.isCurrent(generation) else { return }
                self.contextWritePending = false
                self.contextPersistWork = nil
            }
        }
        contextWritePending = true
        let syncForTestHost = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        #if DEBUG
        let forceAsync = Self.forceAsyncContextPersistForTests
        #else
        let forceAsync = false
        #endif
        if syncForTestHost && !forceAsync {
            contextWriteQueue.sync(execute: write)
            contextWritePending = false
        } else {
            contextPersistWork?.cancel()
            let debounce: TimeInterval
            #if DEBUG
            debounce = Self.contextPersistDebounceForTests ?? Self.contextPersistDebounce
            Self.contextWriteHoldLock.lock()
            let held = Self.contextWritesHeldForTests
            Self.contextWriteHoldLock.unlock()
            if held {
                // Wait off the serial write queue. A held write must not block flush.
                let work = DispatchWorkItem { [contextWriteQueue] in
                    Self.awaitContextWriteReleaseForTests(timeout: 5)
                    contextWriteQueue.async(execute: write)
                }
                contextPersistWork = work
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + debounce, execute: work)
            } else {
                let work = DispatchWorkItem(block: write)
                contextPersistWork = work
                contextWriteQueue.asyncAfter(deadline: .now() + debounce, execute: work)
            }
            #else
            let work = DispatchWorkItem(block: write)
            contextPersistWork = work
            debounce = Self.contextPersistDebounce
            contextWriteQueue.asyncAfter(deadline: .now() + debounce, execute: work)
            #endif
        }
        persistMemory()
    }

    private func persistMemory() {
        let snap = memory
        memoryWriteGeneration &+= 1
        let generation = memoryWriteGeneration
        memoryWritePending = true
        memoryWriteQueue.async {
            let compacted = AriaContextMemory.compact(snap)
            _ = AriaContextMemoryStore.save(compacted)
            #if DEBUG
            Self.noteMemoryWriteLandedForTests()
            #endif
            DispatchQueue.main.async { [weak self] in
                guard let self, self.memoryWriteGeneration == generation else { return }
                self.memoryWritePending = false
            }
        }
    }
}

/// Generation stamp for ARIA context writes. Main actor bumps it; the serial
/// write queue reads it so only the latest snapshot is stored.
private final class ContextWriteState: @unchecked Sendable {
    private let lock = NSLock()
    private var generation: UInt64 = 0

    @discardableResult
    func bump() -> UInt64 {
        lock.lock()
        generation &+= 1
        let value = generation
        lock.unlock()
        return value
    }

    func isCurrent(_ value: UInt64) -> Bool {
        lock.lock()
        let current = generation == value
        lock.unlock()
        return current
    }
}

/// On-device only. Health continuity is not written to CloudKit or any server.
enum HealthContinuityCloud {
    static func save(_ envelope: HealthContinuityEnvelope) {
        _ = envelope
    }
}
