import XCTest
@testable import ForgeSwift

@MainActor
final class SleepIngestStartTests: XCTestCase {
    func testDayOnlyStampFallsBackToNowAndFullTimestampMatchesOldParser() throws {
        let old = ISO8601DateFormatter()
        XCTAssertNil(old.date(from: "2026-12-15"))

        let before = Date()
        let dayOnly = BiometricsObserveService.sleepIngestStart(from: "2026-12-15")
        let after = Date()
        XCTAssertGreaterThanOrEqual(dayOnly.timeIntervalSince1970, before.timeIntervalSince1970 - 0.001)
        XCTAssertLessThanOrEqual(dayOnly.timeIntervalSince1970, after.timeIntervalSince1970 + 0.001)

        let stamp = "2026-12-15T08:00:00Z"
        let expected = try XCTUnwrap(old.date(from: stamp))
        XCTAssertEqual(
            BiometricsObserveService.sleepIngestStart(from: stamp).timeIntervalSince1970,
            expected.timeIntervalSince1970,
            accuracy: 0.001
        )
    }
}
