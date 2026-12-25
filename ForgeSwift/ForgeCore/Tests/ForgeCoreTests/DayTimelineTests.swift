import XCTest
@testable import ForgeCore

final class DayTimelineTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    /// Noon on 2026-12-15 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_336_000)

    private func at(_ hour: Int, dayOffset: Int = 0) -> Date {
        now.addingTimeInterval(TimeInterval((hour - 12) * 3600 + dayOffset * 86_400))
    }

    private func entry(_ id: String, _ kind: DayTimeline.Kind, _ date: Date, hasTime: Bool = true, title: String = "t") -> DayTimeline.Entry {
        .init(id: id, kind: kind, title: title, detail: "", date: date, hasTime: hasTime)
    }

    func testOnlyTodayIsKeptAndItIsInOrder() {
        let timeline = DayTimeline.make(entries: [
            entry("lunch", .meal, at(13)),
            entry("woke", .sleep, at(7)),
            entry("yesterday", .meal, at(20, dayOffset: -1)),
            entry("tomorrow", .meal, at(8, dayOffset: 1)),
            entry("run", .session, at(9)),
        ], now: now, calendar: calendar)
        XCTAssertEqual(timeline.entries.map(\.id), ["woke", "run", "lunch"])
    }

    func testRowsThatOnlyKnowTheDayComeFirst() {
        let timeline = DayTimeline.make(entries: [
            entry("late", .meal, at(20)),
            entry("session", .session, at(0), hasTime: false),
            entry("early", .meal, at(6)),
        ], now: now, calendar: calendar)
        XCTAssertEqual(timeline.entries.map(\.id), ["session", "early", "late"])
    }

    func testEqualTimesKeepAStableOrder() {
        let timeline = DayTimeline.make(entries: [
            entry("b", .meal, at(8), title: "Toast"),
            entry("a", .meal, at(8), title: "Eggs"),
        ], now: now, calendar: calendar)
        XCTAssertEqual(timeline.entries.map(\.id), ["a", "b"])
    }

    func testTheSummaryCountsWhatHappenedAndNothingElse() {
        let timeline = DayTimeline.make(entries: [
            entry("s", .sleep, at(7)),
            entry("r", .session, at(9)),
            entry("m1", .meal, at(12)),
            entry("m2", .meal, at(13)),
        ], now: now, calendar: calendar)
        XCTAssertEqual(timeline.summary, "slept · 1 session · 2 meals")
        XCTAssertEqual(DayTimeline.make(entries: [], now: now, calendar: calendar).summary, "")
        XCTAssertTrue(DayTimeline.make(entries: [], now: now, calendar: calendar).isEmpty)
    }

    func testTheSummaryIsInTheFriendCoachVoice() {
        let text = DayTimeline.make(entries: [entry("m", .meal, at(9)), entry("r", .session, at(10))], now: now, calendar: calendar).summary
        XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(text))
        for word in ["missed", "skipped", "behind", "recovery", "streak"] {
            XCTAssertFalse(text.lowercased().contains(word))
        }
    }
}
