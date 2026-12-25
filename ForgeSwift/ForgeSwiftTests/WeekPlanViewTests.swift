import XCTest
import ForgeCore
@testable import ForgeSwift

final class WeekPlanViewTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(secondsFromGMT: 0)!
        return c
    }

    /// Thursday 2026-12-17 12:00 UTC. The week runs Sunday Dec 13 to Saturday Dec 19.
    private let now = Date(timeIntervalSince1970: 1_797_336_000 + 2 * 86_400)

    private func workout(_ date: String) -> WorkoutHistory {
        WorkoutHistory(id: date, date: date, name: "Session", type: .strength, duration: 40, volume: 0, intensity: .moderate)
    }

    func testOnlyThisWeeksSessionsMarkDays() {
        let done = WeekSessionPicker.doneWeekdays(
            [
                workout("2026-12-14T08:00:00Z"),   // Monday this week
                workout("2026-12-16"),             // Wednesday this week, day key
                workout("2026-12-12T08:00:00Z"),   // Saturday last week
                workout("2026-12-18T08:00:00Z"),   // tomorrow
            ],
            now: now,
            calendar: calendar
        )
        XCTAssertEqual(done, [1, 3])
    }

    func testTheSummaryFollowsTheSavedWeek() {
        let slots = WeeklySplitSlot.defaultWeek
        let plan = WeekSessionPicker.plan(slots: slots, workouts: [workout("2026-12-14T08:00:00Z")], now: now, calendar: calendar)
        XCTAssertEqual(plan.rows.count, 7)
        XCTAssertTrue(plan.summary.contains("done"))
    }
}
