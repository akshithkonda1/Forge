import XCTest
import ForgeCore
@testable import ForgeSwift

final class YourDayViewTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    /// Noon on 2026-12-15 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_336_000)

    private func night(_ date: String, hours: Double, wake: String?) -> SleepData {
        var data = SleepData(date: date, totalHours: hours, deepMinutes: 0, remMinutes: 0, lightMinutes: 0, awakeMinutes: 0, score: 80)
        data.wake = wake.flatMap { ISO8601DateFormatter().date(from: $0) }
        return data
    }

    private func workout(_ date: String) -> WorkoutHistory {
        WorkoutHistory(id: date, date: date, name: "Session", type: .strength, duration: 40, volume: 0, intensity: .moderate)
    }

    func testTodaysSleepSessionsAndMealsAppearInOrder() {
        let meal = MealLog(name: "Eggs", calories: 300, protein: 20, carbs: 5, fat: 15, date: now.addingTimeInterval(-3 * 3600))
        let timeline = YourDayView.timeline(
            sleep: [night("2026-12-14", hours: 7.5, wake: "2026-12-15T06:30:00Z")],
            workouts: [workout("2026-12-15T08:00:00Z"), workout("2026-12-10T08:00:00Z")],
            meals: [meal],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(timeline.entries.map(\.kind), [.sleep, .session, .meal])
        XCTAssertEqual(timeline.entries.first?.detail, "Slept 7 h 30 min")
    }

    func testANightWithoutAWakeTimeIsLeftOut() {
        let timeline = YourDayView.timeline(
            sleep: [night("2026-12-15", hours: 7, wake: nil)],
            workouts: [], meals: [], now: now, calendar: calendar
        )
        XCTAssertTrue(timeline.isEmpty)
    }

    func testADayKeySessionSitsFirstWithoutATime() {
        let timeline = YourDayView.timeline(
            sleep: [], workouts: [workout("2026-12-15")],
            meals: [MealLog(name: "Lunch", calories: 500, protein: 30, carbs: 50, fat: 10, date: now)],
            now: now, calendar: calendar
        )
        XCTAssertEqual(timeline.entries.map(\.kind), [.session, .meal])
        XCTAssertEqual(timeline.entries.first?.hasTime, false)
    }

    func testANonFiniteNightNeverReachesTheScreen() {
        let timeline = YourDayView.timeline(
            sleep: [night("2026-12-14", hours: .infinity, wake: "2026-12-15T06:30:00Z")],
            workouts: [], meals: [], now: now, calendar: calendar
        )
        XCTAssertTrue(timeline.isEmpty)
    }
}
