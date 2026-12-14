import XCTest
@testable import ForgeCore

final class CycleZoneDeleteTests: XCTestCase {

    func testAbsentZoneCodesAreAlreadyGone() {
        for code in CycleZoneDelete.absentCodes {
            XCTAssertEqual(
                CycleZoneDelete.classify(domain: CycleZoneDelete.cloudKitErrorDomain, code: code, partialCodes: []),
                .alreadyAbsent,
                "code \(code) should mean the card is already gone"
            )
        }
    }

    func testPartialFailureOfOnlyAbsentCodesIsAlreadyGone() {
        XCTAssertEqual(
            CycleZoneDelete.classify(
                domain: CycleZoneDelete.cloudKitErrorDomain,
                code: 2,
                partialCodes: [26, 11]
            ),
            .alreadyAbsent
        )
    }

    func testNetworkAndUnreadablePartialFailuresStayFailures() {
        XCTAssertEqual(
            CycleZoneDelete.classify(domain: CycleZoneDelete.cloudKitErrorDomain, code: 3, partialCodes: []),
            .failed
        )
        XCTAssertEqual(
            CycleZoneDelete.classify(domain: CycleZoneDelete.cloudKitErrorDomain, code: 2, partialCodes: []),
            .failed
        )
        XCTAssertEqual(
            CycleZoneDelete.classify(
                domain: CycleZoneDelete.cloudKitErrorDomain,
                code: 2,
                partialCodes: [26, 3]
            ),
            .failed
        )
    }

    func testANonCloudKitErrorIsAFailure() {
        XCTAssertEqual(
            CycleZoneDelete.classify(domain: NSCocoaErrorDomain, code: 26, partialCodes: []),
            .failed
        )
    }
}
