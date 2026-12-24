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
}
