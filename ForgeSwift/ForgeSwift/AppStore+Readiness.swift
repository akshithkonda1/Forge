import Foundation
import Combine
import UIKit
import HealthKit
import ForgeCore
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Inputs for the CPU half of `refreshDailyData`. Value copies only, so the
/// work can leave the main actor.
struct DailyRefreshInput {
    var history: [WorkoutHistory]
    var now: Date
    var shouldRebuildPlan: Bool
    var workoutActive: Bool
    var trainerContext: TrainerContext?
    var readiness: ReadinessData
    var experience: ExperienceLevel
    var cycleEnabled: Bool
    var cycleLogs: [CycleDayLog]
    var cycleSettings: MenstrualTrackingSettings
    var cycleFeedback: [CyclePredictionFeedback]
    var cyclePhysiology: [CyclePhysiologySample]
    /// Read on the main actor so the off-main plan gets the cycle scale.
    var cycleTraining: MenstrualCycleSnapshot? = nil
    var hrv: Int
    var restingHR: Int
    var ingest: PreparedHealthIngest?
}

struct HomeWidgetDraft {
    var nights: [CircadianRhythm.Night]
    var recentOnsets: [Date]
    var recentSleepMinutes: [Double]
    var now: Date
    var readinessScore: Int
    var readinessHasScore: Bool
    var sleepHours: Double
    var sleepScore: Int?
    var hydrationMl: Double
    var hydrationTargetMl: Double
    var cyclePhase: String?
    var cycleDay: Int?
    var qol: Int
    var topRecommendation: String?
    var workoutName: String?
}

struct DailyRefreshComputed {
    var ranOnMainThread: Bool
    var streak: Int
    var plan: WorkoutPlan?
    var cycle: CycleRefreshComputation?
    var ingest: ProcessedHealthIngest?
}

/// Counts the publish step of one daily refresh. Tests fail if `.loading`
/// is written or `objectWillChange` fires more than once.
enum DailyRefreshTrace {
    static var loadStates: [DataLoadState] = []
    static var willChangeSends = 0

    static func reset() {
        loadStates = []
        willChangeSends = 0
    }
}

extension AppStore {

    func refreshDailyData(force: Bool = false) async {
        let previous = refreshDailyDataTail
        let task = Task { @MainActor in
            await previous?.value
            await self.executeRefreshDailyData(force: force)
        }
        refreshDailyDataTail = task
        await task.value
    }

    /// Chat's weekly sheet waits here. The flag flips only after leftover
    /// ingest, including this refresh, has finished.
    func waitUntilPrepHandoffSettled() async {
        while !prepHandoffSettled {
            await Task.yield()
            await AriaForgePrep.awaitLeftoverIngest()
        }
    }

    private func executeRefreshDailyData(force: Bool) async {
        if !force,
           health.dataLoadState == .loaded,
           let last = health.lastMetricsRefresh,
           Date().timeIntervalSince(last) < TestReadyLaunchPolicy.launchRefreshCoalesceSeconds {
            return
        }
        health.lastLifeIngestError = nil
        let hk = HealthKitManager.shared
        let seeded = await seedTestReadyHealthKitIfNeeded()
        let authorized = await hk.checkAuthorizationStatus()

        var readinessContext: ReadinessHealthContext?
        var snapshot: HealthDataSnapshot?
        if authorized {
            await hk.refreshHydration()
            readinessContext = await ForgeHealthQueries.readinessContext(store: hk.healthStore)
            snapshot = await hk.fetchRecentSnapshot()
        }

        let samples = await BiometricsObserveService.shared.samplesFromStore(self)
        let incoming = BiometricsObserveService.shared.ingestSamples(from: samples)
        let prepared = BiometricsObserveService.shared.prepareIngest(store: self, incoming: incoming)

        let cycle = MenstrualHealthStore.shared
        cycle.enableForFemaleProfileIfNeeded(gender: profile.userProfile.gender)
        if let sex = profile.userProfile.biologicalSex {
            cycle.enableForBiologicalSexIfNeeded(sex)
        }
        if cycle.settings.enabled {
            cycle.seedTestReadyCycleIfNeeded(testReady: AriaService.shouldUseTestReadyDummy)
        }

        await flushPendingWidgetWater()
        let signal = lifeSignal(after: snapshot, authorized: authorized)
        await ingestTestReadyCalendarIfNeeded()
        await RemindersManager.shared.ingestIfAuthorized()
        if TestReadyLaunchPolicy.homeWaitsForMedicationCatalog {
            await MedicationPharmacy.prepare()
        }

        let input = makeDailyRefreshInput(
            prepared: prepared,
            cycleEnabled: cycle.settings.enabled
        )
        async let computedTask = Self.computeDailyRefreshOffMain(input)
        let pack: FakeHealthPack?
        if !seeded || !signal {
            pack = await installFakeHealthPackIfNeeded(applyNow: false, hasSignal: signal)
        } else {
            pack = nil
        }
        let computed = await computedTask
        commitDailyRefresh(
            authorized: authorized,
            seeded: seeded,
            hasSignal: signal,
            readinessContext: readinessContext,
            snapshot: snapshot,
            pack: pack,
            computed: computed
        )
        await saveHomeWidgetOffMain()

        if TestReadyLaunchPolicy.homeWaitsForThirtyDayHealthQueries
            || TestReadyLaunchPolicy.homeWaitsForRemoteDashboard {
            await runBackgroundLifeHydrate(authorized: authorized)
        } else {
            scheduleBackgroundLifeHydrate(authorized: authorized)
        }
    }

    /// One main-actor assignment for the refresh. `.loading` is not published.
    func commitDailyRefresh(
        authorized: Bool,
        seeded: Bool,
        hasSignal: Bool,
        readinessContext: ReadinessHealthContext?,
        snapshot: HealthDataSnapshot?,
        pack: FakeHealthPack?,
        computed: DailyRefreshComputed
    ) {
        health.healthKitLive = authorized
        if let readinessContext {
            self.readinessHealthContext = readinessContext
        }
        if let snapshot, snapshot.hasData {
            updateMetrics(
                steps: snapshot.steps,
                activeCalories: snapshot.activeCalories,
                hrv: snapshot.hrv.map { Int($0) },
                restingHR: snapshot.restingHeartRate,
                deepSleep: nil,
                totalSleep: snapshot.sleepHours.map { Int($0 * 60) }
            )
            if let weight = profile.userProfile.weight {
                profile.userProfile.weight = weight
            }
        }
        if let pack {
            apply(pack)
        } else if seeded && hasSignal {
            health.usingTestReadyHealthPack = true
        }
        if let ingest = computed.ingest {
            _ = BiometricsObserveService.shared.applyIngest(ingest, store: self)
        }
        if let cycle = computed.cycle {
            let generation = MenstrualHealthStore.shared.installSnapshot(cycle)
            Task { @MainActor in
                let store = MenstrualHealthStore.shared
                await store.publishCycleSideEffects(cycle, generation: generation)
                // What refresh(from:) did after its recompute, before this path
                // replaced it: partner digest, ARIA tags, and a fresh read of
                // temperature, resting HR and HRV from Health (#602).
                store.recomputePartner()
                store.pushAriaTags()
                await store.refreshPhysiologyFromHealth()
            }
        }
        learnFromFirstHealthConnectIfNeeded()
        health.lastMetricsRefresh = Date()
        if !workout.isWorkoutActive, let plan = computed.plan {
            workout.todayWorkout = plan
        }
        invalidatePredictiveCoachPicture()
        dropStaleOrchestratedPredictions()
        Task { @MainActor in
            await refreshOrchestratedPredictions()
        }
        health.currentStreak = computed.streak
        DailyRefreshTrace.loadStates.append(.loaded)
        health.dataLoadState = .loaded
        DailyRefreshTrace.willChangeSends += 1
        objectWillChange.send()
        AriaLiveGroundingHub.shared.publish(from: self, force: true)
    }

