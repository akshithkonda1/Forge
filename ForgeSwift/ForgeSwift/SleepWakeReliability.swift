import AVFoundation
import Foundation
import UserNotifications
import ForgeCore

/// Public Apple APIs this wake path is allowed to use.
///
/// AlarmKit needs no entitlement (do not add `com.apple.developer.alarmkit`).
/// `NSAlarmKitUsageDescription` must be present (`INFOPLIST_KEY_NSAlarmKitUsageDescription`
/// + Info-Add.plist) or the system refuses to schedule. Hard wake uses AlarmKit;
/// smart window uses UserNotifications on top.
///
/// AlarmKit is **-weak_framework** linked and first touched only after
/// `LaunchPromptGate.wakeSyncSettle` via `releaseLaunchGateAndSync`. Hard-linking
/// it made process-start `dyld4::prepare` dominate launch-stability prep_wedge
/// sample 0 (3.00s busy).
enum SleepAlarmAppleAPI: Sendable {
    static var authorizationOptions: UNAuthorizationOptions { [.alert, .sound, .badge] }
    static var interruptionLevel: UNNotificationInterruptionLevel { .timeSensitive }
    static var notificationSound: UNNotificationSound { .default }
    static var playbackSession: ForgePlaybackSession { .alarm }
    static var backgroundAudioMode: String { "audio" }

    /// Minimum repeating interval Apple accepts on `UNTimeIntervalNotificationTrigger`.
    static var failsafePingSeconds: TimeInterval { 60 }
}

/// Armed vs fail-closed. Never a quiet no-op: if the wake cannot fire, the
/// Sleep / Wake tab says so in lifestyle-coach language (not a sleep clinic).
/// System AlarmKit is required for Wake trust — notifications alone are not.
enum SleepAlarmDelivery: Equatable, Sendable {
    case unknown
    /// `systemAlarm` is true only when AlarmKit accepted the hard wake.
    case armed(pending: Int, timeSensitive: Bool, systemAlarm: Bool)
    case notificationsOff
    case quietDelivery
    case scheduleIncomplete(expected: Int, pending: Int)
    case authorizationFailed(String)
    /// AlarmKit denied or unavailable while an enabled wake exists.
    case systemAlarmOff

    var isFailClosed: Bool {
        switch self {
        case .armed(_, _, true): return false
        default: return true
        }
    }

    var needsAttention: Bool {
        if case .armed(_, let timeSensitive, let systemAlarm) = self {
            return !systemAlarm || !timeSensitive
        }
        return isFailClosed
    }

    /// One-line Sleep header / banner. Lifestyle coach, never a medical claim.
    var headline: String {
        switch self {
        case .unknown:
            return "Checking that this wake can actually fire."
        case .armed(_, true, true):
            return "Wake is armed. System alarm stands."
        case .armed(_, false, true):
            return "System alarm is set. Smart window may stay quiet under Focus."
        case .armed(_, _, false):
            return "System alarm is off, so this wake is not reliable yet."
        case .notificationsOff:
            return "Notifications are off — smart window cannot help."
        case .quietDelivery:
            return "Notifications are quiet-delivery only, so smart wake can miss."
        case .scheduleIncomplete:
            return "Wake did not fully schedule. It will not fail quietly."
        case .authorizationFailed:
            return "iPhone refused notification permission. Smart wake cannot fire."
        case .systemAlarmOff:
            return "System alarm permission is off, so this wake is not reliable yet."
        }
    }

