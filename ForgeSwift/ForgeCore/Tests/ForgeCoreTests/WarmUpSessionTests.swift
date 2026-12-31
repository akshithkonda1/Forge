import XCTest
@testable import ForgeCore

final class WarmUpSessionTests: XCTestCase {
    private func moves(_ seconds: [Int]) -> [WarmUpPlan.Move] {
        seconds.enumerated().map {
            WarmUpPlan.Move(id: "m\($0.offset)", title: "Move \($0.offset)", detail: "", seconds: $0.element, systemImage: "figure.walk")
        }
    }

    func testItStartsOnTheFirstMoveWithItsFullTime() {
        let session = WarmUpSession(moves: moves([3, 5]))
        XCTAssertEqual(session.current?.id, "m0")
        XCTAssertEqual(session.remaining, 3)
        XCTAssertEqual(session.position, 1)
        XCTAssertFalse(session.isFinished)
    }

    func testTicksCountDownThenMoveOn() {
        var session = WarmUpSession(moves: moves([3, 5]))
        XCTAssertEqual(session.tick(), .counting)
        XCTAssertEqual(session.tick(), .counting)
        XCTAssertEqual(session.remaining, 1)
        XCTAssertEqual(session.tick(), .movedOn)
        XCTAssertEqual(session.current?.id, "m1")
        XCTAssertEqual(session.remaining, 5)
        XCTAssertEqual(session.position, 2)
    }

    func testTheLastMoveFinishesAndStaysFinished() {
        var session = WarmUpSession(moves: moves([1]))
        XCTAssertEqual(session.tick(), .finished)
        XCTAssertTrue(session.isFinished)
        XCTAssertNil(session.current)
        XCTAssertEqual(session.remaining, 0)
        XCTAssertEqual(session.tick(), .none)
        XCTAssertEqual(session.next(), .none)
        XCTAssertEqual(session.position, 1)
    }

    func testNextSkipsTheRestOfAMoveAndResetsTheClock() {
        var session = WarmUpSession(moves: moves([30, 20, 20]))
        _ = session.tick()
        XCTAssertEqual(session.next(), .movedOn)
        XCTAssertEqual(session.current?.id, "m1")
        XCTAssertEqual(session.remaining, 20)
        XCTAssertEqual(session.next(), .movedOn)
        XCTAssertEqual(session.next(), .finished)
    }

    func testNoMovesIsAlreadyFinished() {
        var session = WarmUpSession(moves: [])
        XCTAssertTrue(session.isFinished)
        XCTAssertNil(session.current)
        XCTAssertEqual(session.tick(), .none)
        XCTAssertEqual(session.position, 1)
    }

    func testAMoveWithNoTimeStillShowsForASecond() {
        var session = WarmUpSession(moves: moves([0, 4]))
        XCTAssertEqual(session.remaining, 1)
        XCTAssertEqual(session.tick(), .movedOn)
        XCTAssertEqual(session.remaining, 4)
    }

    func testAFullRunTakesTheSumOfTheMovesInTicks() {
        var session = WarmUpSession(moves: WarmUpPlan.make(areas: [.chest, .back]))
        var seconds = 0
        while !session.isFinished {
            session.tick()
            seconds += 1
            XCTAssertLessThan(seconds, 1_000)
        }
        XCTAssertEqual(seconds, WarmUpPlan.totalSeconds(session.moves))
    }
}
