import XCTest
import ForgeCore
@testable import ForgeSwift

final class WarmUpViewTests: XCTestCase {
    func testEveryCatalogMuscleHasAWarmUpArea() {
        for muscle in TargetMuscle.allCases {
            _ = WarmUpPreference.area(for: muscle)
        }
    }

    func testAPlanWarmsUpTheMusclesItTrains() {
        let plan = WorkoutPlan(
            id: "p", name: "Push", type: .strength, duration: 40, intensity: .moderate,
            exercises: [
                Exercise(id: "1", name: "Barbell Bench Press", sets: 3, reps: "8", weight: nil, restSeconds: 90),
                Exercise(id: "2", name: "Overhead Press", sets: 3, reps: "8", weight: nil, restSeconds: 90),
            ]
        )
        let areas = WarmUpPreference.areas(for: plan)
        XCTAssertTrue(areas.contains(.chest))
        XCTAssertTrue(areas.contains(.shoulders))
        let moves = WarmUpPlan.make(areas: areas)
        XCTAssertEqual(moves.first?.id, "pulse")
        XCTAssertLessThanOrEqual(WarmUpPlan.totalSeconds(moves), 90)
    }

    func testTheCooldownLooksLikeAFinishNotAStart() {
        let style = WarmUpView.Style.cooldown
        XCTAssertFalse(style.offersToTurnOff)
        XCTAssertTrue(WarmUpView.Style.warmUp.offersToTurnOff)
        for line in [style.heading, style.skipTitle, style.doneTitle, style.doneBody, style.finishTitle] {
            XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(line), line)
            XCTAssertFalse(line.lowercased().contains("recovery"), line)
        }
    }
}
