import XCTest
@testable import ForgeSwift

@MainActor
final class CycleCoachingCopyTests: XCTestCase {

    func testUserFacingCycleCopyNeverSaysRecovery() {
        let surfaces: [(String, String)] = [
            ("disclaimer", MenstrualCycleEngine.disclaimer),
            ("luteal training", MenstrualPhase.luteal.trainingBias),
            ("endo tracking", CycleCondition.endometriosis.trackingImplication),
            ("aria system", CycleAriaAnalyst.systemDirective),
            ("aria disclaimer", CycleAriaAnalyst.lifestyleDisclaimer),
        ]
        for (name, text) in surfaces {
            XCTAssertFalse(text.localizedCaseInsensitiveContains("recovery"), "\(name): \(text)")
        }
        for phase in MenstrualPhase.allCases {
            for domain: CoachingDomain in [.workout, .nutrition, .sleep, .stress, .general] {
                let high = CyclePhaseCoachingDirective.directive(
                    for: phase, domain: domain, confidence: 0.9
                )
                XCTAssertFalse(high.localizedCaseInsensitiveContains("recovery"), high)
            }
        }
    }

    func testWorkoutGuidanceIsTentativeAndReadinessFirst() {
        let follicular = CyclePhaseCoachingDirective.directive(
            for: .follicular, domain: .workout, confidence: 0.8
        )
        XCTAssertTrue(follicular.localizedCaseInsensitiveContains("many people")
                      || follicular.localizedCaseInsensitiveContains("some"))
        XCTAssertTrue(follicular.localizedCaseInsensitiveContains("readiness"))
        XCTAssertTrue(follicular.localizedCaseInsensitiveContains("lifestyle coaching"))
        XCTAssertFalse(follicular.localizedCaseInsensitiveContains("one-rep"))
        XCTAssertFalse(follicular.localizedCaseInsensitiveContains("aggression"))
        XCTAssertFalse(follicular.localizedCaseInsensitiveContains("best day"))

        let ovulation = CyclePhaseCoachingDirective.directive(
            for: .ovulation, domain: .workout, confidence: 0.85
        )
        XCTAssertFalse(ovulation.localizedCaseInsensitiveContains("one-rep"))
        XCTAssertFalse(ovulation.localizedCaseInsensitiveContains("aggression"))
        XCTAssertFalse(ovulation.localizedCaseInsensitiveContains("best day"))
        XCTAssertTrue(ovulation.localizedCaseInsensitiveContains("some people")
                      || ovulation.localizedCaseInsensitiveContains("some"))
    }

    func testLowConfidenceCalendarEstimateDoesNotPushMaxEfforts() {
        let text = CyclePhaseCoachingDirective.directive(
            for: .follicular,
            domain: .workout,
            confidence: 0.45,
            ovulationMethod: "population_fallback"
        )
        XCTAssertLessThan(0.45, CyclePhaseCoachingDirective.lowConfidenceCeiling)
        XCTAssertTrue(text.localizedCaseInsensitiveContains("low-confidence"))
        XCTAssertTrue(text.localizedCaseInsensitiveContains("do not push max efforts"))
        XCTAssertTrue(text.localizedCaseInsensitiveContains("readiness"))
        XCTAssertFalse(text.localizedCaseInsensitiveContains("encourage ambition"))
    }

    func testLutealGuidanceUsesEffectiveLutealLength() {
        let split14 = CyclePhaseCoachingDirective.lutealHalves(lutealDays: 14)
        XCTAssertEqual(split14.earlyEnd, 7)
        XCTAssertEqual(split14.lateStart, 8)
        XCTAssertEqual(split14.lateEnd, 14)

        let split12 = CyclePhaseCoachingDirective.lutealHalves(lutealDays: 12)
        XCTAssertEqual(split12.lateStart, 7)
        XCTAssertEqual(split12.lateEnd, 12)

        let luteal = CyclePhaseCoachingDirective.directive(
            for: .luteal, domain: .workout, confidence: 0.8
        )
        XCTAssertTrue(luteal.localizedCaseInsensitiveContains("early luteal"), luteal)
        XCTAssertTrue(luteal.localizedCaseInsensitiveContains("late luteal"), luteal)
        XCTAssertFalse(luteal.contains("8–14") || luteal.contains("8-14"))
    }

    func testWorkoutsScaleWithCycleConfidence() {
        let baseline = AriaPlanEngine.evaluate(input: "what should I train today?", context: planContext(cycle: nil))
        var harder = MenstrualCycleSnapshot.empty
        harder.trackingEnabled = true
        harder.phase = .follicular
        harder.confidence = 0.9
        harder.ovulationMethod = "lh_surge"
        harder.lifeStage = .cycling
        harder.combinedStreamThick = true
        let up = AriaPlanEngine.evaluate(input: "what should I train today?", context: planContext(cycle: harder))
        XCTAssertGreaterThan(up.workoutPlan.duration, baseline.workoutPlan.duration)
        XCTAssertFalse(up.workoutPlan.name.localizedCaseInsensitiveContains("follicular"))
        XCTAssertFalse(up.workoutPlan.name.localizedCaseInsensitiveContains("ovulation"))
        XCTAssertTrue(MenstrualCycleEngine.coachingScale(for: harder).boardNote.localizedCaseInsensitiveContains("confident"))

        var guess = harder
        guess.confidence = 0.4
        guess.ovulationMethod = "population_fallback"
        let held = AriaPlanEngine.evaluate(input: "what should I train today?", context: planContext(cycle: guess))
        XCTAssertLessThanOrEqual(held.workoutPlan.duration, baseline.workoutPlan.duration)
        XCTAssertTrue(MenstrualCycleEngine.coachingScale(for: guess).boardNote.localizedCaseInsensitiveContains("not sure enough"))

        var bleeding = harder
        bleeding.phase = .menstruation
        bleeding.isCurrentlyBleeding = true
        bleeding.recommendRecoveryBias = false
        bleeding.periodTrainingStyle = .easy
        let lighter = AriaPlanEngine.evaluate(input: "what should I train today?", context: planContext(cycle: bleeding))
        XCTAssertLessThan(lighter.workoutPlan.duration, baseline.workoutPlan.duration)
        let scale = MenstrualCycleEngine.coachingScale(for: bleeding)
        XCTAssertLessThan(scale.intensityMultiplier, 1)
        XCTAssertLessThan(scale.volumeMultiplier, 1)
    }

