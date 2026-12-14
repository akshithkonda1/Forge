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
        /// False when `AlarmManager.alarms` threw. An unreliable read is not
        /// standing, so the UserNotifications hard wake is still scheduled.
        var liveCountReliable: Bool
        /// True when this sync listed every live id and every cancel returned.
        var cancelProvenClear: Bool = false

        /// True only when AlarmKit accepted every enabled wake and the live read succeeded.
        var isArmed: Bool {
            auth == .authorized && failures == 0 && scheduled > 0 && liveCountReliable
        }

        /// Skip the UN hard backup only when a reliable read shows a standing wake.
        /// A failed read is not standing.
        var hasStandingSystemAlarms: Bool {
            guard liveCountReliable else { return false }
            return isArmed || liveCount > 0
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
            // A thrown prompt is not a denial. `.denied` would clear standing wakes.
            return bridgeAuth(
                SleepAlarmKitSyncPolicy.authAfterFailedPrompt(policyAuth(authorization()))
            )
        }
        #else
        return .unavailable
        #endif
    }

    /// Replace Forge's AlarmKit hard alarms with the enabled set.
    /// `requestAuth` is for Wake save / Wake tab — never the launch splash.
    ///
    /// Rules:
    /// - Not authorized, and not a user-driven denied/unavailable save: do not cancel.
    /// - Any cancel touches only ids Forge persisted. The live `AlarmManager.alarms`
    ///   set is never unioned in, including on an authorized silent launch sync.
    /// - User-driven sync while denied/unavailable clears Forge's persisted ids
    ///   so the UN hard path can match the saved wake time.
    /// - Authorized replace: any partial schedule failure rolls Forge's ids back
    ///   so UserNotifications can own the hard wake without a double ring.
    static func syncHardAlarms(_ alarms: [ForgeAlarm], requestAuth: Bool) async -> SyncResult {
        #if canImport(AlarmKit)
        let auth: Auth
        if requestAuth {
            auth = await requestAuthorizationIfNeeded()
        } else {
            auth = authorization()
        }

        switch SleepAlarmKitSyncPolicy.phase(requestAuth: requestAuth, auth: policyAuth(auth)) {
        case .preserve:
            return result(auth: auth, scheduled: 0, failures: 0, cancel: nil)
        case .clear:
            let cancel = cancelAllTracked(in: alarms)
            return result(auth: auth, scheduled: 0, failures: 0, cancel: cancel)
        case .replace:
            let cleared = cancelAllTracked(in: alarms)
            let enabled = alarms.filter(\.isEnabled)
            // Render the chosen tones first, so the system alarm rings them
            // rather than the iPhone default.
            await SleepWakeToneLibrary.prepare(for: alarms)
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
            let counts = SleepAlarmKitSyncPolicy.scheduleCountsAfterAttempt(
                scheduled: scheduled,
                failures: failures
            )
            if counts.failures > 0 {
                let rollback = cancelAllTracked(in: alarms)
                return result(
                    auth: .authorized,
                    scheduled: counts.scheduled,
                    failures: counts.failures,
                    cancel: rollback
                )
            }
            return result(
                auth: .authorized,
                scheduled: counts.scheduled,
                failures: counts.failures,
                cancel: cleared
            )
        }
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

    private static func result(
        auth: Auth,
        scheduled: Int,
        failures: Int,
        cancel: SleepAlarmKitSyncPolicy.CancelReport?
    ) -> SyncResult {
        let probe = liveAlarmProbe()
        let outcome = SleepAlarmKitSyncPolicy.outcome(
            auth: policyAuth(auth),
            scheduled: scheduled,
            failures: failures,
            probe: .init(count: probe.count, reliable: probe.reliable),
            cancel: cancel
        )
        return SyncResult(
            auth: auth,
            scheduled: scheduled,
            failures: failures,
            liveCount: probe.count,
            liveCountReliable: probe.reliable,
            cancelProvenClear: outcome.cancelProvenClear
        )
    }

    private static func policyAuth(_ auth: Auth) -> SleepAlarmKitSyncPolicy.Auth {
        switch auth {
        case .authorized: return .authorized
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        case .unavailable: return .unavailable
        }
    }

    private static func bridgeAuth(_ auth: SleepAlarmKitSyncPolicy.Auth) -> Auth {
        switch auth {
        case .authorized: return .authorized
        case .denied: return .denied
        case .notDetermined: return .notDetermined
        case .unavailable: return .unavailable
        }
    }

    static func liveAlarmProbe() -> LiveProbe {
        #if canImport(AlarmKit)
        do {
            return LiveProbe(count: try alarmManager.alarms.count, reliable: true)
        } catch {
            // A failed read is not a standing alarm. The UN hard backup stays scheduled.
            return LiveProbe(count: 0, reliable: false)
        }
        #else
        return LiveProbe(count: 0, reliable: true)
        #endif
    }

    static func liveAlarmCount() -> Int {
        liveAlarmProbe().count
    }

    @discardableResult
    static func cancelAllTracked(in alarms: [ForgeAlarm]) -> SleepAlarmKitSyncPolicy.CancelReport {
        #if canImport(AlarmKit)
        // Only Forge's own wakes are cancelled. A live alarm Forge does not
        // track survives the sync (SleepAlarmKitSyncTests). The live list is
        // still read: a failed read means the clear is not proven.
        let ids = Set(alarms.map(\.id))
        let listed = (try? alarmManager.alarms) != nil
        var failures = 0
        for id in ids {
            do {
                try alarmManager.cancel(id: id)
            } catch {
                failures += 1
            }
        }
        return .init(listedLiveIDs: listed, cancelFailures: failures)
        #else
        return .init(listedLiveIDs: false, cancelFailures: 0)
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
            tintColor: ForgePalette.aurora
        )
        // The chosen tone from Library/Sounds. Missing file: the iPhone default.
        let configuration: AlarmManager.AlarmConfiguration<WakeMetadata>
        if let soundName = SleepWakeToneLibrary.alertSoundName(for: alarm) {
            configuration = .alarm(schedule: schedule, attributes: attributes, sound: .named(soundName))
        } else {
            configuration = .alarm(schedule: schedule, attributes: attributes, sound: .default)
        }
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
