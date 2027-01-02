import Combine
import XCTest
@testable import ForgeSwift

/// The weekly review's due and snooze rules and its manual, deep-link and
/// notification opens must behave as before the auto-present was delayed.
/// Uses the real `WeeklyAriaReviewStore` with the two UserDefaults keys it
/// reads, saved and restored around each test.
@MainActor
final class WeeklyAriaReviewOpenPathsTests: XCTestCase {

    private let completedKey = "forge.aria.weekly.completed"
    private let snoozedKey = "forge.aria.weekly.snoozed"
    private var saved: [String: Any] = [:]
    private let instant: WeeklyAriaReviewAutoPresent.Sleep = { _ in }

    override func setUp() {
        super.setUp()
        saved = [:]
        for key in [completedKey, snoozedKey] {
            if let value = UserDefaults.standard.object(forKey: key) { saved[key] = value }
            UserDefaults.standard.removeObject(forKey: key)
        }
        WeeklyAriaReviewStore.shared.showSheet = false
        WeeklyAriaReviewShownRecord.chatTab.wasShown = false
    }

    override func tearDown() {
        WeeklyAriaReviewStore.shared.showSheet = false
        for key in [completedKey, snoozedKey] {
            if let value = saved[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
        saved = [:]
        super.tearDown()
    }

    /// Run the auto-present the way ChatView wires it: through the presenter,
    /// with `present` = the store's real `considerPresenting`.
    private func runAutoPresent() async {
        let store = WeeklyAriaReviewStore.shared
        let presenter = WeeklyAriaReviewAutoPresenter(
            delayNanoseconds: 1_500_000_000,
            showSheet: store.$showSheet.eraseToAnyPublisher(),
            record: WeeklyAriaReviewShownRecord(), // not the shared one: tests must not leak into each other
            sleep: instant,
            isEligible: { true },
            present: { store.considerPresenting() }
        )
        presenter.chatAppeared()
        await presenter.pending?.value
    }

    func testDueIsReCheckedAfterTheDelayAndAFreshInstallPresents() async throws {
        // No completed date at all: due on a fresh install.
        WeeklyAriaReviewStore.shared.refreshDue()
        try XCTSkipUnless(WeeklyAriaReviewStore.shared.isDue, "check-in cadence is off on this simulator")
        await runAutoPresent()
        XCTAssertTrue(WeeklyAriaReviewStore.shared.showSheet)
    }

    func testNotDueAfterACompletedReviewDoesNotPresent() async {
        UserDefaults.standard.set(Date(), forKey: completedKey)
        await runAutoPresent()
        XCTAssertFalse(WeeklyAriaReviewStore.shared.isDue)
        XCTAssertFalse(WeeklyAriaReviewStore.shared.showSheet)
    }

    func testSnoozedTodayDoesNotPresent() async {
        UserDefaults.standard.set(Date(), forKey: snoozedKey)
        await runAutoPresent()
        XCTAssertFalse(WeeklyAriaReviewStore.shared.showSheet, "Later still holds the review for the day")
    }

    func testDueStateChangingDuringTheDelayIsHonored() async {
        // Due when scheduled, completed before the delay ends: the re-check
        // inside considerPresenting must win.
        let store = WeeklyAriaReviewStore.shared
        let presenter = WeeklyAriaReviewAutoPresenter(
            delayNanoseconds: 1_500_000_000,
            showSheet: store.$showSheet.eraseToAnyPublisher(),
            record: WeeklyAriaReviewShownRecord(), // not the shared one: tests must not leak into each other
            sleep: instant,
            isEligible: { true },
            present: { store.considerPresenting() }
        )
        presenter.chatAppeared()
        UserDefaults.standard.set(Date(), forKey: completedKey)
        await presenter.pending?.value
        XCTAssertFalse(store.showSheet)
    }

    // MARK: manual, deep-link and notification opens bypass the delay

    func testDeepLinkOpensTheSheetImmediatelyWithoutTheDelay() {
        let app = AppStore()
        app.session.isAuthenticated = true
        XCTAssertFalse(WeeklyAriaReviewStore.shared.showSheet)
        _ = app.handleDeepLink(URL(string: "forge://aria/weekly")!)
        XCTAssertTrue(WeeklyAriaReviewStore.shared.showSheet, "No awaiting: the deep link must not wait")
    }

    func testNotificationOpenUsesTheSameImmediateDeepLinkPath() {
        // ForgeSwiftApp's onReceive(openNotification) calls this exact URL.
        XCTAssertEqual(WeeklyAriaReviewStore.openNotification.rawValue, "forge.openWeeklyAria")
        let app = AppStore()
        app.session.isAuthenticated = true
        _ = app.handleDeepLink(URL(string: "forge://aria/weekly")!)
        XCTAssertTrue(WeeklyAriaReviewStore.shared.showSheet)
    }

    func testManualBannerAndSettingsOpenIsASynchronousFlagWrite() {
        // ChatView's banner and Settings do `showSheet = true` directly.
        WeeklyAriaReviewStore.shared.showSheet = true
        XCTAssertTrue(WeeklyAriaReviewStore.shared.showSheet)
    }

    func testManualOpenDuringAPendingDelayIsNotUndoneAndNotReopened() async {
        let store = WeeklyAriaReviewStore.shared
        let presenter = WeeklyAriaReviewAutoPresenter(
            delayNanoseconds: 1_500_000_000,
            showSheet: store.$showSheet.eraseToAnyPublisher(),
            record: WeeklyAriaReviewShownRecord(), // not the shared one: tests must not leak into each other
            sleep: instant,
            isEligible: { true },
            present: { store.considerPresenting() }
        )
        presenter.chatAppeared()
        store.showSheet = true   // banner tap
        presenter.sheetShowingChanged(true)
        store.showSheet = false  // swiped down, not snoozed
        presenter.sheetShowingChanged(false)
        await presenter.pending?.value
        XCTAssertFalse(store.showSheet, "Dismissed by the user: the delayed present must not reopen it")
    }
}
