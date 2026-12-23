import XCTest
@testable import ForgeCore

final class ReadinessGlanceCopyTests: XCTestCase {

    func testEveningPrefersTomorrow() {
        let line = ReadinessGlanceCopy.complicationLine(
            today: 82,
            tomorrow: 61,
            postureRaw: "protect",
            hour: 20
        )
        XCTAssertEqual(line, "Tomorrow 61 · Protect")
        XCTAssertTrue(ReadinessGlanceCopy.accessibilityLine(
            today: 82, tomorrow: 61, postureRaw: "protect", hour: 20
        ).contains("tomorrow"))
    }

    func testMorningKeepsToday() {
        let line = ReadinessGlanceCopy.complicationLine(
            today: 82,
            tomorrow: 61,
            postureRaw: "protect",
            hour: 9
        )
        XCTAssertEqual(line, "Readiness 82")
    }

    func testEmptyIsHonest() {
        XCTAssertEqual(
            ReadinessGlanceCopy.complicationLine(today: nil, tomorrow: nil, postureRaw: nil, hour: 9),
            "Readiness syncing…"
        )
        XCTAssertNil(ReadinessGlanceCopy.homeTomorrowLine(score: nil, postureRaw: "rest"))
        XCTAssertEqual(
            ReadinessGlanceCopy.homeTomorrowLine(score: 54, postureRaw: "rest"),
            "Tomorrow 54 · Rest"
        )
    }

    func testLateNightCountsAsEvening() {
        XCTAssertTrue(ReadinessGlanceCopy.isEvening(hour: 2))
        XCTAssertTrue(ReadinessGlanceCopy.isEvening(hour: 18))
        XCTAssertFalse(ReadinessGlanceCopy.isEvening(hour: 17))
    }

    func testWatchSnapshotKeepsTomorrowFields() throws {
        var snap = WatchSnapshot()
        snap.readinessOverall = 74
        snap.tomorrowPredictedScore = 61
        snap.tomorrowPosture = ReadinessForecastEngine.Posture.protect.rawValue
        let data = try JSONEncoder().encode(snap)
        let loaded = try JSONDecoder().decode(WatchSnapshot.self, from: data)
        XCTAssertEqual(loaded.tomorrowPredictedScore, 61)
        XCTAssertEqual(loaded.tomorrowPosture, "protect")
        XCTAssertEqual(
            ReadinessGlanceCopy.homeTomorrowLine(
                score: loaded.tomorrowPredictedScore,
                postureRaw: loaded.tomorrowPosture
            ),
            "Tomorrow 61 · Protect"
        )
    }
}

final class WatchHomeReadinessTests: XCTestCase {

    func testUnmeasuredMorningIsNotALowScore() {
        for sample in [
            WatchHomeReadiness.glance(score: nil, confidence: 1),
            WatchHomeReadiness.glance(score: 40, confidence: 0),
            WatchHomeReadiness.glance(score: 0, confidence: 0),
        ] {
            XCTAssertFalse(sample.measured)
            XCTAssertEqual(sample.scoreText, "—")
            XCTAssertEqual(sample.bandLabel, "Not yet")
            XCTAssertNil(sample.bandHex)
            XCTAssertNil(sample.displayedScore)
            XCTAssertFalse(sample.spoken.contains("Low"))
            XCTAssertNil(HomeReadinessTokens.containsBannedPhrase(sample.spoken))
        }
    }

    func testMeasuredScoreUsesSharedBandHex() {
        let peak = WatchHomeReadiness.glance(score: 90, confidence: 1)
        XCTAssertEqual(peak.scoreText, "90")
        XCTAssertEqual(peak.bandLabel, "Peak")
        XCTAssertEqual(peak.bandHex, HomeReadinessTokens.Band.peak.hex)
        XCTAssertEqual(peak.bandHex, "22C55E")
        XCTAssertEqual(peak.displayedScore, 90)
        XCTAssertEqual(peak.spoken, "90 out of 100. Peak.")

        let good = WatchHomeReadiness.glance(score: 84, confidence: 0.4)
        XCTAssertEqual(good.bandLabel, "Good")
        XCTAssertEqual(good.bandHex, "F5A524")
        XCTAssertFalse(good.isEstimate)

        let fair = WatchHomeReadiness.glance(score: 69, confidence: 1)
        XCTAssertEqual(fair.bandLabel, "Fair")
        XCTAssertEqual(fair.bandHex, "5B8DEF")

        let low = WatchHomeReadiness.glance(score: 40, confidence: 1)
        XCTAssertEqual(low.bandLabel, "Low")
        XCTAssertEqual(low.bandHex, "7BA6F7")
        XCTAssertEqual(low.bandHex, HomeReadinessTokens.missHex)
        XCTAssertNotEqual(low.bandHex, ForgeDesignTokens.ColorHex.alert)
    }

