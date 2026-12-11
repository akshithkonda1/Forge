import Foundation

/// Decisions for the AlarmKit hard wake. The bridge performs the system calls.
/// This type is the part that can be tested without AlarmKit.
///
/// A thrown live read still counts as a standing wake, so a notification hard
/// wake is not stacked on an alarm we could not see. The one exception is a
/// cancel that listed every live id and cancelled each one without error:
/// the follow-up read can throw, and that set is empty. Scheduling the
/// notification hard wake then is the backup, not a second ring.
///
/// A thrown authorization prompt is not a denial. Reporting `.denied` would
/// take the user-driven clear path and cancel a wake the person did not refuse.
public enum SleepAlarmKitSyncPolicy: Sendable {

    public enum Auth: Equatable, Sendable {
        case authorized
        case denied
        case notDetermined
        case unavailable
    }

    public enum Phase: Equatable, Sendable {
        /// Do not cancel. Silent launch, a dismissed prompt, or any
        /// non-authorized state that is not a user-driven denial.
        case preserve
        /// User turned system alarm off, or AlarmKit is unavailable, on a
        /// Wake save / Wake tab sync. Cancel, then stop.
        case clear
        /// Authorized. Cancel, schedule the enabled set, roll back if any
        /// schedule throws. Silent launch still replaces so a changed time
        /// is not left on yesterday's clock.
        case replace
    }

    public struct LiveProbe: Equatable, Sendable {
        public var count: Int
        public var reliable: Bool

        public init(count: Int, reliable: Bool) {
            self.count = count
            self.reliable = reliable
        }
    }

    public struct CancelReport: Equatable, Sendable {
        /// `AlarmManager.alarms` succeeded, so every live id was in the cancel set.
        public var listedLiveIDs: Bool
        public var cancelFailures: Int

        public init(listedLiveIDs: Bool, cancelFailures: Int) {
            self.listedLiveIDs = listedLiveIDs
            self.cancelFailures = cancelFailures
        }

        public var provenClear: Bool {
            listedLiveIDs && cancelFailures == 0
        }
    }

    public struct ScheduleCounts: Equatable, Sendable {
        public var scheduled: Int
        public var failures: Int

        public init(scheduled: Int, failures: Int) {
            self.scheduled = scheduled
            self.failures = failures
        }
    }

    public struct Outcome: Equatable, Sendable {
        public var isArmed: Bool
        public var hasStandingSystemAlarms: Bool
        public var cancelProvenClear: Bool

        public init(isArmed: Bool, hasStandingSystemAlarms: Bool, cancelProvenClear: Bool) {
            self.isArmed = isArmed
            self.hasStandingSystemAlarms = hasStandingSystemAlarms
            self.cancelProvenClear = cancelProvenClear
        }

        public func schedulesHardUserNotificationBackup(enabledCount: Int) -> Bool {
            SleepAlarmKitSyncPolicy.schedulesHardUserNotificationBackup(
                hasStandingSystemAlarms: hasStandingSystemAlarms,
                enabledCount: enabledCount
            )
        }
    }

    public static func phase(requestAuth: Bool, auth: Auth) -> Phase {
        guard auth == .authorized else {
            if requestAuth && (auth == .denied || auth == .unavailable) {
                return .clear
            }
            return .preserve
        }
        return .replace
    }

    /// Keep the authorization state observed after the throw. Do not invent `.denied`.
    public static func authAfterFailedPrompt(_ current: Auth) -> Auth {
        current
    }

    public static func scheduleCountsAfterAttempt(scheduled: Int, failures: Int) -> ScheduleCounts {
        if failures > 0 {
            return ScheduleCounts(scheduled: 0, failures: failures)
        }
        return ScheduleCounts(scheduled: scheduled, failures: failures)
    }

    public static func outcome(
        auth: Auth,
        scheduled: Int,
        failures: Int,
        probe: LiveProbe,
        cancel: CancelReport?
    ) -> Outcome {
        let armed = auth == .authorized && failures == 0 && scheduled > 0
        let proven = cancel?.provenClear ?? false
        return Outcome(
            isArmed: armed,
            hasStandingSystemAlarms: hasStandingSystemAlarms(
                isArmed: armed,
                liveCount: probe.count,
                liveCountReliable: probe.reliable,
                cancelProvenClear: proven
            ),
            cancelProvenClear: proven
        )
    }

    public static func hasStandingSystemAlarms(
        isArmed: Bool,
        liveCount: Int,
        liveCountReliable: Bool,
        cancelProvenClear: Bool
    ) -> Bool {
        if isArmed || liveCount > 0 { return true }
        if liveCountReliable { return false }
        // Unreadable set. A proven clear already removed every id we listed.
        return !cancelProvenClear
    }

    /// Notification hard wake is the backup only when a wake is enabled and
    /// AlarmKit is not standing. No enabled wake schedules nothing.
    public static func schedulesHardUserNotificationBackup(
        hasStandingSystemAlarms: Bool,
        enabledCount: Int
    ) -> Bool {
        enabledCount > 0 && !hasStandingSystemAlarms
    }
}
