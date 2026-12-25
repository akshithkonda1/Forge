import XCTest
@testable import ForgeCore

final class WarmUpPlanTests: XCTestCase {
    func testAlwaysStartsWithAnEasyPulseRaiser() {
        let moves = WarmUpPlan.make(areas: [.legs])
        XCTAssertEqual(moves.first, WarmUpPlan.pulseRaiser)
        XCTAssertEqual(moves.map(\.id), ["pulse", "legs"])
    }

    func testMostUsedAreasComeFirstAndAreCappedAtThree() {
        let areas: [WarmUpPlan.Area] = [.chest, .shoulders, .shoulders, .arms, .arms, .arms, .core]
        let moves = WarmUpPlan.make(areas: areas)
        XCTAssertEqual(moves.map(\.id), ["pulse", "arms", "shoulders", "chest"])
    }

    func testTiesKeepTheOrderTheyWereFirstSeen() {
        let moves = WarmUpPlan.make(areas: [.hips, .back, .core])
        XCTAssertEqual(moves.map(\.id), ["pulse", "hips", "back", "core"])
    }

    func testASessionThatNamesNothingStillGetsAWarmUp() {
        let moves = WarmUpPlan.make(areas: [])
        XCTAssertEqual(moves.map(\.id), ["pulse", "shoulders", "hips"])
    }

    func testItStaysAboutAMinuteAndAHalf() {
        for area in WarmUpPlan.Area.allCases {
            let moves = WarmUpPlan.make(areas: [area, .chest, .back, .legs])
            XCTAssertLessThanOrEqual(WarmUpPlan.totalSeconds(moves), 90)
            XCTAssertGreaterThanOrEqual(WarmUpPlan.totalSeconds(moves), 50)
        }
    }

    func testEveryAreaHasItsOwnMove() {
        let ids = WarmUpPlan.Area.allCases.map { WarmUpPlan.move(for: $0).id }
        XCTAssertEqual(Set(ids).count, WarmUpPlan.Area.allCases.count)
    }

    func testCopyIsAFriendNotAClinic() {
        let all = WarmUpPlan.Area.allCases.map(WarmUpPlan.move(for:)) + [WarmUpPlan.pulseRaiser]
        for move in all {
            for line in [move.title, move.detail] {
                XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(line), line)
                let lower = line.lowercased()
                XCTAssertFalse(lower.contains("injur"), line)
                XCTAssertFalse(lower.contains("recovery"), line)
                XCTAssertFalse(lower.contains("prevent"), line)
            }
            XCTAssertGreaterThan(move.seconds, 0)
        }
    }
}
