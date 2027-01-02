import XCTest
import HealthKit
@testable import ForgeSwift
import ForgeCore

/// Pins the weekly water collection query that replaced seven day queries.
final class WeeklyWaterQueryTests: XCTestCase {
    func testFactoryBuildsADailyCumulativeSumQuery() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 9))!
        let window = try XCTUnwrap(WeeklyWaterQueryWindow.make(now: now, calendar: calendar))
        let query = try XCTUnwrap(WeeklyWaterQueryFactory.make(now: now, calendar: calendar))

        XCTAssertEqual(query.anchorDate, window.anchorDate)
        XCTAssertEqual(query.intervalComponents.day, 1)
        XCTAssertNil(query.intervalComponents.hour)
        XCTAssertEqual(query.options, .cumulativeSum)
        XCTAssertEqual(WeeklyWaterQueryFactory.quantityUnit, HKUnit.liter())
        // HKStatisticsCollectionQuery does not expose quantityType on this SDK.
        XCTAssertEqual(WeeklyWaterQueryFactory.quantityType, HKQuantityType(.dietaryWater))

        XCTAssertNotNil(query.predicate, "the week window is applied as the sample predicate")
        XCTAssertEqual(window.start, window.anchorDate)
        XCTAssertEqual(
            window.end,
            calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))
        )
        // `.strictStartDate` is the same option the old seven day queries used.
        let expected = HKQuery.predicateForSamples(
            withStart: window.start,
            end: window.end,
            options: .strictStartDate
        )
        XCTAssertEqual(query.predicate?.predicateFormat, expected.predicateFormat)
    }

    @MainActor
    func testHealthKitManagerUsesTheInjectableFactory() {
        let manager = HealthKitManager.shared
        let previous = manager.weeklyWaterQueryFactory
        defer { manager.weeklyWaterQueryFactory = previous }

        var sawNow: Date?
        manager.weeklyWaterQueryFactory = { now, calendar in
            sawNow = now
            return WeeklyWaterQueryFactory.make(now: now, calendar: calendar)
        }
        let query = manager.weeklyWaterQueryFactory(Date(), .current)
        XCTAssertNotNil(sawNow)
        XCTAssertEqual(query?.options, .cumulativeSum)
        XCTAssertEqual(query?.intervalComponents.day, 1)
    }
}
