import XCTest
@testable import ForgeCore

final class CooldownPlanTests: XCTestCase {
    func testAlwaysEndsWithSlowBreathing() {
        let moves = CooldownPlan.make(areas: [.legs])
        XCTAssertEqual(moves.map(\.id), ["legs", "breathe"])
        XCTAssertEqual(moves.last, CooldownPlan.breathing)
    }

    func testMostWorkedAreasComeFirstAndAreCappedAtThree() {
        let areas: [WarmUpPlan.Area] = [.chest, .shoulders, .shoulders, .arms, .arms, .arms, .core]
        XCTAssertEqual(CooldownPlan.make(areas: areas).map(\.id), ["arms", "shoulders", "chest", "breathe"])
    }

    func testASessionThatNamesNothingStillGetsACooldown() {
        XCTAssertEqual(CooldownPlan.make(areas: []).map(\.id), ["shoulders", "hips", "breathe"])
    }

    func testItStaysAboutTwoMinutes() {
        for area in WarmUpPlan.Area.allCases {
            let total = CooldownPlan.totalSeconds(CooldownPlan.make(areas: [area, .chest, .back, .legs]))
            XCTAssertLessThanOrEqual(total, 120)
            XCTAssertGreaterThanOrEqual(total, 60)
        }
    }

    func testEveryAreaHasItsOwnHold() {
        let ids = WarmUpPlan.Area.allCases.map { CooldownPlan.hold(for: $0).id }
        XCTAssertEqual(Set(ids).count, WarmUpPlan.Area.allCases.count)
    }

    func testCopyIsAFriendNotAClinic() {
        let all = WarmUpPlan.Area.allCases.map(CooldownPlan.hold(for:)) + [CooldownPlan.breathing]
        for move in all {
            for line in [move.title, move.detail] {
                XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(line), line)
                let lower = line.lowercased()
                for word in ["injur", "recovery", "prevent", "soreness", "sore "] {
                    XCTAssertFalse(lower.contains(word), line)
                }
            }
        }
    }

    func testWarmUpStillRanksTheSameWay() {
        XCTAssertEqual(WarmUpPlan.make(areas: [.hips, .back, .core]).map(\.id), ["pulse", "hips", "back", "core"])
    }

    func testTheHeaviestAreaComesFirstNoMatterHowManyMusclesMapToIt() {
        // One chest muscle with a big load, three small arm muscles.
        let loads: [(area: WarmUpPlan.Area, load: Double)] = [
            (.arms, 1), (.arms, 1), (.arms, 1), (.chest, 9),
        ]
        XCTAssertEqual(CooldownPlan.make(loads: loads).map(\.id), ["chest", "arms", "breathe"])
    }

    func testLoadsForOneAreaAddUpAndTheListIsCappedAtThree() {
        let loads: [(area: WarmUpPlan.Area, load: Double)] = [
            (.legs, 2), (.core, 3), (.back, 4), (.arms, 5), (.legs, 4),
        ]
        XCTAssertEqual(CooldownPlan.make(loads: loads).map(\.id), ["legs", "arms", "back", "breathe"])
    }

    func testBadLoadsAreIgnoredAndNothingLeftFallsBack() {
        let bad: [(area: WarmUpPlan.Area, load: Double)] = [(.chest, .nan), (.back, -2), (.legs, 0), (.core, .infinity)]
        XCTAssertEqual(CooldownPlan.make(loads: bad).map(\.id), ["shoulders", "hips", "breathe"])
        XCTAssertEqual(CooldownPlan.make(loads: []).map(\.id), ["shoulders", "hips", "breathe"])
    }
}
