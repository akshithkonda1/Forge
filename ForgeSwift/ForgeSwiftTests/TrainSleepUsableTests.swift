import XCTest
import HealthKit
import SwiftUI
import ForgeCore
@testable import ForgeSwift

/// Locks Train auto-scale, extra-set, and nav copy so the tab stays a session
/// — not a catalog — and Sleep's empty state stays honest.
@MainActor
final class TrainSleepUsableTests: XCTestCase {

    func testTrainTabIsNotNamedWorkout() {
        XCTAssertEqual(TabItem.workout.label, "Train")
        XCTAssertEqual(ForgePrimaryDestination.workout.title, "Train")
    }

    func testAutoScaleCutsVolumeWhenReadinessIsLow() {
        let plan = samplePlan(sets: 4, weight: 135, duration: 45)
        let low = ReadinessData(overall: 40, sleepQuality: 40, recoveryScore: 40, stressLevel: 70, energyBank: 30)
        let scaled = AdaptiveEngine.apply(to: plan, readiness: low, experience: .intermediate)
        XCTAssertTrue(scaled.autoScaled)
        XCTAssertLessThan(scaled.exercises[0].sets, 4)
        XCTAssertLessThan(scaled.exercises[0].weight ?? 135, 135)
        XCTAssertEqual(scaled.scaleHeadline, "A lighter win")
    }

    func testAutoScaleLeavesOnPlanUnmodified() {
        let plan = samplePlan(sets: 4, weight: 135, duration: 45)
        let mid = ReadinessData(overall: 75, sleepQuality: 75, recoveryScore: 75, stressLevel: 40, energyBank: 70)
        let scaled = AdaptiveEngine.apply(to: plan, readiness: mid, experience: .intermediate)
        XCTAssertFalse(scaled.autoScaled)
        XCTAssertEqual(scaled.exercises[0].sets, 4)
        XCTAssertEqual(scaled.exercises[0].weight, 135)
        XCTAssertEqual(scaled.scaleHeadline, "On plan")
    }

    func testSetRecommendationTreatsMissingVitalsAsNoReading() {
        let ready = ReadinessData(overall: 75, sleepQuality: 75, recoveryScore: 75, stressLevel: 40, energyBank: 70)
        func recommend(hr: Int?, zone: Int?, spO2: Int?) -> SetRecommendation {
            AdaptiveEngine.recommend(
                definition: nil, targetReps: 8, targetRPE: 8, baseRest: 90, currentWeight: 100,
                lastRPE: nil, lastReps: nil, readiness: ready, experience: .intermediate,
                currentHR: hr, hrZone: zone, spO2: spO2, painSeverity: nil, painLocation: nil)
        }
        let unknown = recommend(hr: nil, zone: nil, spO2: nil)
        XCTAssertEqual(unknown.primaryAction, .hold)
        XCTAssertFalse(unknown.rationale.contains("O₂"), unknown.rationale)
        XCTAssertEqual(recommend(hr: nil, zone: 5, spO2: nil).primaryAction, .hold)
        XCTAssertEqual(recommend(hr: 130, zone: 2, spO2: 92).primaryAction, .extendRest(45))
        XCTAssertEqual(recommend(hr: 180, zone: 5, spO2: nil).primaryAction, .extendRest(30))

        func context(spO2: Int?) -> ARIALiveContext {
            ARIALiveContext(exerciseName: "Back Squat", setLabel: "Set 1 of 3", weight: 135, reps: "5",
                            heartRate: nil, hrZone: nil, spO2: spO2, elapsed: "00:30", cues: [])
        }
        XCTAssertEqual(ARIACoachService.heuristicFeedback(for: context(spO2: nil)).status, .good)
        XCTAssertEqual(ARIACoachService.heuristicFeedback(for: context(spO2: 92)).status, .adjust)
    }

    func testFormCheckPayloadOmitsUnmeasuredVitals() {
        var ctx = ARIALiveContext(exerciseName: "Back Squat", setLabel: "Set 1 of 3", weight: 135, reps: "5",
                                  heartRate: nil, hrZone: nil, spO2: nil, elapsed: "00:30", cues: [])
        let unmeasured = ARIACoachService.payload(for: ctx)
        XCTAssertNil(unmeasured["heartRate"])
        XCTAssertNil(unmeasured["hrZone"])
        XCTAssertNil(unmeasured["spO2"])

        ctx.heartRate = 142
        ctx.hrZone = 3
        ctx.spO2 = 97
        let measured = ARIACoachService.payload(for: ctx)
        XCTAssertNil(measured["heartRate"])
        XCTAssertNil(measured["hrZone"])
        XCTAssertNil(measured["spO2"])
    }

    func testHeartRateFromBeforeTheSessionIsNotLive() {
        let unit = HKUnit.count().unitDivided(by: .minute())
        let sessionStart = Date(timeIntervalSince1970: 1_800_000_000)
        func sample(_ bpm: Double, at date: Date) -> HKQuantitySample {
            HKQuantitySample(type: HKQuantityType(.heartRate),
                             quantity: HKQuantity(unit: unit, doubleValue: bpm), start: date, end: date)
        }
        let morningResting = sample(58, at: sessionStart.addingTimeInterval(-11 * 3600))
        XCTAssertNil(HealthKitManager.liveHeartRateBPM(from: [morningResting], since: sessionStart, unit: unit))

        let duringSet = sample(131, at: sessionStart.addingTimeInterval(90))
        XCTAssertEqual(HealthKitManager.liveHeartRateBPM(from: [duringSet, morningResting], since: sessionStart, unit: unit), 131)
    }

