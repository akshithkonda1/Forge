import XCTest
@testable import ForgeCore

final class WeeklyGoalsTests: XCTestCase {
    func testGoalsAreClampedAndZeroMeansNoGoal() {
        XCTAssertTrue(WeeklyGoals().isEmpty)
        XCTAssertEqual(WeeklyGoals(sessions: 12, minutes: 9_000), WeeklyGoals(sessions: 7, minutes: 600))
        XCTAssertEqual(WeeklyGoals(sessions: -3, minutes: -1), WeeklyGoals())
        XCTAssertFalse(WeeklyGoals(sessions: 1).isEmpty)
    }

    func testOnlyGoalsThatAreSetShowProgress() {
        XCTAssertTrue(WeeklyGoals().progress(sessions: 3, minutes: 90).isEmpty)
        let sessionsOnly = WeeklyGoals(sessions: 3).progress(sessions: 1, minutes: 90)
        XCTAssertEqual(sessionsOnly.map(\.kind), [.sessions])
        let both = WeeklyGoals(sessions: 3, minutes: 120).progress(sessions: 1, minutes: 90)
        XCTAssertEqual(both.map(\.kind), [.sessions, .minutes])
    }

    func testProgressLinesCountWhatWasDone() {
        let goals = WeeklyGoals(sessions: 3, minutes: 120)
        let lines = goals.progress(sessions: 1, minutes: 90).map(\.line)
        XCTAssertEqual(lines, ["1 of 3 sessions", "90 of 120 min"])
        XCTAssertEqual(WeeklyGoals(sessions: 1).progress(sessions: 0, minutes: 0).first?.line, "0 of 1 session")
    }

    func testReachingAGoalSaysSoAndOverTheLineStillReads() {
        let goals = WeeklyGoals(sessions: 3, minutes: 120)
        let progress = goals.progress(sessions: 4, minutes: 120)
        XCTAssertTrue(progress.allSatisfy(\.isReached))
        XCTAssertEqual(progress.map(\.line), ["4 sessions. Goal reached.", "120 min. Goal reached."])
        XCTAssertEqual(progress.map(\.fraction), [1, 1])
    }

    func testFractionIsClampedAndNegativeWorkIsIgnored() {
        let progress = WeeklyGoals(sessions: 4).progress(sessions: -2, minutes: 0)
        XCTAssertEqual(progress.first?.done, 0)
        XCTAssertEqual(progress.first?.fraction, 0)
        XCTAssertEqual(WeeklyGoals(sessions: 2).progress(sessions: 1, minutes: 0).first?.fraction ?? 0, 0.5, accuracy: 0.001)
    }

    func testGoalsSurviveTheirOwnJSON() throws {
        let goals = WeeklyGoals(sessions: 4, minutes: 180)
        let data = try JSONEncoder().encode(goals)
        XCTAssertEqual(try JSONDecoder().decode(WeeklyGoals.self, from: data), goals)
    }

    func testNothingNamesAMissOrABrokenStreak() {
        let goals = WeeklyGoals(sessions: 5, minutes: 300)
        for state in [(0, 0), (2, 100), (5, 300)] {
            for item in goals.progress(sessions: state.0, minutes: state.1) {
                XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(item.line))
                for word in ["missed", "failed", "behind", "streak", "broke", "recovery"] {
                    XCTAssertFalse(item.line.lowercased().contains(word))
                }
            }
        }
    }
}
