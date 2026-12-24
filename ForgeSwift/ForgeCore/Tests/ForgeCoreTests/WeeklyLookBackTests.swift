import XCTest
@testable import ForgeCore

final class WeeklyLookBackTests: XCTestCase {
    private func nights(_ hours: [Double], from start: Int = 0) -> [WeeklyLookBack.Night] {
        hours.enumerated().map { .init(daysAgo: start + $0.offset, hours: $0.element) }
    }

    private func sessions(_ days: [Int], minutes: Int = 40) -> [WeeklyLookBack.Session] {
        days.map { .init(daysAgo: $0, minutes: minutes) }
    }

    func testAnEmptyWeekHasNothingToSayAndNoGuilt() {
        let week = WeeklyLookBack.make(nights: [], sessions: [])
        XCTAssertFalse(week.hasAnything)
        XCTAssertNil(week.wentWell)
        XCTAssertEqual(week.headline, "Nothing to look back on yet")
    }

    func testOnlyTheLastSevenDaysCountAndTheWeekBeforeIsKeptForComparison() {
        let week = WeeklyLookBack.make(
            nights: nights([7, 7, 7, 7]) + nights([6, 6, 6], from: 8),
            sessions: sessions([0, 2]) + sessions([8, 9, 10])
        )
        XCTAssertEqual(week.nightsLogged, 4)
        XCTAssertEqual(week.sessions, 2)
        XCTAssertEqual(week.previousSessions, 3)
        XCTAssertEqual(week.activeMinutes, 80)
        XCTAssertEqual(week.previousAverageSleepHours ?? 0, 6, accuracy: 0.001)
    }

    func testSleepIsOnlyReadFromThreeOrMoreNights() {
        let thin = WeeklyLookBack.make(nights: nights([8, 8]), sessions: [])
        XCTAssertNil(thin.averageSleepHours)
        let enough = WeeklyLookBack.make(nights: nights([8, 7, 6]), sessions: [])
        XCTAssertEqual(enough.averageSleepHours ?? 0, 7, accuracy: 0.001)
    }

    func testZeroHourNightsAreNotNights() {
        let week = WeeklyLookBack.make(nights: nights([0, 0, 8]), sessions: [])
        XCTAssertEqual(week.nightsLogged, 1)
    }

    func testNapsAndFragmentsAreNotNights() {
        let week = WeeklyLookBack.make(nights: nights([7, 7, 7, 1.5, 2.9]), sessions: [])
        XCTAssertEqual(week.nightsLogged, 3)
        XCTAssertEqual(week.averageSleepHours ?? 0, 7, accuracy: 0.001)
    }

    func testANonFiniteNightNeverReachesTheScreenOrCrashes() {
        let week = WeeklyLookBack.make(
            nights: nights([.infinity, .nan, 7, 7, 7]),
            sessions: []
        )
        XCTAssertEqual(week.nightsLogged, 3)
        XCTAssertEqual(week.averageSleepHours ?? 0, 7, accuracy: 0.001)
        XCTAssertEqual(WeeklyLookBack.hoursText(.infinity), "–")
        XCTAssertEqual(WeeklyLookBack.hoursText(.nan), "–")
    }

    func testNightsKeyedByBedtimeStillCountAFullWeek() {
        // Last night sits one day back when it is keyed by bedtime: 1...7.
        let week = WeeklyLookBack.make(nights: nights([7, 7, 7, 7, 7, 7, 7], from: 1), sessions: [])
        XCTAssertEqual(week.nightsLogged, 7)
        // Keyed by wake day it sits at 0...6. Same week, same count.
        let byWake = WeeklyLookBack.make(nights: nights([7, 7, 7, 7, 7, 7, 7]), sessions: [])
        XCTAssertEqual(byWake.nightsLogged, 7)
    }

    func testTwoRowsForTheSameDayCountOnce() {
        let doubled = nights([6]) + nights([8]) + nights([7, 7])
        let week = WeeklyLookBack.make(nights: doubled, sessions: [])
        XCTAssertEqual(week.nightsLogged, 2)
    }

    func testAWeekIsNeverMoreThanSevenNights() {
        let week = WeeklyLookBack.make(nights: nights([7, 7, 7, 7, 7, 7, 7, 7]), sessions: [])
        XCTAssertEqual(week.nightsLogged, 7)
    }

    func testThreeSessionsIsCalledARhythm() {
        let week = WeeklyLookBack.make(nights: [], sessions: sessions([0, 2, 4]))
        XCTAssertEqual(week.wentWell, "You trained 3 times this week. That’s a real rhythm.")
    }

    func testOneSessionStillCounts() {
        let week = WeeklyLookBack.make(nights: [], sessions: sessions([1]))
        XCTAssertTrue(week.wentWell?.contains("1 time") == true)
        XCTAssertFalse(week.wentWell?.contains("1 times") == true)
    }

    func testWellRestedWeekGetsPraiseForSleep() {
        let week = WeeklyLookBack.make(nights: nights([7.5, 7.5, 7.5, 7.5]), sessions: [])
        XCTAssertEqual(week.wentWell, "Sleep averaged 7.5 h a night. Your body noticed.")
    }

    func testNextWeekAsksForTheWatchWhenNightsAreMissing() {
        let week = WeeklyLookBack.make(nights: nights([8]), sessions: sessions([0, 1, 2]))
        XCTAssertTrue(week.nextWeek.contains("watch"))
    }

    func testNextWeekSuggestsAnEasySessionWhenThereWereNone() {
        let week = WeeklyLookBack.make(nights: nights([8, 8, 8, 8]), sessions: [])
        XCTAssertTrue(week.nextWeek.contains("easy session"))
    }

    func testNextWeekNudgesSleepGently() {
        let week = WeeklyLookBack.make(nights: nights([6, 6, 6, 6]), sessions: sessions([0]))
        XCTAssertTrue(week.nextWeek.contains("earlier"))
    }

    func testEveryLineIsInTheFriendCoachVoice() {
        let weeks = [
            WeeklyLookBack.make(nights: [], sessions: []),
            WeeklyLookBack.make(nights: nights([8]), sessions: sessions([0, 1, 2])),
            WeeklyLookBack.make(nights: nights([6, 6, 6, 6]), sessions: sessions([0])),
            WeeklyLookBack.make(nights: nights([8, 8, 8, 8]), sessions: sessions([0, 2, 4, 5])),
        ]
        for week in weeks {
            for line in [week.headline, week.wentWell ?? "", week.nextWeek] {
                XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(line), line)
                XCTAssertFalse(line.lowercased().contains("recovery"), line)
                XCTAssertFalse(line.lowercased().contains("streak"), line)
                XCTAssertFalse(line.lowercased().contains("missed"), line)
            }
        }
    }

    func testHoursTextDropsATrailingZero() {
        XCTAssertEqual(WeeklyLookBack.hoursText(7), "7 h")
        XCTAssertEqual(WeeklyLookBack.hoursText(7.46), "7.5 h")
    }
}
