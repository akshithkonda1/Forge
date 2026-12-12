import XCTest
@testable import ForgeSwift
import UserNotifications
#if canImport(AlarmKit)
import AlarmKit
#endif

/// Drives `SleepAlarmKitBridge.syncHardAlarms` through an injected AlarmKit client.
final class SleepAlarmKitSyncTests: XCTestCase {

    override func tearDown() {
        #if canImport(AlarmKit)
        SleepAlarmKitBridge.alarmManager = LiveSleepAlarmManager()
        #endif
        super.tearDown()
    }

    func testUnknownDeliveryFailsClosedWhenAWakeIsEnabled() async {
        XCTAssertTrue(SleepAlarmDelivery.unknown.needsAttention)
        XCTAssertTrue(SleepAlarmDelivery.unknown.isFailClosed)

        #if canImport(AlarmKit)
        let alarm = enabledWake(smart: false)
        let fake = FakeSleepAlarmManager(
            authorizationState: .notDetermined,
            alarmIDs: []
        )
        SleepAlarmKitBridge.alarmManager = fake

        let result = await SleepAlarmKitBridge.syncHardAlarms([alarm], requestAuth: false)
        let banner = SleepAlarmScheduleMath.delivery(
            kit: result,
            enabledAlarmCount: 1,
            authorization: .authorized,
            timeSensitive: .enabled,
            expected: alarm.days.count,
            pending: alarm.days.count,
            addFailures: 0
        )
        XCTAssertEqual(banner, .unknown)
        XCTAssertTrue(banner.needsAttention)
        XCTAssertFalse(result.isArmed)
        #endif
    }

    #if canImport(AlarmKit)
    func testFailedAlarmReadIsNotArmedAndSchedulesUNHardBackup() async {
        let alarm = enabledWake(smart: false)
        let fake = FakeSleepAlarmManager(
            authorizationState: .authorized,
            alarmIDs: [],
            alarmsError: AlarmListReadFailed()
        )
        SleepAlarmKitBridge.alarmManager = fake

        let result = await SleepAlarmKitBridge.syncHardAlarms([alarm], requestAuth: false)

        XCTAssertFalse(result.liveCountReliable)
        XCTAssertFalse(result.isArmed)
        XCTAssertFalse(result.hasStandingSystemAlarms)
        XCTAssertTrue(result.schedulesHardUserNotificationBackup(enabledCount: 1))

        let standing = !result.schedulesHardUserNotificationBackup(enabledCount: 1)
        let hardIDs = hardBackupIDs(alarm: alarm, systemAlarmStanding: standing)
        XCTAssertEqual(hardIDs.count, alarm.days.count)
        XCTAssertEqual(
            SleepAlarmScheduleMath.expectedPendingCount(in: [alarm], systemAlarmArmed: standing),
            alarm.days.count
        )

        let banner = SleepAlarmScheduleMath.delivery(
            kit: result,
            enabledAlarmCount: 1,
            authorization: .authorized,
            timeSensitive: .enabled,
            expected: alarm.days.count,
            pending: alarm.days.count,
            addFailures: 0
        )
        XCTAssertTrue(banner.needsAttention)
        XCTAssertTrue(banner.isFailClosed)
    }

    func testNonForgeAlarmSurvivesAuthorizedSyncIncludingSilentLaunch() async {
        let alarm = enabledWake(smart: false)
        let foreign = UUID()
        XCTAssertNotEqual(foreign, alarm.id)
        let fake = FakeSleepAlarmManager(
            authorizationState: .authorized,
            alarmIDs: [foreign]
        )
        SleepAlarmKitBridge.alarmManager = fake

        _ = await SleepAlarmKitBridge.syncHardAlarms([alarm], requestAuth: false)
        _ = await SleepAlarmKitBridge.syncHardAlarms([alarm], requestAuth: true)

        XCTAssertFalse(fake.snapshotCancelled().contains(foreign))
        XCTAssertTrue(fake.snapshotAlarmIDs().contains(foreign))
        XCTAssertEqual(fake.authorizationRequests, 0)
    }

