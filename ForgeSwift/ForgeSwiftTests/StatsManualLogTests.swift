import XCTest
@testable import ForgeSwift

/// The Progress mosaic's manual overlay is same-day only. These lock that a
/// card left open past midnight cannot keep yesterday's entry.
final class StatsManualLogTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func entry(_ day: Date) -> StatsManualLog.Entry {
        StatsManualLog.Entry(
            dayKey: StatsManualLog.dayKey(now: day, calendar: calendar),
            sleepHours: 7, waterGlasses: 5, steps: 4_000, habitsDone: 2
        )
    }

    func testTodaysEntryIsKept() {
        let now = Date()
        let mine = StatsManualLog.Entry(dayKey: StatsManualLog.dayKey(now: now), sleepHours: 7, waterGlasses: 5, steps: 4_000, habitsDone: 2)
        XCTAssertEqual(StatsManualLog.current(mine, now: now), mine)
    }

    func testYesterdaysEntryBecomesAnEmptyEntryForToday() {
        let now = Date()
        let yesterday = now.addingTimeInterval(-36 * 3_600)
        let old = StatsManualLog.Entry(dayKey: StatsManualLog.dayKey(now: yesterday), sleepHours: 7, waterGlasses: 5, steps: 4_000, habitsDone: 2)
        let current = StatsManualLog.current(old, now: now)
        XCTAssertEqual(current.dayKey, StatsManualLog.dayKey(now: now))
        XCTAssertNil(current.sleepHours)
        XCTAssertNil(current.waterGlasses)
        XCTAssertNil(current.steps)
        XCTAssertNil(current.habitsDone)
    }

    func testAStoredEntryFromAnotherDayIsNotLoaded() {
        let suite = "stats-manual-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let now = Date()
        let old = StatsManualLog.Entry(dayKey: "2000-01-01", sleepHours: 9, waterGlasses: 8, steps: 9_000, habitsDone: 5)
        StatsManualLog.save(old, defaults: defaults)
        let loaded = StatsManualLog.load(defaults: defaults, now: now)
        XCTAssertEqual(loaded.dayKey, StatsManualLog.dayKey(now: now))
        XCTAssertNil(loaded.sleepHours)
    }

    func testTheDayKeyChangesAtMidnight() {
        let before = StatsManualLog.dayKey(now: date(2027, 1, 2, 23), calendar: calendar)
        let after = StatsManualLog.dayKey(now: date(2027, 1, 3, 0), calendar: calendar)
        XCTAssertEqual(before, "2027-01-02")
        XCTAssertEqual(after, "2027-01-03")
        XCTAssertNotEqual(entry(date(2027, 1, 2)).dayKey, after)
    }
}
