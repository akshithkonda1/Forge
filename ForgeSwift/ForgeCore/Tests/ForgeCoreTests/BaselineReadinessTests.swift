import XCTest
@testable import ForgeCore

/// Baseline-relative readiness: response vs the person's own 30-day
/// median/MAD, effort kept out, speech only on a threshold crossing.
final class BaselineReadinessTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    private var today: Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 8))!
    }

    private func day(_ daysAgo: Int, hour: Int = 12) -> Date {
        let base = calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: hour))!
        return calendar.date(byAdding: .day, value: -daysAgo, to: base)!
    }

    private func hrvHistory(value: Double, daysAgo: ClosedRange<Int>) -> [BaselineReadiness.Day] {
        daysAgo.map { offset in
            BaselineReadiness.Day(day: day(offset), hrvMs: value)
        }
    }

    private func banned(_ text: String) -> Bool {
        if AriaCoachSpeechGuard.containsBanned(text) { return true }
        let lower = text.lowercased()
        if lower.range(of: #"\bhrv\b"#, options: .regularExpression) != nil { return true }
        if lower.range(of: #"\bbpm\b"#, options: .regularExpression) != nil { return true }
        if lower.range(of: #"\bms\b"#, options: .regularExpression) != nil { return true }
        if lower.range(of: #"%\s*(?:below|above|under|over)\s+baseline"#, options: .regularExpression) != nil {
            return true
        }
        return false
    }

    func testMedianResistsAnOutlierThatWouldMoveTheMean() {
        // Seven resting-heart days. One 80 would pull a mean to ~58.
        // The median stays 55, so a day at 55 is in line and a day at 80
        // is about 25 beats higher — not ~22 above a pulled mean.
        let history: [BaselineReadiness.Day] = [54, 55, 56, 55, 55, 54, 80].enumerated().map { index, value in
            BaselineReadiness.Day(day: day(index + 1), restingHR: value)
        }
        let inLine = BaselineReadiness.evaluate(
            days: history + [BaselineReadiness.Day(day: today, restingHR: 55)],
            today: today,
            calendar: calendar
        )
        let spike = BaselineReadiness.evaluate(
            days: history + [BaselineReadiness.Day(day: today, restingHR: 80)],
            today: today,
            calendar: calendar
        )
        let quiet = try! XCTUnwrap(inLine.contributors.first { $0.signal == .restingHeartRate })
        let loud = try! XCTUnwrap(spike.contributors.first { $0.signal == .restingHeartRate })
        XCTAssertEqual(quiet.direction, .inLine)
        XCTAssertEqual(loud.sizeText, "25 beats higher")
        XCTAssertGreaterThan(loud.robustZ, 10)
        XCTAssertFalse(banned(loud.sentence))
    }

    func testShortHistorySaysTheBaselineIsStillForming() {
        let days = (1...6).map { BaselineReadiness.Day(day: day($0), hrvMs: 50) }
            + [BaselineReadiness.Day(day: today, hrvMs: 20)]
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        guard case .forming(let daysIn, let needed) = result.status else {
            return XCTFail("expected forming, got \(result.status)")
        }
        XCTAssertEqual(daysIn, 6)
        XCTAssertEqual(needed, BaselineReadiness.minimumHistoryDays)
        XCTAssertNil(result.score)
        XCTAssertNil(result.stance)
        XCTAssertTrue(result.contributors.isEmpty)
        XCTAssertNil(result.speechLine)
        XCTAssertTrue(result.headline.localizedCaseInsensitiveContains("still forming"))
        XCTAssertFalse(banned(result.headline))
    }

    func testMissingSignalIsLeftOutInsteadOfScoredAsZero() {
        var days = (1...10).map { offset -> BaselineReadiness.Day in
            BaselineReadiness.Day(day: day(offset), hrvMs: 50, sleepMinutes: 420)
        }
        days.append(BaselineReadiness.Day(day: today, hrvMs: nil, sleepMinutes: 420))
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        XCTAssertEqual(result.status, .ready)
        XCTAssertFalse(result.contributors.contains { $0.signal == .heartRateVariability })
        XCTAssertTrue(result.contributors.contains { $0.signal == .sleepDuration })
        XCTAssertEqual(result.score, 80)
    }

    func testNonPositiveAndNonFiniteReadingsAreMissing() {
        var days = (1...8).map { BaselineReadiness.Day(day: day($0), hrvMs: 50, sleepMinutes: 400) }
        days.append(BaselineReadiness.Day(
            day: day(3),
            hrvMs: .nan,
            restingHR: 0,
            sleepMinutes: -5
        ))
        days.append(BaselineReadiness.Day(day: today, hrvMs: 50, sleepMinutes: 400))
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        XCTAssertEqual(result.status, .ready)
        XCTAssertNotNil(result.score)
        XCTAssertFalse(result.contributors.contains { $0.signal == .restingHeartRate })
    }

    func testTodayIsNotPartOfItsOwnBaseline() {
        var days = (1...8).map { BaselineReadiness.Day(day: day($0), hrvMs: 50) }
        days.append(BaselineReadiness.Day(day: today, hrvMs: 10))
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        let hrv = try! XCTUnwrap(result.contributors.first { $0.signal == .heartRateVariability })
        XCTAssertEqual(hrv.historyDays, 8)
        XCTAssertEqual(hrv.direction, .lower)
        XCTAssertTrue(hrv.crossed)
        XCTAssertGreaterThan(hrv.robustZ.magnitude, 1)
    }

    func testEffortDoesNotChangeTheReadinessScore() {
        let response = (1...10).map { BaselineReadiness.Day(day: day($0), hrvMs: 48, sleepMinutes: 430) }
            + [BaselineReadiness.Day(day: today, hrvMs: 48, sleepMinutes: 430)]
        let rested = BaselineReadiness.evaluate(days: response, today: today, calendar: calendar)
        let loaded = response.map { day -> BaselineReadiness.Day in
            var copy = day
            copy.effortMinutes = calendar.isDate(day.day, inSameDayAs: today) ? 95 : 40
            return copy
        }
        let worked = BaselineReadiness.evaluate(days: loaded, today: today, calendar: calendar)
        XCTAssertEqual(rested.score, worked.score)
        XCTAssertEqual(rested.stance, worked.stance)
        XCTAssertEqual(rested.contributors.map(\.signal), worked.contributors.map(\.signal))
        XCTAssertEqual(rested.contributors.map(\.robustZ), worked.contributors.map(\.robustZ))
        XCTAssertNil(rested.effort.todayMinutes)
        XCTAssertEqual(rested.effort.historyDays, 0)
        XCTAssertEqual(worked.effort.todayMinutes, 95)
        XCTAssertEqual(worked.effort.historyDays, 10)
    }

    func testLongerSleepDoesNotRaiseTheScore() {
        let history = (1...10).map { BaselineReadiness.Day(day: day($0), sleepMinutes: 420) }
        let usual = BaselineReadiness.evaluate(
            days: history + [BaselineReadiness.Day(day: today, sleepMinutes: 420)],
            today: today,
            calendar: calendar
        )
        let long = BaselineReadiness.evaluate(
            days: history + [BaselineReadiness.Day(day: today, sleepMinutes: 600)],
            today: today,
            calendar: calendar
        )
        XCTAssertEqual(usual.score, long.score)
        XCTAssertEqual(long.score, 80)
        let sleep = try! XCTUnwrap(long.contributors.first { $0.signal == .sleepDuration })
        XCTAssertEqual(sleep.direction, .longer)
        XCTAssertTrue(sleep.crossed)
        XCTAssertTrue(long.speechLine?.localizedCaseInsensitiveContains("longer") == true)
        XCTAssertFalse(banned(long.speechLine ?? ""))
    }

    func testTopTwoContributorsAreRankedByHowFarTheyPullTheStance() {
        var days: [BaselineReadiness.Day] = (1...10).map { offset in
            BaselineReadiness.Day(day: day(offset), hrvMs: 50, restingHR: 55, sleepMinutes: 420)
        }
        days.append(BaselineReadiness.Day(day: today, hrvMs: 30, restingHR: 58, sleepMinutes: 300))
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        XCTAssertEqual(result.contributors.count, 2)
        XCTAssertEqual(result.contributors.map(\.signal), [.heartRateVariability, .sleepDuration])
        XCTAssertTrue(result.contributors.allSatisfy(\.crossed))
        XCTAssertFalse(result.contributors.contains { $0.signal == .restingHeartRate })
    }

    func testNothingMeasuredTodayDoesNotInventAScore() {
        let days = (1...10).map { BaselineReadiness.Day(day: day($0), hrvMs: 50, sleepMinutes: 420) }
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        XCTAssertEqual(result.status, .unmeasured)
        XCTAssertNil(result.score)
        XCTAssertTrue(result.headline.localizedCaseInsensitiveContains("nothing measured"))
        XCTAssertFalse(banned(result.headline))
    }

    func testSleepTimingUsesACircularMedian() {
        // Four nights at 23:00 and four at 01:00. A linear median lands at
        // noon. The circular median is midnight, so 23:30 is in line.
        var days: [BaselineReadiness.Day] = []
        for offset in 1...4 {
            days.append(BaselineReadiness.Day(day: day(offset), onsetMinute: 23 * 60))
        }
        for offset in 5...8 {
            days.append(BaselineReadiness.Day(day: day(offset), onsetMinute: 60))
        }
        days.append(BaselineReadiness.Day(day: today, onsetMinute: 23 * 60 + 30))
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        let timing = try! XCTUnwrap(result.contributors.first { $0.signal == .sleepTiming })
        XCTAssertEqual(timing.direction, .inLine)
        XCTAssertFalse(timing.crossed)
    }

    func testCrossingNamesAtMostTwoSignalsAndStaysInsideCoachSpeech() {
        var days: [BaselineReadiness.Day] = (1...10).map { offset in
            BaselineReadiness.Day(day: day(offset), hrvMs: 50, restingHR: 55, sleepMinutes: 420)
        }
        days.append(BaselineReadiness.Day(day: today, hrvMs: 30, restingHR: 70, sleepMinutes: 300))
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        let line = try! XCTUnwrap(result.speechLine)
        XCTAssertTrue(line.localizedCaseInsensitiveContains("heart rate variability"))
        XCTAssertTrue(line.localizedCaseInsensitiveContains("sleep"))
        XCTAssertFalse(line.localizedCaseInsensitiveContains("resting heart rate"))
        XCTAssertEqual(result.followUpLines.count, 2)
        XCTAssertFalse(banned(line))
        XCTAssertFalse(result.followUpLines.contains(where: banned))
        XCTAssertFalse(banned(result.headline))
    }

    func testInLineDayDoesNotTriggerSpeech() {
        let days = (1...10).map { BaselineReadiness.Day(day: day($0), hrvMs: 50, restingHR: 55) }
            + [BaselineReadiness.Day(day: today, hrvMs: 50, restingHR: 55)]
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        XCTAssertEqual(result.status, .ready)
        XCTAssertNil(result.speechLine)
        XCTAssertTrue(result.followUpLines.isEmpty)
        XCTAssertFalse(result.contributors.contains(where: \.crossed))
        var state = BaselineSpeakState()
        let (next, line) = state.next(result: result, solicited: false)
        XCTAssertNil(line)
        XCTAssertEqual(next, state)
        let asked = state.next(result: result, solicited: true)
        XCTAssertNil(asked.line)
    }

    func testSpeakStateAllowsOneTriggerAndTwoFollowUps() {
        var days: [BaselineReadiness.Day] = (1...9).map { BaselineReadiness.Day(day: day($0), hrvMs: 50) }
        days.append(BaselineReadiness.Day(day: today, hrvMs: 28))
        let result = BaselineReadiness.evaluate(days: days, today: today, calendar: calendar)
        XCTAssertNotNil(result.speechLine)
        var state = BaselineSpeakState()
        let opening = state.next(result: result, solicited: false)
        state = opening.state
        XCTAssertEqual(opening.line, result.speechLine)
        XCTAssertTrue(state.opened)
        XCTAssertEqual(state.followUpsUsed, 0)
        let first = state.next(result: result, solicited: true)
        state = first.state
        XCTAssertEqual(first.line, result.followUpLines[0])
        XCTAssertEqual(state.followUpsUsed, 1)
        let second = state.next(result: result, solicited: true)
        state = second.state
        XCTAssertEqual(second.line, result.followUpLines[1])
        XCTAssertTrue(state.closed)
        let third = state.next(result: result, solicited: true)
        XCTAssertNil(third.line)
        XCTAssertTrue(third.state.closed)
        XCTAssertFalse(banned(opening.line ?? ""))
        XCTAssertFalse(banned(first.line ?? ""))
        XCTAssertFalse(banned(second.line ?? ""))
    }

    func testThresholdIsOneRobustZ() {
        let history = (1...8).map { BaselineReadiness.Day(day: day($0), restingHR: 55) }
        let under = BaselineReadiness.evaluate(
            days: history + [BaselineReadiness.Day(day: today, restingHR: 56)],
            today: today,
            calendar: calendar
        )
        let over = BaselineReadiness.evaluate(
            days: history + [BaselineReadiness.Day(day: today, restingHR: 57)],
            today: today,
            calendar: calendar
        )
        let quiet = try! XCTUnwrap(under.contributors.first { $0.signal == .restingHeartRate })
        let loud = try! XCTUnwrap(over.contributors.first { $0.signal == .restingHeartRate })
        XCTAssertLessThan(quiet.robustZ.magnitude, BaselineReadiness.crossingZ)
        XCTAssertFalse(quiet.crossed)
        XCTAssertNil(under.speechLine)
        XCTAssertGreaterThanOrEqual(loud.robustZ.magnitude, BaselineReadiness.crossingZ)
        XCTAssertTrue(loud.crossed)
        XCTAssertNotNil(over.speechLine)
    }

    func testHabitGoalComesFromObservedDaysAndDoesNotInventAGenericTarget() {
        let earliest = day(9)
        var active = Set<Date>()
        for offset in [0, 2, 4, 8] {
            active.insert(calendar.startOfDay(for: day(offset)))
        }
        let goal = BaselineHabitGoal.suggest(
            activeDays: active,
            earliestRecord: earliest,
            today: today,
            calendar: calendar
        )
        XCTAssertFalse(goal.forming)
        XCTAssertEqual(goal.activeDays, 4)
        XCTAssertEqual(goal.observedDays, 10)
        XCTAssertTrue(goal.sentence.contains("4 active days"))
        XCTAssertTrue(goal.sentence.contains("10 days"))
        XCTAssertFalse(goal.sentence.contains("20"))
        XCTAssertFalse(goal.sentence.contains("30"))
        XCTAssertFalse(banned(goal.sentence))
    }

    func testHabitGoalWithAShortSpanIsStillForming() {
        let goal = BaselineHabitGoal.suggest(
            activeDays: [calendar.startOfDay(for: today)],
            earliestRecord: day(2),
            today: today,
            calendar: calendar
        )
        XCTAssertTrue(goal.forming)
        XCTAssertNil(goal.activeDays)
        XCTAssertTrue(goal.sentence.localizedCaseInsensitiveContains("still forming"))
        XCTAssertFalse(banned(goal.sentence))
        let empty = BaselineHabitGoal.suggest(activeDays: [], earliestRecord: nil, today: today, calendar: calendar)
        XCTAssertTrue(empty.forming)
        XCTAssertNil(empty.activeDays)
    }

    func testTimeSlotUsesTheCircularMedianOfActivityTimestamps() {
        // 23:50, 23:55, 00:00, 00:05, 00:10 must not average to noon.
        let stamps = [
            day(1, hour: 23).addingTimeInterval(50 * 60),
            day(2, hour: 23).addingTimeInterval(55 * 60),
            day(3, hour: 0),
            day(4, hour: 0).addingTimeInterval(5 * 60),
            day(5, hour: 0).addingTimeInterval(10 * 60),
        ]
        let slot = HabitTimeSlotter.suggest(timestamps: stamps, calendar: calendar)
        XCTAssertFalse(slot.forming)
        XCTAssertEqual(slot.hour, 0)
        XCTAssertEqual(slot.minute, 0)
        XCTAssertEqual(slot.sampleCount, 5)
        XCTAssertTrue(slot.sentence.contains("12:00 AM"))
        XCTAssertFalse(banned(slot.sentence))

        let afternoon = (1...6).map { day($0, hour: 7).addingTimeInterval(15 * 60) }
        let usual = HabitTimeSlotter.suggest(timestamps: afternoon, calendar: calendar)
        XCTAssertEqual(usual.hour, 7)
        XCTAssertEqual(usual.minute, 15)
        XCTAssertTrue(usual.sentence.contains("7:15 AM"))
    }

    func testTimeSlotWithTooFewStampsIsForming() {
        let slot = HabitTimeSlotter.suggest(timestamps: [day(1, hour: 18), day(2, hour: 18)], calendar: calendar)
        XCTAssertTrue(slot.forming)
        XCTAssertNil(slot.hour)
        XCTAssertTrue(slot.sentence.localizedCaseInsensitiveContains("not enough"))
        XCTAssertFalse(banned(slot.sentence))
    }

    func testLedgerKeepsThirtyDaysAndReplacesTheSameDay() {
        let older = BaselineReadiness.Day(day: day(40), hrvMs: 10)
        let first = BaselineReadiness.Day(day: day(1), hrvMs: 40, sleepMinutes: 400)
        let replacement = BaselineReadiness.Day(day: day(1), hrvMs: 55, effortMinutes: 30)
        let kept = BaselineSeriesLedger.merge(
            existing: [older, first],
            incoming: [replacement],
            now: today,
            calendar: calendar
        )
        XCTAssertFalse(kept.contains { calendar.isDate($0.day, inSameDayAs: older.day) })
        let merged = try! XCTUnwrap(kept.first { calendar.isDate($0.day, inSameDayAs: day(1)) })
        XCTAssertEqual(merged.hrvMs, 55)
        XCTAssertEqual(merged.sleepMinutes, 400)
        XCTAssertEqual(merged.effortMinutes, 30)
    }

    func testAssembleSumsEffortAndIgnoresDatelessClockTimes() {
        let night = BaselineReadiness.NightInput(day: day(1), sleepMinutes: 420, onset: day(1, hour: 23))
        let trend = BaselineReadiness.TrendInput(day: today, hrvMs: 52, restingHR: 0)
        let dated = BaselineReadiness.EffortInput(at: day(1, hour: 18), minutes: 20, hasClockTime: false)
        let timed = BaselineReadiness.EffortInput(at: day(2, hour: 7), minutes: 15, hasClockTime: true)
        let built = BaselineReadiness.assemble(
            nights: [night],
            trends: [trend],
            efforts: [dated, timed],
            calendar: calendar
        )
        let prior = try! XCTUnwrap(built.days.first { calendar.isDate($0.day, inSameDayAs: day(1)) })
        XCTAssertEqual(prior.sleepMinutes, 420)
        XCTAssertEqual(prior.onsetMinute, 23 * 60)
        XCTAssertEqual(prior.effortMinutes, 20)
        XCTAssertEqual(built.timestamps.count, 1)
        XCTAssertEqual(calendar.component(.hour, from: built.timestamps[0]), 7)
        let current = try! XCTUnwrap(built.days.first { calendar.isDate($0.day, inSameDayAs: today) })
        XCTAssertEqual(current.hrvMs, 52)
        XCTAssertNil(current.restingHR)
    }
}
