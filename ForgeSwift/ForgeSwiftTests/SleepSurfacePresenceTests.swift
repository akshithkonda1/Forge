import XCTest
@testable import ForgeSwift
import ForgeCore

final class SleepSurfacePresenceTests: XCTestCase {

    func testNotConnectedEmptyCopyStaysHonest() {
        let presence = SleepSurfacePresence.make(
            healthConnected: false,
            isLoading: false,
            hasScoredNight: false,
            metricSources: []
        )
        XCTAssertEqual(presence.kind, .notConnected)
        XCTAssertEqual(presence.liveDot, .off)
        XCTAssertEqual(presence.emptyTitle, "Connect Apple Health to unlock sleep")
        XCTAssertEqual(presence.emptyCTA, "Reconnect Apple Health")
        XCTAssertTrue(presence.emptyMessage.localizedCaseInsensitiveContains("apple health"))
        XCTAssertTrue(presence.emptyMessage.localizedCaseInsensitiveContains("wearable"))
        XCTAssertFalse(presence.emptyMessage.localizedCaseInsensitiveContains("oura"))
        XCTAssertFalse(presence.emptyMessage.localizedCaseInsensitiveContains("whoop"))
        XCTAssertEqual(presence.statusCaption, "Apple Health is off")
        XCTAssertTrue(presence.lastNightEmptyMessage.localizedCaseInsensitiveContains("connect apple health"))
    }

    func testConnectedEmptyDoesNotAskToReconnect() {
        let presence = SleepSurfacePresence.make(
            healthConnected: true,
            isLoading: false,
            hasScoredNight: false,
            metricSources: []
        )
        XCTAssertEqual(presence.kind, .connectedEmpty)
        XCTAssertEqual(presence.liveDot, .waiting)
        XCTAssertEqual(presence.emptyTitle, "No scored night yet")
        XCTAssertEqual(presence.emptyCTA, "Refresh from Apple Health")
        XCTAssertTrue(presence.emptyMessage.localizedCaseInsensitiveContains("in-bed"))
        XCTAssertFalse(presence.emptyMessage.localizedCaseInsensitiveContains("reconnect"))
        XCTAssertTrue(presence.lastNightEmptyMessage.localizedCaseInsensitiveContains("connected"))
        XCTAssertFalse(presence.lastNightEmptyMessage.localizedCaseInsensitiveContains("connect apple health and"))
        XCTAssertEqual(presence.sourceIDs, ["apple-health"])
        XCTAssertEqual(presence.sourceLabels, ["Apple Health"])
        XCTAssertTrue(presence.statusCaption.localizedCaseInsensitiveContains("still learning"))
    }

    func testLiveShowsEveryIngestSourceWithoutCollapsingToOneWearable() {
        let presence = SleepSurfacePresence.make(
            healthConnected: true,
            isLoading: false,
            hasScoredNight: true,
            metricSources: ["apple-health", "oura", "whoop", "garmin"]
        )
        XCTAssertEqual(presence.kind, .live)
        XCTAssertEqual(presence.liveDot, .live)
        XCTAssertEqual(presence.sourceIDs, ["apple-health", "oura", "whoop", "garmin"])
        XCTAssertEqual(presence.sourceLabels, ["Apple Health", "Oura", "WHOOP", "Garmin"])
        XCTAssertTrue(presence.statusCaption.contains("Apple Health"))
        XCTAssertTrue(presence.statusCaption.contains("Oura"))
        XCTAssertTrue(presence.statusCaption.contains("WHOOP"))
        XCTAssertFalse(presence.statusCaption.localizedCaseInsensitiveContains("via terra"))
        XCTAssertFalse(presence.showsEmptyCard)
    }

    func testUnknownWearableStaysVisible() {
        let presence = SleepSurfacePresence.make(
            healthConnected: true,
            isLoading: false,
            hasScoredNight: true,
            metricSources: ["ringconn"]
        )
        XCTAssertTrue(presence.sourceIDs.contains("apple-health"))
        XCTAssertTrue(presence.sourceIDs.contains("ringconn"))
        XCTAssertTrue(presence.sourceLabels.contains(where: { $0.localizedCaseInsensitiveContains("ringconn") }))
    }