    func refreshOrchestratedPredictions() async {
        orchestratedPredictionsGeneration += 1
        let generation = orchestratedPredictionsGeneration
        dropStaleOrchestratedPredictions()
        let sleepMinutes = health.dailyMetrics.totalSleep
        let iso = ISO8601DateFormatter()
        let sleepNights: [PredictiveOrchestrationRequest.SleepNightInput] = health.sleepData.prefix(14).compactMap { night -> PredictiveOrchestrationRequest.SleepNightInput? in
            guard night.totalHours > 0 else { return nil }
            let end = night.wakeTime ?? ForgeDates.parse(night.date) ?? Date()
            let start = night.bedTime ?? end.addingTimeInterval(-night.totalHours * 3600)
            return PredictiveOrchestrationRequest.SleepNightInput(
                start: iso.string(from: start),
                end: iso.string(from: end),
                asleepHours: night.totalHours
            )
        }
        let cycle = MenstrualHealthStore.shared
        // Match PredictiveCoach: luteal only when cycle sharing is on, and do
        // not treat readiness.stressLevel (100 − recovery) as a self-report.
        let isLuteal: Bool? = (cycle.settings.enabled && cycle.settings.shareWithAria)
            ? (cycle.snapshot.phase == .luteal)
            : nil
        let sessions = health.workoutHistory.compactMap { entry -> TrainingLoadModel.Session? in
            guard let date = WorkoutHistoryWindow.parseDate(entry.date) else { return nil }
            return TrainingLoadModel.Session(
                date: date,
                durationMinutes: entry.duration,
                intensityLevel: Self.strainIntensityLevel(entry.intensity)
            )
        }
        let loadPicture = TrainingLoadModel.picture(sessions: sessions)
        let todayStrain = loadPicture.days.last?.strain ?? 0
        let plannedStrain: Double = {
            guard let plan = workout.todayWorkout, !didTrainToday else { return 0 }
            return TrainingLoadModel.Session(
                date: Date(),
                durationMinutes: plan.duration,
                intensityLevel: Self.strainIntensityLevel(plan.intensity)
            ).strain
        }()
        let hrvBaseline: Int? = {
            if let personal = readinessHealthContext.hrvBaseline?.mean, personal > 0 {
                return Int(personal.rounded())
            }
            guard let base = AriaContextStore.shared.lastObservedContext?.readiness.hrv30DayBaseline,
                  base > 0 else { return nil }
            return Int(base)
        }()
        let cycleInput: PredictiveOrchestrationRequest.CycleInput? = {
            guard cycle.settings.enabled, cycle.settings.shareWithAria else { return nil }
            let lengths = Array(cycle.snapshot.recentCycleLengths.suffix(12))
            guard !lengths.isEmpty || cycle.snapshot.dayInCycle != nil else { return nil }
            return PredictiveOrchestrationRequest.CycleInput(
                cycleLengths: lengths,
                bleedDurations: [],
                dayInCycle: cycle.snapshot.dayInCycle,
                lastPeriodStart: cycle.snapshot.lastPeriodStartDayKey,
                asOfDate: cycle.snapshot.asOfDayKey,
                isBleeding: cycle.snapshot.isCurrentlyBleeding,
                hormonalContraception: cycle.settings.usesHormonalContraception
            )
        }()
        let pictureForPersona = predictiveCoachPicture()
        let hasBodySignal = health.readiness.hasScore
            || health.dailyMetrics.hrv > 0
            || health.dailyMetrics.restingHR > 0
            || health.dailyMetrics.totalSleep > 0
        let sourceStatus = Self.orchestrationSourceStatus(
            metricSources: health.metricSources,
            landedMetricSources: health.landedMetricSources,
            connectedDevices: profile.userProfile.connectedDevices,
            connectionStatuses: health.connectionStatuses,
            healthKitLive: health.healthKitLive,
            hasBodySignal: hasBodySignal
        )
        let req = PredictiveOrchestrationRequest(
            sources: Self.orchestrationGrantedSources(sourceStatus),
            sourceStatus: sourceStatus,
            neuralEnabled: !profile.quietMode,
            shadowMode: true,
            privacyLocalOnly: profile.quietMode,
            currentReadiness: health.readiness.hasScore ? health.readiness.overall : 0,
            sleepMinutes: sleepMinutes,
            sleepNeedMinutes: 480,
            hrvMs: health.dailyMetrics.hrv,
            hrvBaselineMs: hrvBaseline,
            restingHr: health.dailyMetrics.restingHR,
            restingHrBaseline: readinessHealthContext.restingHRBaseline.map { Int($0.mean.rounded()) },
            todayStrain: todayStrain,
            plannedStrain: plannedStrain,
            acwr: loadPicture.acwr,
            stressLevel: nil,
            isLutealPhase: isLuteal,
            sleepNights: sleepNights,
            cycle: cycleInput,
            learner: health.orchestratedPredictions.map {
                PredictiveOrchestrationRequest.LearnerInput(
                    tdAlpha: $0.learnerState.tdAlpha,
                    calibration: $0.learnerState.calibration
                )
            },
            characterProfile: PredictiveOrchestrationRequest.CharacterProfileInput(
                stance: pictureForPersona.working.stance.rawValue,
                experience: profile.userProfile.experienceLevel.rawValue,
                peopleEnergy: pictureForPersona.hobby.peopleEnergy.rawValue,
                preferredSurfaces: ["home", "train", "sleep", "chat"],
                quietMode: profile.quietMode
            )
        )
        let res = await AriaService.shared.orchestratePredictions(req)
        guard generation == orchestratedPredictionsGeneration else { return }
        if let res {
            let picture = predictiveCoachPicture()
            if res.agreesWithPredictiveCoach(
                predictedScore: picture.forecast.predictedScore,
                posture: picture.forecast.posture.rawValue
            ) {
                health.orchestratedPredictions = res
            } else {
                health.orchestratedPredictions = nil
            }
        } else {
            dropStaleOrchestratedPredictions()
        }
    }

    /// Ready sources are the ones whose metrics have landed. A connected
    /// provider that is only listed, or still syncing, stays held out of
    /// neural fusion until it becomes ready.
    static func orchestrationSourceStatus(
        metricSources: [String],
        landedMetricSources: [String] = [],
        connectedDevices: [String],
        connectionStatuses: [String: String] = [:],
        healthKitLive: Bool,
        hasBodySignal: Bool = false
    ) -> [String: String] {
        var status: [String: String] = [:]
        func mark(_ raw: String, as value: String) {
            let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { return }
            if let existing = status.keys.first(where: { sourceNamesMatch($0, name) }) {
                if status[existing] == "ready" { return }
                if value == "ready" || (status[existing] == "ingesting" && value != "ingesting") {
                    status[existing] = value
                }
                return
            }
            status[name] = value
        }

        for source in landedMetricSources {
            mark(source, as: "ready")
        }
        if healthKitLive {
            mark("apple-health", as: "ready")
        }
        for source in metricSources {
            mark(source, as: "ingesting")
        }
        for (provider, rawStatus) in connectionStatuses {
            mark(provider, as: orchestrationConnectionStatus(rawStatus))
        }
        for id in HealthDeviceCatalog.migrateStoredIDs(connectedDevices) {
            let name = HealthDeviceCatalog.device(matching: id)?.name ?? id
            let alreadyListed = status.keys.contains {
                sourceNamesMatch($0, name) || sourceNamesMatch($0, id)
            }
            if !alreadyListed {
                mark(id, as: "ingesting")
            }
        }
        if hasBodySignal, !status.values.contains("ready") {
            mark("apple-health", as: "ready")
        }
        return status
    }

    static func orchestrationGrantedSources(_ status: [String: String]) -> [String] {
        let ready = status.keys.filter { status[$0] == "ready" }.sorted()
        let heldOut = status.keys.filter { status[$0] != "ready" }.sorted()
        return ready + heldOut
    }

    private static func sourceNamesMatch(_ lhs: String, _ rhs: String) -> Bool {
        lhs.caseInsensitiveCompare(rhs) == .orderedSame
    }

    private static func orchestrationConnectionStatus(_ raw: String?) -> String {
        switch (raw ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ready":
            return "ready"
        case "pending":
            return "pending"
        case "failed", "error":
            return "failed"
        default:
            return "ingesting"
        }
    }

    /// Hide a stored orchestration strip once it no longer matches the
    /// current on-device PredictiveCoach forecast.
    func dropStaleOrchestratedPredictions() {
        guard let current = health.orchestratedPredictions else { return }
        let picture = predictiveCoachPicture()
        if !current.agreesWithPredictiveCoach(
            predictedScore: picture.forecast.predictedScore,
            posture: picture.forecast.posture.rawValue
        ) {
            health.orchestratedPredictions = nil
        }
    }

    func lifeSignal(after snapshot: HealthDataSnapshot?, authorized: Bool) -> Bool {
        var sleep = health.dailyMetrics.totalSleep
        var hrv = health.dailyMetrics.hrv
        var steps = health.dailyMetrics.steps
        var calories = health.dailyMetrics.activeCalories
        if let snapshot, snapshot.hasData {
            if let hours = snapshot.sleepHours { sleep = Int(hours * 60) }
            if let value = snapshot.hrv { hrv = Int(value) }
            if let value = snapshot.steps { steps = value }
            if let value = snapshot.activeCalories { calories = value }
        }
        return sleep > 0
            || hrv > 0
            || health.sleepData.contains(where: { $0.totalHours > 0 })
            || (authorized && (steps > 0 || calories > 0))
    }

