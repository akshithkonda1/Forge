import XCTest
@testable import ForgeSwift

/// Life → Optimize's breakdown: every area reads from real inputs, missing data
/// says so instead of guessing, and "Start here" is the area that needs it most.
final class LifeBreakdownTests: XCTestCase {

    private func input(
        hour: Int = 18,
        sleep: Double? = 7.9,
        sessions: Int = 4,
        planned: Int = 4,
        readiness: Int? = 75,
        steps: Int? = 9_000,
        protein: Double? = 120,
        water: Double? = 7,
        hrv: Double? = 62,
        habitsDone: Int = 3,
        habitsTotal: Int = 3,
        breaker: String? = nil,
        people: [String] = ["Sam"]
    ) -> LifeBreakdownInput {
        LifeBreakdownInput(
            hour: hour,
            sleepHoursLastNight: sleep,
            sleepTargetHours: 8,
            sessionsLast7Days: sessions,
            plannedSessionsPerWeek: planned,
            readiness: readiness,
            stepsToday: steps,
            proteinToday: protein,
            proteinTarget: 140,
            waterGlassesToday: water,
            waterTarget: 8,
            hrv: hrv,
            habitsDone: habitsDone,
            habitsTotal: habitsTotal,
            habitBreaker: breaker,
            people: people
        )
    }

    private func read(_ area: LifeArea, _ input: LifeBreakdownInput) -> LifeAreaRead {
        LifeBreakdown.read(input).first { $0.area == area }!
    }

    func testEveryAreaIsReadOnceInOrder() {
        XCTAssertEqual(LifeBreakdown.read(input()).map(\.area), LifeArea.allCases)
    }

    func testAGoodDayIsAllOnTrackWithNoStartHere() {
        let reads = LifeBreakdown.read(input())
        XCTAssertTrue(reads.allSatisfy { $0.level == .onTrack }, reads.map { "\($0.area): \($0.level)" }.joined(separator: ", "))
        XCTAssertNil(LifeBreakdown.startHere(reads))
        XCTAssertEqual(LifeBreakdown.summary(reads), "All 6 on track")
    }

    func testMissingDataSaysSoAndIsNeverAFocus() {
        let empty = input(sleep: nil, steps: nil, protein: nil, water: nil, hrv: nil, habitsTotal: 0, people: [])
        for area in [LifeArea.sleep, .food, .stress, .habits, .people] {
            XCTAssertEqual(read(area, empty).level, .noData, "\(area)")
        }
        // No HRV must not become a made-up "moderate" stress read.
        XCTAssertFalse(read(.stress, empty).now.contains("moderate"))
        XCTAssertFalse(LifeBreakdown.summary(LifeBreakdown.read(empty)).contains("6"))
    }

    func testSleepLevelsFollowTheGoal() {
        XCTAssertEqual(read(.sleep, input(sleep: 7.8)).level, .onTrack)
        XCTAssertEqual(read(.sleep, input(sleep: 7.2)).level, .close)
        XCTAssertEqual(read(.sleep, input(sleep: 5.9)).level, .focus)
        XCTAssertTrue(read(.sleep, input(sleep: 5.9)).now.contains("5.9 h"))
    }

    func testTrainingCountsAgainstThePlanAndRespectsReadiness() {
        XCTAssertEqual(read(.training, input(sessions: 3, planned: 4)).level, .close)
        XCTAssertEqual(read(.training, input(sessions: 1, planned: 4)).level, .focus)
        XCTAssertTrue(read(.training, input(sessions: 3, planned: 4, readiness: 40)).change.contains("easy"))
        XCTAssertTrue(read(.training, input(sessions: 3)).now.contains("of 4 sessions"))
    }

    func testFoodIsJudgedAgainstTheHour() {
        // 40 g by 9am is on pace; 40 g by 7pm is not.
        XCTAssertEqual(read(.food, input(hour: 9, protein: 40, water: 3)).level, .onTrack)
        XCTAssertEqual(read(.food, input(hour: 19, protein: 40, water: 7)).level, .focus)
        let behind = read(.food, input(hour: 19, protein: 40, water: 7))
        XCTAssertTrue(behind.change.contains("100 g"), behind.change)
        // Protein fine, water behind: a water change, not a protein one.
        XCTAssertTrue(read(.food, input(hour: 19, protein: 130, water: 2)).change.contains("water"))
    }

    func testStressFromHRV() {
        XCTAssertEqual(read(.stress, input(hrv: 25)).level, .focus)
        XCTAssertEqual(read(.stress, input(hrv: 40)).level, .close)
        XCTAssertEqual(read(.stress, input(hrv: 70)).level, .onTrack)
    }

    func testHabitsUseAriasBreakerAndGoEasyInTheMorning() {
        XCTAssertEqual(read(.habits, input(hour: 8, habitsDone: 0, habitsTotal: 4)).level, .close)
        XCTAssertEqual(read(.habits, input(hour: 20, habitsDone: 0, habitsTotal: 4)).level, .focus)
        let withBreaker = read(.habits, input(hour: 20, habitsDone: 1, habitsTotal: 4, breaker: "a 10-minute walk after lunch"))
        XCTAssertTrue(withBreaker.change.contains("a 10-minute walk after lunch"), withBreaker.change)
    }

    func testPeopleNamesTheFirstPerson() {
        let read = read(.people, input(people: ["Sam", "Alex", "Jo", "Kai"]))
        XCTAssertEqual(read.level, .onTrack)
        XCTAssertTrue(read.change.contains("Sam"))
        XCTAssertTrue(read.now.contains("+1"))
    }

    func testStartHereIsTheFirstFocusThenTheFirstClose() {
        let reads = LifeBreakdown.read(input(sleep: 7.2, sessions: 1, hrv: 40))
        XCTAssertEqual(LifeBreakdown.startHere(reads)?.area, .training)   // the only focus
        let onlyClose = LifeBreakdown.read(input(sleep: 7.2, hrv: 40))
        XCTAssertEqual(LifeBreakdown.startHere(onlyClose)?.area, .sleep)  // first close, in area order
    }

    func testSessionsCountDistinctDaysInTheWindow() {
        // `DateFormatter.cachedYMD` parses in the process time zone, as the app does.
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 12))!
        let iso = ISO8601DateFormatter()
        iso.timeZone = calendar.timeZone
        let morningOfTheTenth = iso.string(from: calendar.date(from: DateComponents(year: 2026, month: 12, day: 10, hour: 9))!)
        // Dec 10 twice (one day), Dec 8, Dec 4 (first day of the window); Dec 3 is outside.
        let dates = ["2026-12-10", morningOfTheTenth, "2026-12-08", "2026-12-04", "2026-12-03", "nope"]
        XCTAssertEqual(LifeBreakdownInput.sessions(in: dates, days: 7, now: now, calendar: calendar), 3)
    }
}
