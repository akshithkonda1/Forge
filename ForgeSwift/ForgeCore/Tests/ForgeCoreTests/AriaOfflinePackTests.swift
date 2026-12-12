import XCTest
@testable import ForgeCore

/// Offline mode. The rule evaluator is pinned to Python's `pick_rule` by
/// `shared/offline-pack-cases.json`, row for row — the same file
/// backend/tests/test_offline_pack.py asserts.
final class AriaOfflinePackTests: XCTestCase {

    // MARK: Shared cases

    private struct Cases: Decodable {
        struct Case: Decodable {
            var name: String
            var day: String
            var readings: [String: Double]
            var expect: String
        }
        var days: [String: AriaOfflinePackDay]
        var cases: [Case]
    }

    private static func sharedURL(_ name: String) -> URL {
        if let root = ProcessInfo.processInfo.environment["FORGE_REPO_ROOT"], !root.isEmpty {
            return URL(fileURLWithPath: root).appendingPathComponent("shared").appendingPathComponent(name)
        }
        // ForgeSwift/ForgeCore/Tests/ForgeCoreTests/<this file> -> repo root.
        return URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("shared")
            .appendingPathComponent(name)
    }

    private func loadCases() throws -> Cases {
        let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: Self.sharedURL("offline-pack-cases.json")))
        // Days arrive without a date in the fixture; give each one so it decodes.
        guard var object = rows as? [String: Any], var days = object["days"] as? [String: [String: Any]] else {
            throw NSError(domain: "fixture", code: 1)
        }
        for (key, var day) in days {
            day["date"] = "2027-01-07"
            days[key] = day
        }
        object["days"] = days
        return try JSONDecoder().decode(Cases.self, from: JSONSerialization.data(withJSONObject: object))
    }

    func testEverySharedCaseMatchesPython() throws {
        let fixture = try loadCases()
        XCTAssertGreaterThanOrEqual(fixture.cases.count, 9)
        for row in fixture.cases {
            let day = try XCTUnwrap(fixture.days[row.day], row.name)
            let readings = AriaOfflineReadings(
                sleepHours: row.readings["sleepHours"],
                readinessScore: row.readings["readinessScore"]
            )
            XCTAssertEqual(AriaOfflinePackEvaluator.pickRule(day, readings: readings)?.id, row.expect, row.name)
        }
    }

    func testNonFiniteReadingNeverMatches() {
        let day = AriaOfflinePackDay(date: "2027-01-07", rules: [
            .init(id: "short_sleep", when: .init(metric: "sleepHours", op: "lt", value: 6), step: "a", stance: "protect"),
            .init(id: "planned", when: nil, step: "b", stance: "proceed"),
        ])
        XCTAssertEqual(AriaOfflinePackEvaluator.pickRule(day, readings: .init(sleepHours: .nan))?.id, "planned")
        XCTAssertNil(AriaOfflinePackEvaluator.pickRule(AriaOfflinePackDay(date: "x", rules: []), readings: .init()))
    }

    func testDecodesWhatTheBackendSends() throws {
        let json = """
        {"version":1,"generatedAt":"t","window":{"start":"2027-01-07","end":"2027-01-08","reason":"camping","days":2},
         "days":[{"date":"2027-01-07","weekday":4,"isRest":false,"session":{"title":"Push"},
                  "rules":[{"id":"short_sleep","when":{"metric":"sleepHours","op":"lt","value":6.0},"step":"Short night.","stance":"protect"},
                           {"id":"planned","when":null,"step":"Go.","stance":"proceed"}]}],
         "safety":"on-device","remembered":true}
        """
        let pack = try AriaOfflinePack.decode(Data(json.utf8))
        XCTAssertTrue(pack.covers(AriaOfflineWindow(start: "2027-01-07", end: "2027-01-08")))
        XCTAssertFalse(pack.covers(AriaOfflineWindow(start: "2027-01-07", end: "2027-01-09")))
        XCTAssertNil(pack.day("2027-01-07")?.rules.last?.when)
        XCTAssertEqual(pack.remembered, true)
    }

    // MARK: Where ARIA thinks

    func testResolverOrder() {
        let trip = AriaOfflineWindow(start: "2027-01-07", end: "2027-01-10")
        func run(_ p: AriaRunPreference, window: AriaOfflineWindow? = nil, today: String = "2027-01-02",
                 online: Bool = true, cloud: Bool = true) -> AriaRunDecision {
            AriaRunResolver.resolve(preference: p, window: window, today: today, isOnline: online, cloudConfigured: cloud)
        }
        XCTAssertEqual(run(.auto), .cloud)
        XCTAssertEqual(run(.cloud), .cloud)
        XCTAssertEqual(run(.auto, online: false), .onDevice(.noSignal))
        XCTAssertEqual(run(.cloud, online: false), .onDevice(.noSignal))
        XCTAssertEqual(run(.onDevice), .onDevice(.userChose))
        XCTAssertEqual(run(.auto, window: trip, today: "2027-01-08"), .onDevice(.plannedWindow))
        XCTAssertEqual(run(.auto, window: trip, today: "2027-01-11"), .cloud)
        // A build with no backend stays on the phone whatever the setting says.
        XCTAssertEqual(run(.cloud, cloud: false), .onDevice(.cloudNotSet))
    }

    // MARK: The window

    func testWindowValidationMatchesTheBackend() {
        let today = "2027-01-02"
        XCTAssertNil(AriaOfflineWindow(start: "2027-01-07", end: "2027-01-10").validationError(today: today))
        XCTAssertNotNil(AriaOfflineWindow(start: "2027-01-10", end: "2027-01-07").validationError(today: today))
        XCTAssertNotNil(AriaOfflineWindow(start: "2026-12-20", end: "2026-12-25").validationError(today: today))
        XCTAssertNotNil(AriaOfflineWindow(start: "2027-01-07", end: "2027-01-30").validationError(today: today))
        XCTAssertNotNil(AriaOfflineWindow(start: "2027-03-10", end: "2027-03-11").validationError(today: today))
        XCTAssertEqual(AriaOfflineWindow(start: "2027-01-07", end: "2027-01-10").days, 4)
    }

    func testReasonIsOneShortLine() {
        let w = AriaOfflineWindow(start: "2027-01-07", end: "2027-01-07", reason: "  camping\n at   Yosemite ")
        XCTAssertEqual(w.reason, "camping at Yosemite")
        XCTAssertEqual(AriaOfflineWindow(start: "a", end: "b", reason: String(repeating: "x", count: 400)).reason?.count, 120)
        XCTAssertNil(AriaOfflineWindow(start: "a", end: "b", reason: "   ").reason)
    }

    // MARK: Understanding the ask

    func testParsesTheWaysPeopleSayIt() {
        let today = "2026-12-12"
        let expectations: [(String, String, String, String?)] = [
            ("Run locally January 7th to the 10th, I'm camping at Yosemite", "2027-01-07", "2027-01-10", "camping at Yosemite"),
            ("I'm going off grid jan 7 - jan 10", "2027-01-07", "2027-01-10", nil),
            ("go offline from 1/7 to 1/10 because I'm hiking", "2027-01-07", "2027-01-10", "I'm hiking"),
            ("I'll be offline 2027-01-07 to 2027-01-09", "2027-01-07", "2027-01-09", nil),
            ("no signal Dec 28 through Jan 2, ski trip", "2026-12-28", "2027-01-02", nil),
            ("run locally on December 20th", "2026-12-20", "2026-12-20", nil),
        ]
        for (text, start, end, reason) in expectations {
            let window = AriaOfflineIntent.parse(text, today: today)
            XCTAssertEqual(window?.start, start, text)
            XCTAssertEqual(window?.end, end, text)
            if let reason { XCTAssertEqual(window?.reason, reason, text) }
        }
    }

    func testIgnoresOrdinaryMessages() {
        let today = "2026-12-12"
        XCTAssertNil(AriaOfflineIntent.parse("How did I sleep on January 7th?", today: today))
        XCTAssertNil(AriaOfflineIntent.parse("go offline", today: today), "no dates, nothing to plan")
        XCTAssertNil(AriaOfflineIntent.parse("What's my plan for today?", today: today))
        XCTAssertNil(AriaOfflineIntent.parse("run locally February 30th", today: today), "not a real day")
    }

    func testYesNoAndEndingEarly() {
        for yes in ["yes", "Yeah!", "sounds right", "OK", "yes please"] { XCTAssertTrue(AriaOfflineIntent.isConfirmation(yes), yes) }
        for no in ["no", "Nope.", "cancel", "no thanks"] { XCTAssertTrue(AriaOfflineIntent.isDecline(no), no) }
        XCTAssertFalse(AriaOfflineIntent.isConfirmation("yesterday was rough"))
        XCTAssertTrue(AriaOfflineIntent.isEndingEarly("I'm back"))
        XCTAssertTrue(AriaOfflineIntent.isEndingEarly("end offline mode"))
    }

    // MARK: Trips: "will you be off the grid?"

    func testATripWithoutSignalWordsGetsAQuestion() throws {
        let today = "2026-12-12"
        let trip = try XCTUnwrap(AriaOfflineIntent.trip("I'm going out of town for 4 days", today: today))
        XCTAssertEqual(trip.window?.start, "2026-12-12")
        XCTAssertEqual(trip.window?.end, "2026-12-15")
        XCTAssertTrue(AriaOfflineCopy.tripQuestion(trip).contains("off the grid"))

        let dated = try XCTUnwrap(AriaOfflineIntent.trip("Heading to Yosemite January 7th to the 10th", today: today))
        XCTAssertEqual(dated.window?.start, "2027-01-07")
        XCTAssertEqual(dated.window?.end, "2027-01-10")

        let undated = try XCTUnwrap(AriaOfflineIntent.trip("I'm going on vacation soon", today: today))
        XCTAssertNil(undated.window)

        let tomorrow = try XCTUnwrap(AriaOfflineIntent.trip("leaving on a road trip tomorrow for a week", today: today))
        XCTAssertEqual(tomorrow.window?.start, "2026-12-13")
        XCTAssertEqual(tomorrow.window?.end, "2026-12-19")
    }

    func testTripQuestionStaysOutOfTheWay() {
        let today = "2026-12-12"
        XCTAssertNil(AriaOfflineIntent.trip("I went hiking yesterday, legs are dead", today: today), "past trip")
        XCTAssertNil(AriaOfflineIntent.trip("How did my sleep look last night?", today: today))
        XCTAssertNil(AriaOfflineIntent.trip("going off grid for 4 days", today: today), "said offline: propose, don't ask")
        XCTAssertEqual(AriaOfflineIntent.parse("going off grid for 4 days", today: today)?.end, "2026-12-15")
    }

    func testDayCounts() {
        XCTAssertEqual(AriaOfflineIntent.dayCount(in: "for 4 days"), 4)
        XCTAssertEqual(AriaOfflineIntent.dayCount(in: "for four days"), 4)
        XCTAssertEqual(AriaOfflineIntent.dayCount(in: "for a week"), 7)
        XCTAssertEqual(AriaOfflineIntent.dayCount(in: "two weeks"), 14)
        XCTAssertEqual(AriaOfflineIntent.dayCount(in: "a couple of days"), 2)
        XCTAssertEqual(AriaOfflineIntent.dayCount(in: "this weekend"), 2)
        XCTAssertNil(AriaOfflineIntent.dayCount(in: "how was my day"))
    }

    func testAnswersToTheTripQuestion() {
        let today = "2026-12-12"
        let window = AriaOfflineWindow(start: "2027-01-07", end: "2027-01-10", reason: "Yosemite")
        let trip = AriaPendingTrip(window: window, reason: "Yosemite")
        let undated = AriaPendingTrip(window: nil, reason: nil)
        XCTAssertEqual(AriaTripAnswer.classify("yes, the whole time", trip: trip, today: today), .wholeTrip(window))
        XCTAssertEqual(AriaTripAnswer.classify("Yeah", trip: trip, today: today), .wholeTrip(window))
        XCTAssertEqual(AriaTripAnswer.classify("some days", trip: trip, today: today), .askWhichDays)
        XCTAssertEqual(AriaTripAnswer.classify("yes", trip: undated, today: today), .askWhichDays)
        XCTAssertEqual(AriaTripAnswer.classify("no, I'll have signal the whole time", trip: trip, today: today), .noSignalNeeded)
        XCTAssertEqual(AriaTripAnswer.classify("Nope", trip: trip, today: today), .noSignalNeeded)
        if case .days(let days) = AriaTripAnswer.classify("Jan 8 and 9", trip: trip, today: today) {
            XCTAssertEqual(days.start, "2027-01-08")
            XCTAssertEqual(days.end, "2027-01-09")
            XCTAssertEqual(days.reason, "Yosemite")
        } else {
            XCTFail("dates in the answer should become the window")
        }
        XCTAssertEqual(AriaTripAnswer.classify("what should I eat tonight?", trip: trip, today: today), .unrelated)
    }

    // MARK: What the phone keeps

    func testClosingAWindowQueuesItsRecap() {
        var state = AriaOfflineState()
        let trip = AriaOfflineWindow(start: "2027-01-07", end: "2027-01-10", reason: "camping")
        state.window = trip
        state.followed = ["2027-01-08": "short_sleep", "2027-01-07": "planned", "2026-12-01": "planned"]
        state.localTurns = 4
        state.closeWindowIfOver(today: "2027-01-10")
        XCTAssertEqual(state.window, trip, "still the last day")
        state.closeWindowIfOver(today: "2027-01-11")
        XCTAssertNil(state.window)
        XCTAssertEqual(state.recapDue, trip)
        XCTAssertEqual(state.followedInOrder(for: trip), ["planned", "short_sleep"])
        state.recapSent()
        XCTAssertNil(state.recapDue)
        XCTAssertEqual(state.localTurns, 0)
        XCTAssertEqual(state.followed, ["2026-12-01": "planned"])
    }

    func testStoreRoundTrips() throws {
        let suite = "AriaOfflinePackTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = AriaOfflineStore(defaults: defaults)
        XCTAssertEqual(store.state.preference, .auto)
        store.update { $0.preference = .onDevice; $0.localTurns = 2 }
        XCTAssertEqual(store.state.preference, .onDevice)
        XCTAssertEqual(store.state.localTurns, 2)
    }

    func testRecapRequestCarriesNoReadings() throws {
        let request = AriaOfflineRecapRequest(
            window: AriaOfflineWindow(start: "2027-01-07", end: "2027-01-10", reason: "camping"),
            followed: ["planned"], localTurns: 3
        )
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any])
        XCTAssertEqual(Set(object.keys), ["start", "end", "reason", "followed", "localTurns"])
    }

    func testCopy() {
        let w = AriaOfflineWindow(start: "2027-01-07", end: "2027-01-10", reason: "camping at Yosemite")
        XCTAssertEqual(AriaOfflineCopy.proposal(w),
                       "Offline Jan 7 to Jan 10, camping at Yosemite. Sound right? I'll plan those days now, while you still have signal.")
        XCTAssertNotNil(AriaOfflineCopy.notice(.noSignal))
        XCTAssertNil(AriaOfflineCopy.notice(.userChose))
    }
}
