import Combine
import XCTest
@testable import ForgeSwift

/// The weekly review auto-present waits a beat after Chat appears (so it does
/// not land inside the prep → shell swap), waits for Meet ARIA, and never
/// re-opens a sheet that was shown. `schedule` and the presenter return or hold
/// a Task whose body cannot start until the test awaits it, so the order of
/// the steps below is exact and nothing sleeps for 1.5s.
@MainActor
final class WeeklyAriaReviewAutoPresentTests: XCTestCase {

    private let instant: WeeklyAriaReviewAutoPresent.Sleep = { _ in }
    private var presentCount = 0

    override func setUp() {
        super.setUp()
        presentCount = 0
        WeeklyAriaReviewShownRecord.session.wasShown = false
    }

    private func schedule(
        showSheet: CurrentValueSubject<Bool, Never>,
        record: WeeklyAriaReviewShownRecord = WeeklyAriaReviewShownRecord(),
        meetAriaFinished: @escaping @MainActor () -> Bool = { true },
        sleep: WeeklyAriaReviewAutoPresent.Sleep? = nil
    ) -> Task<Void, Never> {
        WeeklyAriaReviewAutoPresent.schedule(
            afterNanoseconds: 1_500_000_000,
            showSheet: showSheet.eraseToAnyPublisher(),
            record: record,
            sleep: sleep ?? instant,
            isEligible: meetAriaFinished,
            present: { [weak self] in self?.presentCount += 1 }
        )
    }

    // MARK: schedule: delay, cancel, already shown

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

    func testAnOpenAfterTheDelayDoesNotAffectTheNextPendingDelayRecord() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let first = schedule(showSheet: subject)
        subject.send(true)
        subject.send(false)
        await first.value
        XCTAssertEqual(presentCount, 0)

