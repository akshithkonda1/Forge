import XCTest
@testable import ForgeSwift

/// `parseDate` now shares its parsers. These pin the behavior it must keep.
final class WorkoutHistoryParseDateTests: XCTestCase {
    private func calendar(_ zone: String) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    func testAnInstantParsesWithAndWithoutFractionalSeconds() {
        let plain = WorkoutHistoryWindow.parseDate("2026-12-15T08:00:00Z")
        let fractional = WorkoutHistoryWindow.parseDate("2026-12-15T08:00:00.500Z")
        XCTAssertNotNil(plain)
        XCTAssertNotNil(fractional)
        XCTAssertEqual(fractional!.timeIntervalSince(plain!), 0.5, accuracy: 0.001)
    }

    func testADayKeyIsTheStartOfThatDayInTheCalendarsZone() {
        let utc = WorkoutHistoryWindow.parseDate("2026-12-15", calendar: calendar("UTC"))
        let la = WorkoutHistoryWindow.parseDate("2026-12-15", calendar: calendar("America/Los_Angeles"))
        XCTAssertEqual(utc, Date(timeIntervalSince1970: 1_797_292_800))
        // Same key, a different zone, a different instant: the shared parser must
        // not hand one zone's answer to the other.
        XCTAssertEqual(la, Date(timeIntervalSince1970: 1_797_292_800 + 8 * 3600))
        XCTAssertEqual(WorkoutHistoryWindow.parseDate("2026-12-15", calendar: calendar("UTC")), utc)
    }

    func testAnInstantIgnoresTheCalendarsZone() {
        let a = WorkoutHistoryWindow.parseDate("2026-12-15T08:00:00Z", calendar: calendar("UTC"))
        let b = WorkoutHistoryWindow.parseDate("2026-12-15T08:00:00Z", calendar: calendar("Asia/Tokyo"))
        XCTAssertEqual(a, b)
    }

    func testBlankAndUnreadableValuesAreNil() {
        XCTAssertNil(WorkoutHistoryWindow.parseDate(""))
        XCTAssertNil(WorkoutHistoryWindow.parseDate("   "))
        XCTAssertNil(WorkoutHistoryWindow.parseDate("not a date"))
    }

    func testManyParsesAgreeWithTheFirst() {
        let first = WorkoutHistoryWindow.parseDate("2026-12-01T06:30:00Z")
        for _ in 0..<200 {
            XCTAssertEqual(WorkoutHistoryWindow.parseDate("2026-12-01T06:30:00Z"), first)
        }
    }
}
