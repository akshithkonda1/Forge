import XCTest
@testable import ForgeCore

final class CycleHealthStreamTests: XCTestCase {
    func testAnyDeviceThatWroteHealthIsKept() {
        let morning = Date(timeIntervalSince1970: 1_767_225_600) // 2026-01-01 12:00 UTC-ish, local day depends on zone
        let ring = CyclePhysiologyReading(
            sourceName: "Oura",
            date: morning,
            bodyTemperatureC: 36.4,
            hrvMilliseconds: 42
        )
        let band = CyclePhysiologyReading(
            sourceName: "WHOOP",
            date: morning.addingTimeInterval(3600),
            restingHeartRate: 58
        )
        let watch = CyclePhysiologyReading(
            sourceName: "Apple Watch",
            date: morning.addingTimeInterval(7200),
            wristTemperatureDeltaC: 0.21
        )
        let day = CycleHealthStream.samples(from: [watch, ring, band])
        XCTAssertEqual(day.count, 1)
        XCTAssertEqual(day[0].bodyTemperatureC, 36.4)
        XCTAssertEqual(day[0].hrvMilliseconds, 42)
        XCTAssertEqual(day[0].restingHeartRate, 58)
        XCTAssertEqual(day[0].wristTemperatureDeltaC, 0.21)
        XCTAssertEqual(day[0].dayKey, CycleDayStamp.key(for: morning))
    }
}