    func makeDailyRefreshInput(
        prepared: PreparedHealthIngest,
        cycleEnabled: Bool
    ) -> DailyRefreshInput {
        let cycle = MenstrualHealthStore.shared
        let shouldRebuild = workout.todayWorkout == nil || workout.todayWorkout?.exercises.isEmpty == true
        return DailyRefreshInput(
            history: health.workoutHistory,
            now: Date(),
            shouldRebuildPlan: shouldRebuild,
            workoutActive: workout.isWorkoutActive,
            trainerContext: shouldRebuild && !workout.isWorkoutActive ? makeTrainerContext() : nil,
            readiness: health.readiness,
            experience: profile.userProfile.experienceLevel,
            cycleEnabled: cycleEnabled,
            cycleLogs: cycle.logs,
            cycleSettings: cycle.settings,
            cycleFeedback: cycle.predictionFeedback,
            cyclePhysiology: cycle.physiologySamples,
            cycleTraining: cycle.trainingSnapshot,
            hrv: health.dailyMetrics.hrv,
            restingHR: health.dailyMetrics.restingHR,
            ingest: prepared
        )
    }

    /// Widget JSON and the circadian/wind-down math, after metrics are published.
    func saveHomeWidgetOffMain() async {
        let cycle = MenstrualHealthStore.shared
        let nights = health.sleepData.compactMap { entry -> CircadianRhythm.Night? in
            guard let onset = entry.onset, let wake = entry.wake, wake > onset else { return nil }
            return CircadianRhythm.Night(onset: onset, wake: wake, asleepHours: entry.totalHours)
        }.sorted { $0.wake < $1.wake }
        let lastNight = SleepData.lastNight(in: health.sleepData)
        let draft = HomeWidgetDraft(
            nights: nights,
            recentOnsets: health.sleepData.compactMap(\.onset),
            recentSleepMinutes: health.sleepData.map { $0.totalHours * 60 },
            now: Date(),
            readinessScore: health.readiness.overall,
            readinessHasScore: health.readiness.hasScore,
            sleepHours: lastNight?.totalHours ?? Double(health.dailyMetrics.totalSleep) / 60,
            sleepScore: lastNight?.score,
            hydrationMl: HealthKitManager.shared.todayWaterMilliliters,
            hydrationTargetMl: LifestyleTargets.hydrationMilliliters(
                profile: profile.userProfile,
                overrides: profile.nutritionPreferences,
                activeCalories: Double(health.dailyMetrics.activeCalories),
                cycle: {
                    guard cycle.settings.enabled else { return .none }
                    switch cycle.snapshot.phase {
                    case .menstruation: return .menstruation
                    case .luteal: return .luteal
                    default: return .none
                    }
                }()
            ),
            cyclePhase: cycle.settings.enabled ? cycle.snapshot.phase.rawValue : nil,
            cycleDay: cycle.settings.enabled ? cycle.snapshot.dayInCycle : nil,
            qol: LifestyleWidgetBridge.currentQOL(),
            topRecommendation: LifestyleWidgetBridge.currentRecommendation(),
            workoutName: workout.todayWorkout?.name
        )
        await Task.detached(priority: .utility) {
            let phase = CircadianRhythm.phase(from: draft.nights)
            let nowHour = CircadianRhythm.hourOfDay(draft.now)
            let windowTitle = phase.map { CircadianRhythm.window(atHour: nowHour, phase: $0).title }
            let windDown = WindDownPredictor.plan(
                recentOnsets: draft.recentOnsets,
                recentSleepMinutes: draft.recentSleepMinutes
            )
            HomeWidgetSnapshotStore.save(HomeWidgetSnapshot(
                readiness: draft.readinessScore,
                readinessLabel: draft.readinessHasScore ? ReadinessBand(score: draft.readinessScore).label : "—",
                sleepHours: draft.sleepHours,
                sleepScore: draft.sleepScore,
                sleepWindowTitle: windowTitle,
                tonightWindDown: windDown?.windDownStart,
                hydrationMl: draft.hydrationMl,
                hydrationTargetMl: draft.hydrationTargetMl,
                cyclePhase: draft.cyclePhase,
                cycleDay: draft.cycleDay,
                qol: draft.qol,
                topRecommendation: draft.topRecommendation,
                workoutName: draft.workoutName
            ))
        }.value
    }

    static func computeDailyRefreshOffMain(_ input: DailyRefreshInput) async -> DailyRefreshComputed {
        await Task.detached(priority: .utility) {
            let onMain = Thread.isMainThread
            let streak = AppStore.consecutiveWorkoutStreak(input.history, now: input.now)
            var plan: WorkoutPlan?
            if input.shouldRebuildPlan, !input.workoutActive, let context = input.trainerContext {
                let result = AriaPlanEngine.evaluate(
                    input: "Build today's session from my sleep, readiness, cycle, equipment, and the time I actually have.",
                    context: context
                )
                var workout = result.workoutPlan
                let formatter = DateFormatter()
                formatter.calendar = Calendar.current
                formatter.locale = Locale(identifier: "en_US_POSIX")
                formatter.dateFormat = "yyyy-MM-dd"
                workout.id = "life-\(formatter.string(from: input.now))-\(workout.name)"
                plan = AppStore.scaledWorkout(
                    workout,
                    readiness: input.readiness,
                    experience: input.experience,
                    cycle: input.cycleTraining
                )
            }
            let cycle: CycleRefreshComputation? = input.cycleEnabled
                ? MenstrualHealthStore.makeSnapshot(
                    logs: input.cycleLogs,
                    settings: input.cycleSettings,
                    feedback: input.cycleFeedback,
                    readinessHRV: input.hrv,
                    baselineHRV: max(input.hrv, 40),
                    restingHR: input.restingHR,
                    physiology: input.cyclePhysiology
                )
                : nil
            let ingest: ProcessedHealthIngest?
            if let prepared = input.ingest {
                let (batch, next) = HealthIngestLayer.process(
                    incoming: prepared.incoming,
                    connectedSources: prepared.connected,
                    expected: prepared.expected,
                    day: prepared.day,
                    learner: prepared.learner,
                    reGather: { gap in prepared.fill[gap.field] ?? [] }
                )
                ingest = ProcessedHealthIngest(batch: batch, learner: next, ranOnMainThread: onMain)
            } else {
                ingest = nil
            }
            return DailyRefreshComputed(
                ranOnMainThread: onMain,
                streak: streak,
                plan: plan,
                cycle: cycle,
                ingest: ingest
            )
        }.value
    }

    /// Slim pre-turn hydrate for Dummy / local ARIA. Pulls the latest stored
    /// HealthKit snapshot into AppStore and publishes it on the live grounding
    /// stream so the coach answers from data that is already there — never
    /// installs FakeHealthPack (invent) on a chat turn.
    func refreshMetricsForAriaTurn(force: Bool = false) async {
        if !force,
           let last = lastAriaTurnHydrate,
           Date().timeIntervalSince(last) < AriaLiveGroundingHub.turnHydrateCoalesceSeconds,
           hasMeaningfulLifeSignal {
            AriaLiveGroundingHub.shared.publish(from: self)
            return
        }

        let hk = HealthKitManager.shared
        let authorized = await hk.checkAuthorizationStatus()
        health.healthKitLive = authorized

        if authorized {
            if let snapshot = await hk.fetchRecentSnapshot(requireAuthorization: false),
               snapshot.hasData {
                let meaningful = (snapshot.sleepHours ?? 0) > 0
                    || (snapshot.hrv ?? 0) > 0
                    || (snapshot.steps ?? 0) > 0
                    || (snapshot.restingHeartRate ?? 0) > 0
                    || (snapshot.activeCalories ?? 0) > 0
                if meaningful {
                    // Real samples win over the Test-Ready pack once they exist.
                    if health.usingTestReadyHealthPack {
                        health.usingTestReadyHealthPack = false
                    }
                    updateMetrics(
                        steps: snapshot.steps.flatMap { $0 > 0 ? $0 : nil },
                        activeCalories: snapshot.activeCalories.flatMap { $0 > 0 ? $0 : nil },
                        hrv: snapshot.hrv.flatMap { $0 > 0 ? Int($0.rounded()) : nil },
                        restingHR: snapshot.restingHeartRate.flatMap { $0 > 0 ? $0 : nil },
                        deepSleep: nil,
                        totalSleep: snapshot.sleepHours.flatMap { $0 > 0 ? Int(($0 * 60).rounded()) : nil }
                    )
                    if health.sleepData.isEmpty, let hours = snapshot.sleepHours, hours > 0 {
                        let day = Self.isoDayStamp(Date())
                        health.sleepData = [
                            SleepData(
                                date: day,
                                totalHours: hours,
                                deepMinutes: 0,
                                remMinutes: 0,
                                lightMinutes: 0,
                                awakeMinutes: 0,
                                score: Int(min(100, max(40, hours / 8 * 100)))
                            )
                        ]
                    }
                }
            }
            if health.sleepData.isEmpty {
                let nights = await HealthKitSleepService.shared.fetchRecentSleepData(days: 1)
                mergeSleepDataLocally(nights)
            }
        }

        lastAriaTurnHydrate = Date()
        AriaLiveGroundingHub.shared.publish(from: self, force: true)
    }

