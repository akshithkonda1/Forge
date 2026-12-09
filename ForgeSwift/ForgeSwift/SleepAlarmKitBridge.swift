import Foundation
import SwiftUI
#if canImport(AlarmKit)
import AlarmKit
#endif
import ForgeCore

#if canImport(AlarmKit)
/// The AlarmKit calls `SleepAlarmKitBridge` makes. The live client forwards to
/// `AlarmManager.shared`. Tests install a fake.
///
/// Names match AlarmKit: `authorizationState`, `requestAuthorization()`,
/// throwing `alarms`, `cancel(id:)`, and `schedule(id:configuration:)`.
/// `alarms` is exposed as ids because `AlarmManager.alarms` returns `[Alarm]`
/// and `Alarm` has no public initializer. `Alarm.id` is `UUID` (`Alarm.ID`).
protocol SleepAlarmManaging: Sendable {
    var authorizationState: AlarmManager.AuthorizationState { get }
    func requestAuthorization() async throws -> AlarmManager.AuthorizationState
    var alarms: [UUID] { get throws }
    func cancel(id: UUID) throws
    func schedule<Metadata: AlarmMetadata>(
        id: UUID,
        configuration: AlarmManager.AlarmConfiguration<Metadata>
    ) async throws
}

struct LiveSleepAlarmManager: SleepAlarmManaging {
    var authorizationState: AlarmManager.AuthorizationState {
        AlarmManager.shared.authorizationState
    }

    func requestAuthorization() async throws -> AlarmManager.AuthorizationState {
        try await AlarmManager.shared.requestAuthorization()
    }

    var alarms: [UUID] {
        get throws {
            try AlarmManager.shared.alarms.map(\.id)
        }
    }

    func cancel(id: UUID) throws {
        try AlarmManager.shared.cancel(id: id)
    }

    func schedule<Metadata: AlarmMetadata>(
        id: UUID,
        configuration: AlarmManager.AlarmConfiguration<Metadata>
    ) async throws {
        _ = try await AlarmManager.shared.schedule(id: id, configuration: configuration)
    }
}
#endif

/// AlarmKit hard-alarm bridge. Fixed system wake first; smart window stays on
/// UserNotifications. Notifications alone are not Wake-tab trust.
enum SleepAlarmKitBridge: Sendable {

    enum Auth: Equatable, Sendable {
        case authorized
        case denied
        case notDetermined
        case unavailable
    }

    struct SyncResult: Equatable, Sendable {
        var auth: Auth
        var scheduled: Int
        var failures: Int
        /// AlarmKit rows still on device after this sync (may be preserved).
        var liveCount: Int
        /// False when `AlarmManager.alarms` threw — treat as standing to avoid
        /// stacking a UN hard wake on an unknown live set.
        var liveCountReliable: Bool

        /// True only when every enabled wake was accepted by AlarmKit.
        var isArmed: Bool { auth == .authorized && failures == 0 && scheduled > 0 }

        /// Skip UN hard duplicates when AlarmKit still holds standing wakes,
        /// or when we could not reliably read the live set.
        var hasStandingSystemAlarms: Bool {
            isArmed || liveCount > 0 || !liveCountReliable
        }

        /// Hard UserNotifications backup for an enabled wake that is not standing.
        func schedulesHardUserNotificationBackup(enabledCount: Int) -> Bool {
            enabledCount > 0 && !hasStandingSystemAlarms
        }
    }

    struct LiveProbe: Equatable, Sendable {
        var count: Int
        var reliable: Bool
    }

    #if canImport(AlarmKit)
    nonisolated(unsafe) static var alarmManager: any SleepAlarmManaging = LiveSleepAlarmManager()
    #endif

    static func authorization() -> Auth {
        #if canImport(AlarmKit)
        switch alarmManager.authorizationState {
        case .authorized: return .authorized
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        @unknown default: return .unavailable
        }
        #else
        return .unavailable
        #endif
    }

    /// Ask on first alarm set / Wake save — not launch splash.
    @discardableResult
    static func requestAuthorizationIfNeeded() async -> Auth {
        #if canImport(AlarmKit)
        let current = authorization()
        if current == .authorized || current == .denied { return current }
        do {
            let state = try await alarmManager.requestAuthorization()
            switch state {
            case .authorized: return .authorized
            case .denied: return .denied
            case .notDetermined: return .notDetermined
            @unknown default: return .unavailable
            }
        } catch {
            return .denied
        }
        #else
        return .unavailable
        #endif
    }