    func testTwoDevicesSavedByOneAppStayTwoSources() {
        let start = Date()
        let unit = HKUnit.count().unitDivided(by: .minute())
        func sample(_ bpm: Double, device: String) -> HKQuantitySample {
            HKQuantitySample(
                type: HKQuantityType(.heartRate),
                quantity: HKQuantity(unit: unit, doubleValue: bpm),
                start: start,
                end: start,
                device: HKDevice(
                    name: device, manufacturer: nil, model: nil, hardwareVersion: nil,
                    firmwareVersion: nil, softwareVersion: nil, localIdentifier: nil, udiDeviceIdentifier: nil
                ),
                metadata: nil
            )
        }
        let readings = HealthKitManager.heartReadings(
            from: [sample(140, device: "Strap"), sample(40, device: "Ring")],
            since: start,
            unit: unit
        )
        XCTAssertEqual(Set(readings.map(\.sourceID)).count, 2)
    }

    func testAddFeltSetDoesNotUndoScale() {
        let store = AppStore()
        store.workout.todayWorkout = samplePlan(sets: 3, weight: 100, duration: 30)
        store.addFeltSet(exerciseId: "bench")
        XCTAssertEqual(store.workout.todayWorkout?.exercises.first?.sets, 4)
        store.addFeltSet(exerciseId: "missing")
        XCTAssertEqual(store.workout.todayWorkout?.exercises.first?.sets, 4)
    }

    func testTrainDayCallRestWinsOverHighReadiness() {
        XCTAssertEqual(TrainDayCall.resolve(readiness: 90, isRestDay: true, intensity: .high), .rest)
        XCTAssertEqual(TrainDayCall.rest.cta, "Optional easy work")
    }

    func testTrainDayCallRecoverWhenReadinessIsLow() {
        XCTAssertEqual(TrainDayCall.resolve(readiness: 40, isRestDay: false, intensity: .high), .recover)
        XCTAssertEqual(TrainDayCall.resolve(readiness: 80, isRestDay: false, intensity: .high), .train)
        XCTAssertEqual(TrainDayCall.resolve(readiness: 62, isRestDay: false, intensity: .high), .easy)
    }

    func testTrainIntensityChromeIsNotAnAlert() {
        XCTAssertEqual(TrainIntensityChrome.tone(.low).forgeHexString, Color.steel.forgeHexString)
        XCTAssertEqual(TrainIntensityChrome.tone(.moderate).forgeHexString, Color.amber.forgeHexString)
        XCTAssertEqual(TrainIntensityChrome.tone(.high).forgeHexString, Color.ember.forgeHexString)
        XCTAssertEqual(TrainIntensityChrome.tone(.max).forgeHexString, Color.ember.forgeHexString)
        XCTAssertNotEqual(TrainIntensityChrome.tone(.max).forgeHexString, Color.danger.forgeHexString)
        XCTAssertNotEqual(TrainIntensityChrome.tone(.moderate).forgeHexString, Color.warning.forgeHexString)
        XCTAssertNotEqual(TrainIntensityChrome.tone(.low).forgeHexString, Color.success.forgeHexString)
        XCTAssertEqual(TrainDayCall.recover.cta, "Start easy session")
        XCTAssertFalse(TrainDayCall.recover.title.localizedCaseInsensitiveContains("recovery week"))
    }

