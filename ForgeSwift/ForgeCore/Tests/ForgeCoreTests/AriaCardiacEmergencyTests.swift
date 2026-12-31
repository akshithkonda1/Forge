import XCTest
@testable import ForgeCore

final class AriaCardiacEmergencyTests: XCTestCase {

    func testWatchCardiacEventEscalatesImmediatelyWhenFresh() {
        let event = AriaCardiacEvent(
            uuid: "hk-high-1",
            kind: .highHeartRateEvent,
            sampledAt: Date(),
            source: "apple-watch",
            heartRateBPM: 168
        )
        let emergency = AriaCardiacEmergencyEvaluator.evaluate(event)
        XCTAssertEqual(emergency?.kind, .highHeartRateEvent)
        XCTAssertTrue(emergency?.wantsEscalation ?? false)
        XCTAssertTrue(emergency?.provenance.confirmed ?? false)
        XCTAssertTrue(emergency?.honestLimitation.contains("cannot place a 911 call") ?? false)
        XCTAssertFalse(emergency?.honestLimitation.lowercased().contains("auto-dial") ?? true)
    }

    func testStaleWatchEventDoesNotEscalate() {
        let event = AriaCardiacEvent(
            uuid: "hk-old",
            kind: .irregularHeartRhythmEvent,
            sampledAt: Date().addingTimeInterval(-48 * 3600),
            source: "apple-watch"
        )
        XCTAssertNil(AriaCardiacEmergencyEvaluator.evaluate(event))
    }

    func testSingleRawHRSpikeDoesNotEscalate() {
        let emergency = AriaCardiacEmergencyEvaluator.evaluateRawWindow(
            kind: .sustainedLowSpO2,
            values: [0.72],
            sampledAt: Date(),
            source: "live-sensor",
            unit: "fraction",
            uuid: "spo2-1"
        )
        XCTAssertNil(emergency)
    }

    func testThreeConsecutiveLowSpO2ReadingsEscalateWithProvenance() {
        let emergency = AriaCardiacEmergencyEvaluator.evaluateRawWindow(
            kind: .sustainedLowSpO2,
            values: [0.74, 0.71, 0.70],
            sampledAt: Date(),
            source: "live-sensor",
            unit: "fraction",
            uuid: "spo2-3"
        )
        XCTAssertEqual(emergency?.kind, .sustainedLowSpO2)
        XCTAssertEqual(emergency?.provenance.sampleCount, 3)
        XCTAssertEqual(emergency?.provenance.values, [0.74, 0.71, 0.70])
        XCTAssertEqual(emergency?.provenance.source, "live-sensor")
        XCTAssertTrue(emergency?.provenance.confirmed ?? false)
        XCTAssertFalse(emergency?.chatOpener.contains("0.70") ?? true)
        XCTAssertFalse(emergency?.ariaContextLine.contains("0.70") ?? true)
    }

    func testStaleRawWindowDoesNotEscalate() {
        let emergency = AriaCardiacEmergencyEvaluator.evaluateRawWindow(
            kind: .noHeartbeat,
            values: [0, 0, 0],
            sampledAt: Date().addingTimeInterval(-20 * 60),
            source: "live-sensor",
            unit: "bpm",
            uuid: "hr-stale"
        )
        XCTAssertNil(emergency)
    }

    func testWorkoutSingleHighSpikeDoesNotEscalate() {
        let history = [120, 130, 140, 198]
        XCTAssertNil(
            AriaWorkoutCardiacSafety.evaluate(
                history: history,
                ageYears: 30,
                source: "iphone-workout",
                sampledAt: Date()
            )
        )
    }

