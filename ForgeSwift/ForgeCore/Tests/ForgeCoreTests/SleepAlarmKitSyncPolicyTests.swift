import XCTest
@testable import ForgeCore

/// Wake-path decisions that used to live only inside `SleepAlarmKitBridge`.
/// AlarmKit itself is not on this runner. These tests lock the four paths the
/// risk review named: denied, notDetermined, a thrown live read, and a cancel
/// that did not succeed.
final class SleepAlarmKitSyncPolicyTests: XCTestCase {

    func testSilentDeniedProbeDoesNotClear() {
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.phase(requestAuth: false, auth: .denied),
            .preserve
        )
    }

    func testSilentNotDeterminedProbeDoesNotClear() {
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.phase(requestAuth: false, auth: .notDetermined),
            .preserve
        )
    }

    func testDismissedPromptStaysNotDeterminedAndDoesNotClear() {
        // `requestAuthorization()` already ran. Still undetermined means the
        // sheet was dismissed, not denied. Clearing would drop a standing wake.
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.phase(requestAuth: true, auth: .notDetermined),
            .preserve
        )
    }

    func testUserDrivenDeniedClearsStaleSystemAlarms() {
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.phase(requestAuth: true, auth: .denied),
            .clear
        )
    }

    func testUserDrivenUnavailableClearsStaleSystemAlarms() {
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.phase(requestAuth: true, auth: .unavailable),
            .clear
        )
    }

    func testSilentUnavailableDoesNotClear() {
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.phase(requestAuth: false, auth: .unavailable),
            .preserve
        )
    }

    func testAuthorizedSyncReplacesEvenOnSilentLaunch() {
        // Silent launch still replaces an authorized schedule so a changed
        // wake time is not left on yesterday's clock.
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.phase(requestAuth: false, auth: .authorized),
            .replace
        )
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.phase(requestAuth: true, auth: .authorized),
            .replace
        )
    }

    func testThrownAuthorizationPromptIsNotReportedAsDenial() {
        // A thrown prompt used to become `.denied`, and the user-driven path
        // then cancelled every standing wake.
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.authAfterFailedPrompt(.notDetermined),
            .notDetermined
        )
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.authAfterFailedPrompt(.authorized),
            .authorized
        )
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.authAfterFailedPrompt(.unavailable),
            .unavailable
        )
        XCTAssertNotEqual(
            SleepAlarmKitSyncPolicy.authAfterFailedPrompt(.notDetermined),
            .denied
        )
    }

    func testThrownLiveReadWithoutACancelStaysStanding() {
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .notDetermined,
            scheduled: 0,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 0, reliable: false),
            cancel: nil
        )
        XCTAssertFalse(outcome.isArmed)
        XCTAssertFalse(outcome.cancelProvenClear)
        XCTAssertTrue(outcome.hasStandingSystemAlarms)
        XCTAssertFalse(outcome.schedulesHardUserNotificationBackup(enabledCount: 1))
    }

    func testNotDeterminedLiveAlarmSuppressesNotificationHardBackup() {
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .notDetermined,
            scheduled: 0,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 1, reliable: true),
            cancel: nil
        )
        XCTAssertTrue(outcome.hasStandingSystemAlarms)
        XCTAssertFalse(outcome.schedulesHardUserNotificationBackup(enabledCount: 1))
    }

    func testNotDeterminedEmptyReliableReadSchedulesNotificationHardBackup() {
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .notDetermined,
            scheduled: 0,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 0, reliable: true),
            cancel: nil
        )
        XCTAssertFalse(outcome.hasStandingSystemAlarms)
        XCTAssertTrue(outcome.schedulesHardUserNotificationBackup(enabledCount: 1))
    }

    func testCancelFailureKeepsStandingWhenTheFollowUpReadThrows() {
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .denied,
            scheduled: 0,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 0, reliable: false),
            cancel: SleepAlarmKitSyncPolicy.CancelReport(listedLiveIDs: true, cancelFailures: 1)
        )
        XCTAssertFalse(outcome.cancelProvenClear)
        XCTAssertTrue(outcome.hasStandingSystemAlarms)
        XCTAssertFalse(outcome.schedulesHardUserNotificationBackup(enabledCount: 1))
    }

    func testCancelFailureWithRowsStillListedStaysStanding() {
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .denied,
            scheduled: 0,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 1, reliable: true),
            cancel: SleepAlarmKitSyncPolicy.CancelReport(listedLiveIDs: true, cancelFailures: 1)
        )
        XCTAssertTrue(outcome.hasStandingSystemAlarms)
        XCTAssertFalse(outcome.schedulesHardUserNotificationBackup(enabledCount: 1))
    }

    func testProvenClearThenThrownReadSchedulesTheNotificationHardBackup() {
        // The cancel listed every live id and every cancel returned. The
        // follow-up read threw. That set is empty, so the notification hard
        // wake has to fire. An unread set still counts as standing.
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .denied,
            scheduled: 0,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 0, reliable: false),
            cancel: SleepAlarmKitSyncPolicy.CancelReport(listedLiveIDs: true, cancelFailures: 0)
        )
        XCTAssertTrue(outcome.cancelProvenClear)
        XCTAssertFalse(outcome.isArmed)
        XCTAssertFalse(outcome.hasStandingSystemAlarms)
        XCTAssertTrue(outcome.schedulesHardUserNotificationBackup(enabledCount: 1))
    }

    func testCancelThatCouldNotListTheLiveSetIsNotProvenClear() {
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .authorized,
            scheduled: 0,
            failures: 2,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 0, reliable: false),
            cancel: SleepAlarmKitSyncPolicy.CancelReport(listedLiveIDs: false, cancelFailures: 0)
        )
        XCTAssertFalse(outcome.cancelProvenClear)
        XCTAssertFalse(outcome.isArmed)
        XCTAssertTrue(outcome.hasStandingSystemAlarms)
        XCTAssertFalse(outcome.schedulesHardUserNotificationBackup(enabledCount: 2))
    }

    func testPartialScheduleReportsZeroScheduledSoItIsNotArmed() {
        let counts = SleepAlarmKitSyncPolicy.scheduleCountsAfterAttempt(scheduled: 1, failures: 2)
        XCTAssertEqual(counts.scheduled, 0)
        XCTAssertEqual(counts.failures, 2)
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .authorized,
            scheduled: counts.scheduled,
            failures: counts.failures,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 0, reliable: true),
            cancel: SleepAlarmKitSyncPolicy.CancelReport(listedLiveIDs: true, cancelFailures: 0)
        )
        XCTAssertFalse(outcome.isArmed)
        XCTAssertFalse(outcome.hasStandingSystemAlarms)
        XCTAssertTrue(outcome.schedulesHardUserNotificationBackup(enabledCount: 2))
    }

    func testAcceptedScheduleStaysStandingWhenTheLiveCountIsZero() {
        // A fully accepted schedule still owns the hard wake. A reliable
        // count of zero must not add a notification on top.
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .authorized,
            scheduled: 1,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 0, reliable: true),
            cancel: SleepAlarmKitSyncPolicy.CancelReport(listedLiveIDs: true, cancelFailures: 0)
        )
        XCTAssertTrue(outcome.isArmed)
        XCTAssertTrue(outcome.hasStandingSystemAlarms)
        XCTAssertFalse(outcome.schedulesHardUserNotificationBackup(enabledCount: 1))
    }

    func testDeniedEmptyReliableReadSchedulesTheNotificationHardBackup() {
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .denied,
            scheduled: 0,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 0, reliable: true),
            cancel: SleepAlarmKitSyncPolicy.CancelReport(listedLiveIDs: true, cancelFailures: 1)
        )
        XCTAssertFalse(outcome.hasStandingSystemAlarms)
        XCTAssertTrue(outcome.schedulesHardUserNotificationBackup(enabledCount: 1))
    }

    func testNoEnabledWakeDoesNotScheduleAHardBackup() {
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .denied,
            scheduled: 0,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 0, reliable: true),
            cancel: nil
        )
        XCTAssertFalse(outcome.schedulesHardUserNotificationBackup(enabledCount: 0))
    }

    func testSilentDeniedWithALiveRowDoesNotDoubleRing() {
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: .denied,
            scheduled: 0,
            failures: 0,
            probe: SleepAlarmKitSyncPolicy.LiveProbe(count: 1, reliable: true),
            cancel: nil
        )
        XCTAssertEqual(
            SleepAlarmKitSyncPolicy.phase(requestAuth: false, auth: .denied),
            .preserve
        )
        XCTAssertTrue(outcome.hasStandingSystemAlarms)
        XCTAssertFalse(outcome.schedulesHardUserNotificationBackup(enabledCount: 1))
    }
}
