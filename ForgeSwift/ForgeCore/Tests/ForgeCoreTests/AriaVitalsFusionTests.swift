import XCTest
@testable import ForgeCore

final class AriaVitalsFusionTests: XCTestCase {
    private let now = Date()

    /// Readings five seconds apart, ending `endingAgo` seconds before `now`.
    private func series(_ values: [Int], _ name: String, _ kind: AriaSensorKind, endingAgo: TimeInterval = 0) -> [AriaHeartReading] {
        values.enumerated().map { index, bpm in
            AriaHeartReading(
                bpm: bpm,
                at: now.addingTimeInterval(-endingAgo - Double(values.count - 1 - index) * 5),
                sourceID: name,
                sourceName: name,
                kind: kind
            )
        }
    }

    func testNoReadingsMeansVitalsCannotBeMeasured() {
        let status = AriaVitalsFusion.status(series([0, 0], "Watch", .watch), activity: .resting, now: now)
        XCTAssertEqual(status.verdict, .unavailable)
        XCTAssertNil(status.chosen)
    }

    func testDisagreementPicksOneRealReadingAndExplains() {
        let readings = series([118], "Oura", .ring, endingAgo: 10) + series([150], "Apple Watch", .watch)
        let status = AriaVitalsFusion.status(readings, activity: .hardExercise, now: now)
        XCTAssertEqual(status.verdict, .disagree)
        XCTAssertEqual(status.chosen?.bpm, 150)
        XCTAssertTrue(status.notes.contains { $0.contains("Oura says 118") && $0.contains("10 seconds older") })
    }

    func testCloseReadingsAgree() {
        let readings = series([146], "Oura", .ring) + series([150], "Apple Watch", .watch)
        XCTAssertEqual(AriaVitalsFusion.status(readings, activity: .hardExercise, now: now).verdict, .agree)
    }

    func testActivityDecidesBetweenFourDifferentReadings() {
        let readings = series([60], "Chest Strap", .chestStrap) + series([85], "Band", .band)
            + series([110], "Apple Watch", .watch) + series([92], "Ring", .ring)
        let working = AriaVitalsFusion.status(readings, activity: .hardExercise, now: now)
        XCTAssertEqual(working.chosen?.bpm, 110)
        XCTAssertTrue(working.notes.contains { $0.contains("Chest Strap says 60") && $0.contains("unusual") })
        XCTAssertEqual(AriaVitalsFusion.status(readings, activity: .resting, now: now).chosen?.bpm, 92)
    }

    func testAnOldReadingIsExplainedAndNotCounted() {
        let readings = series([60], "Oura", .ring, endingAgo: 2700) + series([120], "Apple Watch", .watch)
        let status = AriaVitalsFusion.status(readings, activity: .hardExercise, now: now)
        XCTAssertEqual(status.verdict, .single)
        XCTAssertEqual(status.chosen?.bpm, 120)
        XCTAssertTrue(status.notes.contains { $0.contains("Oura last read 60 bpm 45 minutes ago") })
    }

