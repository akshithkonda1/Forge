import XCTest
@testable import ForgeCore

final class AriaCardiacEmergencyCountdownTests: XCTestCase {

    func testCancelBeforeZeroDoesNotDialOrEscalate() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var tick = AriaCardiacEmergencyCountdown.start(emergencyID: "em-1", now: start)
        XCTAssertEqual(tick.state.remainingSeconds, 30)
        XCTAssertTrue(tick.shouldPlayHaptic)

        tick = AriaCardiacEmergencyCountdown.tick(
            tick.state,
            now: start.addingTimeInterval(12)
        )
        XCTAssertEqual(tick.state.remainingSeconds, 18)
        XCTAssertFalse(tick.shouldOpenTel911)

        tick = AriaCardiacEmergencyCountdown.cancel(tick.state)
        XCTAssertEqual(tick.state.phase, .cancelled)
        XCTAssertTrue(tick.shouldStopHaptics)
        XCTAssertFalse(tick.shouldOpenTel911)
        XCTAssertFalse(tick.unresponsiveCountdownExpired)

        let after = AriaCardiacEmergencyCountdown.tick(
            tick.state,
            now: start.addingTimeInterval(30)
        )
        XCTAssertFalse(after.shouldOpenTel911)
        XCTAssertFalse(after.unresponsiveCountdownExpired)
        XCTAssertEqual(after.state.phase, .cancelled)
    }

    func testReachingZeroOpensTel911AndMarksUnacknowledgedEscalation() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var tick = AriaCardiacEmergencyCountdown.start(emergencyID: "em-2", now: start)
        tick = AriaCardiacEmergencyCountdown.tick(
            tick.state,
            now: start.addingTimeInterval(29)
        )
        XCTAssertEqual(tick.state.remainingSeconds, 1)
        XCTAssertFalse(tick.shouldOpenTel911)

        tick = AriaCardiacEmergencyCountdown.tick(
            tick.state,
            now: start.addingTimeInterval(30)
        )
        XCTAssertEqual(tick.state.phase, .expired)
        XCTAssertEqual(tick.state.remainingSeconds, 0)
        XCTAssertTrue(tick.shouldOpenTel911)
        XCTAssertTrue(tick.unresponsiveCountdownExpired)
        XCTAssertTrue(tick.shouldStopHaptics)
        XCTAssertTrue(AriaCardiacEmergencyCountdown.honestDialCopy.contains("confirm"))
        XCTAssertTrue(AriaCardiacEmergencyCountdown.honestDialCopy.lowercased().contains("never silently auto-dials"))
    }

    func testHapticsRepeatAboutOncePerSecondWhileCounting() {
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let started = AriaCardiacEmergencyCountdown.start(emergencyID: "em-3", now: start)
        let half = AriaCardiacEmergencyCountdown.tick(
            started.state,
            now: start.addingTimeInterval(0.4)
        )
        XCTAssertFalse(half.shouldPlayHaptic)
        let next = AriaCardiacEmergencyCountdown.tick(
            half.state,
            now: start.addingTimeInterval(1.0)
        )
        XCTAssertTrue(next.shouldPlayHaptic)
        XCTAssertEqual(next.state.remainingSeconds, 29)
    }
}
