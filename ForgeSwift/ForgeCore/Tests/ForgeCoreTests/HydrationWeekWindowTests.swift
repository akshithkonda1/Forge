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
        // Give the joiners a turn to enter the coalescer while the first fetch is held.
        for _ in 0..<50 { await Task.yield() }
        release.continuation.yield(())
        release.continuation.finish()
        _ = await (first, second, third)
        let starts = await coalescer.startCount
        XCTAssertEqual(starts, 1)
    }

    func testWriteDuringRefreshRerunsAndPublishesTheNewValue() async {
        let coalescer = InFlightCoalescer()
        let store = HydrationTestStore()
        let started = expectation(description: "first fetch started")
        let release = AsyncStream<Void>.makeStream()

        async let first: Void = coalescer.run {
            let seen = await store.value
            if await store.markStarted() { started.fulfill() }
            for await _ in release.stream { break }
            await store.publish(seen)
        }
        await fulfillment(of: [started], timeout: 2)

        await store.setValue(1)
        await coalescer.noteWrite()
        async let afterWrite: Void = coalescer.run {
            XCTFail("a refresh after a write joins the dirty run; it does not start its own fetch")
        }
        // The joiner must reach the coalescer while the first fetch is still held.
        for _ in 0..<50 { await Task.yield() }
        release.continuation.yield(())
        release.continuation.finish()
        _ = await (first, afterWrite)

        let published = await store.published
        let starts = await coalescer.startCount
        XCTAssertEqual(published, 1, "the rerun must read the value written during the first fetch")
        XCTAssertEqual(starts, 2)
    }

    func testSeveralWritesDuringOneRefreshCauseOneExtraFetch() async {
        let coalescer = InFlightCoalescer()
        let store = HydrationTestStore()
        let started = expectation(description: "first fetch started")
        let release = AsyncStream<Void>.makeStream()

        async let first: Void = coalescer.run {
            let seen = await store.value
            if await store.markStarted() { started.fulfill() }
            for await _ in release.stream { break }
            await store.publish(seen)
        }
        await fulfillment(of: [started], timeout: 2)

        var joiners: [Task<Void, Never>] = []
        for next in 1...4 {
            await store.setValue(next)
            await coalescer.noteWrite()
            joiners.append(Task {
                await coalescer.run {
                    XCTFail("writes during one refresh must not each start a fetch")
                }
            })
        }
        for _ in 0..<50 { await Task.yield() }
        release.continuation.yield(())
        release.continuation.finish()
        _ = await first
        for joiner in joiners { await joiner.value }

        let published = await store.published
        let starts = await coalescer.startCount
        XCTAssertEqual(published, 4)
        XCTAssertEqual(starts, 2, "N writes mid-refresh collapse to one extra fetch")
    }

    func testPlainReadsDuringARefreshStillJoin() async {
        let coalescer = InFlightCoalescer()
        let started = expectation(description: "fetch started")
        started.expectedFulfillmentCount = 1
        started.assertForOverFulfill = true
        let release = AsyncStream<Void>.makeStream()

        async let first: Void = coalescer.run {
            started.fulfill()
            for await _ in release.stream { break }
        }
        await fulfillment(of: [started], timeout: 2)
        async let second: Void = coalescer.run {
            XCTFail("a read that does not follow a write must join")
        }
        release.continuation.yield(())
        release.continuation.finish()
        _ = await (first, second)
        let starts = await coalescer.startCount
        XCTAssertEqual(starts, 1)
    }

    func testWeeklyWaterQueryWindowIsSevenLocalDays() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 15))!
        let window = WeeklyWaterQueryWindow.make(now: now, calendar: calendar)
        let starts = HydrationWeekWindow.dayStarts(now: now, calendar: calendar)
        XCTAssertEqual(window?.start, starts.first)
        XCTAssertEqual(window?.anchorDate, starts.first)
        XCTAssertEqual(window?.intervalDays, 1)
        XCTAssertEqual(window?.end, HydrationWeekWindow.dayEnd(start: starts.last!, calendar: calendar))
    }
}

/// Shared hydration total for coalescer tests. The in-flight fetch reads
/// `value` at the start; a write updates it before the refresh is asked again.
private actor HydrationTestStore {
    var value = 0
    var published = -1
    private var started = false

    func setValue(_ next: Int) { value = next }
    func publish(_ seen: Int) { published = seen }
    func markStarted() -> Bool {
        if started { return false }
        started = true
        return true
    }
}