    func testALongSilenceEndsTheRun() {
        let readings = series([140, 141, 142], "Watch", .watch, endingAgo: 120) + series([40, 39, 38], "Watch", .watch)
        XCTAssertEqual(AriaVitalsFusion.latestRun(readings).map(\.bpm), [40, 39, 38])
        XCTAssertNil(AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now))
    }

    func testDropoutsInsideTheRunDoNotHideADrop() {
        let readings = series([140, 141, 140, 40, 0, 38, 36], "Watch", .watch)
        XCTAssertEqual(
            AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now)?.kind,
            .workoutSevereBradycardia
        )
    }

    func testTwoSteadySourcesNeverCombineIntoADrop() {
        let readings = series([140, 141, 140, 142, 141, 140], "Watch", .watch)
            + series([42, 41, 40], "Faulty Ring", .ring)
        XCTAssertNil(AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now))
    }

    func testAnotherSourceDisagreeingDoesNotSilenceAnAlert() {
        let readings = series([140, 141, 140, 40, 38, 36], "Ring", .ring)
            + series([138, 139, 140, 141, 140, 139], "Watch", .watch)
        XCTAssertNotNil(AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now))
    }

    func testRepeatedCopiesOfAShortHighStretchDoNotMeetTheEmergencyCount() {
        let ceiling = AriaWorkoutCardiacSafety.safeCeilingBPM(ageYears: 40)
        let short = series(Array(repeating: ceiling, count: 4), "Watch", .watch)
        let doubled = short + short
        XCTAssertEqual(AriaVitalsFusion.latestRun(doubled).map(\.bpm), Array(repeating: ceiling, count: 4))
        XCTAssertNil(AriaVitalsFusion.emergency(doubled, ageYears: 40, sessionID: "s", now: now))
    }

    func testLiveBufferKeepsTheNewestReadingsWhenABatchArrivesOutOfOrder() {
        let newestFirst = (0..<700).map { index in
            AriaHeartReading(
                bpm: 120,
                at: now.addingTimeInterval(-Double(index)),
                sourceID: "Watch",
                sourceName: "Watch",
                kind: .watch
            )
        }
        let kept = AriaVitalsFusion.mergedLiveReadings([], incoming: newestFirst)
        XCTAssertEqual(kept.count, 600)
        XCTAssertEqual(kept.last?.at, now)
        XCTAssertEqual(kept.first?.at, now.addingTimeInterval(-599))
    }

    func testResumedBatchDoesNotDuplicateReadingsAlreadyHeld() {
        let held = series([140, 141, 142], "Watch", .watch)
        let resumed = held + series([143], "Watch", .watch)
        let merged = AriaVitalsFusion.mergedLiveReadings(held, incoming: resumed)
        XCTAssertEqual(merged.map(\.bpm), [140, 141, 142, 143])
    }

    func testVeryLowPositiveReadingsStillReachTheSafetyCheck() {
        let readings = series([140, 141, 140, 12, 11, 10], "Watch", .watch)
        XCTAssertEqual(AriaVitalsFusion.latestRun(readings).map(\.bpm), [140, 141, 140, 12, 11, 10])
        XCTAssertEqual(
            AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now)?.kind,
            .workoutSevereBradycardia
        )
    }

    func testSlightlyFutureSampleStillAlerts() {
        let readings = series([140, 141, 140, 40, 38, 36], "Watch", .watch, endingAgo: -2)
        XCTAssertEqual(
            AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now)?.kind,
            .workoutSevereBradycardia
        )
    }

    func testReadingsAbovePlausibleRangeStayOutOfTheSafetyCheck() {
        let ceiling = AriaWorkoutCardiacSafety.safeCeilingBPM(ageYears: 40)
        let readings = series(Array(repeating: ceiling, count: 7) + [300], "Watch", .watch)
        XCTAssertEqual(AriaVitalsFusion.latestRun(readings).map(\.bpm), Array(repeating: ceiling, count: 7))
        XCTAssertNil(AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now))
    }

    func testFarFutureSampleDoesNotStayFresh() {
        let readings = series([140, 141, 140, 40, 38, 36], "Watch", .watch, endingAgo: -3600)
        XCTAssertNil(AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now))
    }

    func testThreeDropoutsDoNotCutTheBaselineOff() {
        let readings = series([140, 141, 140, 0, 0, 0, 40, 38, 36], "Watch", .watch)
        XCTAssertEqual(
            AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now)?.kind,
            .workoutSevereBradycardia
        )
    }

    func testDropoutsCannotJoinReadingsMoreThanAMinuteApart() {
        let readings = series([140, 141, 142] + Array(repeating: 0, count: 14) + [40, 38, 36], "Watch", .watch)
        XCTAssertEqual(AriaVitalsFusion.latestRun(readings, now: now).map(\.bpm), [40, 38, 36])
    }

    func testASampleAheadOfTheClockDoesNotHideTheCurrentRun() {
        var readings = series([140, 141, 140, 40, 38], "Watch", .watch)
        readings += series([36], "Watch", .watch, endingAgo: -25)
        XCTAssertNotNil(AriaVitalsFusion.emergency(readings, ageYears: 40, sessionID: "s", now: now))
        XCTAssertEqual(AriaVitalsFusion.status(readings, activity: .resting, now: now).chosen?.bpm, 36)
    }

    func testSourcesThatDifferFromEachOtherDoNotCountAsAgreeing() {
        let readings = series([100], "Apple Watch", .watch) + series([91], "Ring", .ring) + series([109], "Band", .band)
        XCTAssertEqual(AriaVitalsFusion.status(readings, activity: .moving, now: now).verdict, .disagree)
    }

    func testAChattySourceCannotPushAnotherOutOfTheBuffer() {
        let watch = series([140, 141, 142], "Watch", .watch, endingAgo: 100)
        let band = series(Array(repeating: 120, count: 10), "Band", .band)
        let kept = AriaVitalsFusion.mergedLiveReadings(watch, incoming: band, limit: 5)
        XCTAssertEqual(kept.filter { $0.sourceID == "Watch" }.count, 3)
        XCTAssertEqual(kept.filter { $0.sourceID == "Band" }.count, 5)
    }
}
