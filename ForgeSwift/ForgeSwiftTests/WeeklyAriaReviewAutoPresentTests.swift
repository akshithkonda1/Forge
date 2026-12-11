import Combine
import XCTest
@testable import ForgeSwift

/// The weekly review auto-present waits a beat after Chat appears (so it does
/// not land inside the prep → shell swap). These lock the three rules around
/// that wait without sleeping: the normal present, cancel on disappear, and
/// a sheet already opened during the wait. `schedule` returns a Task whose
/// body cannot start until the test awaits it, so the order below is exact.
@MainActor
final class WeeklyAriaReviewAutoPresentTests: XCTestCase {

    private let instant: WeeklyAriaReviewAutoPresent.Sleep = { _ in }
    private var presentCount = 0

    override func setUp() {
        super.setUp()
        presentCount = 0
    }

    private func schedule(
        showSheet: CurrentValueSubject<Bool, Never>,
        meetAriaFinished: @escaping @MainActor () -> Bool = { true },
        sleep: WeeklyAriaReviewAutoPresent.Sleep? = nil
    ) -> Task<Void, Never> {
        WeeklyAriaReviewAutoPresent.schedule(
            afterNanoseconds: 1_500_000_000,
            showSheet: showSheet.eraseToAnyPublisher(),
            sleep: sleep ?? instant,
            isEligible: meetAriaFinished,
            present: { [weak self] in self?.presentCount += 1 }
        )
    }

    func testDelayedPresentFiresOnceWhenNothingElseHappened() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let task = schedule(showSheet: subject)
        XCTAssertEqual(presentCount, 0, "Nothing may present before the delay has run")
        await task.value
        XCTAssertEqual(presentCount, 1)
    }

    func testCancellingBeforeTheDelayEndsStopsThePresent() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        // A sleep that honors cancellation, like Task.sleep.
        let task = schedule(showSheet: subject) { _ in try await Task.sleep(nanoseconds: 60_000_000_000) }
        task.cancel()
        await task.value
        XCTAssertEqual(presentCount, 0)
    }

    func testCancellationStopsThePresentEvenIfTheSleepSwallowsIt() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        // A sleep that returns normally after cancel (the old `try?` shape).
        let task = schedule(showSheet: subject) { _ in }
        task.cancel()
        await task.value
        XCTAssertEqual(presentCount, 0, "isCancelled must be checked after the sleep")
    }

    func testManualOpenThenDismissDuringTheDelaySuppressesTheAutoPresent() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let task = schedule(showSheet: subject)
        // Banner, Settings or deep link opens the sheet, then it is swiped down.
        subject.send(true)
        subject.send(false)
        await task.value
        XCTAssertEqual(presentCount, 0)
    }

    func testSheetAlreadyShowingWhenScheduledSuppressesTheAutoPresent() async {
        let subject = CurrentValueSubject<Bool, Never>(true)
        let task = schedule(showSheet: subject)
        subject.send(false)
        await task.value
        XCTAssertEqual(presentCount, 0)
    }

    func testAnOpenAfterTheDelayDoesNotAffectTheNextSchedule() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let first = schedule(showSheet: subject)
        subject.send(true)
        subject.send(false)
        await first.value
        XCTAssertEqual(presentCount, 0)

        // Next ChatView appearance gets a fresh decision.
        let second = schedule(showSheet: subject)
        await second.value
        XCTAssertEqual(presentCount, 1)
    }

    // MARK: Meet ARIA

    func testNothingAutoPresentsWhileMeetAriaIsNotFinished() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let task = schedule(showSheet: subject, meetAriaFinished: { false })
        await task.value
        XCTAssertEqual(presentCount, 0, "Meet ARIA comes first; no weekly review under or before it")
    }

    func testAutoPresentRunsOnceMeetAriaIsFinished() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        var finished = false
        // onAppear's schedule fires while Meet ARIA is still up and is skipped.
        let first = schedule(showSheet: subject, meetAriaFinished: { finished })
        await first.value
        XCTAssertEqual(presentCount, 0)

        // ChatView schedules again when hasMetAria flips to true.
        finished = true
        let second = schedule(showSheet: subject, meetAriaFinished: { finished })
        await second.value
        XCTAssertEqual(presentCount, 1)
    }

    func testCancelledAutoPresentStaysCancelledEvenIfMeetAriaFinishesLater() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        var finished = false
        let task = schedule(showSheet: subject, meetAriaFinished: { finished })
        task.cancel()          // Chat left (Skip → Home) before the delay ended
        finished = true
        await task.value
        XCTAssertEqual(presentCount, 0)
    }
}
