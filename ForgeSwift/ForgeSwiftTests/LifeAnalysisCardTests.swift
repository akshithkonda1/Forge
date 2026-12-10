import XCTest
@testable import ForgeSwift

/// Life Analysis rows use the user's own targets and never invent a reading.
final class LifeAnalysisCardTests: XCTestCase {

    private func metrics(steps: Int = 8_400, nutrition: Double = 0.78, sleep: Double = 7.2) -> LifestyleMetrics {
        LifestyleMetrics(
            sleepAverage: sleep, sleepTarget: 8, nutritionQuality: nutrition,
            dailySteps: steps, stressLevel: .medium, qualityOfLifeScore: 80,
            physicalHealth: 80, mentalWellbeing: 80, energyLevels: 80,
            sleepQuality: 80, nutritionScore: 78
        )
    }

    private func row(_ label: String, _ rows: [AILifeAnalysisCard.Row]) -> AILifeAnalysisCard.Row {
        rows.first { $0.label == label }!
    }

    func testMovementUsesTheUsersStepTarget() {
        let rows = AILifeAnalysisCard.rows(metrics: metrics(steps: 7_000), stepTarget: 7_000, hrv: 60)
        XCTAssertEqual(row("Movement", rows).status, .excellent)
        XCTAssertTrue(row("Movement", rows).optimal.contains("7"))
        XCTAssertFalse(row("Movement", rows).optimal.contains("10"))
    }

    func testNutritionIsAScoreNotWholeFoods() {
        let rows = AILifeAnalysisCard.rows(metrics: metrics(), stepTarget: 8_000, hrv: 60)
        XCTAssertEqual(row("Nutrition", rows).current, "Score 78")
        XCTAssertFalse(rows.contains { $0.current.contains("whole foods") })
        XCTAssertEqual(row("Nutrition", AILifeAnalysisCard.rows(metrics: metrics(nutrition: 0), stepTarget: 8_000, hrv: 60)).current, "No meals logged")
    }

    func testStressComesFromHRVNotTheDefault() {
        let none = row("Stress", AILifeAnalysisCard.rows(metrics: metrics(), stepTarget: 8_000, hrv: 0))
        XCTAssertEqual(none.current, "No HRV yet")
        XCTAssertNotEqual(none.status, .warning)
        XCTAssertEqual(row("Stress", AILifeAnalysisCard.rows(metrics: metrics(), stepTarget: 8_000, hrv: 62)).status, .excellent)
        XCTAssertEqual(row("Stress", AILifeAnalysisCard.rows(metrics: metrics(), stepTarget: 8_000, hrv: 25)).status, .poor)
    }

    func testNoSleepSaysSo() {
        XCTAssertEqual(row("Sleep", AILifeAnalysisCard.rows(metrics: metrics(sleep: 0), stepTarget: 8_000, hrv: 60)).current, "No sleep yet")
    }
}
