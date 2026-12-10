import XCTest
@testable import ForgeCore

/// Stored and shared day keys are Gregorian whatever calendar the phone
/// shows. A Buddhist calendar reads this year as 2569 and a Japanese one as
/// 8, so keys built from either never match the Gregorian keys written
/// elsewhere (HealthKit dates, CloudKit digests, `nightsByDate`).
final class DayKeyCalendarTests: XCTestCase {

    /// The phone's time zone, so formatters that use the system zone agree.
    private func calendar(_ id: Calendar.Identifier) -> Calendar {
        var cal = Calendar(identifier: id)
        cal.timeZone = .current
        return cal
    }

    /// 1 December 2026, noon local.
    private var date: Date {
        calendar(.gregorian).date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!
    }

    func testDayKeyCalendarIsGregorianInTheCallersTimeZone() {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = tokyo
        XCTAssertEqual(buddhist.dayKeyCalendar.identifier, .gregorian)
        XCTAssertEqual(buddhist.dayKeyCalendar.timeZone, tokyo)
        // The premise: these calendars really do disagree on the year.
        XCTAssertEqual(calendar(.buddhist).component(.year, from: date), 2569)
        XCTAssertEqual(calendar(.japanese).component(.year, from: date), 8)
    }

    func testWakeStruggleDayKeyIsGregorian() {
        for id: Calendar.Identifier in [.gregorian, .buddhist, .japanese] {
            XCTAssertEqual(WakeStruggleStore.dayKey(for: date, calendar: calendar(id)), "2026-12-01", "\(id)")
        }
    }

    func testTestReadyDayStampIsGregorian() {
        XCTAssertEqual(TestReadyLaunchPolicy.dayStamp(date, calendar: calendar(.buddhist)), "2026-12-01")
    }

    func testCycleVaultMonthKeyIsGregorian() {
        XCTAssertEqual(CycleVault.monthKey(for: date, calendar: calendar(.buddhist)), "2026-12")
        XCTAssertEqual(CycleVault.monthKey(for: date, calendar: calendar(.japanese)), "2026-12")
    }

    func testTrainingLoadDayKeysAreGregorian() {
        let picture = TrainingLoadModel.picture(
            sessions: [.init(date: date, durationMinutes: 45, intensityLevel: 3)],
            referenceDate: date,
            calendar: calendar(.buddhist)
        )
        XCTAssertEqual(picture.days.last?.dayKey, "2026-12-01")
        XCTAssertEqual(picture.days.last?.sessionCount, 1)
    }

    /// `nightsByDate` arrives keyed by Gregorian dates. With a Buddhist day
    /// key, last night was never found and the bar showed a missed night.
    func testSleepDebtFindsNightsKeyedByGregorianDate() {
        let result = SleepDebtMeter.make(
            nightsByDate: ["2026-12-01": 7.5],
            needHours: 8,
            asleepHoursOldestFirst: [7.5],
            now: date,
            calendar: calendar(.buddhist)
        )
        XCTAssertEqual(result.days.last?.dateKey, "2026-12-01")
        XCTAssertEqual(result.days.last?.hours, 7.5)
    }
}
