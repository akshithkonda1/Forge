import XCTest
@testable import ForgeCore

final class WidgetSpokenSummaryTests: XCTestCase {
    func testReadinessSaysTheScoreAndBand() {
        var snap = HomeWidgetSnapshot()
        XCTAssertEqual(WidgetSpokenSummary.readiness(snap), "Readiness not measured yet")
        snap.readiness = 72
        let band = ReadinessBand(score: 72).label
        XCTAssertEqual(WidgetSpokenSummary.readiness(snap), "Readiness 72, \(band)")
    }

    func testHydrationSaysPercentOfGoal() {
        var snap = HomeWidgetSnapshot()
        snap.hydrationMl = 900
        snap.hydrationTargetMl = 2000
        XCTAssertEqual(WidgetSpokenSummary.hydration(snap), "Water, 45 percent of today's goal")
    }

    func testSleepNeverSaysZeroHours() {
        let empty = HomeWidgetSnapshot()
        XCTAssertEqual(WidgetSpokenSummary.sleep(empty), "Sleep, no night recorded yet")
        var snap = HomeWidgetSnapshot()
        snap.sleepHours = 7.24
        XCTAssertTrue(WidgetSpokenSummary.sleep(snap).hasPrefix("Sleep, 7.2 hours last night"))
    }

    func testNoSymbolNamesOrUnitsAbbreviations() {
        var snap = HomeWidgetSnapshot()
        snap.sleepHours = 6.5
        for line in [WidgetSpokenSummary.readiness(snap), WidgetSpokenSummary.hydration(snap), WidgetSpokenSummary.sleep(snap)] {
            XCTAssertFalse(line.contains("fill"), line)
            XCTAssertFalse(line.contains(" h "), line)
            XCTAssertFalse(line.hasSuffix("h"), line)
        }
    }
}
