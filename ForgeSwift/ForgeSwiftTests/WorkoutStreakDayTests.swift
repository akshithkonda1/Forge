import XCTest
@testable import ForgeSwift

final class WorkoutStreakDayTests: XCTestCase {
    func testDayOnlyHistoryKeepsTheOldGMTMidnightLocalDayInLosAngeles() throws {
        let zone = try XCTUnwrap(TimeZone(identifier: "America/Los_Angeles"))
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone

        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withFullDate]
        parser.timeZone = zone
        // Pin the parser zone as well as the calendar. The streak parser itself
        // stays on GMT, which is what `.withFullDate` used before the cache.

        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 12)))
        let history = [
            WorkoutHistory(
                id: "yesterday-key",
                date: "2026-12-14",
                name: "Session",
                type: .strength,
                duration: 40,
                volume: 0,
                intensity: .moderate
            )
        ]

        // Old streak: .withFullDate is GMT midnight, then local start of day.
        // In Los Angeles that lands on the previous local day, so a "2026-12-14"
        // key is not yesterday on Dec 15 and the streak stays 0.
        let gmt = ISO8601DateFormatter()
        gmt.formatOptions = [.withFullDate]
        gmt.timeZone = TimeZone(secondsFromGMT: 0)
        let parsed = try XCTUnwrap(gmt.date(from: "2026-12-14"))
        let oldDay = calendar.startOfDay(for: parsed)
        XCTAssertEqual(calendar.component(.day, from: oldDay), 13)

        // The pinned Los Angeles parser is the zone the test owns. The streak
        // itself must still match the old GMT-midnight result under that calendar.
        XCTAssertEqual(parser.timeZone.identifier, "America/Los_Angeles")
        XCTAssertEqual(
            AppStore.consecutiveWorkoutStreak(history, now: now, calendar: calendar),
            0
        )

        // A workout on the same local day must still produce a positive streak.
        let todayHistory = [
            WorkoutHistory(
                id: "today-instant",
                date: "2026-12-15T20:00:00Z",
                name: "Session",
                type: .strength,
                duration: 40,
                volume: 0,
                intensity: .moderate
            )
        ]
        XCTAssertEqual(calendar.component(.day, from: now), 15)
        XCTAssertEqual(
            AppStore.consecutiveWorkoutStreak(todayHistory, now: now, calendar: calendar),
            1
        )
    }
}
