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

    private var utcCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        return calendar
    }

    func testReadinessIsReadOutFromARecentSnapshot() {
        let calendar = utcCalendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 15))!
        let snapshot = HomeWidgetSnapshot(readiness: 72, readinessLabel: "Steady", sleepHours: 7.4, updatedAt: now.addingTimeInterval(-3_600))
        XCTAssertEqual(
            SiriReadinessAnswer.line(snapshot: snapshot, now: now, calendar: calendar),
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

    func testARouteDatedInTheFutureIsStillRefusedAfterTheAgeCheck() {
        let now = Date()
        let future = HomeWidgetSnapshot(readiness: 80, readinessLabel: "Good", updatedAt: now.addingTimeInterval(3_600))
        XCTAssertNil(SiriReadinessAnswer.line(snapshot: future, now: now))
    }

    func testReadinessAtExactlyEighteenHoursStillSpeaks() {
        let calendar = utcCalendar
        // 20:00 minus 18 hours is 02:00 the same calendar day, so `asOf`
        // keeps the number and the 18-hour cap is what this case pins.
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 20))!
        let snapshot = HomeWidgetSnapshot(
            readiness: 70,
            readinessLabel: "Steady",
            updatedAt: now.addingTimeInterval(-SiriReadinessAnswer.maxAge)
        )
        XCTAssertEqual(
            SiriReadinessAnswer.line(snapshot: snapshot, now: now, calendar: calendar),
            "Your readiness is 70, Steady."
        )
    }

    func testSpokenLineReadsTheSavedSnapshotAndNeverTheGallerySample() throws {
        let d = defaults()
        let now = Date()
        XCTAssertNil(SiriReadinessAnswer.spokenLine(now: now, defaults: d), "empty store is not the gallery sample")
        XCTAssertNil(SiriReadinessAnswer.line(snapshot: SiriReadinessAnswer.loadSnapshot(defaults: d), now: now))

        let saved = HomeWidgetSnapshot(
            readiness: 61,
            readinessLabel: "Easy",
            sleepHours: 6.5,
            hydrationMl: 1_420,
            workoutName: "Lower Body Strength",
            updatedAt: now.addingTimeInterval(-600)
        )
        d.set(try JSONEncoder().encode(saved), forKey: HomeWidgetSnapshotStore.key)
        XCTAssertEqual(
            SiriReadinessAnswer.spokenLine(now: now, defaults: d),
            "Your readiness is 61, Easy. Last night you slept 6 hours 30 minutes."
        )
        XCTAssertNotEqual(
            SiriReadinessAnswer.spokenLine(now: now, defaults: d),
            SiriReadinessAnswer.line(snapshot: .preview, now: now)
        )
    }

    func testSpokenLineRefusesASnapshotOlderThanEighteenHours() throws {
        let d = defaults()
        let now = Date()
        let stale = HomeWidgetSnapshot(
            readiness: 80,
            readinessLabel: "Good",
            updatedAt: now.addingTimeInterval(-SiriReadinessAnswer.maxAge - 60)
        )
        d.set(try JSONEncoder().encode(stale), forKey: HomeWidgetSnapshotStore.key)
        XCTAssertNil(SiriReadinessAnswer.spokenLine(now: now, defaults: d))
    }

    func testConsumeOffMainReadsOffTheMainThread() async {
        let d = defaults()
        let now = Date()
        PendingSiriRoute.store(SiriRoute.logWater.url, now: now, defaults: d)
        let result = await PendingSiriRoute.consumeOffMainReportingThread(now: now, defaults: d)
        XCTAssertEqual(result.url, SiriRoute.logWater.url)
        XCTAssertFalse(result.ranOnMainThread)
        XCTAssertNil(PendingSiriRoute.consume(now: now, defaults: d))
    }

    func testSpokenLineOffMainReadsOffTheMainThread() async throws {
        let d = defaults()
        let now = Date()
        let saved = HomeWidgetSnapshot(readiness: 66, readinessLabel: "Steady", updatedAt: now)
        d.set(try JSONEncoder().encode(saved), forKey: HomeWidgetSnapshotStore.key)
        let result = await SiriReadinessAnswer.spokenLineOffMainReportingThread(now: now, defaults: d)
        XCTAssertEqual(result.line, "Your readiness is 66, Steady.")
        XCTAssertFalse(result.ranOnMainThread)
    }

    func testConcurrentConsumeDeliversTheRouteOnce() {
        let d = defaults()
        let now = Date()
        PendingSiriRoute.store(SiriRoute.openTonight.url, now: now, defaults: d)
        let lock = NSLock()
        var hits: [URL] = []
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            if let url = PendingSiriRoute.consume(now: now, defaults: d) {
                lock.lock()
                hits.append(url)
                lock.unlock()
            }
        }
        XCTAssertEqual(hits, [SiriRoute.openTonight.url])
    }

    func testStoreAndConsumeReuseOneCoderEach() throws {
        let source = try String(
            contentsOf: URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Sources/ForgeCore/Intelligence/SiriShortcuts.swift"),
            encoding: .utf8
        )
        XCTAssertEqual(source.components(separatedBy: "JSONEncoder()").count - 1, 1)
        XCTAssertEqual(source.components(separatedBy: "JSONDecoder()").count - 1, 2)
        XCTAssertFalse(source.contains("JSONEncoder().encode"))
        XCTAssertFalse(source.contains("JSONDecoder().decode"))
        XCTAssertTrue(source.contains("static let encoder = JSONEncoder()"))
        XCTAssertTrue(source.contains("static let decoder = JSONDecoder()"))
    }

    func testConsumeAllowlistKeepsTheFourSiriRoutesAndDropsTheRest() throws {
        let now = Date()
        let allowed = [
            SiriRoute.logWater.url,
            SiriRoute.openTodaysWorkout.url,
            SiriRoute.openTonight.url,
            SiriRoute.askARIA("How should I train today?").url,
            SiriRoute.askARIA("   ").url,
        ]
        for url in allowed {
            let d = defaults()
            PendingSiriRoute.store(url, now: now, defaults: d)
            XCTAssertEqual(PendingSiriRoute.consume(now: now, defaults: d), url, url.absoluteString)
        }

        let dropped = [
            "forge://wake",
            "forge://cycle/sharing",
            "forge://home",
            "forge://aria/weekly",
            "forge://hydration",
            "https://example.com/x",
            "forge://aria?prompt=hi&extra=1",
            "forge://workout?foo=1",
        ]
        for raw in dropped {
            let d = defaults()
            try plant(raw, at: now, defaults: d)
            XCTAssertNil(PendingSiriRoute.consume(now: now, defaults: d), raw)
            XCTAssertNil(d.data(forKey: PendingSiriRoute.key), raw)
        }

        let tooLong = "forge://aria?prompt=" + String(repeating: "a", count: SiriRoute.maxQuestionLength + 1)
        let d = defaults()
        try plant(tooLong, at: now, defaults: d)
        XCTAssertNil(PendingSiriRoute.consume(now: now, defaults: d))
    }

    func testPurgeRemovesExpiredDataAndKeepsOtherDefaults() throws {
        let d = defaults()
        let now = Date()
        d.set("keep-me", forKey: "forge.other.setting")
        try plant(SiriRoute.logWater.url.absoluteString, at: now.addingTimeInterval(-(PendingSiriRoute.maxAge + 1)), defaults: d)
        PendingSiriRoute.purgeExpiredOrCorrupt(now: now, defaults: d)
        XCTAssertNil(d.data(forKey: PendingSiriRoute.key))
        XCTAssertEqual(d.string(forKey: "forge.other.setting"), "keep-me")

        d.set(Data("not-json".utf8), forKey: PendingSiriRoute.key)
        PendingSiriRoute.purgeExpiredOrCorrupt(now: now, defaults: d)
        XCTAssertNil(d.data(forKey: PendingSiriRoute.key))
        XCTAssertEqual(d.string(forKey: "forge.other.setting"), "keep-me")

        PendingSiriRoute.store(SiriRoute.openTonight.url, now: now, defaults: d)
        PendingSiriRoute.purgeExpiredOrCorrupt(now: now, defaults: d)
        XCTAssertNotNil(d.data(forKey: PendingSiriRoute.key), "a fresh allowed route stays")
        XCTAssertEqual(d.string(forKey: "forge.other.setting"), "keep-me")
    }

    func testAnElevenPMSnapshotIsSilentAtSevenAMTheNextDay() {
        let calendar = utcCalendar
        let evening = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 23))!
        let morning = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1, hour: 7))!
        let snapshot = HomeWidgetSnapshot(readiness: 84, readinessLabel: "Good", sleepHours: 7.4, updatedAt: evening)
        XCTAssertNil(SiriReadinessAnswer.line(snapshot: snapshot, now: morning, calendar: calendar))
    }

    func testASameDayRecentSnapshotSpeaks() {
        let calendar = utcCalendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 9))!
        let snapshot = HomeWidgetSnapshot(
            readiness: 68,
            readinessLabel: "Steady",
            updatedAt: now.addingTimeInterval(-1_800)
        )
        XCTAssertEqual(
            SiriReadinessAnswer.line(snapshot: snapshot, now: now, calendar: calendar),
            "Your readiness is 68, Steady."
        )
    }

    func testAFutureReadinessTimestampReturnsNil() {
        let calendar = utcCalendar
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 9))!
        let snapshot = HomeWidgetSnapshot(
            readiness: 80,
            readinessLabel: "Good",
            updatedAt: now.addingTimeInterval(60)
        )
        XCTAssertNil(SiriReadinessAnswer.line(snapshot: snapshot, now: now, calendar: calendar))
    }

    private func plant(_ url: String, at: Date, defaults: UserDefaults) throws {
        struct Planted: Codable {
            var url: String
            var at: Date
        }
        let data = try JSONEncoder().encode(Planted(url: url, at: at))
        defaults.set(data, forKey: PendingSiriRoute.key)
    }

    func testClearDropsAWaitingRouteWithoutDeliveringIt() {
        let d = defaults()
        let now = Date()
        PendingSiriRoute.store(SiriRoute.logWater.url, now: now, defaults: d)
        PendingSiriRoute.clear(defaults: d)
        XCTAssertNil(d.data(forKey: PendingSiriRoute.key))
        XCTAssertNil(PendingSiriRoute.consume(now: now, defaults: d))
    }


    func testARouteStoredAfterTheFirstEmptyReadIsStillPickedUpOnce() {
        // Cold launch: activation can read before the intent stores. The
        // later notification (or the next pickup) must still see the route,
        // and a second read must not fire it again.
        let d = defaults()
        let now = Date()
        XCTAssertNil(PendingSiriRoute.consume(now: now, defaults: d))
        PendingSiriRoute.store(SiriRoute.openTodaysWorkout.url, now: now, defaults: d)
        XCTAssertEqual(PendingSiriRoute.consume(now: now, defaults: d), SiriRoute.openTodaysWorkout.url)
        XCTAssertNil(PendingSiriRoute.consume(now: now, defaults: d))
    }
}
