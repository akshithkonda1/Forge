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

    private func today(
        hour: Int = 18, sessions: Int = 3, planned: Int = 4, readiness: Int? = 80,
        protein: Double? = 150, water: Double? = 8
    ) -> LifeBreakdownInput {
        LifeBreakdownInput(
            hour: hour, sleepHoursLastNight: 7.2, sleepTargetHours: 8,
            sessionsLast7Days: sessions, plannedSessionsPerWeek: planned,
            readiness: readiness, stepsToday: 8_400,
            proteinToday: protein, proteinTarget: 140,
            waterGlassesToday: water, waterTarget: 8,
            hrv: 60, habitsDone: 0, habitsTotal: 0, habitBreaker: nil, people: []
        )
    }

    private func analysis(metrics: LifestyleMetrics, stepTarget: Int, hrv: Int, today: LifeBreakdownInput? = nil) -> [AILifeAnalysisCard.Row] {
        AILifeAnalysisCard.rows(metrics: metrics, stepTarget: stepTarget, hrv: hrv, today: today ?? self.today())
    }

    private func row(_ label: String, _ rows: [AILifeAnalysisCard.Row]) -> AILifeAnalysisCard.Row {
        rows.first { $0.label == label }!
    }

    func testMovementUsesTheUsersStepTarget() {
        let rows = analysis(metrics: metrics(steps: 7_000), stepTarget: 7_000, hrv: 60)
        XCTAssertEqual(row("Movement", rows).status, .excellent)
        XCTAssertTrue(row("Movement", rows).optimal.contains("7"))
        XCTAssertFalse(row("Movement", rows).optimal.contains("10"))
    }

    func testNutritionIsAScoreNotWholeFoods() {
        let rows = analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60)
        XCTAssertEqual(row("Nutrition", rows).current, "Score 78")
        XCTAssertFalse(rows.contains { $0.current.contains("whole foods") })
        XCTAssertEqual(row("Nutrition", analysis(metrics: metrics(nutrition: 0), stepTarget: 8_000, hrv: 60)).current, "No meals logged")
    }

    func testStressComesFromHRVNotTheDefault() {
        let none = row("Stress", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 0))
        XCTAssertEqual(none.current, "No HRV yet")
        XCTAssertNotEqual(none.status, .warning)
        XCTAssertEqual(row("Stress", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 62)).status, .excellent)
        XCTAssertEqual(row("Stress", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 25)).status, .poor)
    }

    func testNoSleepSaysSo() {
        XCTAssertEqual(row("Sleep", analysis(metrics: metrics(sleep: 0), stepTarget: 8_000, hrv: 60)).current, "No sleep yet")
    }

    func testEveryPillarIsShownOnceInOrder() {
        XCTAssertEqual(analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60).map(\.label),
                       ["Sleep", "Nutrition", "Protein", "Hydration", "Movement", "Training", "Readiness", "Stress"])
    }

    func testProteinAndHydrationUseTheUsersTargetsAndThePaceOfTheDay() {
        let done = analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(protein: 150, water: 8))
        XCTAssertEqual(row("Protein", done).current, "150g today")
        XCTAssertEqual(row("Protein", done).optimal, "140g target")
        XCTAssertEqual(row("Protein", done).status, .excellent)
        XCTAssertEqual(row("Hydration", done).current, "8 glasses")
        XCTAssertEqual(row("Hydration", done).status, .excellent)

        // 40 g at 10 AM is on pace (a quarter of 140); the same at 7 PM is behind.
        XCTAssertEqual(row("Protein", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(hour: 10, protein: 40))).status, .good)
        XCTAssertEqual(row("Protein", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(hour: 19, protein: 40))).status, .warning)
        XCTAssertEqual(row("Hydration", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(water: 1))).current, "1 glass")
    }

    func testNothingLoggedSaysSoWithoutAWarning() {
        let empty = analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(readiness: 0, protein: nil, water: 0))
        XCTAssertEqual(row("Protein", empty).current, "No protein logged")
        XCTAssertEqual(row("Hydration", empty).current, "No water logged")
        XCTAssertEqual(row("Readiness", empty).current, "No readiness yet")
        for label in ["Protein", "Hydration", "Readiness"] {
            XCTAssertNotEqual(row(label, empty).status, .warning, label)
        }
    }

    func testTrainingIsJudgedAgainstTheWeeklyPlan() {
        XCTAssertEqual(row("Training", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(sessions: 4, planned: 4))).status, .excellent)
        let close = row("Training", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(sessions: 3, planned: 4)))
        XCTAssertEqual(close.current, "3 of 4 in 7 days")
        XCTAssertEqual(close.status, .good)
        XCTAssertEqual(row("Training", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(sessions: 1, planned: 4))).status, .warning)
    }

    func testRecoveryReadsTodaysReadiness() {
        XCTAssertEqual(row("Readiness", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(readiness: 82))).status, .excellent)
        XCTAssertEqual(row("Readiness", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(readiness: 60))).current, "Readiness 60")
        XCTAssertEqual(row("Readiness", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(readiness: 40))).status, .warning)
        XCTAssertFalse(row("Readiness", analysis(metrics: metrics(), stepTarget: 8_000, hrv: 60, today: today(readiness: 60))).label.localizedCaseInsensitiveContains("recovery"))
    }
}
