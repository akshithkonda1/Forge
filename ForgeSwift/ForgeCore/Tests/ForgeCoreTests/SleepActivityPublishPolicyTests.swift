import XCTest
@testable import ForgeCore

/// Lock Screen / Dynamic Island publish rules. Snapshot refresh must not
/// restart an activity whose content has not changed, and a glance with no
/// wind-down window must not appear overnight.
final class SleepActivityPublishPolicyTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    func testMatchingContentWithAnActivityUpSkipsTheUpdate() {
        XCTAssertTrue(
            SleepActivityPublishPolicy.shouldSkipUpdate(
                contentMatchesLastPublish: true,
                activityAlreadyUp: true
            )
        )
    }

    func testMatchingContentWithNoActivityDoesNotSkip() {
        XCTAssertFalse(
            SleepActivityPublishPolicy.shouldSkipUpdate(
                contentMatchesLastPublish: true,
                activityAlreadyUp: false
            )
        )
    }

    func testChangedContentDoesNotSkip() {
        XCTAssertFalse(
            SleepActivityPublishPolicy.shouldSkipUpdate(
                contentMatchesLastPublish: false,
                activityAlreadyUp: true
            )
        )
    }

    func testNoGlanceNeverPresents() {
        XCTAssertFalse(
            present(
                debtNeed: false,
                energy: false,
                windDown: date(2026, 9, 3, 22, 0),
                stretch: 2,
                at: date(2026, 9, 3, 21, 0)
            )
        )
    }

    func testWindDownWindowPresentsInsideTheLeadAndTrail() {
        let wind = date(2026, 9, 3, 22, 0)
        let start = wind.addingTimeInterval(-SleepActivityPublishPolicy.leadSeconds)
        let end = wind.addingTimeInterval(SleepActivityPublishPolicy.trailSeconds)
        // No short stretch, so the daytime rule cannot hide the window edge.
        XCTAssertTrue(present(debtNeed: false, energy: true, windDown: wind, stretch: nil, at: start))
        XCTAssertTrue(present(debtNeed: false, energy: true, windDown: wind, stretch: nil, at: wind))
        XCTAssertTrue(present(debtNeed: false, energy: true, windDown: wind, stretch: nil, at: end))
        XCTAssertFalse(
            present(
                debtNeed: false,
                energy: true,
                windDown: wind,
                stretch: nil,
                at: start.addingTimeInterval(-1)
            )
        )
        XCTAssertFalse(
            present(
                debtNeed: false,
                energy: true,
                windDown: wind,
                stretch: nil,
                at: end.addingTimeInterval(1)
            )
        )
    }

    func testDaytimeShortStretchPresentsWithoutWindDown() {
        XCTAssertTrue(present(debtNeed: true, energy: false, windDown: nil, stretch: 1.2, at: date(2026, 9, 3, 6, 0)))
        XCTAssertTrue(present(debtNeed: true, energy: false, windDown: nil, stretch: 1.2, at: date(2026, 9, 3, 21, 0)))
        XCTAssertFalse(present(debtNeed: true, energy: false, windDown: nil, stretch: 1.2, at: date(2026, 9, 3, 5, 0)))
        XCTAssertFalse(present(debtNeed: true, energy: false, windDown: nil, stretch: 1.2, at: date(2026, 9, 3, 22, 0)))
    }

    func testNeedAloneDoesNotPresentOutsideTheWindDownWindow() {
        XCTAssertFalse(
            present(
                debtNeed: true,
                energy: false,
                windDown: nil,
                stretch: nil,
                at: date(2026, 9, 3, 10, 0)
            )
        )
    }

    func testTinyStretchDoesNotCountAsDaytimeGlance() {
        XCTAssertFalse(
            present(
                debtNeed: true,
                energy: false,
                windDown: nil,
                stretch: 0.05,
                at: date(2026, 9, 3, 10, 0)
            )
        )
    }

    private func present(
        debtNeed: Bool,
        energy: Bool,
        windDown: Date?,
        stretch: Double?,
        at now: Date
    ) -> Bool {
        SleepActivityPublishPolicy.shouldPresent(
            hasDebtNeedGlance: debtNeed,
            hasEnergyGlance: energy,
            tonightWindDown: windDown,
            shortStretchHours: stretch,
            now: now,
            calendar: calendar
        )
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }
}
