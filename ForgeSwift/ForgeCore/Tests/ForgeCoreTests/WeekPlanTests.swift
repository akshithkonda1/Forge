import XCTest
@testable import ForgeCore

final class WeekPlanTests: XCTestCase {
    private func week(rest: Set<Int> = [0, 3]) -> [WeekPlan.Day] {
        (0..<7).map { WeekPlan.Day(weekday: $0, isRest: rest.contains($0)) }
    }

    func testEachDayGetsItsState() {
        let plan = WeekPlan.make(days: week(), doneWeekdays: [1], todayWeekday: 4)
        XCTAssertEqual(plan.rows.map(\.state), [.rest, .done, .passed, .rest, .today, .coming, .coming])
        XCTAssertEqual(plan.planned, 5)
        XCTAssertEqual(plan.done, 1)
    }

    func testADoneDayStaysDoneEvenIfItIsToday() {
        let plan = WeekPlan.make(days: week(), doneWeekdays: [4], todayWeekday: 4)
        XCTAssertEqual(plan.rows[4].state, .done)
    }

    func testRestDaysNeverCountEvenIfASessionHappened() {
        let plan = WeekPlan.make(days: week(), doneWeekdays: [0, 3], todayWeekday: 6)
        XCTAssertEqual(plan.done, 0)
        XCTAssertEqual(plan.rows[0].state, .rest)
    }

    func testTheSummaryCountsWhatWasDone() {
        XCTAssertEqual(WeekPlan.make(days: week(), doneWeekdays: [1, 2], todayWeekday: 4).summary, "2 of 5 sessions done")
        XCTAssertEqual(WeekPlan.make(days: week(), doneWeekdays: [], todayWeekday: 4).summary, "0 of 5 sessions done")
        XCTAssertEqual(WeekPlan.make(days: week(rest: Set(0..<6)), doneWeekdays: [], todayWeekday: 0).summary, "0 of 1 session done")
        XCTAssertEqual(WeekPlan.make(days: week(), doneWeekdays: [1, 2, 4, 5, 6], todayWeekday: 6).summary, "All 5 done. Nice week.")
        XCTAssertEqual(WeekPlan.make(days: week(rest: Set(0..<7)), doneWeekdays: [], todayWeekday: 2).summary, "")
    }

    func testNothingNamesAMiss() {
        let plan = WeekPlan.make(days: week(), doneWeekdays: [], todayWeekday: 6)
        for word in ["missed", "skipped", "behind", "failed", "recovery"] {
            XCTAssertFalse(plan.summary.lowercased().contains(word))
        }
        XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(plan.summary))
    }
}