    var cue: String {
        switch self {
        case .unknown:
            return "Forge is confirming AlarmKit can deliver the hard alarm."
        case .armed(let pending, true, true):
            if pending == 0 {
                return "Hard wake is a system alarm through Silent and Focus. Smart window is off for this one."
            }
            return "Hard wake is a system alarm. \(pending) smart-window notice\(pending == 1 ? "" : "s") ride on top."
        case .armed(let pending, false, true):
            return "System alarm still rings. \(pending) smart notice\(pending == 1 ? "" : "s") may stay silent — allow Time Sensitive for Forge in Focus."
        case .armed(_, _, false):
            return "Allow Alarms for Forge in Settings, then save the wake again. Notifications alone are not enough."
        case .notificationsOff:
            return "Settings → Notifications → Forge for the smart window. The hard wake still needs AlarmKit."
        case .quietDelivery:
            return "Provisional delivery is too quiet for smart wake. Allow alerts in Settings → Notifications → Forge."
        case .scheduleIncomplete(let expected, let pending):
            return "Expected \(expected) pending wakes, iPhone kept \(pending). Open Wake and save the alarm again."
        case .authorizationFailed(let reason):
            return reason
        case .systemAlarmOff:
            return "Settings → Forge → Alarms. Without system alarm access, Silent and Focus can swallow a notification-only wake."
        }
    }
}

/// Volume ramp, then a piercing backup, then haptics. Repeat strugglers skip
/// the polite climb. Lifestyle framing: harder to sleep through — not a treatment.
enum SleepWakeEscalation: Sendable {
    enum Stage: String, Equatable, Sendable {
        case primary
        case backup
        case insistent
    }

    /// Backup two-tone (A5 + E6). Distinct from every picker sound.
    static let backupFrequencies: (Double, Double) = (880, 1_319.51)

    static func stage(
        elapsed: TimeInterval,
        rampSeconds: Double,
        struggling: Bool
    ) -> Stage {
        let backupAt = struggling ? 8 : max(rampSeconds, 20)
        let insistentAt = struggling ? 20 : backupAt + 25
        if elapsed >= insistentAt { return .insistent }
        if elapsed >= backupAt { return .backup }
        return .primary
    }

    static func hapticCadenceSeconds(stage: Stage, faulted: Bool) -> TimeInterval? {
        if faulted { return 0.9 }
        switch stage {
        case .primary: return nil
        case .backup: return 1.6
        case .insistent: return 1.0
        }
    }

    static func ramp(
        gradualVolume: Bool,
        struggling: Bool,
        selected: VolumeRampCurve
    ) -> VolumeRampCurve {
        if struggling { return .instant }
        if gradualVolume { return selected }
        return .instant
    }
}

/// Why the rising tone is not in the room. Honesty, never a silent `return`.
enum SleepWakeAudioFault: Equatable, Sendable {
    case none
    case sessionActivateFailed
    case engineStartFailed
    case sessionDropped
    case formatUnavailable

    var isFailClosed: Bool { self != .none }

    var coachLine: String {
        switch self {
        case .none:
            return ""
        case .sessionActivateFailed:
            return "The audio session did not activate. Haptic is the backup — this wake will not go quiet."
        case .engineStartFailed:
            return "The wake engine did not start. Haptic is the backup — hold I'm up, then try Test wake."
        case .sessionDropped:
            return "iPhone dropped the audio session mid-wake. Trying again; haptic keeps going until you hold I'm up."
        case .formatUnavailable:
            return "This iPhone could not build the wake tone. Haptic is the backup so the morning still lands."
        }
    }
}

enum SleepAlarmScheduleMath: Sendable {
    /// When AlarmKit owns the hard wake, UserNotifications only carry smart
    /// window + session pings. Without AlarmKit, hard + optional smart remain.
    static func expectedPendingCount(in alarms: [ForgeAlarm], systemAlarmArmed: Bool) -> Int {
        alarms.reduce(0) { sum, alarm in
            guard alarm.isEnabled else { return sum }
            let days = alarm.days.isEmpty ? 7 : Set(alarm.days).count
            if systemAlarmArmed {
                return sum + (alarm.isSmartWake ? days : 0)
            }
            return sum + days * (alarm.isSmartWake ? 2 : 1)
        }
    }

    /// Legacy helper — treats AlarmKit as off (hard + smart UN counts).
    static func expectedPendingCount(in alarms: [ForgeAlarm]) -> Int {
        expectedPendingCount(in: alarms, systemAlarmArmed: false)
    }