    func testWorkoutSustainedExtremeTachycardiaEscalates() {
        let ceiling = AriaWorkoutCardiacSafety.safeCeilingBPM(ageYears: 30)
        let history = Array(repeating: ceiling + 2, count: AriaWorkoutCardiacSafety.sustainedSampleCount)
        let sampledAt = Date()
        let emergency = AriaWorkoutCardiacSafety.evaluate(
            history: history,
            ageYears: 30,
            source: "watch-workout",
            sampledAt: sampledAt,
            sessionID: "session-a",
            now: sampledAt
        )
        XCTAssertEqual(emergency?.kind, .workoutExtremeTachycardia)
        XCTAssertEqual(emergency?.provenance.sampleCount, AriaWorkoutCardiacSafety.sustainedSampleCount)
        XCTAssertEqual(emergency?.provenance.source, "watch-workout")
        // A later evaluation happens at a later time, so `now` moves with the
        // sample. A sample dated after `now` is never fresh.
        let laterAt = Date().addingTimeInterval(2)
        let later = AriaWorkoutCardiacSafety.evaluate(
            history: history,
            ageYears: 30,
            source: "watch-workout",
            sampledAt: laterAt,
            sessionID: "session-a",
            now: laterAt
        )
        XCTAssertNotNil(later)
        XCTAssertEqual(emergency?.id, later?.id)
        let nextWorkout = AriaWorkoutCardiacSafety.evaluate(
            history: history,
            ageYears: 30,
            source: "watch-workout",
            sampledAt: laterAt,
            sessionID: "session-b",
            now: laterAt
        )
        XCTAssertNotNil(nextWorkout)
        XCTAssertNotEqual(emergency?.id, nextWorkout?.id)
    }

    func testWorkoutSuddenDropRequiresConsecutiveLowReadings() {
        let spikeOnly = [140, 142, 138, 40]
        XCTAssertNil(
            AriaWorkoutCardiacSafety.evaluate(
                history: spikeOnly,
                ageYears: 40,
                source: "iphone-workout",
                sampledAt: Date()
            )
        )
        let confirmed = [140, 138, 136, 42, 40, 39, 38, 37, 36]
        let emergency = AriaWorkoutCardiacSafety.evaluate(
            history: confirmed,
            ageYears: 40,
            source: "iphone-workout",
            sampledAt: Date()
        )
        XCTAssertEqual(emergency?.kind, .workoutSevereBradycardia)
    }

    func testASampleDatedInTheFutureIsNeverFresh() {
        let history = Array(repeating: AriaWorkoutCardiacSafety.safeCeilingBPM(ageYears: 30) + 2, count: AriaWorkoutCardiacSafety.sustainedSampleCount)
        XCTAssertNil(
            AriaWorkoutCardiacSafety.evaluate(
                history: history,
                ageYears: 30,
                source: "watch-workout",
                sampledAt: Date().addingTimeInterval(60),
                sessionID: "session-a"
            )
        )
    }

    func testSlowDeclineIntoLowReadingsIsNotASuddenDrop() {
        let slow = [120, 100, 80, 60, 50, 44, 43, 42]
        XCTAssertNil(
            AriaWorkoutCardiacSafety.evaluate(
                history: slow,
                ageYears: 40,
                source: "iphone-workout",
                sampledAt: Date()
            )
        )
    }

    func testSuddenDropNeedsEnoughLowReadingsAfterIt() {
        // Fell from 140 to 42, but only two low readings so far.
        let tooSoon = [150, 148, 145, 142, 140, 42, 41]
        XCTAssertNil(
            AriaWorkoutCardiacSafety.evaluate(
                history: tooSoon,
                ageYears: 40,
                source: "iphone-workout",
                sampledAt: Date()
            )
        )
        let confirmed = [150, 148, 145, 142, 140, 42, 41, 40]
        XCTAssertEqual(
            AriaWorkoutCardiacSafety.evaluate(
                history: confirmed,
                ageYears: 40,
                source: "iphone-workout",
                sampledAt: Date()
            )?.kind,
            .workoutSevereBradycardia
        )
    }

    func testSensorDropoutBeforeASuddenDropStillEscalates() {
        for history in [[140, 141, 140, 0, 40, 38, 36], [140, 141, 140, 0, 0, 40, 38, 36]] {
            let emergency = AriaWorkoutCardiacSafety.evaluate(
                history: history,
                ageYears: 40,
                source: "apple-watch",
                sampledAt: Date()
            )
            XCTAssertEqual(emergency?.kind, .workoutSevereBradycardia, "\(history)")
        }
    }

    func testSensorDropoutDoesNotTurnASlowDeclineIntoASuddenDrop() {
        XCTAssertNil(AriaWorkoutCardiacSafety.evaluate(
            history: [140, 100, 80, 60, 0, 44, 43, 42],
            ageYears: 40,
            source: "apple-watch",
            sampledAt: Date()
        ))
    }

