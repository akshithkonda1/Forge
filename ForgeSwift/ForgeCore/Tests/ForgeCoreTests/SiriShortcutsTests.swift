import XCTest
@testable import ForgeCore

final class SiriShortcutsTests: XCTestCase {
    private func defaults() -> UserDefaults {
        let suite = "siri-\(UUID().uuidString)"
        let d = UserDefaults(suiteName: suite)!
        d.removePersistentDomain(forName: suite)
        return d
    }

    func testEveryRouteIsAForgeLink() {
        for route in [SiriRoute.logWater, .openTodaysWorkout, .openTonight, .askARIA("hi")] {
            XCTAssertEqual(route.url.scheme, "forge")
        }
        XCTAssertEqual(SiriRoute.logWater.url.absoluteString, "forge://hydration/log")
        XCTAssertEqual(SiriRoute.openTodaysWorkout.url.absoluteString, "forge://workout")
        XCTAssertEqual(SiriRoute.openTonight.url.absoluteString, "forge://sleep/tonight")
    }

    func testAQuestionSurvivesTheLinkWithSpacesAndSymbols() {
        let question = "What should I eat before a 5k run & why?"
        let url = SiriRoute.askARIA(question).url
        XCTAssertEqual(url.host, "aria")
        let prompt = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "prompt" }?.value
        XCTAssertEqual(prompt, question)
    }

    func testABlankQuestionStillOpensARIA() {
        XCTAssertEqual(SiriRoute.askARIA("   ").url.absoluteString, "forge://aria")
    }

    func testALongQuestionIsTrimmedToFit() {
        let url = SiriRoute.askARIA(String(repeating: "a", count: 5_000)).url
        let prompt = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
        XCTAssertEqual(prompt?.count, SiriRoute.maxQuestionLength)
    }

    func testAStoredRouteIsReadOnce() {
        let d = defaults()
        let now = Date()
        PendingSiriRoute.store(SiriRoute.logWater.url, now: now, defaults: d)
        XCTAssertEqual(PendingSiriRoute.consume(now: now.addingTimeInterval(5), defaults: d), SiriRoute.logWater.url)
        XCTAssertNil(PendingSiriRoute.consume(now: now.addingTimeInterval(6), defaults: d))
    }

    func testAnOldRouteIsDroppedAndCleared() {
        let d = defaults()
        let now = Date()
        PendingSiriRoute.store(SiriRoute.logWater.url, now: now, defaults: d)
        XCTAssertNil(PendingSiriRoute.consume(now: now.addingTimeInterval(PendingSiriRoute.maxAge + 1), defaults: d))
        XCTAssertNil(d.data(forKey: PendingSiriRoute.key))
    }

    func testARouteDatedInTheFutureIsNotTrusted() {
        let d = defaults()
        let now = Date()
        PendingSiriRoute.store(SiriRoute.logWater.url, now: now.addingTimeInterval(3_600), defaults: d)
        XCTAssertNil(PendingSiriRoute.consume(now: now, defaults: d))
    }

    func testOnlyForgeLinksAreEverStored() {
        let d = defaults()
        PendingSiriRoute.store(URL(string: "https://example.com/x")!, defaults: d)
        XCTAssertNil(d.data(forKey: PendingSiriRoute.key))
    }

    func testTheNewestRouteWins() {
        let d = defaults()
        let now = Date()
        PendingSiriRoute.store(SiriRoute.logWater.url, now: now, defaults: d)
        PendingSiriRoute.store(SiriRoute.openTonight.url, now: now, defaults: d)
        XCTAssertEqual(PendingSiriRoute.consume(now: now, defaults: d), SiriRoute.openTonight.url)
    }

    func testReadinessIsReadOutFromARecentSnapshot() {
        let now = Date()
        let snapshot = HomeWidgetSnapshot(readiness: 72, readinessLabel: "Steady", sleepHours: 7.4, updatedAt: now.addingTimeInterval(-3_600))
        XCTAssertEqual(
            SiriReadinessAnswer.line(snapshot: snapshot, now: now),
            "Your readiness is 72, Steady. Last night you slept 7 hours 24 minutes."
        )
    }

    func testReadinessSaysNothingWhenThereIsNothingRecent() {
        let now = Date()
        XCTAssertNil(SiriReadinessAnswer.line(snapshot: nil, now: now))
        XCTAssertNil(SiriReadinessAnswer.line(snapshot: HomeWidgetSnapshot(readiness: 0, updatedAt: now), now: now))
        XCTAssertNil(SiriReadinessAnswer.line(snapshot: HomeWidgetSnapshot(readiness: 80, readinessLabel: "—", updatedAt: now), now: now))
        let stale = HomeWidgetSnapshot(readiness: 80, readinessLabel: "Good", updatedAt: now.addingTimeInterval(-SiriReadinessAnswer.maxAge - 60))
        XCTAssertNil(SiriReadinessAnswer.line(snapshot: stale, now: now))
    }

    func testReadinessLeavesOutSleepItCannotTrust() {
        let now = Date()
        let noSleep = HomeWidgetSnapshot(readiness: 60, readinessLabel: "Easy", sleepHours: 0, updatedAt: now)
        XCTAssertEqual(SiriReadinessAnswer.line(snapshot: noSleep, now: now), "Your readiness is 60, Easy.")
        let bad = HomeWidgetSnapshot(readiness: 60, readinessLabel: "Easy", sleepHours: .infinity, updatedAt: now)
        XCTAssertEqual(SiriReadinessAnswer.line(snapshot: bad, now: now), "Your readiness is 60, Easy.")
    }

    func testTheSpokenLineIsInTheFriendCoachVoice() {
        let now = Date()
        let line = SiriReadinessAnswer.line(snapshot: HomeWidgetSnapshot(readiness: 55, readinessLabel: "Easy", sleepHours: 6, updatedAt: now), now: now) ?? ""
        XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(line))
        XCTAssertFalse(line.lowercased().contains("recovery"))
    }
}