    /// Replace Forge's AlarmKit hard alarms with the enabled set.
    /// `requestAuth` is for Wake save / Wake tab — never the launch splash.
    ///
    /// Rules:
    /// - Silent probe (`requestAuth == false`) never cancels — preserve an
    ///   already-armed morning across launch.
    /// - User-driven sync while denied/unavailable clears stale AlarmKit rows
    ///   so the UN hard path can match the saved wake time (no skipped hard
    ///   notice paired with an outdated system alarm).
    /// - Authorized replace: any partial schedule failure rolls AlarmKit back
    ///   so UserNotifications can own the hard wake without a double ring.
    static func syncHardAlarms(_ alarms: [ForgeAlarm], requestAuth: Bool) async -> SyncResult {
        #if canImport(AlarmKit)
        let auth: Auth
        if requestAuth {
            auth = await requestAuthorizationIfNeeded()
        } else {
            auth = authorization()
        }

        guard auth == .authorized else {
            if requestAuth, auth == .denied || auth == .unavailable {
                // Wake save / Wake tab while system alarm is off: drop stale
                // AlarmKit times so UN hard can schedule the saved clock.
                // Re-read liveCount — cancel is best-effort (`try?`); a failed
                // cancel must keep hasStandingSystemAlarms true so UN hard
                // does not double-ring a wake that is still armed.
                cancelAllTracked(in: alarms)
                return result(auth: auth, scheduled: 0, failures: 0)
            }
            // Silent launch or still-undetermined — keep standing system wakes.
            return result(auth: auth, scheduled: 0, failures: 0)
        }

        let enabled = alarms.filter(\.isEnabled)
        cancelAllTracked(in: alarms)

        var scheduled = 0
        var failures = 0
        for alarm in enabled {
            do {
                try await scheduleHard(alarm)
                scheduled += 1
            } catch {
                failures += 1
                print("SleepAlarmKitBridge: schedule failed for \(alarm.id): \(error.localizedDescription)")
            }
        }

        if failures > 0 {
            // Partial success would leave some AlarmKit hard wakes while the
            // UN path also schedules hard notices — roll back so one path owns it.
            cancelAllTracked(in: alarms)
            return result(auth: .authorized, scheduled: 0, failures: failures)
        }

        if enabled.isEmpty {
            return result(auth: .authorized, scheduled: 0, failures: 0)
        }
        return result(auth: .authorized, scheduled: scheduled, failures: 0)
        #else
        return SyncResult(
            auth: .unavailable,
            scheduled: 0,
            failures: 0,
            liveCount: 0,
            liveCountReliable: true
        )
        #endif
    }

    private static func result(auth: Auth, scheduled: Int, failures: Int) -> SyncResult {
        let probe = liveAlarmProbe()
        return SyncResult(
            auth: auth,
            scheduled: scheduled,
            failures: failures,
            liveCount: probe.count,
            liveCountReliable: probe.reliable
        )
    }

    static func liveAlarmProbe() -> LiveProbe {
        #if canImport(AlarmKit)
        do {
            return LiveProbe(count: try alarmManager.alarms.count, reliable: true)
        } catch {
            // Fail closed on the double-ring side: assume something may still stand.
            return LiveProbe(count: 0, reliable: false)
        }
        #else
        return LiveProbe(count: 0, reliable: true)
        #endif
    }

    static func liveAlarmCount() -> Int {
        liveAlarmProbe().count
    }

    static func cancelAllTracked(in alarms: [ForgeAlarm]) {
        #if canImport(AlarmKit)
        var ids = Set(alarms.map(\.id))
        if let live = try? alarmManager.alarms {
            for existing in live {
                ids.insert(existing)
            }
        }
        for id in ids {
            try? alarmManager.cancel(id: id)
        }
        #endif
    }

    #if canImport(AlarmKit)
    private struct WakeMetadata: AlarmMetadata {
        var label: String
    }

    private static func scheduleHard(_ alarm: ForgeAlarm) async throws {
        let (hour, minute) = SleepWakeEngine.hourMinute(of: alarm.time)
        let weekdays = localeWeekdays(from: alarm.days)
        let schedule = Alarm.Schedule.relative(
            .init(
                time: .init(hour: hour, minute: minute),
                repeats: .weekly(weekdays)
            )
        )

        let title = LocalizedStringResource(stringLiteral: alarm.label)
        // iOS 26.0 still takes stopButton; 26.1+ ignores it and draws system Stop.
        let alert = AlarmPresentation.Alert(
            title: title,
            stopButton: AlarmButton(
                text: LocalizedStringResource(stringLiteral: "I'm up"),
                textColor: .white,
                systemImageName: "checkmark"
            )
        )
        let attributes = AlarmAttributes(
            presentation: AlarmPresentation(alert: alert),
            metadata: WakeMetadata(label: alarm.label),
            tintColor: ForgePalette.violet
        )
        let configuration = AlarmManager.AlarmConfiguration.alarm(
            schedule: schedule,
            attributes: attributes,
            sound: .default
        )
        try await alarmManager.schedule(id: alarm.id, configuration: configuration)
    }

    private static func localeWeekdays(from days: [Int]) -> [Locale.Weekday] {
        let map: [Int: Locale.Weekday] = [
            1: .sunday, 2: .monday, 3: .tuesday, 4: .wednesday,
            5: .thursday, 6: .friday, 7: .saturday
        ]
        let source = days.isEmpty ? Array(1...7) : Array(Set(days)).sorted()
        return source.compactMap { map[$0] }
    }
    #endif
}