    func testTrainChromeUsesCalmIntensityAndSetMarks() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift")
        let idle = try String(contentsOf: root.appendingPathComponent("WorkoutView.swift"), encoding: .utf8)
        let live = try String(contentsOf: root.appendingPathComponent("ActiveWorkoutView.swift"), encoding: .utf8)
        let summary = try String(contentsOf: root.appendingPathComponent("WorkoutSummaryView.swift"), encoding: .utf8)
        XCTAssertTrue(idle.contains("TrainIntensityChrome.tone(workout.intensity)"))
        XCTAssertTrue(idle.contains("plannedSetMarks"))
        XCTAssertFalse(idle.contains("energy: workout.intensity.color"))
        XCTAssertTrue(live.contains("TrainIntensityChrome.tone(intensity)"))
        XCTAssertTrue(live.contains("HomeType.heroScore"))
        XCTAssertTrue(summary.contains("Also logged"))
        for text in [idle, live, summary] {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("recovery week"))
        }
    }

    func testAgingQuestionIsNotClassifiedAsTraining() {
        let gen = RuleBasedResponseGenerator()
        XCTAssertEqual(gen.domain(of: "what's my training age?"), .aging)
        XCTAssertEqual(gen.domain(of: "how old am I compared to fitness age"), .aging)
        XCTAssertEqual(gen.domain(of: "what should I train today?"), .training)
    }

    func testAgingLiveFetchIsAllowedWithoutLocalTestingGate() {
        XCTAssertTrue(
            AriaWebResearch.liveFetchAllowed(question: "what's my training age?", domainRawValue: "lifestyle")
        )
        XCTAssertTrue(
            AriaWebResearch.liveFetchAllowed(question: "hello", domainRawValue: "aging")
        )
        XCTAssertTrue(
            AriaWebResearch.isResearchWorthy(text: "what's my fitness age?", leadingDomain: .lifestyle)
        )
        XCTAssertTrue(
            AriaWebResearch.isDummyResearchWorthy(text: "VO2 max cardiorespiratory fitness")
        )
    }

    func testVendorAgesReachLifestyleAndTrainBridge() {
        AgingVendorStore.replaceAll([
            AgingVendorAge(kind: .fitness, years: 32, confidence: 0.9, source: "garmin"),
            AgingVendorAge(kind: .inner, years: 33, confidence: 0.8, source: "ultrahuman")
        ])
        defer { AgingVendorStore.replaceAll([]) }
        let snap = AgingBridge.snapshot(age: 38, sexFemale: false, stats: nil)
        XCTAssertLessThan(snap.biologicalAge ?? 99, 38)
        XCTAssertTrue(snap.sources.contains { $0.contains("garmin") })
        XCTAssertTrue(snap.hasComparison)
    }

    func testOpenTrainHomeDoesNotStartTheWorkout() {
        let store = AppStore()
        store.workout.todayWorkout = samplePlan(sets: 3, weight: 100, duration: 30)
        store.openTrainHome()
        XCTAssertFalse(store.workout.isWorkoutActive)
        XCTAssertEqual(store.navigation.activeTab, .workout)
        XCTAssertNotNil(store.workout.todayWorkout)
    }

    func testLifeShapedSessionLandsOnTrainIdle() {
        let store = AppStore()
        store.startLifeShapedSession()
        XCTAssertFalse(store.workout.isWorkoutActive)
        XCTAssertEqual(store.navigation.activeTab, .workout)
        XCTAssertNotNil(store.workout.todayWorkout)
    }

    func testHomePrimaryActionOpensSessionInsteadOfStarting() {
        let action = HomePrimaryAction.startWorkout(id: "p", name: "Push")
        XCTAssertFalse(action.title.localizedCaseInsensitiveContains("start"))
        XCTAssertTrue(action.title.localizedCaseInsensitiveContains("session"))
        XCTAssertEqual(action.icon, "dumbbell.fill")
    }

    func testWriteTodaysSessionDoesNotStartTheWorkout() {
        let store = AppStore()
        store.rebuildTodayPlanFromLife()
        XCTAssertFalse(store.workout.isWorkoutActive)
        XCTAssertNotNil(store.workout.todayWorkout)
    }

    func testSleepEmptyCopyNeverAsksAriaWhenThereIsNoNight() {
        let copy = HealthKitSleepService.dayEmptyCopy(healthConnected: true)
        XCTAssertFalse(copy.cta.localizedCaseInsensitiveContains("ask"))
        XCTAssertTrue(copy.message.localizedCaseInsensitiveContains("apple health"))
    }

    func testHomeEasySessionCopyIsCoachNotClinical() {
        let store = AppStore()
        store.health.dailyMetrics.hrv = 55
        store.health.readiness.overall = 40
        let action = HomePrimaryAction.resolve(store: store)
        XCTAssertEqual(action.title, HomeCoachCopy.easySessionTitle)
        guard case .recoveryDay(let reason) = action else {
            return XCTFail("low readiness with a life signal should be an easy day")
        }
        for banned in HomeCoachCopy.bannedPhrases {
            XCTAssertFalse(reason.localizedCaseInsensitiveContains(banned), reason)
            XCTAssertFalse(action.title.localizedCaseInsensitiveContains(banned))
        }
        XCTAssertEqual(reason, HomeCoachCopy.easyDayLow)
    }

    func testHomeCoachCopyNeverUsesBannedPhrases() {
        let samples = [
            HomeCoachCopy.easySessionTitle,
            HomeCoachCopy.easyDayGuidance,
            HomeCoachCopy.easyDayLow,
            HomeCoachCopy.pulledBack(score: 62),
            HomeCoachCopy.nextNow,
            HomeCoachCopy.lighterWin,
            HomeReadiness.label(40),
            HomeReadiness.voiceOverLabel(72),
        ]
        for sample in samples {
            for banned in HomeCoachCopy.bannedPhrases {
                XCTAssertFalse(sample.localizedCaseInsensitiveContains(banned), sample)
            }
        }
        XCTAssertEqual(HomeReadiness.label(90), "Peak")
        XCTAssertEqual(HomeReadiness.voiceOverLabel(72), "Readiness 72 out of 100, Good")
    }

    func testHomeTrendSeriesNeedsThreeNightsAndClampsScores() {
        XCTAssertTrue(HomeTrendSeries.points(from: [
            SleepData(date: "2026-09-24", totalHours: 7, deepMinutes: 60, remMinutes: 80, lightMinutes: 200, awakeMinutes: 20, score: 70),
            SleepData(date: "2026-09-25", totalHours: 7, deepMinutes: 60, remMinutes: 80, lightMinutes: 200, awakeMinutes: 20, score: 80),
        ], now: fridaySep25).isEmpty)

        let nights = [
            SleepData(date: "2026-09-25", totalHours: 7.2, deepMinutes: 70, remMinutes: 90, lightMinutes: 210, awakeMinutes: 15, score: 50),
            SleepData(date: "2026-09-24", totalHours: 7.2, deepMinutes: 70, remMinutes: 90, lightMinutes: 210, awakeMinutes: 15, score: 140),
            SleepData(date: "2026-09-23", totalHours: 6.8, deepMinutes: 50, remMinutes: 80, lightMinutes: 200, awakeMinutes: 25, score: 90),
            SleepData(date: "2026-09-22", totalHours: 6.1, deepMinutes: 40, remMinutes: 70, lightMinutes: 190, awakeMinutes: 30, score: 10),
        ]
        let snapshot = HomeTrendSeries.snapshot(from: nights, now: fridaySep25)
        let points = snapshot.points
        XCTAssertEqual(points.map(\.score), [30, 90, 100])
        XCTAssertEqual(points.map(\.rawScore), [10, 90, 140])
        XCTAssertEqual(HomeTrendSeries.average(points), 73)
        XCTAssertEqual(HomeTrendSeries.rawAverage(points), 80)

        let calendar = Calendar.current
        XCTAssertEqual(points.map { calendar.component(.day, from: $0.date) }, [22, 23, 24])
        XCTAssertEqual(points.map { calendar.component(.month, from: $0.date) }, [9, 9, 9])
        XCTAssertEqual(snapshot.missingNights, 4)
        XCTAssertFalse(points.contains { calendar.component(.day, from: $0.date) == 25 })

        let spoken = HomeTrendSeries.accessibilitySummary(snapshot)
        XCTAssertTrue(spoken.hasPrefix("Sleep score, last seven nights"), spoken)
        XCTAssertTrue(spoken.contains("Latest 140"), spoken)
        XCTAssertTrue(spoken.contains("average 80"), spoken)
        XCTAssertTrue(spoken.contains("4 nights missing"), spoken)
        XCTAssertFalse(spoken.contains("skipped"), spoken)
        XCTAssertEqual(HomeTrendSeries.headerTitle, "SLEEP · LAST 7 NIGHTS")
        XCTAssertEqual(HomeTrendSeries.trendWindowDays, 7)
        XCTAssertEqual(HomeTrendSeries.trendWindowAnchor, "lastNight")
        XCTAssertEqual(HomeTrendSeries.trendPoints, "window")
        XCTAssertEqual(HomeTrendSeries.nightDate, "bedtime")
        XCTAssertEqual(HomeTrendSeries.nightCutoffHour, 12)
        XCTAssertEqual(HomeTrendSeries.loadingVoiceOver, "Sleep, last seven nights, loading")
        XCTAssertEqual(HomeTrendSeries.expandHint, "Shows more detail")
        XCTAssertGreaterThanOrEqual(HomeMetrics.heroFieldSize, 90)
    }

    func testHomeTrendSeriesDropsUnparseableDatesWithoutCountingThem() {
        let nights = [
            SleepData(date: "2026-09-25", totalHours: 7.2, deepMinutes: 70, remMinutes: 90, lightMinutes: 210, awakeMinutes: 15, score: 80),
            SleepData(date: "not-a-date", totalHours: 6.0, deepMinutes: 40, remMinutes: 70, lightMinutes: 180, awakeMinutes: 20, score: 50),
            SleepData(date: "2026-09-23", totalHours: 6.8, deepMinutes: 50, remMinutes: 80, lightMinutes: 200, awakeMinutes: 25, score: 70),
            SleepData(date: "2026-09-22", totalHours: 6.1, deepMinutes: 40, remMinutes: 70, lightMinutes: 190, awakeMinutes: 30, score: 60),
            SleepData(date: "2026-09-21", totalHours: 6.0, deepMinutes: 40, remMinutes: 70, lightMinutes: 185, awakeMinutes: 28, score: 55),
        ]
        let snapshot = HomeTrendSeries.snapshot(from: nights, now: fridaySep25)
        XCTAssertEqual(snapshot.points.map(\.score), [55, 60, 70])
        XCTAssertEqual(snapshot.points.count, 3)
        XCTAssertEqual(snapshot.missingNights, 4)
        XCTAssertNil(HomeTrendSeries.parseNightDate("not-a-date"))

        let spoken = HomeTrendSeries.accessibilitySummary(snapshot)
        XCTAssertTrue(spoken.hasPrefix("Sleep score, last seven nights"), spoken)
        XCTAssertTrue(spoken.contains("4 nights missing"), spoken)
        XCTAssertFalse(spoken.contains("skipped"), spoken)
    }

    func testHomeTrendSeriesMonWedThuGapCountsFourMissingNights() {
        // now = Fri 2026-09-25 → lastNight Thu 24 → window Fri 18 … Thu 24.
        // Present: Mon 21, Wed 23, Thu 24. Missing: 18, 19, 20, 22.
        let nights = [
            SleepData(date: "2026-09-24", totalHours: 7.0, deepMinutes: 60, remMinutes: 80, lightMinutes: 200, awakeMinutes: 20, score: 80),
            SleepData(date: "2026-09-23", totalHours: 6.8, deepMinutes: 50, remMinutes: 80, lightMinutes: 200, awakeMinutes: 25, score: 70),
            SleepData(date: "2026-09-21", totalHours: 6.5, deepMinutes: 45, remMinutes: 75, lightMinutes: 190, awakeMinutes: 30, score: 60),
        ]
        let snapshot = HomeTrendSeries.snapshot(from: nights, now: fridaySep25)
        XCTAssertEqual(snapshot.points.count, 3)
        XCTAssertEqual(snapshot.missingNights, 4)
        XCTAssertEqual(HomeTrendSeries.missingPhrase(snapshot.missingNights), "4 nights missing")
        XCTAssertEqual(HomeTrendSeries.missingPhrase(1), "1 night missing")

        let spoken = HomeTrendSeries.accessibilitySummary(snapshot)
        XCTAssertTrue(spoken.contains("4 nights missing"), spoken)
        XCTAssertFalse(spoken.contains("0 nights missing"), spoken)
        XCTAssertFalse(spoken.contains("skipped"), spoken)
    }

    func testHomeTrendSeriesTrailingGapAfterWatchOffCountsMissingNights() {
        // now = Fri 2026-09-25 → lastNight Thu 24 → window Fri 18 … Thu 24.
        // Points only Fri 18 through Mon 21 (4 nights). Missing Tue 22, Wed 23, Thu 24.
        // Sep 17 is older than the window and must not plot or speak.
        let nights = [
            SleepData(date: "2026-09-21", totalHours: 7.0, deepMinutes: 60, remMinutes: 80, lightMinutes: 200, awakeMinutes: 20, score: 80),
            SleepData(date: "2026-09-20", totalHours: 6.8, deepMinutes: 50, remMinutes: 80, lightMinutes: 200, awakeMinutes: 25, score: 70),
            SleepData(date: "2026-09-19", totalHours: 6.6, deepMinutes: 48, remMinutes: 76, lightMinutes: 195, awakeMinutes: 28, score: 65),
            SleepData(date: "2026-09-18", totalHours: 6.4, deepMinutes: 45, remMinutes: 75, lightMinutes: 190, awakeMinutes: 30, score: 60),
            SleepData(date: "2026-09-17", totalHours: 6.2, deepMinutes: 40, remMinutes: 70, lightMinutes: 180, awakeMinutes: 32, score: 50),
        ]
        let snapshot = HomeTrendSeries.snapshot(from: nights, now: fridaySep25)
        XCTAssertEqual(snapshot.points.count, 4)
        XCTAssertEqual(snapshot.missingNights, 3)
        XCTAssertEqual(HomeTrendSeries.missingPhrase(snapshot.missingNights), "3 nights missing")
        XCTAssertFalse(snapshot.points.contains { Calendar.current.component(.day, from: $0.date) == 17 })
        XCTAssertEqual(
            HomeTrendSeries.lastNight(now: fridaySep25).map { Calendar.current.startOfDay(for: $0) },
            Calendar.current.startOfDay(for: ymd("2026-09-24"))
        )

        let spoken = HomeTrendSeries.accessibilitySummary(snapshot)
        XCTAssertTrue(spoken.contains("3 nights missing"), spoken)
        XCTAssertFalse(spoken.contains("skipped"), spoken)
        XCTAssertFalse(spoken.contains("50"), spoken)
    }

    func testHomeTrendSeriesFullSevenNightsOmitsMissingPhrase() {
        // Full window is Fri 18 through Thu 24 when now = Fri 25.
        let nights = (18...24).map { day in
            SleepData(
                date: String(format: "2026-09-%02d", day),
                totalHours: 7,
                deepMinutes: 60,
                remMinutes: 80,
                lightMinutes: 200,
                awakeMinutes: 20,
                score: 70 + (day - 18)
            )
        }.reversed()
        let snapshot = HomeTrendSeries.snapshot(from: Array(nights), now: fridaySep25)
        XCTAssertEqual(snapshot.points.count, 7)
        XCTAssertEqual(snapshot.missingNights, 0)
        XCTAssertNil(HomeTrendSeries.missingPhrase(snapshot.missingNights))

        let spoken = HomeTrendSeries.accessibilitySummary(snapshot)
        XCTAssertTrue(spoken.hasPrefix("Sleep score, last seven nights"), spoken)
        XCTAssertFalse(spoken.contains("missing"), spoken)
        XCTAssertFalse(spoken.contains("skipped"), spoken)
    }

    func testHomeTrendSeriesVoiceOverSpeaksRawScoreBelowPlotFloor() {
        let nights = [
            SleepData(date: "2026-09-25", totalHours: 7.0, deepMinutes: 60, remMinutes: 80, lightMinutes: 200, awakeMinutes: 20, score: 99),
            SleepData(date: "2026-09-24", totalHours: 7.0, deepMinutes: 60, remMinutes: 80, lightMinutes: 200, awakeMinutes: 20, score: 70),
            SleepData(date: "2026-09-23", totalHours: 6.8, deepMinutes: 50, remMinutes: 80, lightMinutes: 200, awakeMinutes: 25, score: 65),
            SleepData(date: "2026-09-22", totalHours: 6.1, deepMinutes: 40, remMinutes: 70, lightMinutes: 190, awakeMinutes: 30, score: 22),
        ]
        let snapshot = HomeTrendSeries.snapshot(from: nights, now: fridaySep25)
        XCTAssertEqual(snapshot.points.map(\.rawScore), [22, 65, 70])
        XCTAssertEqual(snapshot.points.map(\.score), [30, 65, 70])
        XCTAssertEqual(snapshot.points[0].score, 30)
        XCTAssertEqual(snapshot.points[0].rawScore, 22)
        XCTAssertFalse(snapshot.points.contains { Calendar.current.component(.day, from: $0.date) == 25 })
        XCTAssertEqual(snapshot.missingNights, 4)

        let spoken = HomeTrendSeries.accessibilitySummary(snapshot)
        let pointLabel = HomeTrendSeries.pointAccessibilityLabel(snapshot.points[0])
        XCTAssertTrue(spoken.contains("22"), spoken)
        XCTAssertTrue(spoken.contains("Latest 70"), spoken)
        XCTAssertFalse(spoken.contains("Latest 99"), spoken)
        XCTAssertFalse(spoken.contains("99"), spoken)
        XCTAssertTrue(pointLabel.hasSuffix(" 22"), pointLabel)
        XCTAssertFalse(pointLabel.contains("30"), pointLabel)
    }

    func testHomeTrendSeriesLastNightJustAfterChicagoMidnightUsesLocalCalendar() {
        var chicago = Calendar(identifier: .gregorian)
        chicago.timeZone = TimeZone(identifier: "America/Chicago")!
        let now = chicago.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 0, minute: 5))!
        let stamp = chicago.date(from: DateComponents(year: 2026, month: 9, day: 24, hour: 23, minute: 30))!

        let anchor = HomeTrendSeries.lastNight(now: now, calendar: chicago)
        XCTAssertEqual(chicago.component(.day, from: anchor!), 24)
        XCTAssertEqual(chicago.component(.month, from: anchor!), 9)
        XCTAssertEqual(
            HomeTrendSeries.windowDays(now: now, calendar: chicago).map { chicago.component(.day, from: $0) },
            [18, 19, 20, 21, 22, 23, 24]
        )

        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        XCTAssertEqual(utc.component(.day, from: stamp), 25, "23:30 Chicago is already 25 in UTC")
        let utcAnchor = HomeTrendSeries.lastNight(now: now, calendar: utc)!
        XCTAssertGreaterThan(
            utc.startOfDay(for: stamp),
            utc.startOfDay(for: utcAnchor),
            "UTC lastNight would drop the Thu 23:30 Chicago stamp"
        )

        let iso = ISO8601DateFormatter()
        iso.timeZone = chicago.timeZone
        iso.formatOptions = [.withInternetDateTime]
        let nights = [
            SleepData(date: iso.string(from: stamp), totalHours: 7.0, deepMinutes: 60, remMinutes: 80, lightMinutes: 200, awakeMinutes: 20, score: 80),
            SleepData(date: "2026-09-23", totalHours: 6.8, deepMinutes: 50, remMinutes: 80, lightMinutes: 200, awakeMinutes: 25, score: 70),
            SleepData(date: "2026-09-22", totalHours: 6.5, deepMinutes: 45, remMinutes: 75, lightMinutes: 190, awakeMinutes: 30, score: 60),
        ]
        let snapshot = HomeTrendSeries.snapshot(from: nights, now: now, calendar: chicago)
        XCTAssertEqual(snapshot.points.count, 3)
        XCTAssertTrue(snapshot.points.contains { chicago.component(.day, from: $0.date) == 24 })
        XCTAssertEqual(chicago.component(.day, from: snapshot.points.last!.date), 24)
        XCTAssertEqual(snapshot.missingNights, 4)
    }

    func testHomeTrendSeriesBedtimeThursday2330IsThursdayNightInWindow() {
        let chicago = chicagoCalendar
        let now = chicagoMorningFriday
        let bedtime = chicagoDate(day: 24, hour: 23, minute: 30)
        XCTAssertEqual(chicago.component(.day, from: HomeTrendSeries.nightKey(fromBedtime: bedtime, calendar: chicago)), 24)

        let snapshot = HomeTrendSeries.snapshot(
            from: [bedtimeSleep(on: bedtime, score: 80)] + windowCompanionsExcludingThursday,
            now: now,
            calendar: chicago
        )
        XCTAssertEqual(snapshot.points.count, 3)
        XCTAssertTrue(snapshot.points.contains { chicago.component(.day, from: $0.date) == 24 })
        XCTAssertEqual(chicago.component(.day, from: snapshot.points.last!.date), 24)
        XCTAssertEqual(snapshot.missingNights, 4)
    }

    func testHomeTrendSeriesBedtimeFriday0030IsThursdayNightInWindow() {
        let chicago = chicagoCalendar
        let now = chicagoMorningFriday
        let bedtime = chicagoDate(day: 25, hour: 0, minute: 30)
        XCTAssertEqual(chicago.component(.day, from: HomeTrendSeries.nightKey(fromBedtime: bedtime, calendar: chicago)), 24)

        let snapshot = HomeTrendSeries.snapshot(
            from: [bedtimeSleep(on: bedtime, score: 80)] + windowCompanionsExcludingThursday,
            now: now,
            calendar: chicago
        )
        XCTAssertEqual(snapshot.points.count, 3)
        XCTAssertTrue(snapshot.points.contains { chicago.component(.day, from: $0.date) == 24 })
        XCTAssertEqual(chicago.component(.day, from: snapshot.points.last!.date), 24)
        XCTAssertEqual(snapshot.missingNights, 4)
    }

    func testHomeTrendSeriesBedtimeFriday1159IsThursdayNightInWindow() {
        let chicago = chicagoCalendar
        let now = chicagoMorningFriday
        let bedtime = chicagoDate(day: 25, hour: 11, minute: 59)
        XCTAssertEqual(chicago.component(.day, from: HomeTrendSeries.nightKey(fromBedtime: bedtime, calendar: chicago)), 24)

        let snapshot = HomeTrendSeries.snapshot(
            from: [bedtimeSleep(on: bedtime, score: 80)] + windowCompanionsExcludingThursday,
            now: now,
            calendar: chicago
        )
        XCTAssertEqual(snapshot.points.count, 3)
        XCTAssertTrue(snapshot.points.contains { chicago.component(.day, from: $0.date) == 24 })
        XCTAssertEqual(chicago.component(.day, from: snapshot.points.last!.date), 24)
        XCTAssertEqual(snapshot.missingNights, 4)
    }

    func testHomeTrendSeriesBedtimeFriday1200IsFridayNightOutsideWindow() {
        let chicago = chicagoCalendar
        let now = chicagoDate(day: 25, hour: 13)
        let bedtime = chicagoDate(day: 25, hour: 12)
        XCTAssertEqual(chicago.component(.day, from: HomeTrendSeries.nightKey(fromBedtime: bedtime, calendar: chicago)), 25)

        let snapshot = HomeTrendSeries.snapshot(
            from: [bedtimeSleep(on: bedtime, score: 90)] + [
                dateOnlySleep("2026-09-24", score: 80),
                dateOnlySleep("2026-09-23", score: 70),
                dateOnlySleep("2026-09-22", score: 60),
            ],
            now: now,
            calendar: chicago
        )
        XCTAssertEqual(snapshot.points.count, 3)
        XCTAssertFalse(snapshot.points.contains { chicago.component(.day, from: $0.date) == 25 })
        XCTAssertEqual(chicago.component(.day, from: snapshot.points.last!.date), 24)
        XCTAssertEqual(snapshot.missingNights, 4)
    }

    func testHomeTrendSeriesPrefersOnsetBedtimeOverWakeDatedString() {
        let chicago = chicagoCalendar
        let now = chicagoMorningFriday
        let onset = chicagoDate(day: 24, hour: 23, minute: 30)
        let dummyStyle = SleepData(
            date: "2026-09-25",
            totalHours: 7.0,
            deepMinutes: 60,
            remMinutes: 80,
            lightMinutes: 200,
            awakeMinutes: 20,
            score: 80,
            onset: onset
        )
        let snapshot = HomeTrendSeries.snapshot(
            from: [dummyStyle] + windowCompanionsExcludingThursday,
            now: now,
            calendar: chicago
        )
        XCTAssertEqual(chicago.component(.day, from: HomeTrendSeries.nightKey(for: dummyStyle, calendar: chicago)!), 24)
        XCTAssertEqual(snapshot.points.count, 3)
        XCTAssertEqual(chicago.component(.day, from: snapshot.points.last!.date), 24)
        XCTAssertFalse(snapshot.points.contains { chicago.component(.day, from: $0.date) == 25 })
    }

    func testOnboardingWidgetUsesStoredNightDateNotRekeyedOnset() {
        // #381 called nightKey(for:), which re-applies the noon cutoff to
        // onset. A HealthKit night already stored as night_date "2026-09-24"
        // with a 10:00 onset then keys to the 23rd and last-night widgets
        // stay empty.
        let chicago = chicagoCalendar
        let lastNight = chicago.date(from: DateComponents(year: 2026, month: 9, day: 24))!
        let onset = chicagoDate(day: 24, hour: 10)
        let night = SleepData(
            date: "2026-09-24",
            totalHours: 7.4,
            deepMinutes: 80,
            remMinutes: 90,
            lightMinutes: 210,
            awakeMinutes: 18,
            score: 86,
            onset: onset
        )
        let rekeyed = HomeTrendSeries.nightKey(for: night, calendar: chicago)
        XCTAssertEqual(chicago.component(.day, from: rekeyed!), 23)
        let nightDate = HomeTrendSeries.parseNightDate(night.date, calendar: chicago).map {
            chicago.startOfDay(for: $0)
        }
        XCTAssertEqual(chicago.component(.day, from: nightDate!), 24)
        XCTAssertNil(
            HealthKitOnboardingAuthorization.publishedSleepFields(
                nightKey: rekeyed,
                lastNight: lastNight,
                hours: night.totalHours,
                score: night.score,
                calendar: chicago
            )
        )
        let published = HealthKitOnboardingAuthorization.publishedSleepFields(
            nightKey: nightDate,
            lastNight: lastNight,
            hours: night.totalHours,
            score: night.score,
            calendar: chicago
        )
        XCTAssertEqual(published?.hours, 7.4)
        XCTAssertEqual(published?.score, 86)
    }

    private var fridaySep25: Date { ymd("2026-09-25") }

    private var chicagoCalendar: Calendar {
        var chicago = Calendar(identifier: .gregorian)
        chicago.timeZone = TimeZone(identifier: "America/Chicago")!
        return chicago
    }

    private var chicagoMorningFriday: Date {
        chicagoDate(day: 25, hour: 8)
    }

    private var windowCompanionsExcludingThursday: [SleepData] {
        [
            dateOnlySleep("2026-09-23", score: 70),
            dateOnlySleep("2026-09-22", score: 60),
        ]
    }

    private func chicagoDate(day: Int, hour: Int, minute: Int = 0) -> Date {
        chicagoCalendar.date(from: DateComponents(year: 2026, month: 9, day: day, hour: hour, minute: minute))!
    }

    private func bedtimeSleep(on start: Date, score: Int) -> SleepData {
        let iso = ISO8601DateFormatter()
        iso.timeZone = chicagoCalendar.timeZone
        iso.formatOptions = [.withInternetDateTime]
        return SleepData(
            date: iso.string(from: start),
            totalHours: 7.0,
            deepMinutes: 60,
            remMinutes: 80,
            lightMinutes: 200,
            awakeMinutes: 20,
            score: score,
            onset: start
        )
    }

    private func dateOnlySleep(_ raw: String, score: Int) -> SleepData {
        SleepData(date: raw, totalHours: 6.8, deepMinutes: 50, remMinutes: 80, lightMinutes: 200, awakeMinutes: 25, score: score)
    }

    private func ymd(_ raw: String) -> Date {
        DateFormatter.cachedYMD.date(from: raw)!
    }

    private func samplePlan(sets: Int, weight: Int, duration: Int) -> WorkoutPlan {
        WorkoutPlan(
            id: "train-test",
            name: "Push",
            type: .strength,
            duration: duration,
            intensity: .high,
            exercises: [
                Exercise(
                    id: "bench",
                    name: "Bench Press",
                    sets: sets,
                    reps: "8",
                    weight: weight,
                    restSeconds: 90,
                    notes: nil
                )
            ]
        )
    }

    func testPredictiveCoachPictureCachesUntilInputsChange() {
        let store = AppStore()
        store.health.readiness.overall = 72
        store.health.dailyMetrics.totalSleep = 420
        store.health.dailyMetrics.hrv = 55
        let firstKey = PredictiveCoachPictureKey(store: store)
        _ = store.predictiveCoachPicture()
        XCTAssertEqual(store.cachedPredictiveCoachPictureKey, firstKey)
        _ = store.predictiveCoachPicture()
        XCTAssertEqual(store.cachedPredictiveCoachPictureKey, firstKey)
        store.health.readiness.overall = 41
        _ = store.predictiveCoachPicture()
        XCTAssertNotEqual(store.cachedPredictiveCoachPictureKey, firstKey)
    }
}

