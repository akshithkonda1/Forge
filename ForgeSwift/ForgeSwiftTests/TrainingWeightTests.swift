import XCTest
@testable import ForgeSwift

/// Training weights follow the user's units; storage stays pounds.
final class TrainingWeightTests: XCTestCase {

    func testImperialIsUnchanged() {
        XCTAssertEqual(TrainingWeight.label(135, .imperial), "135 lb")
        XCTAssertEqual(TrainingWeight.stepped(135, up: true, .imperial), 140)
        XCTAssertEqual(TrainingWeight.stepped(3, up: false, .imperial), 0)
        XCTAssertEqual(TrainingWeight.delta(-5, .imperial), "-5 lb")
    }

    func testMetricShowsHalfKilos() {
        XCTAssertEqual(TrainingWeight.label(135, .metric), "61 kg")      // 61.23 → 61
        XCTAssertEqual(TrainingWeight.label(137, .metric), "62 kg")      // 62.14 → 62
        XCTAssertEqual(TrainingWeight.value(138, .metric), "62.5")       // 62.60 → 62.5
        XCTAssertEqual(TrainingWeight.spoken(220, .metric), "100 kilograms")
        XCTAssertEqual(TrainingWeight.delta(5, .metric), "+2.5 kg")
    }

    /// Stepping in kg never drifts, however many taps: each tap lands on the next 2.5 kg.
    func testMetricSteppingNeverDrifts() {
        var lb = TrainingWeight.pounds(fromKilograms: 20)
        for tap in 1...80 {
            lb = TrainingWeight.stepped(lb, up: true, .metric)
            XCTAssertEqual(TrainingWeight.kilograms(fromPounds: lb), 20 + 2.5 * Double(tap), "tap \(tap)")
        }
        for _ in 1...80 { lb = TrainingWeight.stepped(lb, up: false, .metric) }
        XCTAssertEqual(TrainingWeight.kilograms(fromPounds: lb), 20)
        // Fine steps too.
        for tap in 1...40 {
            lb = TrainingWeight.adjusted(lb, by: 0.5, .metric)
            XCTAssertEqual(TrainingWeight.kilograms(fromPounds: lb), 20 + 0.5 * Double(tap), "fine tap \(tap)")
        }
        XCTAssertEqual(TrainingWeight.adjusted(2, by: -5, .metric), 0)
    }

    func testVolume() {
        XCTAssertEqual(TrainingWeight.volume(12_345, .imperial), "12.3k")
        XCTAssertEqual(TrainingWeight.volume(12_345, .metric), "5.6k")
        XCTAssertEqual(TrainingWeight.volume(800, .metric), "363")
        XCTAssertEqual(TrainingWeight.unit(.metric), "kg")
    }
}