    private static func isoDayStamp(_ date: Date) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = .current
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    /// 30-day history and remote dashboard after Home is already on screen.
    private func scheduleBackgroundLifeHydrate(authorized: Bool) {
        guard backgroundLifeHydrateTask == nil else { return }
        backgroundLifeHydrateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.backgroundLifeHydrateTask = nil }
            await self.runBackgroundLifeHydrate(authorized: authorized)
        }
    }

    private func runBackgroundLifeHydrate(authorized: Bool) async {
        if TestReadyLaunchPolicy.isRunningOnSimulator {
            let ns = UInt64(
                TestReadyLaunchPolicy.simulatorBackgroundIngestDelaySeconds * 1_000_000_000
            )
            try? await Task.sleep(nanoseconds: ns)
        }
        if let pack = pendingTestReadyHealthPack {
            pendingTestReadyHealthPack = nil
            do {
                try await HealthKitManager.shared.replaceTestReadyPack(pack)
                recordLifeIngestError(HealthKitManager.shared.lastPackWriteError)
            } catch {
                recordLifeIngestError(LifeIngestError.explain(
                    error,
                    doing: "Couldn't write the Test-Ready Health pack into Apple Health"
                ))
            }
        }
        let hk = HealthKitManager.shared
        if authorized {
            let nights = await HealthKitSleepService.shared.fetchRecentSleepData(days: 30)
            mergeSleepDataLocally(nights)
            let workouts = await hk.fetchWorkoutsForHistory(days: 30)
            mergeWorkoutsFromHealthKit(workouts)
            recomputeStreak()
        }
        if MenstrualHealthStore.shared.settings.enabled {
            await MenstrualHealthStore.shared.quietWeeklyHealthKitSync(force: !authorized)
        }
        await syncHealthBatchAndDashboard()
        await applyRemoteDailyPlan()
        await refreshCoachInsightsIfNeeded()
        publishHomeWidgets()
        objectWillChange.send()
    }

    /// Simulator Test-Ready patch: apply the ForgeCore pack in memory immediately
    /// so Home is not waiting on HealthKit, then write Apple Health in the background.
    @discardableResult
    func seedTestReadyHealthKitIfNeeded() async -> Bool {
        #if targetEnvironment(simulator)
        let isSimulator = true
        #else
        let isSimulator = false
        #endif
        let alreadyAuthorized = await HealthKitManager.shared.checkAuthorizationStatus()
        guard FakeHealthPack.shouldSeedHealthKit(
            debugBuild: ForgeAuthPolicy.isDebugBuild,
            testReady: AriaService.shouldUseTestReadyDummy,
            isSimulator: isSimulator,
            healthAuthorized: alreadyAuthorized
        ) else { return false }
        let seed = Self.testReadySessionSeed
        if !TestReadyLaunchPolicy.shouldRewrite(
            installedSeed: HealthKitManager.shared.installedTestReadySeed,
            sessionSeed: seed
        ) {
            health.usingTestReadyHealthPack = true
            recordLifeIngestError(HealthKitManager.shared.lastPackWriteError)
            return true
        }
        let pack = await TestReadyLaunchPolicy.generateOffMainActor {
            FakeHealthPack.generate(seed: seed)
        }
        apply(pack)
        health.usingTestReadyHealthPack = true
        // Home must not wait on the Health sheet or the pack rewrite.
        // Connect Health during onboarding is the user-initiated Allow path.
        if TestReadyLaunchPolicy.homeWaitsForHealthKitAuthorizationSheet {
            do {
                try await HealthKitManager.shared.requestTestReadyPackAuthorization()
            } catch {
                recordLifeIngestError(LifeIngestError.explain(
                    error,
                    doing: "Couldn't authorize the Test-Ready Health pack"
                ))
                return true
            }
        }
        if TestReadyLaunchPolicy.homeWaitsForHealthKitPackWrite {
            do {
                try await HealthKitManager.shared.replaceTestReadyPack(pack)
                recordLifeIngestError(HealthKitManager.shared.lastPackWriteError)
            } catch {
                recordLifeIngestError(LifeIngestError.explain(
                    error,
                    doing: "Couldn't write the Test-Ready Health pack into Apple Health"
                ))
            }
            return true
        }
        pendingTestReadyHealthPack = pack
        return true
    }

    /// Simulator: in-memory FakeCalendarPack (kinds + busy, never titles).
    /// Physical Test-Ready: EventKit writes land on a Forge-owned calendar only.
    func ingestTestReadyCalendarIfNeeded() async {
        await CalendarManager.shared.ingestUpcomingIfAuthorized()
        recordLifeIngestError(CalendarManager.shared.lastSeedError)
        let tags = CalendarManager.shared.calendarTags
        AriaContextStore.shared.applyLifestyleAssets(CalendarManager.shared.lifestyleAssets)
        guard !tags.isEmpty else { return }
        AriaContextStore.shared.applyCalendarIngestTags(tags)
    }

    /// Remember what Apple Health just taught ARIA. Once per fingerprint so
    /// reseeding the sim pack does not spam the same insight.
    func learnFromFirstHealthConnectIfNeeded() {
        let snap = AriaFirstHealthBriefing.snapshot(from: self)
        guard snap.fromHealthKit, hasMeaningfulLifeSignal else { return }
        let token = AriaFirstHealthBriefing.fingerprint(snap)
        let key = "forge.aria.learnedHealthConnect.v1"
        if UserDefaults.standard.string(forKey: key) == token { return }
        for insight in AriaFirstHealthBriefing.learnInsights(snapshot: snap) {
            AriaContextStore.shared.addInsight(insight)
            rememberDurable(insight)
        }
        UserDefaults.standard.set(token, forKey: key)
    }

    func mergeWorkoutsFromHealthKit(_ workouts: [HKWorkout]) {
        // Durable local archive first: it is the record of truth, and its
        // fingerprints keep HealthKit mirrors of the same session from
        // duplicating history under a different id.
        loadLocalWorkoutArchive()
        guard !workouts.isEmpty else { return }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withFullDate]
        let localFingerprints = Set(
            LocalWorkoutStore.load().records.map { WorkoutHistoryDedupe.fingerprint(for: $0) })
        var merged = Dictionary(health.workoutHistory.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        for workout in workouts {
            let date = String(formatter.string(from: workout.startDate).prefix(10))
            let name = (workout.metadata?[HealthKitManager.testReadySessionNameKey] as? String)
                ?? (workout.metadata?[HKMetadataKeyWorkoutBrandName] as? String)
                ?? "Session"
            let intensityRaw = workout.metadata?[HealthKitManager.testReadyIntensityKey] as? String
            let volume = Int(workout.metadata?[HealthKitManager.testReadyVolumeKey] as? String ?? "") ?? 0
            let type: WorkoutType = {
                switch workout.workoutActivityType {
                case .traditionalStrengthTraining: return .strength
                case .running, .walking, .cycling: return .cardio
                case .highIntensityIntervalTraining: return .hiit
                case .yoga: return .yoga
                case .flexibility, .cooldown: return .mobility
                case .basketball, .soccer, .tennis, .volleyball, .golf, .hiking,
                     .americanFootball, .lacrosse, .rugby, .boxing, .baseball:
                    return .sportSpecific
                default: return .strength
                }
            }()
            let fingerprint = WorkoutHistoryDedupe.Fingerprint(
                dayKey: WorkoutHistoryDedupe.dayKey(workout.startDate),
                durationMinutes: max(1, Int((workout.duration / 60).rounded())),
                name: name)
            if localFingerprints.contains(fingerprint) { continue }
            let record = WorkoutHistory(
                id: workout.uuid.uuidString,
                date: date,
                name: name,
                type: type,
                duration: max(1, Int((workout.duration / 60).rounded())),
                volume: volume,
                intensity: WorkoutIntensity(rawValue: intensityRaw ?? "") ?? .moderate
            )
            merged[record.id] = record
        }
        health.workoutHistory = merged.values.sorted { $0.date > $1.date }
        refreshBaselinePicture()
    }

    /// SimRunner-shaped 30-day pack from ForgeCore. In-memory fallback when
    /// HealthKit cannot be written. Real HealthKit samples always win.
    /// Seed for this run's Test-Ready dataset.
    ///
    /// Stable for the process so Home and Lifestyle share one pack. A new
    /// Simulator launch mints a new persona. Tests that need a fixed shape
    /// pass their own seed into `FakeHealthPack.generate`.
    static var testReadySessionSeed: Int {
        TestReadyLaunchPolicy.sessionSeed(now: Date(), defaults: .standard) {
            let time = UInt64(max(0, Date().timeIntervalSince1970 * 1_000))
            return Int(truncatingIfNeeded: time ^ UInt64(truncatingIfNeeded: UUID().hashValue))
        }
    }

    /// Turn the pack's lifestyle history into tags ARIA already reads.
    ///
    /// Without this the markers and social events are generated, written and
    /// never seen — thirty days of evenings that no surface can reach, which is
    /// the same failure as a widget that is not in its bundle. `lifestyleTags`
    /// is the existing channel to both the local path and the backend, so the
    /// history travels the same way every other lifestyle signal does.
    static func lifestyleTags(from pack: FakeHealthPack) -> [String] {
        var tags: [String] = []
        tags.append("persona:\(pack.personaLabel)")
        if let today = pack.today {
            if !today.felt.isEmpty { tags.append("felt:\(today.felt)") }
            if !today.storyLine.isEmpty { tags.append("story:\(today.storyLine)") }
            if let cycle = today.cycle {
                tags.append("cycle:phase:\(cycle.phase)")
                tags.append("cycle:day:\(cycle.dayInCycle)")
                if cycle.isBleeding { tags.append("cycle:bleeding") }
            }
        }

        // Last night is the one the user is living in right now, so it gets to
        // be specific rather than aggregate.
        if let recent = pack.days.dropFirst().first, let event = recent.social.first {
            tags.append("lastnight:\(event.kind.rawValue)")
            if event.drinks > 0 { tags.append("lastnight:drinks:\(event.drinks)") }
            if event.ranLate { tags.append("lastnight:late") }
        }

        // Where the month actually went, most-visited first. Counts, not
        // coordinates: ARIA should know this person trains and eats out, not
        // where they were on the 14th.
        var placeCounts: [String: Int] = [:]
        var drinkingNights = 0
        var socialNights = 0
        for day in pack.days {
            for marker in day.markers {
                placeCounts[marker.kind.rawValue, default: 0] += 1
            }
            if let event = day.social.first {
                socialNights += 1
                if event.drinks >= 2 { drinkingNights += 1 }
            }
        }
        for (kind, count) in placeCounts.sorted(by: { $0.value > $1.value }).prefix(4) {
            tags.append("place:\(kind):\(count)")
        }
        tags.append("social:nights:\(socialNights)")
        if drinkingNights > 0 { tags.append("social:drinking_nights:\(drinkingNights)") }

        let workDays = placeCounts["work"] ?? 0
        if workDays >= pack.days.count / 3 { tags.append("routine:office_regular") }
        if (placeCounts["travel"] ?? 0) >= 2 { tags.append("routine:travels") }

        return tags
    }

    @discardableResult
    func installFakeHealthPackIfNeeded(applyNow: Bool = true, hasSignal: Bool? = nil) async -> FakeHealthPack? {
        let testReady = AriaService.shouldUseTestReadyDummy
        guard FakeHealthPack.shouldInstall(
            debugBuild: ForgeAuthPolicy.isDebugBuild,
            testReady: testReady,
            hasRealHealthSignal: hasSignal ?? hasMeaningfulLifeSignal
        ) else {
            return nil
        }
        let seed = Self.testReadySessionSeed
        let pack = await TestReadyLaunchPolicy.generateOffMainActor {
            FakeHealthPack.generate(seed: seed)
        }
        if applyNow {
            apply(pack)
        }
        return pack
    }

    func apply(_ pack: FakeHealthPack) {
        guard let today = pack.today else { return }
        health.usingTestReadyHealthPack = true
        health.dailyMetrics = DailyMetrics(
            steps: today.steps,
            activeCalories: today.activeCalories,
            hrv: today.hrvMs,
            restingHR: today.restingHR,
            deepSleep: Int(today.night.deepMinutes.rounded()),
            totalSleep: Int(today.night.totalMinutes.rounded())
        )
        let score = ReadinessCalculator.score(from: pack.readinessInputs)
        health.readiness = ReadinessData(
            overall: score.overall,
            sleepQuality: score.sleepQuality,
            recoveryScore: score.recovery,
            stressLevel: max(0, 100 - score.recovery),
            energyBank: score.overall
        )
        health.sleepData = pack.days.map { day in
            SleepData(
                date: day.isoDate,
                totalHours: day.night.totalMinutes / 60,
                deepMinutes: Int(day.night.deepMinutes.rounded()),
                remMinutes: Int(day.night.remMinutes.rounded()),
                lightMinutes: Int(day.night.coreMinutes.rounded()),
                awakeMinutes: Int(day.night.awakeMinutes.rounded()),
                score: day.sleepScore,
                onset: day.night.start,
                wake: day.night.end
            )
        }
        AriaContextStore.shared.applyLifestyleHistoryTags(Self.lifestyleTags(from: pack))
        // Refresh Apple Health folder from this pack; keep weSpokeAbout intact.
        AriaKnowledgeLedgerStore.replace(
            category: .appleHealth,
            source: "test-ready-pack",
            with: pack.knowledgeFacts(source: "test-ready-pack")
        )

        health.workoutHistory = pack.days.compactMap { day in
            guard let session = day.workout else { return nil }
            return WorkoutHistory(
                id: "fake-\(day.isoDate)-\(session.name)",
                date: day.isoDate,
                name: session.name,
                type: WorkoutType(rawValue: session.type.rawValue) ?? .strength,
                duration: session.durationMinutes,
                volume: session.volume,
                intensity: WorkoutIntensity(rawValue: session.intensity) ?? .moderate
            )
        }
        if HealthKitManager.shared.todayWaterMilliliters == 0 {
            HealthKitManager.shared.installTestReadyHydration(milliliters: today.hydrationMl)
        }
        invalidatePredictiveCoachPicture()
        dropStaleOrchestratedPredictions()
        refreshBaselinePicture()
    }

    /// Sleep, HRV, or any Health write that means today's number is theirs — not a blank launch.
    var hasMeaningfulLifeSignal: Bool {
        health.dailyMetrics.totalSleep > 0
            || health.dailyMetrics.hrv > 0
            || health.sleepData.contains(where: { $0.totalHours > 0 })
            || (health.healthKitLive && (health.dailyMetrics.steps > 0 || health.dailyMetrics.activeCalories > 0))
    }

    /// Tomorrow-readiness + how-this-person-works. Home, ARIA context, and
    /// the dummy orchestra all call this — the card is not a private copy.
    func predictiveCoachPicture() -> PredictiveCoach.Picture {
        let key = PredictiveCoachPictureKey(store: self)
        if let cached = cachedPredictiveCoachPicture, cachedPredictiveCoachPictureKey == key {
            return cached
        }
        let picture = buildPredictiveCoachPicture()
        cachedPredictiveCoachPicture = picture
        cachedPredictiveCoachPictureKey = key
        return picture
    }

    func invalidatePredictiveCoachPicture() {
        cachedPredictiveCoachPicture = nil
        cachedPredictiveCoachPictureKey = nil
    }

    private func buildPredictiveCoachPicture() -> PredictiveCoach.Picture {
        let sessions = health.workoutHistory.compactMap { entry -> TrainingLoadModel.Session? in
            guard let date = WorkoutHistoryWindow.parseDate(entry.date) else { return nil }
            return TrainingLoadModel.Session(
                date: date,
                durationMinutes: entry.duration,
                intensityLevel: Self.strainIntensityLevel(entry.intensity)
            )
        }
        let loadPicture = TrainingLoadModel.picture(sessions: sessions)
        let todayStrain = loadPicture.days.last?.strain ?? 0
        let plannedStrain: Double = {
            guard let plan = workout.todayWorkout, !didTrainToday else { return 0 }
            return TrainingLoadModel.Session(
                date: Date(),
                durationMinutes: plan.duration,
                intensityLevel: Self.strainIntensityLevel(plan.intensity)
            ).strain
        }()
        let hrvBaseline: Int? = {
            if let personal = readinessHealthContext.hrvBaseline?.mean, personal > 0 {
                return Int(personal.rounded())
            }
            guard let base = AriaContextStore.shared.lastObservedContext?.readiness.hrv30DayBaseline,
                  base > 0 else { return nil }
            return Int(base)
        }()
        let luteal: Bool? = {
            let cycle = MenstrualHealthStore.shared
            guard cycle.settings.enabled, cycle.settings.shareWithAria else { return nil }
            return cycle.snapshot.phase == .luteal
        }()
        let forecastInput = ReadinessForecastEngine.Input(
            currentReadiness: health.readiness.overall,
            sleepMinutes: health.dailyMetrics.totalSleep,
            hrvMs: health.dailyMetrics.hrv,
            hrvBaselineMs: hrvBaseline,
            restingHR: health.dailyMetrics.restingHR,
            restingHRBaseline: readinessHealthContext.restingHRBaseline.map { Int($0.mean.rounded()) },
            todayStrain: todayStrain,
            plannedStrain: plannedStrain,
            acwr: loadPicture.acwr,
            // `readiness.stressLevel` is 100 − recovery — already inside
            // today's readiness. The forecast's stress is a self-report only.
            stressLevel: nil,
            isLutealPhase: luteal
        )

        let habits = LifestyleWellbeingStore.loadHabits()
        let completion: Double? = habits.isEmpty
            ? nil
            : Double(habits.filter(\.done).count) / Double(habits.count)
        let scores = health.sleepData.prefix(14).map(\.score)
        let weekdayScores = health.sleepData.compactMap { entry -> Int? in
            guard let date = WorkoutHistoryWindow.parseDate(entry.date) else { return nil }
            let weekday = Calendar.current.component(.weekday, from: date) // 1 Sun
            if weekday == 1 || weekday == 7 { return nil }
            return entry.score
        }
        let weekendScores = health.sleepData.compactMap { entry -> Int? in
            guard let date = WorkoutHistoryWindow.parseDate(entry.date) else { return nil }
            let weekday = Calendar.current.component(.weekday, from: date)
            if weekday == 1 || weekday == 7 { return entry.score }
            return nil
        }
        var heavyOnThin = 0
        let sleepByDay = Dictionary(health.sleepData.map { ($0.date, $0.score) }, uniquingKeysWith: { _, new in new })
        for day in loadPicture.days {
            guard day.strain >= 16 else { continue }
            if let score = sleepByDay[day.dayKey], score < 70 { heavyOnThin += 1 }
        }

        let workingInput = UserWorkingModel.Input(
            habitStreakDays: LifestyleWellbeingStore.habitStreak(),
            todayHabitCompletion: completion,
            weeklyMood0to10: AriaKnowledgeLedgerStore.load().latestWeeklyMood(),
            acwr: loadPicture.acwr,
            sleepScores: Array(scores),
            readinessToday: health.readiness.overall,
            highStrainLowRecoveryDays: heavyOnThin,
            weekdaySleepAvg: weekdayScores.isEmpty ? nil : Double(weekdayScores.reduce(0, +)) / Double(weekdayScores.count),
            weekendSleepAvg: weekendScores.isEmpty ? nil : Double(weekendScores.reduce(0, +)) / Double(weekendScores.count)
        )
        let persona = QualityOfLifeLivingStore.loadPersonaForCoaching()
        let nights = health.sleepData.compactMap { entry -> CircadianRhythm.Night? in
            guard let onset = entry.onset, let wake = entry.wake, wake > onset else { return nil }
            return CircadianRhythm.Night(onset: onset, wake: wake, asleepHours: entry.totalHours)
        }.sorted { $0.wake < $1.wake }
        let wakeHour = CircadianRhythm.phase(from: nights)?.wakeHour
        let hints = health.workoutHistory.prefix(20).map {
            HobbyFit.WorkoutHint(name: $0.name, type: $0.type.rawValue, dateISO: $0.date)
        }
        let fitHobbies = HobbyFit.engage(
            fromWorkouts: Array(hints),
            existing: HobbyFit.normalizeHobbies(
                HobbyFit.hobbies(from: persona.hobbies ?? []) + profile.userProfile.lifestyleProfile.hobbies
            )
        )
        let hour = Calendar.current.component(.hour, from: Date())
        let live = HobbyFit.LiveSignals(
            sleepHoursLastNight: health.dailyMetrics.totalSleep > 0 ? Double(health.dailyMetrics.totalSleep) / 60.0 : nil,
            hrvTrend: {
                guard let base = hrvBaseline, base > 0 else { return nil }
                return ((Double(health.dailyMetrics.hrv) - Double(base)) / Double(base)) * 100
            }(),
            hour: hour,
            conversation: chat.chatMessages.suffix(6).map(\.content)
        )
        return PredictiveCoach.picture(
            forecastInput: forecastInput,
            workingInput: workingInput,
            socialEnergy0to10: persona.socialEnergy0to10 ?? profile.userProfile.lifestyleProfile.socialEnergy0to10,
            currentHobbies: persona.hobbies ?? [],
            wakeHour: wakeHour,
            knownPeople: PeopleDirectoryStore.load().coachingPeople,
            live: live,
            fitHobbiesOverride: fitHobbies
        )
    }

    private static func strainIntensityLevel(_ intensity: WorkoutIntensity) -> Int {
        switch intensity {
        case .low: return 1
        case .moderate: return 2
        case .high: return 3
        case .max: return 4
        }
    }

    /// Rebuild today's session from readiness, cycle, equipment, constraints, theme.
    /// Skipped while a session is in progress so we don't yank the floor out.
    func rebuildTodayPlanFromLife() {
        guard !workout.isWorkoutActive else { return }
        let plan = AriaPlanEngine.evaluate(
            input: "Build today's session from my sleep, readiness, cycle, equipment, and the time I actually have.",
            context: makeTrainerContext()
        )
        var workout = plan.workoutPlan
        let dayKey: String = {
            let f = DateFormatter()
            f.calendar = Calendar.current.dayKeyCalendar
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: Date())
        }()
        workout.id = "life-\(dayKey)-\(workout.name)"
        self.workout.todayWorkout = scaledWorkout(
            workout,
            readiness: health.readiness,
            experience: profile.userProfile.experienceLevel
        )
        invalidatePredictiveCoachPicture()
        dropStaleOrchestratedPredictions()
    }

    /// Open a specific weekday (or yesterday) from the walking week.
    func adoptSplitSession(weekday: Int? = nil, replayPrior: Bool = false) {
        guard !workout.isWorkoutActive else { return }
        let input: String
        if replayPrior {
            input = "Do yesterday's session"
        } else if let weekday, (0...6).contains(weekday) {
            input = "Do \(WeeklySplit.dayNames[weekday])'s session"
        } else {
            input = "Build today's session from my sleep, readiness, cycle, equipment, and the time I actually have."
        }
        let plan = AriaPlanEngine.evaluate(input: input, context: makeTrainerContext(query: input))
        var workout = plan.workoutPlan
        let dayKey: String = {
            let f = DateFormatter()
            f.calendar = Calendar.current.dayKeyCalendar
            f.locale = Locale(identifier: "en_US_POSIX")
            f.dateFormat = "yyyy-MM-dd"
            return f.string(from: Date())
        }()
        workout.id = "life-\(dayKey)-\(workout.name)"
        self.workout.todayWorkout = scaledWorkout(
            workout,
            readiness: health.readiness,
            experience: profile.userProfile.experienceLevel
        )
    }

    func syncHealthBatchAndDashboard() async {
        health.lastMetricsRefresh = Date()
        guard ForgeCloudSync.shared.isRemoteEligible else { return }
        do {
            let metrics = ForgeCloudSync.healthMetrics(from: self)
            if !metrics.isEmpty {
                _ = try await ForgeCloudSync.shared.postHealthBatch(metrics)
            }
            let dashboard = try await ForgeCloudSync.shared.fetchDashboard()
            applyDashboard(dashboard)
            health.lastCloudSyncError = nil
            health.lastCloudSyncAt = Date()
        } catch let failure as ForgeAPI.Failure {
            if !failure.deservesOfflineFallback {
                health.lastCloudSyncError = failure.userMessage
            }
        } catch {
            health.lastCloudSyncError = LifeIngestError.explain(
                error,
                doing: "Couldn't sync today's dashboard"
            )
        }
    }

    func applyRemoteDailyPlan() async {
        guard ForgeCloudSync.shared.isRemoteEligible, !workout.isWorkoutActive else { return }
        do {
            let plan = try await ForgeCloudSync.shared.generateWorkoutPlan()
            applyCoachWorkoutPlan(plan)
            health.lastCloudSyncError = nil
        } catch let failure as ForgeAPI.Failure {
            if !failure.deservesOfflineFallback {
                health.lastCloudSyncError = failure.userMessage
            }
        } catch {
            health.lastCloudSyncError = LifeIngestError.explain(
                error,
                doing: "Couldn't load today's training plan"
            )
        }
    }

    func refreshCoachInsightsIfNeeded() async {
        guard ForgeCloudSync.shared.isRemoteEligible else { return }
        if health.remoteSleepInsight == nil {
            if let insight = try? await ForgeCloudSync.shared.fetchSleepInsight(), !insight.insight.isEmpty {
                health.remoteSleepInsight = insight.insight
            }
        }
        if health.remoteProgressReview == nil {
            if let review = try? await ForgeCloudSync.shared.fetchProgressReview(), !review.review.isEmpty {
                health.remoteProgressReview = review.review
            }
        }
    }

    func applyDashboard(_ dashboard: CloudDashboardToday) {
        // Same rule as daily metrics below: with Health live, the on-device
        // number (overnight HRV, staged sleep, personal baselines) is the more
        // complete read, so the server's copy only fills in when there is none.
        let localReadiness = health.healthKitLive && health.readiness.overall > 0
        if !localReadiness,
           let readinessPayload = dashboard.readiness, readinessPayload.isUsable, let overall = readinessPayload.overall {
            health.readiness.overall = overall
            if let value = readinessPayload.sleepQuality { health.readiness.sleepQuality = value }
            if let value = readinessPayload.recoveryScore { health.readiness.recoveryScore = value }
            if let value = readinessPayload.stressLevel { health.readiness.stressLevel = value }
            if let value = readinessPayload.energyBank { health.readiness.energyBank = value }
            health.usingTestReadyHealthPack = false
        }

        var landed = dashboard.dailyMetrics?.sources ?? []
        if health.healthKitLive { landed.insert("apple-health", at: 0) }
        var landedSeen = Set<String>()
        health.landedMetricSources = landed.filter { landedSeen.insert($0).inserted }

        var connectionStatuses: [String: String] = [:]
        for connection in dashboard.connections where !connection.provider.isEmpty {
            connectionStatuses[connection.provider] = connection.status ?? "connected"
        }
        health.connectionStatuses = connectionStatuses

        var sources = health.landedMetricSources
        sources.append(contentsOf: dashboard.connections.map(\.provider).filter { !$0.isEmpty })
        var seen = Set<String>()
        health.metricSources = sources.filter { seen.insert($0).inserted }

        if let metrics = dashboard.dailyMetrics {
            let preferServer = !health.healthKitLive
            if preferServer || health.dailyMetrics.steps == 0, let value = metrics.steps { health.dailyMetrics.steps = value }
            if preferServer || health.dailyMetrics.activeCalories == 0, let value = metrics.activeCalories { health.dailyMetrics.activeCalories = value }
            if preferServer || health.dailyMetrics.hrv == 0, let value = metrics.hrv { health.dailyMetrics.hrv = value }
            if preferServer || health.dailyMetrics.restingHR == 0, let value = metrics.restingHR { health.dailyMetrics.restingHR = value }
            if preferServer || health.dailyMetrics.deepSleep == 0, let value = metrics.deepSleep { health.dailyMetrics.deepSleep = value }
            if preferServer || health.dailyMetrics.totalSleep == 0, let value = metrics.totalSleep { health.dailyMetrics.totalSleep = value }
        }

        if !workout.isWorkoutActive, let plan = dashboard.todayWorkout, !plan.exercises.isEmpty {
            workout.todayWorkout = mapCloudWorkoutPlan(plan)
        }

        if !health.healthKitLive {
            let nights = dashboard.recentSleep.compactMap { night -> SleepData? in
                guard !night.date.isEmpty else { return nil }
                return SleepData(
                    date: night.date,
                    totalHours: night.totalHours,
                    deepMinutes: night.deepMinutes,
                    remMinutes: night.remMinutes,
                    lightMinutes: night.lightMinutes,
                    awakeMinutes: night.awakeMinutes,
                    score: night.score
                )
            }
            mergeSleepDataLocally(nights)

            if health.workoutHistory.isEmpty {
                health.workoutHistory = dashboard.recentWorkouts.map { item in
                    WorkoutHistory(
                        id: item.id,
                        date: item.date,
                        name: item.name,
                        type: WorkoutType(rawValue: item.type ?? "") ?? .strength,
                        duration: item.duration,
                        volume: item.volume,
                        intensity: WorkoutIntensity(rawValue: item.intensity ?? "") ?? .moderate
                    )
                }
                refreshBaselinePicture()
            }
        }

        if health.personalRecords.isEmpty {
            health.personalRecords = dashboard.personalRecords.filter { !$0.exercise.isEmpty }.map { record in
                PersonalRecord(
                    exercise: record.exercise,
                    value: record.value,
                    unit: record.unit,
                    date: record.date
                )
            }
        }
        invalidatePredictiveCoachPicture()
        dropStaleOrchestratedPredictions()
    }

    func applyCoachWorkoutPlan(_ plan: CloudCoachWorkoutPlan) {
        guard !workout.isWorkoutActive else { return }
        if let remote = plan.todayPlan, !remote.exercises.isEmpty {
            workout.todayWorkout = mapCloudWorkoutPlan(remote)
            return
        }
        if workout.todayWorkout == nil {
            rebuildTodayPlanFromLife()
        }
        if var workout = self.workout.todayWorkout {
            if let name = plan.todayPlan?.name, !name.isEmpty {
                workout.name = name
            } else if let focus = plan.baseline?.focus, !focus.isEmpty {
                workout.name = "\(focus.capitalized) Focus"
            }
            if let intensity = plan.todayPlan?.intensity ?? plan.baseline?.intensity,
               let mapped = WorkoutIntensity(rawValue: intensity) {
                workout.intensity = mapped
            }
            self.workout.todayWorkout = workout
        }
    }

    func mapCloudWorkoutPlan(_ plan: CloudWorkoutPlanDTO) -> WorkoutPlan {
        let exercises = plan.exercises.enumerated().map { index, move in
            Exercise(
                id: move.id ?? "cloud-\(index)",
                name: move.name,
                sets: move.sets,
                reps: move.reps,
                weight: move.weight,
                restSeconds: move.restSeconds ?? 60,
                notes: move.notes
            )
        }
        let mapped = WorkoutPlan(
            id: plan.id ?? "cloud-today",
            name: plan.name,
            type: WorkoutType(rawValue: plan.type ?? "") ?? .strength,
            duration: plan.duration ?? max(20, exercises.count * 8),
            intensity: WorkoutIntensity(rawValue: plan.intensity ?? "") ?? .moderate,
            exercises: exercises
        )
        return scaledWorkout(
            mapped,
            readiness: health.readiness,
            experience: profile.userProfile.experienceLevel
        )
    }

    /// Write the session from *this* moment's life, then open Train idle.
    /// Recovery and "build" both land here — not in chat, and not already started.
    func startLifeShapedSession() {
        if !workout.isWorkoutActive {
            rebuildTodayPlanFromLife()
        }
        navigation.activeTab = .workout
    }

    /// Update user metrics (typically from HealthKit integration)
    func updateMetrics(
        steps: Int? = nil,
        activeCalories: Int? = nil,
        hrv: Int? = nil,
        restingHR: Int? = nil,
        deepSleep: Int? = nil,
        totalSleep: Int? = nil
    ) {
        if let steps = steps { health.dailyMetrics.steps = steps }
        if let activeCalories = activeCalories { health.dailyMetrics.activeCalories = activeCalories }
        if let hrv = hrv { health.dailyMetrics.hrv = hrv }
        if let restingHR = restingHR { health.dailyMetrics.restingHR = restingHR }
        if let deepSleep = deepSleep { health.dailyMetrics.deepSleep = deepSleep }
        if let totalSleep = totalSleep { health.dailyMetrics.totalSleep = totalSleep }

        // Recalculate readiness based on new metrics
        recalculateReadiness()
        invalidatePredictiveCoachPicture()
        dropStaleOrchestratedPredictions()
        AriaLiveGroundingHub.shared.publish(from: self)
    }

    /// Recalculate readiness with the shared ForgeCore formula — the same
    /// calculator and the same Health reader the Watch uses. HRV and resting
    /// HR are read against this person's own normal, not population brackets
    /// (a 25 ms person is not "poorly recovered" every day of their life),
    /// and a missing reading lowers confidence instead of scoring as a bad one.
    ///
    /// The baseline stance is a second, response-only pass. It does not use
    /// yesterday's training. The ring number above still comes from
    /// `ReadinessCalculator` until that blend drops effort too.
    private func recalculateReadiness() {
        refreshBaselinePicture()
        var context = readinessHealthContext
        // A context read before today describes a night that is over. Keep
        // its baselines (they move slowly) and let today's metrics stand in.
        if let readAt = context.readAt, !Calendar.current.isDateInToday(readAt) {
            context.night = nil
            context.hrvMs = nil
            context.restingHR = nil
        }
        // The overnight HRV read for the context beats the daytime average
        // `DailyMetrics` carries; today's metrics fill whatever it lacks.
        if (context.hrvMs ?? 0) <= 0, health.dailyMetrics.hrv > 0 {
            context.hrvMs = Double(health.dailyMetrics.hrv)
        }
        if (context.restingHR ?? 0) <= 0, health.dailyMetrics.restingHR > 0 {
            context.restingHR = Double(health.dailyMetrics.restingHR)
        }
        // Effort stays out of the number. Yesterday's training is tracked on
        // the baseline picture, not folded into this score. The Watch already
        // calls `inputs()` without strain; this matches it.
        var inputs = context.inputs()
        if inputs.sleepMinutes == nil, health.dailyMetrics.totalSleep > 0 {
            inputs.sleepMinutes = Double(health.dailyMetrics.totalSleep)
            if health.dailyMetrics.deepSleep > 0 { inputs.deepSleepMinutes = Double(health.dailyMetrics.deepSleep) }
        }

        let score = ReadinessCalculator.score(from: inputs)
        // Nothing measurable: keep whatever was there rather than painting a
        // red 0 on Home for a morning that simply has not synced yet.
        guard score.confidence > 0 else { return }
        health.readiness.overall = score.overall
        health.readiness.sleepQuality = score.sleepQuality
        health.readiness.recoveryScore = score.recovery
        health.readiness.stressLevel = max(0, 100 - score.recovery)
        health.readiness.energyBank = score.overall
    }

    /// Copies the series already on this phone, then scores off the main
    /// thread. The launch gate's main-thread budget stays with the copy,
    /// not the math. Nothing here is uploaded.
    func refreshBaselinePicture() {
        baselineRefreshGeneration += 1
        let generation = baselineRefreshGeneration
        let calendar = Calendar.current
        let now = Date()
        let nights: [BaselineReadiness.NightInput] = health.sleepData.compactMap { night in
            guard let day = WorkoutHistoryWindow.parseDate(night.date, calendar: calendar) else { return nil }
            let minutes = night.totalHours * 60
            guard minutes > 0 else { return nil }
            return BaselineReadiness.NightInput(day: day, sleepMinutes: minutes, onset: night.onset)
        }
        let trends: [BaselineReadiness.TrendInput] = HealthKitManager.shared.weeklyTrends.map { trend in
            BaselineReadiness.TrendInput(day: trend.date, hrvMs: trend.avgHRV, restingHR: 0)
        }
        let efforts: [BaselineReadiness.EffortInput] = health.workoutHistory.compactMap { workout in
            guard let at = WorkoutHistoryWindow.parseDate(workout.date, calendar: calendar) else { return nil }
            return BaselineReadiness.EffortInput(
                at: at,
                minutes: Double(max(0, workout.duration)),
                hasClockTime: workout.date.contains("T")
            )
        }
        let activeDays = Set(efforts.map { calendar.startOfDay(for: $0.at) })
        let earliest = efforts.map(\.at).min()
        let stamps = efforts.filter(\.hasClockTime).map(\.at)
        // Preferences and the median math stay off the main thread. A prefs
        // sync on the launch path has blown the 2.0s prep budget before.
        Task.detached(priority: .utility) { [weak self] in
            let prior = BaselineSeriesStore.load()
            let assembled = BaselineReadiness.assemble(
                nights: nights,
                trends: trends,
                efforts: efforts,
                calendar: calendar
            )
            let merged = BaselineSeriesLedger.merge(
                existing: prior,
                incoming: assembled.days,
                now: now,
                calendar: calendar
            )
            let readiness = BaselineReadiness.evaluate(days: merged, today: now, calendar: calendar)
            let habit = BaselineHabitGoal.suggest(
                activeDays: activeDays,
                earliestRecord: earliest,
                today: now,
                calendar: calendar
            )
            let slot = HabitTimeSlotter.suggest(timestamps: stamps, calendar: calendar)
            let picture = BaselinePicture(readiness: readiness, habit: habit, timeSlot: slot)
            let applied = await MainActor.run { () -> Bool in
                guard let self, self.baselineRefreshGeneration == generation else { return false }
                self.health.baselinePicture = picture
                return true
            }
            if applied {
                BaselineSeriesStore.save(merged)
            }
        }
    }

    // MARK: - Profile Management

    func connectHealthDevice(_ id: String) {
        var ids = HealthDeviceCatalog.migrateStoredIDs(profile.userProfile.connectedDevices)
        if !ids.contains(id) { ids.append(id) }
        profile.userProfile.connectedDevices = ids
    }

    func disconnectHealthDevice(_ id: String) {
        var ids = HealthDeviceCatalog.migrateStoredIDs(profile.userProfile.connectedDevices)
        ids.removeAll { $0 == id }
        profile.userProfile.connectedDevices = ids
    }

    func mergeSleepDataLocally(_ local: [SleepData]) {
        guard !local.isEmpty else { return }
        var merged = Dictionary(health.sleepData.map { ($0.date, $0) }, uniquingKeysWith: { _, new in new })
        for night in local {
            merged[night.date] = night
        }
        health.sleepData = merged.values.sorted { $0.date > $1.date }
        HealthKitSleepService.shared.rememberSleepSignals(from: health.sleepData)
        if session.isOnboarded, !needsForgePrep {
            Task { await SleepAlarmScheduler.sync(ForgeAlarmStore.shared.alarms, promptIfUndetermined: false) }
        }
        // Only last night counts toward today. After a night without the
        // watch the newest entry can be days old, and that is not today's sleep.
        if let latest = health.sleepData.first, Self.isLastNight(latest) {
            health.dailyMetrics.totalSleep = Int(latest.totalHours * 60)
            health.dailyMetrics.deepSleep = latest.deepMinutes
            recalculateReadiness()
        } else {
            refreshBaselinePicture()
        }
        invalidatePredictiveCoachPicture()
        dropStaleOrchestratedPredictions()
    }

    /// Keyed by bedtime (yesterday) or by wake day (today): either is last night.
    static func isLastNight(_ sleep: SleepData, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard let night = HomeTrendSeries.nightKey(for: sleep, calendar: calendar),
              let yesterday = HomeTrendSeries.lastNight(now: now, calendar: calendar) else { return false }
        return night >= yesterday && night <= calendar.startOfDay(for: now)
    }

    func addSleepData(_ sleep: SleepData) {
        health.sleepData.insert(sleep, at: 0)
        
        // Update daily metrics
        health.dailyMetrics.totalSleep = Int(sleep.totalHours * 60)
        health.dailyMetrics.deepSleep = sleep.deepMinutes
        
        // Recalculate readiness
        recalculateReadiness()
        invalidatePredictiveCoachPicture()
        dropStaleOrchestratedPredictions()
    }
    
    // MARK: - Personal Records
}

