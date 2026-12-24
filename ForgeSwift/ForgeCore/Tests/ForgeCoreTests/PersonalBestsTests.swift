import XCTest
@testable import ForgeCore

final class PersonalBestsTests: XCTestCase {
    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: TimeInterval(n) * 86_400) }

    func testNothingIsARecordFromAHandfulOfDataPoints() {
        let thin = PersonalBests.make(
            nights: [.init(date: day(1), hours: 9), .init(date: day(2), hours: 8)],
            sessions: [.init(date: day(1), minutes: 60, volume: 9000)]
        )
        XCTAssertTrue(thin.isEmpty)
    }

    func testTheLongestNightWins() {
        let nights = [7.0, 9.0, 6.5].enumerated().map { PersonalBests.Night(date: day($0.offset), hours: $0.element) }
        let bests = PersonalBests.make(nights: nights, sessions: [])
        XCTAssertEqual(bests.bests.map(\.id), ["sleep"])
        XCTAssertEqual(bests.bests[0].value, "9 h")
        XCTAssertEqual(bests.bests[0].date, day(1))
    }

    func testTiesGoToTheMostRecentDay() {
        let sessions = [(3, 50), (9, 50), (5, 40)].map { PersonalBests.Session(date: day($0.0), minutes: $0.1, volume: 0) }
        let bests = PersonalBests.make(nights: [], sessions: sessions)
        XCTAssertEqual(bests.bests.map(\.id), ["longest"])
        XCTAssertEqual(bests.bests[0].date, day(9))
        XCTAssertEqual(bests.bests[0].unit, "min")
    }

    func testVolumeNeedsEnoughLoadedSessions() {
        let sessions = [
            PersonalBests.Session(date: day(1), minutes: 30, volume: 4000),
            PersonalBests.Session(date: day(2), minutes: 40, volume: 0),
            PersonalBests.Session(date: day(3), minutes: 35, volume: 0),
        ]
        XCTAssertEqual(PersonalBests.make(nights: [], sessions: sessions).bests.map(\.id), ["longest"])
        let loaded = sessions.map { PersonalBests.Session(date: $0.date, minutes: $0.minutes, volume: 5000 + $0.minutes) }
        XCTAssertEqual(PersonalBests.make(nights: [], sessions: loaded).bests.map(\.id), ["longest", "volume"])
    }

    func testZeroAndMissingValuesNeverCount() {
        let nights = (0..<5).map { PersonalBests.Night(date: day($0), hours: 0) }
        XCTAssertTrue(PersonalBests.make(nights: nights, sessions: []).isEmpty)
    }

    func testTitlesAreFriendlyAndNeverCompare() {
        let nights = (0..<4).map { PersonalBests.Night(date: day($0), hours: 7 + Double($0)) }
        let sessions = (0..<4).map { PersonalBests.Session(date: day($0), minutes: 30 + $0, volume: 1000 * ($0 + 1)) }
        for best in PersonalBests.make(nights: nights, sessions: sessions).bests {
            XCTAssertNil(ForgeDesignTokens.containsBannedPhrase(best.title), best.title)
            XCTAssertFalse(best.title.lowercased().contains("recovery"))
            XCTAssertFalse(best.title.lowercased().contains("rank"))
        }
    }

    func testAnInfiniteNightNeverBecomesTheBest() {
        let nights = [Double.infinity, 7, 8, 6].enumerated().map {
            PersonalBests.Night(date: day($0.offset), hours: $0.element)
        }
        let bests = PersonalBests.make(nights: nights, sessions: [])
        XCTAssertEqual(bests.bests.first?.value, "8 h")
    }

    func testTwoRowsOnOneDayAreOneNight() {
        let nights = [(1, 7.0), (1, 7.2), (2, 8.0)].map { PersonalBests.Night(date: day($0.0), hours: $0.1) }
        XCTAssertTrue(PersonalBests.make(nights: nights, sessions: []).isEmpty)
    }

    func testVolumeStaysInPoundsForTheScreenToConvert() {
        let sessions = (0..<3).map { PersonalBests.Session(date: day($0), minutes: 30, volume: 4000 + $0) }
        let volume = PersonalBests.make(nights: [], sessions: sessions).bests.first { $0.id == "volume" }
        XCTAssertEqual(volume?.volumePounds, 4002)
        XCTAssertEqual(volume?.value, "")
    }
}