    static func isStandingWakeNotification(_ identifier: String) -> Bool {
        guard SleepWakeEngine.isWakeNotification(identifier) else { return false }
        if identifier.contains(".failsafe.") { return false }
        if identifier.contains(".snooze.") { return false }
        if identifier.contains(".live.") { return false }
        return true
    }

    static func delivery(
        authorization: UNAuthorizationStatus,
        timeSensitive: UNNotificationSetting,
        expected: Int,
        pending: Int,
        addFailures: Int,
        authError: String?,
        systemAlarm: SleepAlarmKitBridge.Auth,
        systemScheduled: Int,
        systemFailures: Int,
        enabledAlarmCount: Int
    ) -> SleepAlarmDelivery {
        if enabledAlarmCount > 0 {
            switch systemAlarm {
            case .denied, .unavailable:
                return .systemAlarmOff
            case .notDetermined:
                return .unknown
            case .authorized:
                if systemFailures > 0 || systemScheduled == 0 {
                    return .systemAlarmOff
                }
            }
        }

        if let authError, authorization != .authorized {
            return .authorizationFailed(authError)
        }

        // No enabled wake → vacuously trusted (nothing to fail closed on).
        let systemArmed = enabledAlarmCount == 0
            || (systemAlarm == .authorized && systemFailures == 0 && systemScheduled > 0)

        switch authorization {
        case .denied:
            // Hard wake can still stand on AlarmKit alone.
            if systemArmed && enabledAlarmCount > 0 {
                return .armed(pending: 0, timeSensitive: false, systemAlarm: true)
            }
            return .notificationsOff
        case .provisional, .ephemeral:
            if systemArmed && enabledAlarmCount > 0 {
                return .armed(pending: pending, timeSensitive: false, systemAlarm: true)
            }
            return .quietDelivery
        case .notDetermined:
            if systemArmed && enabledAlarmCount > 0 {
                return .armed(pending: 0, timeSensitive: false, systemAlarm: true)
            }
            return .notificationsOff
        case .authorized:
            break
        @unknown default:
            if systemArmed && enabledAlarmCount > 0 {
                return .armed(pending: pending, timeSensitive: false, systemAlarm: true)
            }
            return .notificationsOff
        }
        if addFailures > 0 || (expected > 0 && pending < expected) {
            return .scheduleIncomplete(expected: expected, pending: pending)
        }
        return .armed(
            pending: pending,
            timeSensitive: timeSensitive != .disabled,
            systemAlarm: systemArmed
        )
    }

    /// Banner state `SleepAlarmScheduler.arm` stores after `syncHardAlarms`.
    /// A failed live read is not armed: the schedule counts are not trusted.
    static func delivery(
        kit: SleepAlarmKitBridge.SyncResult,
        enabledAlarmCount: Int,
        authorization: UNAuthorizationStatus,
        timeSensitive: UNNotificationSetting,
        expected: Int,
        pending: Int,
        addFailures: Int
    ) -> SleepAlarmDelivery {
        let readFailed = !kit.liveCountReliable && enabledAlarmCount > 0
        return delivery(
            authorization: authorization,
            timeSensitive: timeSensitive,
            expected: expected,
            pending: pending,
            addFailures: addFailures,
            authError: nil,
            systemAlarm: kit.auth,
            systemScheduled: readFailed ? 0 : kit.scheduled,
            systemFailures: readFailed ? max(kit.failures, 1) : kit.failures,
            enabledAlarmCount: enabledAlarmCount
        )
    }

    /// Back-compat overload used by older tests (AlarmKit treated as unknown/off).
    static func delivery(
        authorization: UNAuthorizationStatus,
        timeSensitive: UNNotificationSetting,
        expected: Int,
        pending: Int,
        addFailures: Int,
        authError: String?
    ) -> SleepAlarmDelivery {
        delivery(
            authorization: authorization,
            timeSensitive: timeSensitive,
            expected: expected,
            pending: pending,
            addFailures: addFailures,
            authError: authError,
            systemAlarm: .unavailable,
            systemScheduled: 0,
            systemFailures: 0,
            enabledAlarmCount: 0
        )
    }
}
