import XCTest
import ForgeCore
@testable import ForgeSwift

final class PersonalBestsViewTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private func night(_ date: String, hours: Double) -> SleepData {
        SleepData(date: date, totalHours: hours, deepMinutes: 0, remMinutes: 0, lightMinutes: 0, awakeMinutes: 0, score: 80)
    }

    private func workout(_ date: String, minutes: Int, volume: Int) -> WorkoutHistory {
        WorkoutHistory(id: UUID().uuidString, date: date, name: "Session", type: .strength, duration: minutes, volume: volume, intensity: .moderate)
    }

    func testDatedRowsBecomeBests() {
        let bests = PersonalBestsView.bests(
            sleep: [night("2026-12-10", hours: 7), night("2026-12-11", hours: 8.5), night("2026-12-12", hours: 6)],
            workouts: [
                workout("2026-12-10", minutes: 30, volume: 3000),
                workout("2026-12-11T08:00:00Z", minutes: 55, volume: 4000),
                workout("2026-12-12", minutes: 40, volume: 5000),
            ],
            calendar: calendar
        )
        XCTAssertEqual(bests.bests.map(\.id), ["sleep", "longest", "volume"])
        XCTAssertEqual(bests.bests[0].value, "8.5 h")
        XCTAssertEqual(bests.bests[1].value, "55")
        XCTAssertEqual(bests.bests[2].unit, "")
    }

    func testRowsWithUnreadableDatesAreSkipped() {
        let bests = PersonalBestsView.bests(
            sleep: [night("not a date", hours: 9), night("also not", hours: 9), night("nope", hours: 9)],
            workouts: [],
            calendar: calendar
        )
        XCTAssertTrue(bests.isEmpty)
    }
}
