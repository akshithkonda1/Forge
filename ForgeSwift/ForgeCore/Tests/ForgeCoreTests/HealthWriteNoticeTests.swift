import XCTest
@testable import ForgeCore

final class HealthWriteNoticeTests: XCTestCase {
    func testEachKindShowsOncePerLaunch() {
        var gate = HealthWriteFailureGate()
        XCTAssertNotNil(gate.notice(for: .workout, permissionDenied: false))
        XCTAssertNil(gate.notice(for: .workout, permissionDenied: false))
        XCTAssertNil(gate.notice(for: .workout, permissionDenied: true))
        // A different kind still gets its one notice.
        XCTAssertNotNil(gate.notice(for: .sleep, permissionDenied: false))
        XCTAssertNotNil(gate.notice(for: .cycleLog, permissionDenied: false))
    }

    func testCycleNoticeNeverNamesWhatWasLogged() {
        for denied in [false, true] {
            let notice = HealthWriteNotice.make(kind: .cycleLog, permissionDenied: denied)
            for word in ["cycle", "period", "flow", "menstrual", "ovulation", "mucus", "temperature"] {
                XCTAssertFalse(notice.announcement.localizedCaseInsensitiveContains(word), notice.announcement)
            }
        }
    }

    func testPermissionDeniedPointsToSettings() {
        let denied = HealthWriteNotice.make(kind: .workout, permissionDenied: true)
        XCTAssertTrue(denied.message.contains("Settings"), denied.message)
        let other = HealthWriteNotice.make(kind: .workout, permissionDenied: false)
        XCTAssertFalse(other.message.contains("Settings"), other.message)
        // Both reassure that Forge kept its own copy.
        XCTAssertTrue(denied.message.hasPrefix("It's saved in Forge"))
        XCTAssertTrue(other.message.hasPrefix("It's saved in Forge"))
    }

    func testAnnouncementJoinsTitleAndMessage() {
        let notice = HealthWriteNotice.make(kind: .sleep, permissionDenied: false)
        XCTAssertEqual(notice.announcement, "\(notice.title). \(notice.message)")
    }
}
