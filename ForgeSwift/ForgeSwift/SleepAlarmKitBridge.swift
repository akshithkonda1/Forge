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

        var isArmed: Bool { auth == .authorized && failures == 0 && scheduled > 0 }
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
            return .denied
        }
        #else
        return .unavailable
        #endif
    }

    /// Replace Forge's AlarmKit hard alarms with the enabled set.
    /// `requestAuth` is for Wake save / Wake tab — never the launch splash.
    static func syncHardAlarms(_ alarms: [ForgeAlarm], requestAuth: Bool) async -> SyncResult {
        #if canImport(AlarmKit)
        let auth: Auth
        if requestAuth {
            auth = await requestAuthorizationIfNeeded()
        } else {
            auth = authorization()
        }
        cancelAllTracked(in: alarms)
        guard auth == .authorized else {
            return SyncResult(auth: auth, scheduled: 0, failures: 0)
        }

        var scheduled = 0
        var failures = 0
        for alarm in alarms where alarm.isEnabled {
            do {
                try await scheduleHard(alarm)
                scheduled += 1
            } catch {
                failures += 1
                print("SleepAlarmKitBridge: schedule failed for \(alarm.id): \(error.localizedDescription)")
            }
        }
        return SyncResult(auth: .authorized, scheduled: scheduled, failures: failures)
        #else
        return SyncResult(auth: .unavailable, scheduled: 0, failures: 0)
        #endif
    }

    static func cancelAllTracked(in alarms: [ForgeAlarm]) {
        #if canImport(AlarmKit)
        for alarm in alarms {
            try? AlarmManager.shared.cancel(id: alarm.id)
        }
        if let live = try? AlarmManager.shared.alarms {
            for existing in live {
                try? AlarmManager.shared.cancel(id: existing.id)
            }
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