@MainActor
final class LifestyleWellbeingHeroTests: XCTestCase {

    func testQualityOfLifeAverageRounds() {
        XCTAssertNil(LifestyleQoLChart.average([]))
        XCTAssertEqual(LifestyleQoLChart.average([10, 20, 30]), 20)
        XCTAssertEqual(LifestyleQoLChart.average([1, 2]), 2)
    }

    func testMonotoneCurveStaysBetweenNeighboringScores() {
        let scores = [5, 40, 40, 10, 90, 20, 0, 100, 0]
        let steps = 8
        let samples = LifestyleQoLChart.monotoneSamples(scores, stepsPerSegment: steps)
        XCTAssertEqual(samples.count, (scores.count - 1) * steps + 1)
        XCTAssertEqual(samples.first ?? -1, 5, accuracy: 0.001)
        XCTAssertEqual(samples.last ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(LifestyleQoLChart.monotoneSamples([]), [] as [Double])
        XCTAssertEqual(LifestyleQoLChart.monotoneSamples([42]), [42.0])
        for index in 0..<(scores.count - 1) {
            let low = Double(min(scores[index], scores[index + 1]))
            let high = Double(max(scores[index], scores[index + 1]))
            let start = index * steps
            let end = start + steps
            for sample in samples[start...end] {
                XCTAssertGreaterThanOrEqual(sample, low - 0.001, "segment \(index) left \(low)...\(high)")
                XCTAssertLessThanOrEqual(sample, high + 0.001, "segment \(index) left \(low)...\(high)")
            }
        }
    }

    func testWellbeingOpensOnTheQualityOfLifeHero() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift")
        let wellbeing = try String(contentsOf: root.appendingPathComponent("LifestyleWellbeingView.swift"), encoding: .utf8)
        let optimization = try String(contentsOf: root.appendingPathComponent("LifestyleOptimizationView.swift"), encoding: .utf8)
        let health = try String(contentsOf: root.appendingPathComponent("LifestyleHealthCards.swift"), encoding: .utf8)
        let bodyStart = wellbeing.range(of: "struct WellbeingView")!
        let next = wellbeing.range(of: "struct MindfulTrendCard")!
        let body = wellbeing[bodyStart.lowerBound..<next.lowerBound]
        let hero = body.range(of: "MultiArcQOLCard")
        let trend = body.range(of: "QOLTrendCard")
        let habits = body.range(of: "DailyHabitsCard")
        XCTAssertNotNil(hero)
        XCTAssertNotNil(trend)
        XCTAssertNotNil(habits)
        if let hero, let trend, let habits {
            XCTAssertLessThan(hero.lowerBound, habits.lowerBound)
            XCTAssertLessThan(trend.lowerBound, habits.lowerBound)
        }
        XCTAssertTrue(wellbeing.contains("monotoneSamples"))
        XCTAssertTrue(wellbeing.contains("rendersAsynchronously: true"))
        XCTAssertTrue(wellbeing.contains("reduceMotion ? CGFloat(1) : reveal"))
        XCTAssertFalse(wellbeing.contains("AreaMark"))
        XCTAssertFalse(wellbeing.contains("import Charts"))
        XCTAssertTrue(health.contains("rendersAsynchronously: true"))
        XCTAssertTrue(health.contains("reduceMotion ? CGFloat(1) : reveal"))
        XCTAssertFalse(health.contains("ForgeMotion.sweep"))
        XCTAssertFalse(optimization.contains("MultiArcQOLCard"))
        XCTAssertFalse(optimization.contains("QOLTrendCard"))
        XCTAssertFalse(health.contains("Consider Active Recovery"))
        XCTAssertFalse(health.contains("Recovery Status"))
        XCTAssertTrue(health.contains("Keep today light"))
        for text in [wellbeing, optimization, health] {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("recovery week"))
        }
    }

    func testTrainDayCallTitlesAvoidRecoverWording() {
        for call in [TrainDayCall.rest, .recover, .easy, .train] {
            XCTAssertFalse(call.title.localizedCaseInsensitiveContains("recover"), call.title)
            XCTAssertFalse(call.cta.localizedCaseInsensitiveContains("recover"), call.cta)
        }
        XCTAssertEqual(TrainDayCall.recover.title, "Easy day")
    }

    func testLifestyleTargetsDerivesPersonalizedCarbAndFatGrams() {
        let store = AppStore()
        var profile = store.profile.userProfile
        profile.weight = 80
        profile.fitnessGoals = [.buildMuscle]
        let overrides = NutritionPreferences(proteinGrams: 190, calorieTarget: 2_800)
        let targets = LifestyleTargets.resolve(profile: profile, overrides: overrides)
        XCTAssertEqual(targets.calorieTarget, 2_800)
        XCTAssertEqual(targets.proteinGrams, 190)
        // 25% of 2800 / 9 = 77.7 -> 78g fat; remaining 2800 - 760 - 702 = 1338 / 4 = 334.5 -> 335g carbs.
        XCTAssertEqual(targets.fatGrams, 78)
        XCTAssertEqual(targets.carbGrams, 335)
    }

    func testSetLoggerPanelAndNutritionTargetsAndVoiceCoachFixes() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift")
        let panels = try String(contentsOf: root.appendingPathComponent("ActiveWorkoutPanels.swift"), encoding: .utf8)
        XCTAssertTrue(panels.contains("if exercise.weight != nil {"))
        XCTAssertFalse(panels.contains("if exercise.weight != nil && proposedWeight > 0"))

        let nutrition = try String(contentsOf: root.appendingPathComponent("LifestyleNutritionView.swift"), encoding: .utf8)
        XCTAssertTrue(nutrition.contains("store.lifestyleTargets"))
        XCTAssertFalse(nutrition.contains("targetCal: Int { 2600 }"))

        let voiceCoach = try String(contentsOf: root.appendingPathComponent("VoiceCoachManager.swift"), encoding: .utf8)
        XCTAssertTrue(voiceCoach.contains("hasTapInstalled"))
        XCTAssertTrue(voiceCoach.contains("let captured = self.transcribedText"))

        let chatView = try String(contentsOf: root.appendingPathComponent("ChatView.swift"), encoding: .utf8)
        XCTAssertTrue(chatView.contains("weeklyReviewAutoPresenter = presenter"))
        XCTAssertTrue(chatView.contains("presenter.chatAppeared()"))
    }
}