    func testLowConfidenceIsAnEstimateAndOutOfRangeClamps() {
        let rough = WatchHomeReadiness.glance(score: 72, confidence: 0.39)
        XCTAssertTrue(rough.isEstimate)
        XCTAssertEqual(rough.scoreText, "~72")
        XCTAssertEqual(rough.spoken, "Roughly 72 out of 100. Good.")

        let high = WatchHomeReadiness.glance(score: 150, confidence: 1)
        XCTAssertEqual(high.scoreText, "100")
        XCTAssertEqual(high.displayedScore, 100)
        XCTAssertEqual(high.bandLabel, "Peak")

        let negative = WatchHomeReadiness.glance(score: -3, confidence: 1)
        XCTAssertEqual(negative.displayedScore, 0)
        XCTAssertEqual(negative.bandLabel, "Low")
    }

    func testRingDoesNotTickAndNestStaysOffHome() {
        XCTAssertEqual(WatchHomeReadiness.ringClockHz, 0)
        XCTAssertLessThanOrEqual(WatchHomeReadiness.ringClockHz, WatchHomeReadiness.tickHzCeiling)
        XCTAssertEqual(WatchHomeReadiness.tickHzCeiling, 12)
        XCTAssertLessThanOrEqual(AriaNestGeometry.paintHz, WatchHomeReadiness.tickHzCeiling)
        XCTAssertEqual(WatchHomeReadiness.stroke, HomeReadinessTokens.compactStroke)
        XCTAssertGreaterThanOrEqual(WatchHomeReadiness.ringSize, HomeReadinessTokens.compactRingSize)
        XCTAssertLessThan(WatchHomeReadiness.ringSize, HomeReadinessTokens.ringSize)
        XCTAssertTrue(WatchHomeReadiness.nestStaysOffHome)
        XCTAssertEqual(WatchHomeReadiness.homeLiveMark, "ReadinessRing")
        XCTAssertNotEqual(WatchHomeReadiness.homeLiveMark, WatchHomeReadiness.onboardingLiveMark)
        XCTAssertFalse(WatchHomeReadiness.showsBandInsideRing(isAccessibilitySize: true))
        XCTAssertTrue(WatchHomeReadiness.showsBandInsideRing(isAccessibilitySize: false))
    }

    func testWatchHomeScreenIsTheRingAndOnboardingKeepsTheNest() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let home = try String(contentsOf: root.appendingPathComponent("ForgeWatch/Views/HomeView.swift"), encoding: .utf8)
        let ring = try String(contentsOf: root.appendingPathComponent("ForgeWatch/Components/ReadinessRing.swift"), encoding: .utf8)
        let onboarding = try String(contentsOf: root.appendingPathComponent("ForgeWatch/Views/OnboardingView.swift"), encoding: .utf8)
        let nest = try String(contentsOf: root.appendingPathComponent("ForgeWatch/Components/AriaNestMarkWatch.swift"), encoding: .utf8)

        XCTAssertTrue(home.contains("WatchReadinessHero("))
        XCTAssertFalse(home.contains(WatchHomeReadiness.onboardingLiveMark))
        XCTAssertFalse(home.contains("AuroraOrb"))
        XCTAssertFalse(home.contains("TimelineView"))
        XCTAssertFalse(home.contains("AriaLogo"))
        XCTAssertNil(HomeReadinessTokens.containsBannedPhrase(home))

        XCTAssertTrue(ring.contains("WatchHomeReadiness.glance"))
        XCTAssertTrue(ring.contains("WatchHomeReadiness.stroke"))
        XCTAssertFalse(ring.contains("TimelineView"))
        XCTAssertFalse(ring.contains(WatchHomeReadiness.onboardingLiveMark))
        XCTAssertNil(HomeReadinessTokens.containsBannedPhrase(ring))

        XCTAssertTrue(onboarding.contains(WatchHomeReadiness.onboardingLiveMark))
        XCTAssertFalse(onboarding.contains("WatchReadinessHero"))
        XCTAssertFalse(onboarding.contains("ReadinessRing("))

