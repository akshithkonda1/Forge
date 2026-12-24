import XCTest
import ForgeCore
@testable import ForgeSwift

final class WeeklyLookBackCardTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    /// Noon on 2026-12-15 UTC.
    private let now = Date(timeIntervalSince1970: 1_797_336_000)

    private func night(_ date: String, hours: Double) -> SleepData {
        SleepData(date: date, totalHours: hours, deepMinutes: 0, remMinutes: 0, lightMinutes: 0, awakeMinutes: 0, score: 80)
    }

    private func workout(_ date: String, minutes: Int) -> WorkoutHistory {
        WorkoutHistory(id: UUID().uuidString, date: date, name: "Session", type: .strength, duration: minutes, volume: 0, intensity: .moderate)
    }

    func testDatedRowsBecomeWholeDaysBackFromToday() {
        let week = WeeklyLookBackCard.lookBack(
            sleep: [
                night("2026-12-15", hours: 7), night("2026-12-14", hours: 8), night("2026-12-13", hours: 7),
                night("2026-12-07", hours: 5), // eight days ago: the week before
            ],
            workouts: [
                workout("2026-12-15", minutes: 30),
                workout("2026-12-12T08:00:00Z", minutes: 45), // full instants parse too
                workout("2026-12-01", minutes: 50), // too old for either week
            ],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(week.nightsLogged, 3)
        XCTAssertEqual(week.sessions, 2)
        XCTAssertEqual(week.activeMinutes, 75)
        XCTAssertEqual(week.previousSessions, 0)
    }

    func testFutureDatedRowsAreIgnored() {
        let week = WeeklyLookBackCard.lookBack(
            sleep: [night("2026-12-20", hours: 8)],
            workouts: [workout("2026-12-20", minutes: 30)],
            now: now,
            calendar: calendar
        )
        XCTAssertFalse(week.hasAnything)
    }

    func testASessionStoredAsAUTCDayKeyIsNotDroppedAsTheFutureWestOfUTC() {
        var pacific = Calendar(identifier: .gregorian)
        pacific.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        // 7 pm on Dec 15 in Los Angeles is Dec 16 03:00 UTC, and Health stores
        // that session under the UTC day key "2026-12-16".
        let evening = Date(timeIntervalSince1970: 1_797_390_000)
        let week = WeeklyLookBackCard.lookBack(
            sleep: [],
            workouts: [workout("2026-12-16", minutes: 30)],
            now: evening,
            calendar: pacific
        )
        XCTAssertEqual(week.sessions, 1)
    }

    func testTheSameNightStoredTwiceCountsOnce() {
        func night(_ date: String, hours: Double, wake: String) -> SleepData {
            var data = SleepData(date: date, totalHours: hours, deepMinutes: 0, remMinutes: 0, lightMinutes: 0, awakeMinutes: 0, score: 80)
            data.wake = ISO8601DateFormatter().date(from: wake)
            return data
        }
        // The same night stored twice, once under today and once under last
        // night's bedtime day, both ending this morning: it counts once.
        let week = WeeklyLookBackCard.lookBack(
            sleep: [
                night("2026-12-15", hours: 7, wake: "2026-12-15T07:00:00Z"),
                night("2026-12-14", hours: 7.2, wake: "2026-12-15T07:00:00Z"),
                night("2026-12-13", hours: 6.5, wake: "2026-12-14T07:00:00Z"),
            ],
            workouts: [],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(week.nightsLogged, 2)
    }
}