    func testAdaptiveEngineAppliesCycleLoadToWeight() {
        let readiness = ReadinessData(overall: 78, sleepQuality: 80, recoveryScore: 76, stressLevel: 30, energyBank: 70)
        var follicular = MenstrualCycleSnapshot.empty
        follicular.trackingEnabled = true
        follicular.phase = .follicular
        follicular.confidence = 0.9
        follicular.ovulationMethod = "lh_surge"
        follicular.combinedStreamThick = true
        let up = AdaptiveEngine.scaling(readiness: readiness, experience: .intermediate, cycle: follicular)
        let exercise = Exercise(id: "squat", name: "Squat", sets: 4, reps: "5", weight: 100, restSeconds: 120, notes: nil)
        let scaled = AdaptiveEngine.scaled(exercise, by: up)
        XCTAssertGreaterThan(scaled.weight ?? 0, 100)

        var low = follicular
        low.confidence = 0.4
        low.ovulationMethod = "population_fallback"
        let held = AdaptiveEngine.scaling(readiness: readiness, experience: .intermediate, cycle: low)
        XCTAssertLessThanOrEqual(held.intensityMultiplier, 1)
        XCTAssertEqual(AdaptiveEngine.scaled(exercise, by: held).weight, 100)
    }

    func testProductionWorkoutPathsUseTheCycleDoor() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift")
        let workout = try String(contentsOf: app.appendingPathComponent("AppStore+Workout.swift"), encoding: .utf8)
        XCTAssertEqual(workout.components(separatedBy: "AdaptiveEngine.apply(").count - 1, 1)
        XCTAssertTrue(workout.contains("func scaledWorkout"))
        for name in ["AppStore+Readiness.swift", "WorkoutView.swift"] {
            let source = try String(contentsOf: app.appendingPathComponent(name), encoding: .utf8)
            XCTAssertFalse(source.contains("AdaptiveEngine.apply("), name)
            XCTAssertTrue(source.contains("scaledWorkout("), name)
        }
    }

    func testOldClinicalSaveStillNeedsTheAsk() throws {
        let json = """
        {"enabled":true,"shareWithAria":false,"typicalLutealDays":14,"usesHormonalContraception":false,"notes":"","privacyAcknowledged":true,"calibrationOffsetDays":0,"highAccuracyMode":false,"overdueWidenDays":0,"bbtReminderEnabled":false,"bbtReminderHour":7,"fertileWindowAlertEnabled":false,"periodReminderEnabled":false,"cycleGoal":"general","lifestyleGoal":"none","periodTrainingStyle":"easy","discretionMode":"clinical","cycleLockEnabled":false,"condition":"none","lifeStage":"cycling","partnerShareTier":"supportCoach"}
        """
        let settings = try JSONDecoder().decode(MenstrualTrackingSettings.self, from: Data(json.utf8))
        XCTAssertEqual(settings.discretionMode, .clinical)
        XCTAssertFalse(settings.discretionChosen)
        XCTAssertFalse(settings.supportIntroSeen)
        XCTAssertFalse(CycleVoice.discretionAskTitle.localizedCaseInsensitiveContains("CYCLE"))
        XCTAssertTrue(CycleVoice.supporterLine(for: .romantic).localizedCaseInsensitiveContains("won't see a fertile"))
    }

    func testPrivacyCopyMentionsARIAOptIn() {
        XCTAssertTrue(CyclePrivacy.policy.localizedCaseInsensitiveContains("ARIA reads cycle"))
        XCTAssertTrue(CyclePrivacy.bullets.contains { $0.text.localizedCaseInsensitiveContains("share with ARIA") })
        XCTAssertTrue(CyclePrivacy.shortPromise.contains("on device")
                      || CyclePrivacy.shortPromise.contains("on-device")
                      || CyclePrivacy.shortPromise.localizedCaseInsensitiveContains("stays on device"))
    }

    private func planContext(cycle: MenstrualCycleSnapshot?) -> TrainerContext {
        TrainerContext(
            userProfile: UserProfile(
                name: "Sam",
                gender: .female,
                fitnessGoals: [.buildMuscle],
                experienceLevel: .intermediate,
                preferredWorkouts: [.strength],
                coachingStyle: .balanced,
                connectedDevices: [],
                weeklySchedule: [1, 3, 5],
                trainingEquipment: .commercialGym
            ),
            readiness: ReadinessData(overall: 78, sleepQuality: 80, recoveryScore: 76, stressLevel: 30, energyBank: 70),
            dailyMetrics: DailyMetrics(steps: 8000, activeCalories: 400, hrv: 52, restingHR: 58, deepSleep: 90, totalSleep: 430),
            sleepData: [],
            workoutHistory: [],
            currentTime: Date(),
            conversationHistory: [],
            cycleSnapshot: cycle
        )
    }
}
