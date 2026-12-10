import XCTest
@testable import ForgeSwift

/// Lifetime's long-term habits: month buckets, missing months stay missing,
/// the direction compares this month with the months before, and sleep from
/// two sources isn't double-counted.
final class LongTermHabitsTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    /// Mid-December 2026, so the six months are Jul … Dec.
    private var now: Date { day(2026, 12, 15) }

    private func day(_ y: Int, _ m: Int, _ d: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    func testSixMonthsOldestFirstEndingThisMonth() {
        let starts = LongTermHabits.monthStarts(endingAt: now, calendar: calendar)
        XCTAssertEqual(starts.count, 6)
        XCTAssertEqual(starts.first, day(2026, 7, 1))
        XCTAssertEqual(starts.last, day(2026, 12, 1))
        XCTAssertEqual(LongTermHabits.lookbackDays(now: now, calendar: calendar), 168)
    }

    func testSleepAveragesNightsAndKeepsEmptyMonthsEmpty() {
        var nightly: [Date: Double] = [:]
        for d in 1...10 { nightly[day(2026, 9, d)] = 6.5 }
        // Exactly representable values, so the averages compare exactly.
        for d in 1...10 { nightly[day(2026, 10, d)] = 6.75 }
        for d in 1...10 { nightly[day(2026, 12, d)] = 7.5 }
        let trend = LongTermHabits.sleep(nightly: nightly, now: now, calendar: calendar)
        XCTAssertEqual(trend.months.map(\.value), [nil, nil, 6.5, 6.75, nil, 7.5])
        XCTAssertEqual(trend.direction, .up)
        // 7.5 against the 6.625 average of Sep and Oct.
        XCTAssertTrue(trend.sentence.hasPrefix("7.5 h a night this month, 0.9 h more"), trend.sentence)
    }

    func testFirstOfTheMonthIsCountedOnce() {
        // Dec 1 belongs to December only (DateInterval.contains includes its end).
        let trend = LongTermHabits.sleep(nightly: [day(2026, 12, 1): 8], now: now, calendar: calendar)
        XCTAssertNil(trend.months[4].value)
        XCTAssertEqual(trend.months[5].value, 8)
    }

    func testNoDataSaysSo() {
        XCTAssertEqual(LongTermHabits.sleep(nightly: [:], now: now, calendar: calendar).direction, .unknown)
        XCTAssertTrue(LongTermHabits.sleep(nightly: [:], now: now, calendar: calendar).sentence.hasPrefix("No sleep history"))
        XCTAssertTrue(LongTermHabits.training(workoutDays: [], now: now, calendar: calendar).sentence.hasPrefix("No workouts"))
        XCTAssertTrue(LongTermHabits.food(dailyProtein: [:], now: now, calendar: calendar).sentence.hasPrefix("No meals logged"))
    }

    func testTrainingIsSessionsPerWeekAndIgnoresMonthsBeforeTheFirstWorkout() {
        // November: 8 distinct days (two on the same day count once) over 30 days.
        var days = (1...8).map { day(2026, 11, $0 * 3, hour: 7) }
        days.append(day(2026, 11, 3, hour: 18))
        // December so far (Dec 1 to the 15th, 14 days): 6 days.
        days += (1...6).map { day(2026, 12, $0 * 2, hour: 7) }
        let trend = LongTermHabits.training(workoutDays: days, now: now, calendar: calendar)
        XCTAssertEqual(trend.months.prefix(4).map(\.value), [nil, nil, nil, nil])
        XCTAssertEqual(trend.months[4].value!, 8 / (30.0 / 7), accuracy: 0.001)
        XCTAssertEqual(trend.months[5].value!, 6 / (14.0 / 7), accuracy: 0.001)
        XCTAssertEqual(trend.direction, .up)
    }

    func testFoodAveragesLoggedDaysOnly() {
        var protein: [Date: Double] = [:]
        protein[day(2026, 11, 2)] = 100
        protein[day(2026, 11, 3)] = 120
        protein[day(2026, 12, 2)] = 112
        let trend = LongTermHabits.food(dailyProtein: protein, now: now, calendar: calendar)
        XCTAssertEqual(trend.months[4].value, 110)
        XCTAssertEqual(trend.months[5].value, 112)
        XCTAssertEqual(trend.direction, .steady)
        XCTAssertTrue(trend.sentence.contains("on the 1 day you logged"), trend.sentence)
    }

    func testSleepFromTwoSourcesTakesTheLargerNotTheSum() {
        let wake = day(2026, 12, 10, hour: 7)
        let slices = [
            LongTermHabits.SleepSlice(end: wake, seconds: 4 * 3600, source: "watch"),
            LongTermHabits.SleepSlice(end: wake.addingTimeInterval(-60), seconds: 3.5 * 3600, source: "watch"),
            LongTermHabits.SleepSlice(end: wake, seconds: 7 * 3600, source: "phone"),
        ]
        let nightly = LongTermHabits.nightlyHours(from: slices, calendar: calendar)
        XCTAssertEqual(nightly[day(2026, 12, 10)], 7.5)
    }

    func testDirectionNeedsAnEarlierMonth() {
        let months = [LongTermMonth(start: day(2026, 12, 1), value: 7)]
        XCTAssertEqual(LongTermHabits.trend(months, step: 0.25).0, .unknown)
    }
}
