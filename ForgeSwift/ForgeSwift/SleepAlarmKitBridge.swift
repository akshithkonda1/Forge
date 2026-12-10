import Foundation
import SwiftUI
#if canImport(AlarmKit)
import AlarmKit
#endif
import ForgeCore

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
        /// False when `AlarmManager.alarms` threw. An unreadable set still
        /// counts as standing unless this sync proved the cancel cleared it.
        var liveCountReliable: Bool
        /// True when this sync listed every live id and every cancel returned.
        var cancelProvenClear: Bool = false

        /// True only when every enabled wake was accepted by AlarmKit.
        var isArmed: Bool { auth == .authorized && failures == 0 && scheduled > 0 }

        /// Skip UN hard duplicates when AlarmKit still holds standing wakes,
        /// or when we could not reliably read the live set and did not prove
        /// the cancel emptied it.
        var hasStandingSystemAlarms: Bool {
            SleepAlarmKitSyncPolicy.hasStandingSystemAlarms(
                isArmed: isArmed,
                liveCount: liveCount,
                liveCountReliable: liveCountReliable,
                cancelProvenClear: cancelProvenClear
            )
        }
    }

    struct LiveProbe: Equatable, Sendable {
        var count: Int
        var reliable: Bool
    }

    static func authorization() -> Auth {
        #if canImport(AlarmKit)
        switch AlarmManager.shared.authorizationState {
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
            let state = try await AlarmManager.shared.requestAuthorization()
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
    /// Rules (`SleepAlarmKitSyncPolicy`):
    /// - Not authorized, except a user-driven denied/unavailable save: do not
    ///   cancel. A silent probe keeps an already-armed morning.
    /// - User-driven denied/unavailable clears stale AlarmKit rows so the
    ///   notification hard path can match the saved clock.
    /// - Authorized sync, including silent launch, replaces the schedule so a
    ///   changed time is not left on yesterday's clock. A partial schedule
    ///   rolls AlarmKit back.
    /// - A cancel that listed every live id and cancelled each one is a proven
    ///   clear. A later thrown read does not suppress the notification backup.
    ///   A cancel that could not list the set, or that threw, still counts as
    ///   standing so a notification is not stacked on an alarm we cannot see.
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
            return LiveProbe(count: try AlarmManager.shared.alarms.count, reliable: true)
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

    @discardableResult
    static func cancelAllTracked(in alarms: [ForgeAlarm]) -> SleepAlarmKitSyncPolicy.CancelReport {
        #if canImport(AlarmKit)
        var ids = Set(alarms.map(\.id))
        var listed = false
        do {
            let live = try AlarmManager.shared.alarms
            listed = true
            for existing in live {
                ids.insert(existing.id)
            }
        } catch {
            listed = false
        }
        var failures = 0
        for id in ids {
            do {
                try AlarmManager.shared.cancel(id: id)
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
            tintColor: ForgePalette.violet
        )
        let configuration = AlarmManager.AlarmConfiguration.alarm(
            schedule: schedule,
            attributes: attributes,
            sound: .default
        )
        _ = try await AlarmManager.shared.schedule(id: alarm.id, configuration: configuration)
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