/// Cheap fingerprint so Home cards can share one PredictiveCoach.picture.
struct PredictiveCoachPictureKey: Equatable {
    var overall: Int
    var sleepMinutes: Int
    var hrv: Int
    var restingHR: Int
    var steps: Int
    var stress: Int
    var workoutCount: Int
    var lastWorkout: String
    var todayPlan: String
    var didTrainToday: Bool
    var sleepSig: String
    var habitStreak: Int
    var habitDone: Int
    var habitTotal: Int
    var luteal: Bool?
    var socialEnergy: Int
    var hobbies: [String]
    var peopleCount: Int
    var weeklyMood: Int

    var signature: String {
        [
            "\(overall)",
            "\(sleepMinutes)",
            "\(hrv)",
            "\(restingHR)",
            "\(steps)",
            todayPlan,
            didTrainToday ? "1" : "0",
            "\(workoutCount)",
            "\(habitDone)",
            sleepSig,
        ].joined(separator: "|")
    }

    @MainActor
    init(store: AppStore) {
        overall = store.health.readiness.overall
        sleepMinutes = store.health.dailyMetrics.totalSleep
        hrv = store.health.dailyMetrics.hrv
        restingHR = store.health.dailyMetrics.restingHR
        steps = store.health.dailyMetrics.steps
        stress = store.health.readiness.stressLevel
        workoutCount = store.health.workoutHistory.count
        lastWorkout = store.health.workoutHistory.first.map {
            "\($0.date)|\($0.duration)|\($0.intensity.rawValue)"
        } ?? ""
        todayPlan = store.workout.todayWorkout.map {
            "\($0.id)|\($0.duration)|\($0.intensity.rawValue)"
        } ?? ""
        didTrainToday = store.didTrainToday
        sleepSig = store.health.sleepData.prefix(14).map {
            "\($0.date):\($0.score):\($0.totalHours)"
        }.joined(separator: ",")
        let habits = LifestyleWellbeingStore.loadHabits()
        habitStreak = LifestyleWellbeingStore.habitStreak()
        habitDone = habits.filter(\.done).count
        habitTotal = habits.count
        let cycle = MenstrualHealthStore.shared
        if cycle.settings.enabled, cycle.settings.shareWithAria {
            luteal = cycle.snapshot.phase == .luteal
        } else {
            luteal = nil
        }
        let persona = QualityOfLifeLivingStore.loadPersonaForCoaching()
        socialEnergy = Int((persona.socialEnergy0to10 ?? -1) * 10)
        hobbies = (persona.hobbies ?? []).map(\.rawValue)
        peopleCount = PeopleDirectoryStore.load().coachingPeople.count
        weeklyMood = Int((AriaKnowledgeLedgerStore.load().latestWeeklyMood() ?? -1) * 10)
    }
}

/// Last 30 response days, on this phone only. The baseline pass reads it
/// back so a week of HealthKit trends can accumulate instead of resetting.
enum BaselineSeriesStore {
    static let key = "forge.baselineResponseSeries.v1"

    static func load() -> [BaselineReadiness.Day] {
        guard let data = UserDefaults.standard.data(forKey: key),
              let days = try? JSONDecoder().decode([BaselineReadiness.Day].self, from: data) else {
            return []
        }
        return days
    }

    static func save(_ days: [BaselineReadiness.Day]) {
        guard let data = try? JSONEncoder().encode(days) else { return }
        UserDefaults.standard.set(data, forKey: key)
    }
}
