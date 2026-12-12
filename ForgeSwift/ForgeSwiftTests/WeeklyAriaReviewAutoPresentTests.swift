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
        WeeklyAriaReviewShownRecord.chatTab.wasShown = false
    }

    override func tearDown() {
        WeeklyAriaReviewShownRecord.chatTab.wasShown = false
        super.tearDown()
    }

    private func schedule(
        showSheet: CurrentValueSubject<Bool, Never>,
        record: WeeklyAriaReviewShownRecord? = nil,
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
        let task = schedule(showSheet: subject, sleep: { _ in try await Task.sleep(nanoseconds: 60_000_000_000) })
        task.cancel()
        await task.value
        XCTAssertEqual(presentCount, 0)
    }

    func testCancellationStopsThePresentEvenIfTheSleepSwallowsIt() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        // A sleep that returns normally after cancel (the old `try?` shape).
        let task = schedule(showSheet: subject, sleep: { _ in })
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

    /// Helper-level only: a bare `schedule` call with no record gets a fresh
    /// private record, so one call's open doesn't leak into the next call.
    /// This is NOT the app rule. The app's presenter uses the one shared
    /// `WeeklyAriaReviewShownRecord.chatTab` record until the user leaves the
    /// Chat tab (Akshith's decision); see the presenter tests below.
    func testBareScheduleWithoutARecordUsesAFreshPrivateRecordPerCall() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let first = schedule(showSheet: subject)
        subject.send(true)
        subject.send(false)
        await first.value
        XCTAssertEqual(presentCount, 0)

        // No record passed: each schedule gets its own, so this one decides afresh.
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

    // MARK: presenter (the wiring ChatView forwards its lifecycle into)

    private func makePresenter(
        subject: CurrentValueSubject<Bool, Never>,
        record: WeeklyAriaReviewShownRecord? = nil,
        eligible: @escaping @MainActor () -> Bool = { true },
        present: (@MainActor () -> Void)? = nil
    ) -> WeeklyAriaReviewAutoPresenter {
        WeeklyAriaReviewAutoPresenter(
            delayNanoseconds: 1_500_000_000,
            showSheet: subject.eraseToAnyPublisher(),
            record: record,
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

    /// Arnold's case (and Akshith's rule: no re-pop until Chat is left): a deep link or notification opens the sheet while Meet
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

    // MARK: dismissal lasts until the user leaves the Chat tab (Akshith's decision)

    /// Mirrors MainTabView's `onChange(of: activeTab)` forwarding.
    private func switchTab(from old: Bool, to new: Bool, record: WeeklyAriaReviewShownRecord) {
        record.activeTabChanged(wasChat: old, isChat: new)
    }

    /// Shows then dismisses the sheet the way a user would, through the presenter.
    private func showAndDismiss(_ subject: CurrentValueSubject<Bool, Never>, _ presenter: WeeklyAriaReviewAutoPresenter) {
        subject.send(true); presenter.sheetShowingChanged(true)
        subject.send(false); presenter.sheetShowingChanged(false)
    }

    func testSwitchingTabsAndComingBackToChatRePopsWhenStillDue() async {
        let record = WeeklyAriaReviewShownRecord()
        let subject = CurrentValueSubject<Bool, Never>(false)
        let first = makePresenter(subject: subject, record: record)
        first.chatAppeared()
        showAndDismiss(subject, first)
        await first.pending?.value
        XCTAssertEqual(presentCount, 0, "Dismissed: no re-pop while still on Chat")

        // Leave Chat (activeTab .chat -> .home), then come back. ChatView and
        // its presenter are rebuilt by MainTabView's tab switch.
        first.chatDisappeared()
        switchTab(from: true, to: false, record: record)
        let back = makePresenter(subject: subject, record: record)
        switchTab(from: false, to: true, record: record)
        back.chatAppeared()
        await back.pending?.value
        XCTAssertEqual(presentCount, 1, "Left Chat and returned: re-pops if still due (due/snooze run in present)")
    }

    func testPresentAndDismissCycleDoesNotResetTheRecord() async {
        let record = WeeklyAriaReviewShownRecord()
        let subject = CurrentValueSubject<Bool, Never>(false)
        var presenterRef: WeeklyAriaReviewAutoPresenter?
        let presenter = makePresenter(subject: subject, record: record, present: { [weak self] in
            self?.presentCount += 1
            subject.send(true)
            presenterRef?.sheetShowingChanged(true)
        })
        presenterRef = presenter
        presenter.chatAppeared()
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 1)
        XCTAssertTrue(record.wasShown)

        // Presenting may fire Chat's onDisappear, dismissing its onAppear. Neither
        // is an `activeTab` change, so the record must survive and nothing re-pops.
        presenter.chatDisappeared()
        subject.send(false); presenter.sheetShowingChanged(false)
        XCTAssertTrue(record.wasShown, "Sheet present/dismiss and Chat disappear must not clear the record")
        presenter.chatAppeared()
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 1)
        XCTAssertTrue(record.wasShown)
    }

    func testOnlyLeavingChatClearsTheRecord() {
        let record = WeeklyAriaReviewShownRecord()
        record.wasShown = true
        record.activeTabChanged(wasChat: false, isChat: true)  // arriving at Chat
        XCTAssertTrue(record.wasShown)
        record.activeTabChanged(wasChat: false, isChat: false) // between other tabs
        XCTAssertTrue(record.wasShown)
        record.activeTabChanged(wasChat: true, isChat: true)   // no-op change
        XCTAssertTrue(record.wasShown)
        record.activeTabChanged(wasChat: true, isChat: false)  // leaving Chat
        XCTAssertFalse(record.wasShown)
    }

    func testPresenterDefaultsToTheSharedChatTabRecord() async {
        let subject = CurrentValueSubject<Bool, Never>(false)
        let presenter = makePresenter(subject: subject)
        presenter.sheetShowingChanged(true)
        XCTAssertTrue(WeeklyAriaReviewShownRecord.chatTab.wasShown)
        presenter.chatAppeared()
        await presenter.pending?.value
        XCTAssertEqual(presentCount, 0)
    }
}