    func testSensorDropoutAmongTheLowReadingsStillEscalates() {
        XCTAssertNotNil(AriaWorkoutCardiacSafety.evaluate(
            history: [140, 141, 140, 40, 0, 38, 36, 35],
            ageYears: 40,
            source: "apple-watch",
            sampledAt: Date()
        ))
    }

    func testSensorDropoutZerosAreNotLowReadings() {
        let dropout = [140, 138, 136, 0, 0, 0, 0]
        XCTAssertNil(
            AriaWorkoutCardiacSafety.evaluate(
                history: dropout,
                ageYears: 40,
                source: "iphone-workout",
                sampledAt: Date()
            )
        )
    }

    func testDeduperRejectsSeenUUIDAndHonorsCooldown() {
        XCTAssertTrue(AriaCardiacDeduper.shouldAccept(uuid: "a", seen: [], lastNotified: nil))
        XCTAssertFalse(AriaCardiacDeduper.shouldAccept(uuid: "a", seen: ["a"], lastNotified: nil))
        XCTAssertTrue(
            AriaCardiacDeduper.shouldAccept(uuid: "b", seen: [], lastNotified: Date(), now: Date())
        )
        XCTAssertFalse(AriaCardiacDeduper.shouldRenotify(lastNotified: Date(), now: Date()))
    }

    func testSinusAndInconclusiveECGDoNotEscalate() {
        for classification in ["sinusRhythm", "inconclusive", "notSet"] {
            let event = AriaCardiacEvent(
                uuid: "ecg-\(classification)",
                kind: .ecgClassification,
                sampledAt: Date(),
                source: "apple-watch",
                ecgClassification: classification
            )
            XCTAssertNil(AriaCardiacEmergencyEvaluator.evaluate(event), classification)
        }
        let afib = AriaCardiacEvent(
            uuid: "ecg-afib",
            kind: .ecgClassification,
            sampledAt: Date(),
            source: "apple-watch",
            ecgClassification: "atrialFibrillation"
        )
        XCTAssertEqual(AriaCardiacEmergencyEvaluator.evaluate(afib)?.kind, .ecgClassification)
    }

    func testSafetyDecisionWantsEscalationAndHonestDialerCopy() {
        let event = AriaCardiacEvent(
            uuid: "afib-1",
            kind: .atrialFibrillation,
            sampledAt: Date(),
            source: "apple-watch"
        )
        let emergency = try! XCTUnwrap(AriaCardiacEmergencyEvaluator.evaluate(event))
        let decision = AriaCardiacEmergencyEvaluator.safetyDecision(for: emergency)
        XCTAssertEqual(decision.band, AriaSafetyBand.emergency)
        XCTAssertTrue(decision.wantsEscalation)
        XCTAssertTrue(decision.suggestedActions.contains("Call 911"))
        XCTAssertTrue(decision.prose.contains("confirm"))
        XCTAssertEqual(decision.safety?.topic, "cardiac")
    }

    func testRestingHRTimestampNeverBorrowsTemperatureOrNow() {
        let rhr = Date(timeIntervalSince1970: 1_700_000_000)
        let temp = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(
            AriaVitalTimestamp.restingHeartRateSampledAt(
                restingHREndDate: rhr,
                temperatureEndDate: temp,
                fallbackNow: Date()
            ),
            rhr
        )
        XCTAssertNil(
            AriaVitalTimestamp.restingHeartRateSampledAt(
                restingHREndDate: nil,
                temperatureEndDate: temp,
                fallbackNow: Date()
            )
        )
        XCTAssertFalse(
            AriaVitalTimestamp.isLiveRestingHR(
                restingHREndDate: Date().addingTimeInterval(-2 * 24 * 3600)
            )
        )
    }

    func testQuietModeDoesNotSuppressCardiacNotification() {
        let event = AriaCardiacEvent(
            uuid: "low-1",
            kind: .lowHeartRateEvent,
            sampledAt: Date(),
            source: "apple-watch"
        )
        let emergency = try! XCTUnwrap(AriaCardiacEmergencyEvaluator.evaluate(event))
        XCTAssertTrue(AriaCardiacEmergencyEvaluator.shouldNotifyDespiteQuietMode(emergency))
    }
}