        XCTAssertTrue(nest.contains("AriaNestGeometry.forgeOrangeHex"))
        XCTAssertTrue(nest.contains("AriaNestGeometry.tickInterval"))
        XCTAssertTrue(nest.contains("paused: frozen"))
    }
}

final class AriaDayBriefTests: XCTestCase {

    func testDayBriefNamesTomorrowWhenPresent() {
        var context = WatchARIAContext()
        context.readinessOverall = 74
        context.readinessConfidence = 0.8
        context.sleepQualityScore = 82
        context.tomorrowPredictedScore = 58
        context.tomorrowPosture = "protect"
        let line = AriaDayBrief.line(for: context, recommendation: nil)
        XCTAssertTrue(line.contains("Readiness 74"))
        XCTAssertTrue(line.contains("Tomorrow 58"))
        XCTAssertTrue(line.contains("Protect"))
    }

    func testDayBriefOmitsTomorrowWhenUnknown() {
        var context = WatchARIAContext()
        context.readinessOverall = 74
        context.readinessConfidence = 0.8
        let line = AriaDayBrief.line(for: context, recommendation: nil)
        XCTAssertFalse(line.contains("Tomorrow"))
    }

    func testDayBriefSurfacesARIATonightAction() {
        var context = WatchARIAContext()
        context.readinessOverall = 70
        context.readinessConfidence = 0.8
        context.tonightNextAction = "Earlier wind-down · because you felt groggy"
        context.timestamp = Calendar.current.date(bySettingHour: 21, minute: 0, second: 0, of: Date()) ?? Date()
        let line = AriaDayBrief.line(for: context, recommendation: nil)
        XCTAssertTrue(line.contains("ARIA"), line)
        XCTAssertTrue(line.contains("Earlier wind-down"), line)
    }
}

final class WatchLinkAndNestTests: XCTestCase {

    func testWorkoutLinkKeysIncludeDistinctHeartbeatKeys() {
        let keys = [
            WorkoutLinkKeys.state,
            WorkoutLinkKeys.ended,
            WorkoutLinkKeys.vitals,
            WorkoutLinkKeys.mindfulnessCompleted,
            WorkoutLinkKeys.sleepSample,
            WorkoutLinkKeys.ping,
            WorkoutLinkKeys.pong,
            WorkoutLinkKeys.pingSeq,
        ]
        XCTAssertEqual(Set(keys).count, keys.count)
        XCTAssertFalse(WorkoutLinkKeys.ping.isEmpty)
        XCTAssertFalse(WorkoutLinkKeys.pong.isEmpty)
        XCTAssertFalse(WorkoutLinkKeys.pingSeq.isEmpty)
    }

    func testWatchAndPhoneInteractiveNestAndStreamSurfacesExist() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let watchPhoneLink = try String(contentsOf: root.appendingPathComponent("ForgeWatch/Managers/PhoneLinkService.swift"), encoding: .utf8)
        let iosCoordinator = try String(contentsOf: root.appendingPathComponent("ForgeSwift/WorkoutActivityCoordinator.swift"), encoding: .utf8)
        let nestMark = try String(contentsOf: root.appendingPathComponent("ForgeWatch/Components/AriaNestMarkWatch.swift"), encoding: .utf8)
        let home = try String(contentsOf: root.appendingPathComponent("ForgeWatch/Views/HomeView.swift"), encoding: .utf8)
        let workout = try String(contentsOf: root.appendingPathComponent("ForgeWatch/Views/WorkoutCoordinatorView.swift"), encoding: .utf8)

        XCTAssertTrue(watchPhoneLink.contains("WatchStreamTelemetry"))
        XCTAssertTrue(watchPhoneLink.contains("sendHeartbeatPing()"))
        XCTAssertTrue(watchPhoneLink.contains("replyHandler: @escaping ([String: Any]) -> Void"))

        XCTAssertTrue(iosCoordinator.contains("PhoneStreamMonitor"))
        XCTAssertTrue(iosCoordinator.contains("sendPingToWatch()"))
        XCTAssertTrue(iosCoordinator.contains("replyHandler: @escaping ([String: Any]) -> Void"))

        XCTAssertTrue(nestMark.contains("struct WatchAriaSheet"))
        XCTAssertTrue(nestMark.contains("isPulsing"))
        XCTAssertTrue(home.contains("WatchAriaSheet"))
        XCTAssertTrue(home.contains("AriaNestBadgeWatch"))
        XCTAssertTrue(workout.contains("WatchAriaSheet"))
        XCTAssertTrue(workout.contains("AriaNestBadgeWatch"))
    }
}