    func testLoadingKindAndPullingDot() {
        let presence = SleepSurfacePresence.make(
            healthConnected: true,
            isLoading: true,
            hasScoredNight: false,
            metricSources: []
        )
        XCTAssertEqual(presence.kind, .loading)
        XCTAssertEqual(presence.liveDot, .pulling)
        XCTAssertEqual(presence.statusCaption, "Pulling nights…")
    }

    func testLiveWinsOverPullingWhenANightIsAlreadyOnFile() {
        let presence = SleepSurfacePresence.make(
            healthConnected: true,
            isLoading: true,
            hasScoredNight: true,
            metricSources: ["oura"]
        )
        XCTAssertEqual(presence.kind, .live)
        XCTAssertEqual(presence.liveDot, .live)
        XCTAssertTrue(presence.sourceLabels.contains("Oura"))
    }

    func testDayEmptyCopyRoutesThroughPresence() {
        let connected = HealthKitSleepService.dayEmptyCopy(healthConnected: true)
        XCTAssertEqual(connected.title, "No scored night yet")
        XCTAssertEqual(connected.cta, "Refresh from Apple Health")
        XCTAssertTrue(connected.message.localizedCaseInsensitiveContains("in-bed"))

        let disconnected = HealthKitSleepService.dayEmptyCopy(healthConnected: false)
        XCTAssertEqual(disconnected.title, "Connect Apple Health to unlock sleep")
        XCTAssertEqual(disconnected.cta, "Reconnect Apple Health")
    }

    func testLifestyleCopyHasNoMedicalClaims() {
        let blob = [
            SleepLifestyleCopy.disclaimer,
            SleepLifestyleCopy.dimRoomCue,
            SleepLifestyleCopy.environmentHint,
            SleepSurfacePresence.make(
                healthConnected: true,
                isLoading: false,
                hasScoredNight: false,
                metricSources: []
            ).emptyMessage,
        ].joined(separator: " ")
        let banned = ["diagnos", "disease", "patient", "melatonin", "apnea", "insomnia", "treat"]
        for word in banned {
            XCTAssertFalse(
                blob.localizedCaseInsensitiveContains(word),
                "Sleep lifestyle copy must not claim \(word): \(blob)"
            )
        }
        XCTAssertTrue(SleepLifestyleCopy.disclaimer.localizedCaseInsensitiveContains("lifestyle"))
        XCTAssertTrue(SleepLifestyleCopy.disclaimer.contains(SleepCoachCopy.medicalLine))
        XCTAssertFalse(SleepLifestyleCopy.disclaimer.localizedCaseInsensitiveContains("not a doctor"))
        XCTAssertNil(SleepCoachCopy.containsBannedPhrase(SleepLifestyleCopy.disclaimer))
        XCTAssertNil(SleepCoachCopy.containsBannedPhrase(SleepLifestyleCopy.stillLearning))
        XCTAssertEqual(SleepLifestyleCopy.environmentHint, SleepCoachCopy.environmentHint)
        XCTAssertFalse(SleepLifestyleCopy.environmentHint.localizedCaseInsensitiveContains("medical assessment"))
        XCTAssertFalse(SleepLifestyleCopy.environmentHint.localizedCaseInsensitiveContains("clutter are lifestyle"))
    }

    func testResearchHooksWaitForTheBrief() {
        XCTAssertEqual(SleepResearchHook.allCases.count, 3)
        for hook in SleepResearchHook.allCases {
            XCTAssertFalse(hook.waitsForBrief.isEmpty)
            XCTAssertTrue(
                hook.waitsForBrief.localizedCaseInsensitiveContains("brief")
                    || hook.waitsForBrief.localizedCaseInsensitiveContains("rise")
                    || hook.waitsForBrief.localizedCaseInsensitiveContains("pillow")
            )
        }
    }