        // A fresh record is the `.pendingDelay` hold: the next schedule decides afresh.
        let second = schedule(showSheet: subject)
        await second.value
        XCTAssertEqual(presentCount, 1)
    }

    func testNothingAutoPresentsWhileMeetAriaIsNotFinished() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let task = schedule(showSheet: subject, meetAriaFinished: { false })
        await task.value
        XCTAssertEqual(presentCount, 0, "Meet ARIA comes first; no weekly review under or before it")
    }

    // MARK: dismissal hold (the one constant Akshith has not decided yet)

    func testDismissalHoldPlaceholderIsTheCurrentChatVisitBehavior() {
        // PENDING AKSHITH'S CALL: this pins the placeholder so changing the
        // constant is a deliberate edit, not an accident.
        if case .chatVisit = WeeklyAriaReviewAutoPresent.dismissalHold { return }
        XCTFail("dismissalHold changed; Akshith has not picked a value yet")
    }

    func testRecordSelectionPerHold() {
        let visit = WeeklyAriaReviewShownRecord()
        XCTAssertTrue(WeeklyAriaReviewAutoPresent.record(for: .chatVisit, visit: visit) === visit)
        XCTAssertTrue(WeeklyAriaReviewAutoPresent.record(for: .session, visit: visit) === WeeklyAriaReviewShownRecord.session)
        let a = WeeklyAriaReviewAutoPresent.record(for: .pendingDelay, visit: visit)
        let b = WeeklyAriaReviewAutoPresent.record(for: .pendingDelay, visit: visit)
        XCTAssertFalse(a === visit)
        XCTAssertFalse(a === b)
    }

    // MARK: presenter (the wiring ChatView forwards its lifecycle into)

    private func makePresenter(
        subject: CurrentValueSubject<Bool, Never>,
        hold: WeeklyAriaReviewDismissalHold = .chatVisit,
        eligible: @escaping @MainActor () -> Bool = { true },
        present: (@MainActor () -> Void)? = nil
    ) -> WeeklyAriaReviewAutoPresenter {
        WeeklyAriaReviewAutoPresenter(
            delayNanoseconds: 1_500_000_000,
            showSheet: subject.eraseToAnyPublisher(),
            hold: hold,
            sleep: instant,
            isEligible: eligible,
            present: present ?? { [weak self] in self?.presentCount += 1 }
        )
    }

    func testPresenterAppearPresentsOnceAfterTheDelay() async {
        let presenter = makePresenter(subject: CurrentValueSubject(false))
        presenter.chatAppeared()
        XCTAssertEqual(presentCount, 0)
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 1)
    }

    func testPresenterDisappearCancelsThePendingPresent() async {
        let presenter = makePresenter(subject: CurrentValueSubject(false))
        presenter.chatAppeared()
        let pending = presenter.pending
        presenter.chatDisappeared()
        await pending?.value
        XCTAssertEqual(presentCount, 0, "Leaving Chat must stop the auto-present")
        XCTAssertNil(presenter.pending)
    }

    func testPresenterEligibilityIsRecheckedWhenTheDelayEnds() async {
        var onChat = true
        let presenter = makePresenter(subject: CurrentValueSubject(false), eligible: { onChat })
        presenter.chatAppeared()
        onChat = false // e.g. activeTab moved off .chat or Meet ARIA appeared
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 0)
    }

    func testMeetAriaFinishedPresentsAfterTheSkippedFirstSchedule() async {
        var finished = false
        let presenter = makePresenter(subject: CurrentValueSubject(false), eligible: { finished })
        presenter.chatAppeared()
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 0)

        finished = true
        presenter.meetAriaFinished()
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 1)
    }

    /// Arnold's case: a deep link or notification opens the sheet while Meet
    /// ARIA is up (no pending task is running then), the user dismisses it,
    /// taps Talk, and the reschedule must not open it again.
    func testSheetOpenedAndDismissedDuringMeetAriaIsNotReopenedAfterTalk() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        var finished = false
        let presenter = makePresenter(subject: subject, eligible: { finished })
        presenter.chatAppeared()
        await presenter.pending?.value // fires under Meet ARIA, skipped, task over

        subject.send(true)
        presenter.sheetShowingChanged(true) // ChatView's view-lifetime onChange
        subject.send(false)
        presenter.sheetShowingChanged(false)

        finished = true
        presenter.meetAriaFinished()
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 0, "A sheet the user already dismissed must stay dismissed")
    }

    /// If presenting the sheet made Chat fire disappear then appear again, the
    /// second appear must not schedule another present for the same visit.
    func testReappearAfterTheSheetWasShownDoesNotPresentAgain() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        var presenterRef: WeeklyAriaReviewAutoPresenter?
        let presenter = makePresenter(subject: subject, present: { [weak self] in
            self?.presentCount += 1
            subject.send(true)
            presenterRef?.sheetShowingChanged(true)
        })
        presenterRef = presenter
        presenter.chatAppeared()
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 1)

        // Sheet covers Chat (disappear), is swiped down (appear), not snoozed.
        presenter.chatDisappeared()
        subject.send(false)
        presenter.sheetShowingChanged(false)
        presenter.chatAppeared()
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 1, "One present per Chat visit")
    }

    func testANewChatVisitDecidesAfreshUnderTheChatVisitHold() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let first = makePresenter(subject: subject)
        first.chatAppeared()
        subject.send(true); first.sheetShowingChanged(true)
        subject.send(false); first.sheetShowingChanged(false)
        await first.pending?.value
        XCTAssertEqual(presentCount, 0)

        let nextVisit = makePresenter(subject: subject) // ChatView state is new
        nextVisit.chatAppeared()
        await nextVisit.pending?.value
        XCTAssertEqual(presentCount, 1)
    }

    func testSessionHoldBlocksANewChatVisitToo() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let first = makePresenter(subject: subject, hold: .session)
        first.chatAppeared()
        subject.send(true); first.sheetShowingChanged(true)
        subject.send(false); first.sheetShowingChanged(false)
        await first.pending?.value

        let nextVisit = makePresenter(subject: subject, hold: .session)
        nextVisit.chatAppeared()
        await nextVisit.pending?.value
        XCTAssertEqual(presentCount, 0)
    }
}