    /// Held out from the three cases above: not-determined auth and a failed
    /// live read together. Not used to shape the fix.
    func testNotDeterminedFailedReadIsNotArmedAndStillSchedulesHardBackup() async {
        let alarm = enabledWake(smart: false)
        let foreign = UUID()
        let fake = FakeSleepAlarmManager(
            authorizationState: .notDetermined,
            alarmIDs: [foreign],
            alarmsError: AlarmListReadFailed()
        )
        SleepAlarmKitBridge.alarmManager = fake

        let result = await SleepAlarmKitBridge.syncHardAlarms([alarm], requestAuth: false)

        XCTAssertFalse(result.isArmed)
        XCTAssertFalse(result.hasStandingSystemAlarms)
        XCTAssertTrue(result.schedulesHardUserNotificationBackup(enabledCount: 1))
        let standing = !result.schedulesHardUserNotificationBackup(enabledCount: 1)
        XCTAssertEqual(hardBackupIDs(alarm: alarm, systemAlarmStanding: standing).count, alarm.days.count)

        let banner = SleepAlarmScheduleMath.delivery(
            kit: result,
            enabledAlarmCount: 1,
            authorization: .notDetermined,
            timeSensitive: .enabled,
            expected: alarm.days.count,
            pending: 0,
            addFailures: 0
        )
        XCTAssertEqual(banner, .unknown)
        XCTAssertTrue(banner.needsAttention)
        XCTAssertTrue(fake.snapshotCancelled().isEmpty)
    }
    #else
    func testAlarmKitSeamIsRequired() {
        XCTFail("AlarmKit must be present so syncHardAlarms can run against a fake manager")
    }
    #endif

    private func enabledWake(smart: Bool) -> ForgeAlarm {
        var alarm = ForgeAlarm(
            label: "Weekdays",
            time: Date(timeIntervalSince1970: 1_767_225_600),
            days: [2, 3, 4, 5, 6],
            isEnabled: true
        )
        alarm.isSmartWake = smart
        return alarm
    }

    private func hardBackupIDs(alarm: ForgeAlarm, systemAlarmStanding: Bool) -> [String] {
        alarm.days.compactMap { weekday in
            SleepAlarmScheduler.hardBackupIdentifier(
                alarm: alarm,
                weekday: weekday,
                systemAlarmStanding: systemAlarmStanding
            )
        }
    }
}

#if canImport(AlarmKit)
private struct AlarmListReadFailed: Error {}

private final class FakeSleepAlarmManager: SleepAlarmManaging, @unchecked Sendable {
    private let lock = NSLock()
    var authorizationState: AlarmManager.AuthorizationState
    private var storedAlarmIDs: [UUID]
    var alarmsError: Error?
    private var cancelledIDs: [UUID] = []
    private(set) var authorizationRequests = 0

    init(
        authorizationState: AlarmManager.AuthorizationState,
        alarmIDs: [UUID],
        alarmsError: Error? = nil
    ) {
        self.authorizationState = authorizationState
        self.storedAlarmIDs = alarmIDs
        self.alarmsError = alarmsError
    }

    var alarms: [UUID] {
        get throws {
            lock.lock()
            defer { lock.unlock() }
            if let alarmsError { throw alarmsError }
            return storedAlarmIDs
        }
    }

    func requestAuthorization() async throws -> AlarmManager.AuthorizationState {
        noteAuthorizationRequest()
    }

    func cancel(id: UUID) throws {
        lock.lock()
        cancelledIDs.append(id)
        storedAlarmIDs.removeAll { $0 == id }
        lock.unlock()
    }

    func schedule<Metadata: AlarmMetadata>(
        id: UUID,
        configuration: AlarmManager.AlarmConfiguration<Metadata>
    ) async throws {
        _ = configuration
        noteScheduled(id)
    }

    private func noteAuthorizationRequest() -> AlarmManager.AuthorizationState {
        lock.lock()
        authorizationRequests += 1
        let state = authorizationState
        lock.unlock()
        return state
    }

    private func noteScheduled(_ id: UUID) {
        lock.lock()
        if !storedAlarmIDs.contains(id) {
            storedAlarmIDs.append(id)
        }
        lock.unlock()
    }

    func snapshotCancelled() -> [UUID] {
        lock.lock()
        defer { lock.unlock() }
        return cancelledIDs
    }

    func snapshotAlarmIDs() -> [UUID] {
        lock.lock()
        defer { lock.unlock() }
        return storedAlarmIDs
    }
}
#endif
