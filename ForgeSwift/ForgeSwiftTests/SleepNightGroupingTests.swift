import XCTest
import HealthKit
import ForgeCore
@testable import ForgeSwift

/// `HealthKitManager.makeSleepNightSamples` used to bucket raw sleep-analysis
/// samples by `Calendar.current.startOfDay(for: sample.endDate)` with no
/// cross-midnight adjustment, so any night spanning midnight (nearly every
/// real night) fragmented into two partial `SleepNightSample`s. This locks
/// the bedtime + noon-cutoff key (`HomeTrendSeries.nightDate` / `nightCutoffHour`)
/// on HealthKit `startDate`, same night-of rule as `SleepNight.groupIntoNights`.
@MainActor
final class SleepNightGroupingTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    private func sample(_ value: HKCategoryValueSleepAnalysis, start: Date, end: Date) -> HKCategorySample {
        HKCategorySample(type: HKCategoryType(.sleepAnalysis), value: value.rawValue, start: start, end: end)
    }

    func testMidnightCrossingNightIsNotFragmented() {
        let start1 = calendar.date(from: DateComponents(year: 2026, month: 9, day: 10, hour: 23))!
        let end1 = calendar.date(byAdding: .hour, value: 1, to: start1)!   // 23:00–00:00
        let start2 = calendar.date(from: DateComponents(year: 2026, month: 9, day: 11, hour: 0))!
        let end2 = calendar.date(byAdding: .hour, value: 7, to: start2)!   // 00:00–07:00

        let samples = [
            sample(.asleepCore, start: start1, end: end1),
            sample(.asleepDeep, start: start2, end: end2),
        ]
        let nights = HealthKitManager.makeSleepNightSamples(from: samples, calendar: calendar)
        XCTAssertEqual(nights.count, 1, "one continuous night spanning midnight must not fragment")
        XCTAssertEqual(nights.first?.totalHours ?? 0, 8, accuracy: 0.01)
        XCTAssertEqual(nights.first?.date, "2026-09-10", "23:00 start is that calendar day's night")
    }

    func testTwoSeparateNightsStillProduceTwoEntries() {
        // Regression guard: the fix must not over-merge nights several days apart.
        let night1Start = calendar.date(from: DateComponents(year: 2026, month: 9, day: 5, hour: 23))!
        let night1End = calendar.date(byAdding: .hour, value: 7, to: night1Start)!
        let night2Start = calendar.date(from: DateComponents(year: 2026, month: 9, day: 10, hour: 23))!
        let night2End = calendar.date(byAdding: .hour, value: 7, to: night2Start)!

        let samples = [
            sample(.asleepCore, start: night1Start, end: night1End),
            sample(.asleepCore, start: night2Start, end: night2End),
        ]
        let nights = HealthKitManager.makeSleepNightSamples(from: samples, calendar: calendar)
        XCTAssertEqual(nights.count, 2, "nights several days apart must stay separate")
    }

    func testAwakeSegmentsCountTowardAwakeMinutesButNotOnsetOrWake() {
        let onset = calendar.date(from: DateComponents(year: 2026, month: 9, day: 10, hour: 23))!
        let wakeInterruption = calendar.date(byAdding: .hour, value: 3, to: onset)!
        let backToSleep = calendar.date(byAdding: .minute, value: 20, to: wakeInterruption)!
        let finalWake = calendar.date(byAdding: .hour, value: 4, to: backToSleep)!

        let samples = [
            sample(.asleepCore, start: onset, end: wakeInterruption),
            sample(.awake, start: wakeInterruption, end: backToSleep),
            sample(.asleepDeep, start: backToSleep, end: finalWake),
        ]
        let nights = HealthKitManager.makeSleepNightSamples(from: samples, calendar: calendar)
        XCTAssertEqual(nights.count, 1)
        XCTAssertEqual(nights.first?.awakeMinutes, 20)
        XCTAssertEqual(nights.first?.onset, onset, "onset must come from the first asleep sample, not the awake gap")
        XCTAssertEqual(nights.first?.wake, finalWake, "wake must come from the last asleep sample, not the awake gap")
        XCTAssertEqual(nights.first?.segments.map(\.stage), [.core, .awake, .deep])
    }

    func testDurationOnlyGroupingDoesNotInventSegments() {
        XCTAssertTrue(HealthKitManager.makeSleepNightSamples(from: [], calendar: calendar).isEmpty)
        let durationOnly = SleepNightSample(
            date: "2026-09-10",
            totalHours: 7.0,
            deepMinutes: 0,
            remMinutes: 0,
            lightMinutes: 0,
            awakeMinutes: 0
        )
        XCTAssertTrue(durationOnly.segments.isEmpty)
    }

    func testEmptySamplesProduceNoNights() {
        XCTAssertTrue(HealthKitManager.makeSleepNightSamples(from: []).isEmpty)
    }

    func testNightDateUsesStartDateWithNoonCutoffNotEndDate() {
        let thu2330 = calendar.date(from: DateComponents(year: 2026, month: 9, day: 24, hour: 23, minute: 30))!
        let fri0030 = calendar.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 0, minute: 30))!
        let fri1159 = calendar.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 11, minute: 59))!
        let fri1200 = calendar.date(from: DateComponents(year: 2026, month: 9, day: 25, hour: 12))!

        XCTAssertEqual(
            HealthKitManager.makeSleepNightSamples(
                from: [sample(.asleepCore, start: thu2330, end: calendar.date(byAdding: .hour, value: 7, to: thu2330)!)],
                calendar: calendar
            ).first?.date,
            "2026-09-24"
        )
        XCTAssertEqual(
            HealthKitManager.makeSleepNightSamples(
                from: [sample(.asleepCore, start: fri0030, end: calendar.date(byAdding: .hour, value: 7, to: fri0030)!)],
                calendar: calendar
            ).first?.date,
            "2026-09-24"
        )
        XCTAssertEqual(
            HealthKitManager.makeSleepNightSamples(
                from: [sample(.asleepCore, start: fri1159, end: calendar.date(byAdding: .hour, value: 2, to: fri1159)!)],
                calendar: calendar
            ).first?.date,
            "2026-09-24"
        )
        XCTAssertEqual(
            HealthKitManager.makeSleepNightSamples(
                from: [sample(.asleepCore, start: fri1200, end: calendar.date(byAdding: .hour, value: 1, to: fri1200)!)],
                calendar: calendar
            ).first?.date,
            "2026-09-25"
        )
    }

    func testSleepNightDateKeyMatchesGroupedNightDate() {
        let start = calendar.date(from: DateComponents(year: 2026, month: 9, day: 10, hour: 23))!
        let end = calendar.date(byAdding: .hour, value: 7, to: start)!
        let s = sample(.asleepCore, start: start, end: end)
        XCTAssertEqual(
            HealthKitManager.sleepNightDateKey(for: s, calendar: calendar),
            HealthKitManager.makeSleepNightSamples(from: [s], calendar: calendar).first?.date
        )
    }

    func testSharedAnchoredNightMapsOnsetWithoutAwake() {
        XCTAssertEqual(ForgeHealthQueries.sleepCacheLookbackDays, 16)
        let start = calendar.date(from: DateComponents(year: 2026, month: 9, day: 10, hour: 23))!
        let asleepStart = start.addingTimeInterval(1_800)
        let end = calendar.date(byAdding: .hour, value: 8, to: start)!
        let night = SleepNight(segments: [
            SleepStageSegment(start: start, end: asleepStart, stage: .awake),
            SleepStageSegment(start: asleepStart, end: end, stage: .deep),
        ])
        let mapped = HealthKitManager.sleepNightSample(from: night, calendar: calendar)
        XCTAssertEqual(mapped?.date, "2026-09-10")
        XCTAssertEqual(mapped?.onset, asleepStart)
        XCTAssertEqual(mapped?.wake, end)
        XCTAssertEqual(mapped?.deepMinutes, Int((7.5 * 60).rounded()))
        XCTAssertGreaterThan(mapped?.totalHours ?? 0, 7)
        XCTAssertEqual(mapped?.segments.map(\.stage), [.awake, .deep])
    }

    /// Night and stats day keys stay Gregorian on a phone set to another
    /// calendar. A Buddhist calendar wrote "2569-12-01" and read
    /// "2026-12-01" as the year 1483, so those nights went missing.
    func testDayKeysAreGregorianOnABuddhistCalendar() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = .current
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = .current
        let date = gregorian.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12))!

        XCTAssertEqual(HomeTrendSeries.isoDateString(date, calendar: buddhist), "2026-12-01")
        XCTAssertEqual(StatsManualLog.dayKey(now: date, calendar: buddhist), "2026-12-01")
        let parsed = HomeTrendSeries.parseNightDate("2026-12-01", calendar: buddhist)
        XCTAssertEqual(parsed.map { gregorian.component(.year, from: $0) }, 2026)
        XCTAssertEqual(parsed.map { gregorian.isDate($0, inSameDayAs: date) }, true)
    }
}