    @MainActor
    func testAppStoreSurfaceUsesHealthAndSources() {
        let store = AppStore()
        store.health.healthKitLive = true
        store.health.isHealthKitPulling = false
        store.health.dataLoadState = .loaded
        store.health.sleepData = []
        store.health.metricSources = ["whoop", "oura"]
        let presence = store.sleepSurface
        XCTAssertEqual(presence.kind, .connectedEmpty)
        XCTAssertEqual(presence.sourceIDs.first, "apple-health")
        XCTAssertTrue(presence.sourceIDs.contains("whoop"))
        XCTAssertTrue(presence.sourceIDs.contains("oura"))
    }

    func testStageRibbonIsShareOfTheNight() {
        let bands = SleepStageRibbon.bands(deep: 80, rem: 90, light: 200, awake: 20)
        XCTAssertEqual(bands.map(\.id), ["deep", "rem", "light", "awake"])
        let widths = SleepStageRibbon.widths(minutes: bands.map(\.minutes), innerWidth: 300)
        XCTAssertEqual(widths.reduce(0, +), 300, accuracy: 0.02)
        XCTAssertLessThan(widths[0], widths[2])
        XCTAssertGreaterThanOrEqual(widths[3], SleepStageRibbon.minBand)

        let dropped = SleepStageRibbon.bands(deep: 0, rem: 10, light: 0, awake: 5)
        XCTAssertEqual(dropped.map(\.id), ["rem", "awake"])
        let thin = SleepStageRibbon.widths(minutes: [400, 1], innerWidth: 200)
        XCTAssertGreaterThanOrEqual(thin[1], SleepStageRibbon.minBand)
        XCTAssertGreaterThan(thin[0], thin[1])
        XCTAssertEqual(thin.reduce(0, +), 200, accuracy: 0.02)

        let spoken = SleepStageRibbon.voiceOver(deep: 1, rem: 2, light: 3, awake: 4)
        XCTAssertTrue(spoken.localizedCaseInsensitiveContains("not the order"))
        XCTAssertNil(SleepCoachCopy.containsBannedPhrase(spoken))
        XCTAssertFalse(spoken.localizedCaseInsensitiveContains("recovery week"))
    }

