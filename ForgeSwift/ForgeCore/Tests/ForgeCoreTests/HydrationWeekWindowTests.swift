import XCTest
@testable import ForgeCore

final class HydrationWeekWindowTests: XCTestCase {
    func testFixedSamplesMatchTheOldDayBucketsExactly() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 15, minute: 4))!
        let starts = HydrationWeekWindow.dayStarts(now: now, calendar: calendar)
        XCTAssertEqual(starts.count, 7)

        // 2026-03-08 is the US spring-forward day. Boundaries must still be
        // local start-of-day, the same as the old Calendar.current loop.
        let samples: [(date: Date, milliliters: Double)] = [
            (starts[0], 100),
            (starts[1].addingTimeInterval(3_600), 250),
            (HydrationWeekWindow.dayEnd(start: starts[1], calendar: calendar)!.addingTimeInterval(-1), 50),
            (starts[6].addingTimeInterval(8 * 3_600), 237),
            (starts[6].addingTimeInterval(-1), 999), // previous day, already counted on starts[5] end
        ]
        let totals = HydrationWeekWindow.totals(samples: samples, now: now, calendar: calendar)
        XCTAssertEqual(totals.map(\.date), starts)
        XCTAssertEqual(totals.map(\.milliliters), [100, 300, 0, 0, 0, 999, 237])

        // Old loop, written out so a drift in day math fails this test.
        let today = calendar.startOfDay(for: now)
        var old: [Double] = []
        for offset in stride(from: 6, through: 0, by: -1) {
            let start = calendar.date(byAdding: .day, value: -offset, to: today)!
            let end = calendar.date(byAdding: .day, value: 1, to: start)!
            let ml = samples.reduce(0.0) { sum, sample in
                (sample.date >= start && sample.date < end) ? sum + sample.milliliters : sum
            }
            old.append(ml)
        }
        XCTAssertEqual(totals.map(\.milliliters), old)
    }

    func testThreeTriggersInARowProduceOneFetch() async {
        let coalescer = InFlightCoalescer()
        let started = expectation(description: "fetch started")
        started.expectedFulfillmentCount = 1
        started.assertForOverFulfill = true
        let release = AsyncStream<Void>.makeStream()

        async let first: Void = coalescer.run {
            started.fulfill()
            for await _ in release.stream { break }
        }
        // Let the first run become the in-flight one before the others arrive.
        await fulfillment(of: [started], timeout: 2)
        async let second: Void = coalescer.run {
            XCTFail("a joined refresh must not start its own fetch")
        }
        async let third: Void = coalescer.run {
            XCTFail("a joined refresh must not start its own fetch")
        }
        release.continuation.yield(())
        release.continuation.finish()
        _ = await (first, second, third)
        let starts = await coalescer.startCount
        XCTAssertEqual(starts, 1)
    }
}