    func testDayTabLeadsWithLastNight() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift/SleepNightTab.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        let day = text.range(of: "struct SleepDayTab")!
        let night = text.range(of: "struct SleepNightTab")!
        let dayBody = text[day.lowerBound..<night.lowerBound]
        let last = dayBody.range(of: "SleepLastNightStrip()")
        let morning = dayBody.range(of: "SleepMorningSummaryCard()")
        XCTAssertNotNil(last)
        XCTAssertNotNil(morning)
        if let last, let morning {
            XCTAssertLessThan(last.lowerBound, morning.lowerBound)
        }
        XCTAssertTrue(text.contains("Share of the night, not the order"))
        XCTAssertFalse(text.localizedCaseInsensitiveContains("recovery week"))
    }

    func testNightTabLeadsWithLastNightFlagship() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift/SleepNightTab.swift")
        let text = try String(contentsOf: url, encoding: .utf8)
        let night = text.range(of: "struct SleepNightTab")!
        let nightBody = text[night.lowerBound...]
        let flagshipCall = nightBody.range(of: "SleepNightFlagship()")
        let tonight = nightBody.range(of: "SleepTonightHero(")
        XCTAssertNotNil(flagshipCall)
        XCTAssertNotNil(tonight)
        if let flagshipCall, let tonight {
            XCTAssertLessThan(flagshipCall.lowerBound, tonight.lowerBound)
        }
        XCTAssertTrue(nightBody.contains("Wind-down, sounds, and in-bed"))
        XCTAssertTrue(nightBody.contains("Sleep details"))
        XCTAssertFalse(nightBody.contains("SleepLastNightDetail()"))
        XCTAssertFalse(nightBody.localizedCaseInsensitiveContains("recovery week"))
        let flagshipURL = url.deletingLastPathComponent().appendingPathComponent("SleepNightFlagship.swift")
        let flagshipSource = try String(contentsOf: flagshipURL, encoding: .utf8)
        XCTAssertFalse(flagshipSource.localizedCaseInsensitiveContains("recovery"))
    }

    func testDurationOnlyNightDoesNotInventStagesOrEfficiency() {
        let night = SleepData(
            date: "2026-12-31",
            totalHours: 7.1,
            deepMinutes: 0,
            remMinutes: 0,
            lightMinutes: 0,
            awakeMinutes: 0,
            score: 72
        )
        XCTAssertFalse(night.hasStages)
        XCTAssertFalse(SleepNightReading.showsTimeline(night))
        XCTAssertFalse(SleepNightReading.showsShareRibbon(night))
        XCTAssertEqual(SleepNightReading.efficiencyLabel(night), "—")
        XCTAssertEqual(SleepNightReading.clock(nil), "—")
        XCTAssertEqual(SleepNightReading.stageMinutesLabel(40, hasStages: false), "—")
        XCTAssertEqual(SleepNightReading.scoreLabel(night: night, scoredNights: 3), "—")
        let line = SleepNightReading.sentence(night: night, scoredNights: 3, needHours: 8)
        XCTAssertTrue(line.localizedCaseInsensitiveContains("stages were not recorded"))
        XCTAssertFalse(line.localizedCaseInsensitiveContains("recovery"))
        XCTAssertFalse(SleepNightReading.voiceOver(night: night, scoredNights: 3).localizedCaseInsensitiveContains("efficient"))
    }

    func testStagedNightWithoutBoutsUsesShareRibbonNotAFakeTimeline() {
        let onset = Date(timeIntervalSince1970: 1_798_000_000)
        let wake = onset.addingTimeInterval(7.5 * 3600)
        let night = SleepData(
            date: "2026-12-31",
            totalHours: 7.2,
            deepMinutes: 90,
            remMinutes: 80,
            lightMinutes: 240,
            awakeMinutes: 20,
            score: 80,
            onset: onset,
            wake: wake
        )
        XCTAssertTrue(night.hasStages)
        XCTAssertTrue(SleepNightReading.showsShareRibbon(night))
        XCTAssertFalse(SleepNightReading.showsTimeline(night))
        XCTAssertEqual(SleepNightReading.efficiencyLabel(night), "\(night.efficiencyPercent)%")
    }

    func testStagedNightWithBoutsShowsOnsetToWakeTimeline() {
        let onset = Date(timeIntervalSince1970: 1_798_000_000)
        let mid = onset.addingTimeInterval(3 * 3600)
        let wake = onset.addingTimeInterval(7.5 * 3600)
        let night = SleepData(
            date: "2026-12-31",
            totalHours: 7.2,
            deepMinutes: 90,
            remMinutes: 80,
            lightMinutes: 240,
            awakeMinutes: 20,
            score: 80,
            onset: onset,
            wake: wake,
            segments: [
                SleepStageSegment(start: onset, end: mid, stage: .deep),
                SleepStageSegment(start: mid, end: wake, stage: .core),
            ]
        )
        XCTAssertTrue(SleepNightReading.showsTimeline(night))
        XCTAssertFalse(SleepNightReading.showsShareRibbon(night))
        XCTAssertTrue(SleepNightReading.voiceOver(night: night, scoredNights: 8).contains("onset to wake"))
    }

    func testFourteenDaySleepCacheGuard() {
        XCTAssertFalse(HealthKitSleepService.shouldWriteSleepCache(days: 1))
        XCTAssertFalse(HealthKitSleepService.shouldWriteSleepCache(days: 13))
        XCTAssertTrue(HealthKitSleepService.shouldWriteSleepCache(days: 14))
        XCTAssertTrue(HealthKitSleepService.shouldWriteSleepCache(days: 30))
        XCTAssertEqual(HealthKitSleepService.refreshCooldownSeconds, 60)
    }
}
