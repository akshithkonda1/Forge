import XCTest
@testable import ForgeSwift
import ForgeCore
import UserNotifications

final class SleepWakeEngineTests: XCTestCase {

    private var calendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    func testDisabledAlarmNeverFires() {
        var alarm = weekdayAlarm(hour: 7, minute: 0)
        alarm.isEnabled = false
        XCTAssertNil(SleepWakeEngine.nextHardFire(alarm: alarm, now: date(2026, 9, 3, 6, 0), calendar: calendar))
    }

    func testEmptyDaysMeansEveryDay() {
        var alarm = weekdayAlarm(hour: 8, minute: 0)
        alarm.days = []
        let thursday = date(2026, 9, 3, 9, 0) // Thursday
        let fire = SleepWakeEngine.nextHardFire(alarm: alarm, now: thursday, calendar: calendar)
        XCTAssertEqual(calendar.component(.weekday, from: fire!), 6) // Friday
        XCTAssertEqual(calendar.component(.hour, from: fire!), 8)
    }

    func testWeekdayAlarmSkipsWeekend() {
        let alarm = weekdayAlarm(hour: 7, minute: 0)
        let saturday = date(2026, 9, 5, 10, 0)
        let fire = SleepWakeEngine.nextHardFire(alarm: alarm, now: saturday, calendar: calendar)!
        XCTAssertEqual(calendar.component(.weekday, from: fire), 2) // Monday
        XCTAssertEqual(calendar.component(.hour, from: fire), 7)
        XCTAssertEqual(calendar.component(.day, from: fire), 7)
    }

    func testNextAlarmPicksTheSoonestEnabled() {
        let late = weekdayAlarm(hour: 8, minute: 0)
        var early = weekdayAlarm(hour: 6, minute: 30)
        early.id = UUID()
        var off = weekdayAlarm(hour: 6, minute: 0)
        off.id = UUID()
        off.isEnabled = false
        let now = date(2026, 9, 3, 5, 0)
        let next = SleepWakeEngine.nextAlarm(in: [late, early, off], now: now, calendar: calendar)
        XCTAssertEqual(next?.id, early.id)
    }

    func testSmartWakeLeadAndMidnightWrap() {
        let hard = date(2026, 9, 4, 0, 15)
        let smart = SleepWakeEngine.smartWakeFire(hard: hard, windowMinutes: 30)
        XCTAssertEqual(calendar.component(.hour, from: smart), 23)
        XCTAssertEqual(calendar.component(.minute, from: smart), 45)
        XCTAssertEqual(calendar.component(.day, from: smart), 3)

        let clock = SleepWakeEngine.repeatingSmartClock(
            weekday: 5, // Thursday 00:15 → Wednesday 23:45
            hour: 0,
            minute: 15,
            windowMinutes: 30,
            now: date(2026, 9, 3, 12, 0),
            calendar: calendar
        )
        XCTAssertEqual(clock.weekday, 4)
        XCTAssertEqual(clock.hour, 23)
        XCTAssertEqual(clock.minute, 45)
    }

    func testSameDaySmartClockDoesNotChangeWeekday() {
        let clock = SleepWakeEngine.repeatingSmartClock(
            weekday: 2,
            hour: 7,
            minute: 0,
            windowMinutes: 30,
            now: date(2026, 9, 7, 12, 0), // Monday
            calendar: calendar
        )
        XCTAssertEqual(clock.weekday, 2)
        XCTAssertEqual(clock.hour, 6)
        XCTAssertEqual(clock.minute, 30)
    }

    func testNotificationIdsStayInWakeNamespace() {
        let id = UUID()
        XCTAssertTrue(SleepWakeEngine.isWakeNotification(SleepWakeEngine.hardNotificationId(for: id)))
        XCTAssertTrue(SleepWakeEngine.isWakeNotification(SleepWakeEngine.smartNotificationId(for: id)))
        XCTAssertTrue(SleepWakeEngine.isWakeNotification(SleepWakeEngine.snoozeNotificationId(for: id)))
        XCTAssertTrue(SleepWakeEngine.isWakeNotification(SleepWakeEngine.failsafeNotificationId(for: id)))
        XCTAssertFalse(SleepWakeEngine.isWakeNotification("forge.weekly.aria"))
        XCTAssertTrue(SleepWakeEngine.canSnooze(count: 0))
        XCTAssertTrue(SleepWakeEngine.canSnooze(count: 1))
        XCTAssertFalse(SleepWakeEngine.canSnooze(count: 2))
        XCTAssertFalse(
            SleepAlarmScheduleMath.isStandingWakeNotification(
                SleepWakeEngine.failsafeNotificationId(for: id)
            )
        )
        XCTAssertFalse(
            SleepAlarmScheduleMath.isStandingWakeNotification(
                SleepWakeEngine.snoozeNotificationId(for: id)
            )
        )
        XCTAssertTrue(
            SleepAlarmScheduleMath.isStandingWakeNotification(
                SleepWakeEngine.hardNotificationId(for: id) + ".2"
            )
        )
    }

    func testCoachPhasesAndMissingSleepCopy() {
        let alarm = weekdayAlarm(hour: 7, minute: 0)
        let waiting = SleepWakeCoach.make(
            alarms: [alarm],
            now: date(2026, 9, 3, 10, 0),
            calendar: calendar
        )
        XCTAssertEqual(waiting.phase, .waiting)
        XCTAssertEqual(calendar.component(.hour, from: waiting.hardFire!), 7)

        let approaching = SleepWakeCoach.make(
            alarms: [alarm],
            now: date(2026, 9, 4, 6, 0),
            calendar: calendar
        )
        XCTAssertEqual(approaching.phase, .approaching)
        XCTAssertEqual(approaching.minutesUntilHard, 60)

        let window = SleepWakeCoach.make(
            alarms: [alarm],
            now: date(2026, 9, 4, 6, 40),
            calendar: calendar
        )
        XCTAssertEqual(window.phase, .windowOpen)

        let due = SleepWakeCoach.make(
            alarms: [alarm],
            now: date(2026, 9, 4, 7, 0),
            calendar: calendar
        )
        XCTAssertEqual(due.phase, .due)
        XCTAssertTrue(due.ariaPrompt.localizedCaseInsensitiveContains("unavailable"))
    }

    func testMorningPromptUsesScoreWhenPresent() {
        let prompt = SleepWakeCoach.morningPrompt(sleepScore: 82, lastNightHours: 7.4)
        XCTAssertTrue(prompt.contains("82"))
        XCTAssertFalse(prompt.localizedCaseInsensitiveContains("unavailable"))
    }

    func testCountdownLabel() {
        let now = date(2026, 9, 3, 6, 0)
        XCTAssertEqual(
            SleepWakeEngine.countdownLabel(until: date(2026, 9, 3, 6, 20), now: now),
            "in 20 min"
        )
        XCTAssertEqual(
            SleepWakeEngine.countdownLabel(until: date(2026, 9, 3, 8, 15), now: now),
            "in 2h 15m"
        )
    }

    func testCoachUsesExplicitAdaptiveWindow() {
        var alarm = weekdayAlarm(hour: 7, minute: 0)
        alarm.isSmartWake = true
        alarm.smartWakeWindow = 15
        let coach = SleepWakeCoach.make(
            alarms: [alarm],
            now: date(2026, 9, 3, 10, 0),
            calendar: calendar,
            smartWindowMinutes: 45
        )
        XCTAssertEqual(calendar.component(.hour, from: coach.smartFire!), 6)
        XCTAssertEqual(calendar.component(.minute, from: coach.smartFire!), 15)
    }

    @MainActor
    func testComputeSmartAlarmWindowDelegatesToCoreMath() {
        let minutes = HealthKitSleepService.shared.computeSmartAlarmWindow(
            baseWindow: 30,
            recentScore: 60,
            debt: 0,
            chronotype: .bear,
            struggleAverageSnoozes: 0
        )
        XCTAssertEqual(minutes, 45)
        let lion = HealthKitSleepService.shared.computeSmartAlarmWindow(
            baseWindow: 30,
            recentScore: 90,
            debt: 0,
            chronotype: .lion,
            struggleAverageSnoozes: 0
        )
        XCTAssertEqual(lion, 15)
    }

    func testSoundLibraryHasNamedBedsNotJustBrown() {
        XCTAssertEqual(SleepSoundKind.allCases.count, 16)
        XCTAssertEqual(
            Set(SleepSoundKind.tonightPicks),
            [.cafe, .brown, .white, .lofi]
        )
        XCTAssertEqual(SleepSoundKind.cafe.displayName, "Café")
        XCTAssertEqual(SleepSoundKind.white.displayName, "White Noise")
        XCTAssertEqual(SleepSoundKind.lofi.displayName, "Lo-Fi Beats")
        XCTAssertEqual(SleepSoundKind.brown.category, .noise)
        XCTAssertEqual(SleepSoundKind.cafe.category, .ambient)
        XCTAssertEqual(SleepSoundKind.lofi.category, .focus)
        XCTAssertEqual(SleepSoundKind.rain.category, .nature)
        for kind in SleepSoundKind.allCases {
            XCTAssertFalse(kind.displayName.isEmpty, kind.rawValue)
            XCTAssertFalse(kind.blurb.isEmpty, kind.rawValue)
            XCTAssertFalse(kind.icon.isEmpty, kind.rawValue)
        }
        XCTAssertEqual(allSleepSounds.count, SleepSoundKind.allCases.count)
        XCTAssertEqual(Set(SleepSoundKind.allCases.map(\.category)), Set(SleepSoundCategory.allCases))
        XCTAssertEqual(SleepSoundKind.storageKey, "forge.sleep.sound.kind.v1")
    }

    func testSoundscapeSamplesStayInUnitRange() {
        for kind in SleepSoundKind.allCases {
            var dsp = SoundscapeDSP()
            dsp.reset(kind: kind)
            for _ in 0..<2_048 {
                let sample = dsp.nextSample()
                XCTAssertGreaterThanOrEqual(sample, -1, kind.rawValue)
                XCTAssertLessThanOrEqual(sample, 1, kind.rawValue)
            }
        }
    }

    func testSoundscapeIsDeterministicForAKind() {
        var a = SoundscapeDSP()
        a.reset(kind: .lofi)
        var b = SoundscapeDSP()
        b.reset(kind: .lofi)
        let left = (0..<256).map { _ in a.nextSample() }
        let right = (0..<256).map { _ in b.nextSample() }
        XCTAssertEqual(left, right)
    }

    func testRendererMatchesDirectDSP() {
        var dsp = SoundscapeDSP()
        dsp.reset(kind: .brown)
        let renderer = SoundscapeRenderer()
        renderer.reset(kind: .brown)
        var buffer = [Float](repeating: 0, count: 128)
        buffer.withUnsafeMutableBufferPointer { ptr in
            renderer.render(into: ptr.baseAddress!, frames: 128)
        }
        let expected = (0..<128).map { _ in dsp.nextSample() }
        XCTAssertEqual(buffer, expected)
    }

    func testMixerVolumeRampActuallyClimbs() {
        XCTAssertEqual(SleepVolumeRamp.gain(elapsed: 0, seconds: 0.4), 1)
        XCTAssertEqual(SleepVolumeRamp.gain(elapsed: 0, seconds: 60), 0)
        let mid = SleepVolumeRamp.gain(elapsed: 30, seconds: 60)
        XCTAssertGreaterThan(mid, 0.4)
        XCTAssertLessThan(mid, 0.7)
        XCTAssertEqual(SleepVolumeRamp.gain(elapsed: 60, seconds: 60), 1)
        XCTAssertEqual(SleepVolumeRamp.gain(elapsed: 240, seconds: 240), 1)
        XCTAssertEqual(VolumeRampCurve.deep.rampSeconds, 120)
        XCTAssertEqual(VolumeRampCurve.superDeep.rampSeconds, 240)
        XCTAssertTrue(SleepVolumeRamp.appliesMixerRamp(.gradual))
        XCTAssertFalse(SleepVolumeRamp.appliesMixerRamp(.instant))
    }

    func testMixTimerUntilStopAndPlaylists() {
        XCTAssertEqual(SleepMixTimer.label(0), "Until stop")
        XCTAssertEqual(SleepMixTimer.label(120), "2h")
        XCTAssertTrue(SleepMixTimer.options.contains(0))
        XCTAssertTrue(AlarmSoundOption.allCases.contains(.radarSweep))
        XCTAssertTrue(AlarmSoundOption.allCases.contains(.crystalRise))
        XCTAssertNotEqual(AlarmSoundOption.radarSweep.wakeFrequencies.0, AlarmSoundOption.gentleRise.wakeFrequencies.0)
    }

    func testWakeToneRampsFromSilence() {
        var dsp = WakeToneDSP()
        dsp.reset(rampSeconds: 1, sound: .gentleRise)
        XCTAssertLessThan(abs(dsp.nextSample()), 0.01)
    }

    func testBackupToneIsLouderAndDistinctFromPickerSounds() {
        XCTAssertNotEqual(
            SleepWakeEscalation.backupFrequencies.0,
            AlarmSoundOption.gentleRise.wakeFrequencies.0
        )
        XCTAssertNotEqual(
            SleepWakeEscalation.backupFrequencies.0,
            AlarmSoundOption.tibetanBell.wakeFrequencies.0
        )
        var dsp = WakeToneDSP()
        dsp.reset(rampSeconds: 60, sound: .gentleRise)
        let quiet = abs(dsp.nextSample())
        dsp.escalateToBackup()
        var peak: Float = 0
        for _ in 0..<2_048 {
            peak = max(peak, abs(dsp.nextSample()))
        }
        XCTAssertGreaterThan(peak, quiet)
        XCTAssertGreaterThan(peak, 0.2)
        XCTAssertLessThanOrEqual(peak, 1)
    }

    func testHeavySleeperEscalationSkipsThePoliteClimb() {
        XCTAssertEqual(
            SleepWakeEscalation.ramp(gradualVolume: true, struggling: true, selected: .gradual),
            .instant
        )
        XCTAssertEqual(
            SleepWakeEscalation.ramp(gradualVolume: true, struggling: false, selected: .gentle),
            .gentle
        )
        XCTAssertEqual(
            SleepWakeEscalation.stage(elapsed: 0, rampSeconds: 60, struggling: false),
            .primary
        )
        XCTAssertEqual(
            SleepWakeEscalation.stage(elapsed: 20, rampSeconds: 15, struggling: false),
            .backup
        )
        XCTAssertEqual(
            SleepWakeEscalation.stage(elapsed: 8, rampSeconds: 60, struggling: true),
            .backup
        )
        XCTAssertEqual(
            SleepWakeEscalation.stage(elapsed: 20, rampSeconds: 60, struggling: true),
            .insistent
        )
        XCTAssertNil(SleepWakeEscalation.hapticCadenceSeconds(stage: .primary, faulted: false))
        XCTAssertEqual(SleepWakeEscalation.hapticCadenceSeconds(stage: .primary, faulted: true), 0.9)
        XCTAssertEqual(SleepWakeEscalation.hapticCadenceSeconds(stage: .insistent, faulted: false), 1.0)
    }

    func testDeliveryFailClosesWhenNotificationsCannotWake() {
        XCTAssertEqual(
            SleepAlarmScheduleMath.delivery(
                authorization: .denied,
                timeSensitive: .enabled,
                expected: 5,
                pending: 0,
                addFailures: 0,
                authError: nil
            ),
            .notificationsOff
        )
        XCTAssertEqual(
            SleepAlarmScheduleMath.delivery(
                authorization: .provisional,
                timeSensitive: .enabled,
                expected: 5,
                pending: 5,
                addFailures: 0,
                authError: nil
            ),
            .quietDelivery
        )
        XCTAssertTrue(
            SleepAlarmScheduleMath.delivery(
                authorization: .authorized,
                timeSensitive: .enabled,
                expected: 7,
                pending: 2,
                addFailures: 0,
                authError: nil
            ).isFailClosed
        )
        let armed = SleepAlarmScheduleMath.delivery(
            authorization: .authorized,
            timeSensitive: .enabled,
            expected: 7,
            pending: 7,
            addFailures: 0,
            authError: nil
        )
        XCTAssertEqual(armed, .armed(pending: 7, timeSensitive: true, systemAlarm: true))
        XCTAssertFalse(armed.isFailClosed)
        let focus = SleepAlarmScheduleMath.delivery(
            authorization: .authorized,
            timeSensitive: .disabled,
            expected: 7,
            pending: 7,
            addFailures: 0,
            authError: nil
        )
        XCTAssertEqual(focus, .armed(pending: 7, timeSensitive: false, systemAlarm: true))
        XCTAssertTrue(focus.needsAttention)
        XCTAssertFalse(focus.isFailClosed)
    }

    func testExpectedPendingCountCountsHardAndSmartWeekdays() {
        var weekdays = weekdayAlarm(hour: 7, minute: 0)
        weekdays.isSmartWake = false
        XCTAssertEqual(SleepAlarmScheduleMath.expectedPendingCount(in: [weekdays]), 5)
        weekdays.isSmartWake = true
        XCTAssertEqual(SleepAlarmScheduleMath.expectedPendingCount(in: [weekdays]), 10)
        XCTAssertEqual(
            SleepAlarmScheduleMath.expectedPendingCount(in: [weekdays], systemAlarmArmed: true),
            5,
            "AlarmKit owns hard wake — UN only carries smart window"
        )
        weekdays.isEnabled = false
        XCTAssertEqual(SleepAlarmScheduleMath.expectedPendingCount(in: [weekdays]), 0)
        var everyday = weekdayAlarm(hour: 8, minute: 0)
        everyday.days = []
        everyday.isSmartWake = false
        XCTAssertEqual(SleepAlarmScheduleMath.expectedPendingCount(in: [everyday]), 7)
    }

    func testSystemAlarmDeniedFailClosesEvenIfNotificationsArmed() {
        let denied = SleepAlarmScheduleMath.delivery(
            authorization: .authorized,
            timeSensitive: .enabled,
            expected: 5,
            pending: 5,
            addFailures: 0,
            authError: nil,
            systemAlarm: .denied,
            systemScheduled: 0,
            systemFailures: 0,
            enabledAlarmCount: 1
        )
        XCTAssertEqual(denied, .systemAlarmOff)
        XCTAssertTrue(denied.isFailClosed)
        XCTAssertTrue(denied.needsAttention)
    }

    func testPartialSystemScheduleFailClosesAndIsNotArmed() {
        // Bridge rolls AlarmKit back on partial failure (scheduled → 0).
        let partial = SleepAlarmScheduleMath.delivery(
            authorization: .authorized,
            timeSensitive: .enabled,
            expected: 5,
            pending: 5,
            addFailures: 0,
            authError: nil,
            systemAlarm: .authorized,
            systemScheduled: 0,
            systemFailures: 2,
            enabledAlarmCount: 2
        )
        XCTAssertEqual(partial, .systemAlarmOff)
        XCTAssertTrue(partial.isFailClosed)
        XCTAssertFalse(
            SleepAlarmKitBridge.SyncResult(
                auth: .authorized, scheduled: 0, failures: 2, liveCount: 0, liveCountReliable: true
            ).isArmed
        )
        XCTAssertTrue(
            SleepAlarmKitBridge.SyncResult(
                auth: .authorized, scheduled: 2, failures: 0, liveCount: 2, liveCountReliable: true
            ).isArmed
        )
        // Preserved AlarmKit rows (silent probe) must still suppress UN hard duplicates.
        XCTAssertTrue(
            SleepAlarmKitBridge.SyncResult(
                auth: .notDetermined, scheduled: 0, failures: 0, liveCount: 1, liveCountReliable: true
            ).hasStandingSystemAlarms
        )
        // User-driven denied path: only skip UN hard when cancel left zero live rows.
        XCTAssertFalse(
            SleepAlarmKitBridge.SyncResult(
                auth: .denied, scheduled: 0, failures: 0, liveCount: 0, liveCountReliable: true
            ).hasStandingSystemAlarms
        )
        // Failed cancel must still suppress UN hard (liveCount re-read > 0).
        XCTAssertTrue(
            SleepAlarmKitBridge.SyncResult(
                auth: .denied, scheduled: 0, failures: 0, liveCount: 1, liveCountReliable: true
            ).hasStandingSystemAlarms
        )
        // An unreliable AlarmManager.alarms read is not standing, so the hard
        // UserNotifications backup is not skipped.
        XCTAssertFalse(
            SleepAlarmKitBridge.SyncResult(
                auth: .denied, scheduled: 0, failures: 0, liveCount: 0, liveCountReliable: false
            ).hasStandingSystemAlarms
        )
        // A cancel that listed every id and succeeded is not standing when the
        // follow-up read throws. The notification hard backup has to fire.
        XCTAssertFalse(
            SleepAlarmKitBridge.SyncResult(
                auth: .denied,
                scheduled: 0,
                failures: 0,
                liveCount: 0,
                liveCountReliable: false,
                cancelProvenClear: true
            ).hasStandingSystemAlarms
        )
    }

    func testWakeSyncUsesTheSharedAlarmPolicy() {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let bridge = (try? String(
            contentsOf: root.appendingPathComponent("ForgeSwift/SleepAlarmKitBridge.swift"),
            encoding: .utf8
        )) ?? ""
        XCTAssertTrue(bridge.contains("SleepAlarmKitSyncPolicy.phase"))
        XCTAssertTrue(bridge.contains("SleepAlarmKitSyncPolicy.authAfterFailedPrompt"))
        XCTAssertTrue(bridge.contains("scheduleCountsAfterAttempt"))
        XCTAssertFalse(
            bridge.contains("catch {\n            return .denied"),
            "A thrown authorization prompt must not be reported as denied"
        )
        let scheduler = (try? String(
            contentsOf: root.appendingPathComponent("ForgeSwift/SleepAlarmTab.swift"),
            encoding: .utf8
        )) ?? ""
        XCTAssertTrue(scheduler.contains("schedulesHardUserNotificationBackup"))
        XCTAssertTrue(scheduler.contains("allowsLaunchDeferredWork"))
    }

    func testWakeUsesPublicAPIsAlreadyInTheForgeTree() {
        XCTAssertFalse(SleepAlarmAppleAPI.authorizationOptions.contains(.criticalAlert))
        XCTAssertTrue(SleepAlarmAppleAPI.authorizationOptions.contains(.alert))
        XCTAssertTrue(SleepAlarmAppleAPI.authorizationOptions.contains(.sound))
        XCTAssertTrue(SleepAlarmAppleAPI.authorizationOptions.contains(.badge))
        XCTAssertEqual(SleepAlarmAppleAPI.interruptionLevel, .timeSensitive)
        XCTAssertEqual(SleepAlarmAppleAPI.failsafePingSeconds, 60)
        XCTAssertEqual(SleepAlarmAppleAPI.playbackSession, .alarm)
        XCTAssertEqual(SleepAlarmAppleAPI.backgroundAudioMode, "audio")

        let info = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift/Info-Add.plist")
        let text = (try? String(contentsOf: info, encoding: .utf8)) ?? ""
        XCTAssertTrue(text.contains("<string>audio</string>"), "Wake tone needs UIBackgroundModes audio")
        XCTAssertTrue(text.contains("NSAlarmKitUsageDescription"), "AlarmKit requires usage description")
        XCTAssertFalse(text.contains("critical-alerts"))
        let entitlements = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift/ForgeSwift.entitlements")
        let entitlementText = (try? String(contentsOf: entitlements, encoding: .utf8)) ?? ""
        XCTAssertFalse(entitlementText.contains("alarmkit"))
        XCTAssertFalse(entitlementText.contains("critical-alerts"))
        XCTAssertTrue(entitlementText.contains("healthkit"))
        let pbx = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("ForgeSwift.xcodeproj/project.pbxproj")
        let pbxText = (try? String(contentsOf: pbx, encoding: .utf8)) ?? ""
        XCTAssertTrue(
            pbxText.contains("-weak_framework") && pbxText.contains("AlarmKit"),
            "AlarmKit must stay weak-linked so process-start dyld stays under the launch gate"
        )
        XCTAssertEqual(LaunchPromptGate.wakeSyncSettle, 40)
        XCTAssertEqual(LaunchPromptGate.lifeIngestSettle, 30)
    }

    func testReliabilityCopyStaysLifestyleNotClinical() {
        let lines = [
            SleepAlarmDelivery.notificationsOff.headline,
            SleepAlarmDelivery.notificationsOff.cue,
            SleepAlarmDelivery.quietDelivery.headline,
            SleepWakeAudioFault.sessionDropped.coachLine,
            SleepWakeAudioFault.sessionActivateFailed.coachLine,
            SleepAlarmDelivery.armed(pending: 5, timeSensitive: true, systemAlarm: true).cue,
            SleepAlarmDelivery.systemAlarmOff.headline,
            SleepAlarmDelivery.systemAlarmOff.cue
        ]
        for line in lines {
            let lower = line.lowercased()
            XCTAssertFalse(lower.contains("insomnia"), line)
            XCTAssertFalse(lower.contains("treat"), line)
            XCTAssertFalse(lower.contains("diagnos"), line)
            XCTAssertFalse(lower.contains("medical"), line)
            XCTAssertFalse(lower.contains("disorder"), line)
        }
    }

    func testAlarmSoundsHaveDistinctWakeFrequencies() {
        XCTAssertNotEqual(
            AlarmSoundOption.gentleRise.wakeFrequencies.0,
            AlarmSoundOption.tibetanBell.wakeFrequencies.0
        )
        var dsp = WakeToneDSP()
        dsp.reset(rampSeconds: 0.01, sound: .oceanWaves)
        var last: Float = 0
        for _ in 0..<400 { last = dsp.nextSample() }
        XCTAssertLessThanOrEqual(abs(last), 1)
    }

    func testPersistedKindRoundTripsThroughStorageKey() {
        let previous = UserDefaults.standard.string(forKey: SleepSoundKind.storageKey)
        SleepSoundKind.cafe.persist()
        XCTAssertEqual(SleepSoundKind.stored, .cafe)
        if let previous {
            UserDefaults.standard.set(previous, forKey: SleepSoundKind.storageKey)
        } else {
            UserDefaults.standard.removeObject(forKey: SleepSoundKind.storageKey)
        }
    }

    private func weekdayAlarm(hour: Int, minute: Int) -> ForgeAlarm {
        ForgeAlarm(
            label: "Weekdays",
            time: calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: hour, minute: minute))!,
            days: [2, 3, 4, 5, 6],
            isEnabled: true
        )
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int, _ min: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    // MARK: 36 wake sounds and per-alarm sound settings

    func testThirtySixWakeSoundsNineInEachCategory() {
        XCTAssertEqual(AlarmSoundOption.allCases.count, 36)
        for category in AlarmSoundOption.categories {
            XCTAssertEqual(
                AlarmSoundOption.allCases.filter { $0.category == category }.count, 9, category
            )
        }
        XCTAssertEqual(Set(AlarmSoundOption.allCases.map(\.category)), Set(AlarmSoundOption.categories))
    }

    func testEveryWakeSoundIsDistinctFromEachOtherAndTheBackup() {
        let lows = AlarmSoundOption.allCases.map(\.wakeFrequencies.0)
        XCTAssertEqual(Set(lows).count, lows.count)
        XCTAssertFalse(lows.contains(SleepWakeEscalation.backupFrequencies.0))
    }

    func testOriginalSoundNamesStillDecode() {
        for raw in ["Gentle Rise", "Forest Birds", "Ocean Waves", "Wind Chimes", "Tibetan Bell",
                    "Sunrise Glow", "Rain Drop", "Soft Piano", "Radar Sweep", "Crystal Rise", "Analog Pulse"] {
            XCTAssertNotNil(AlarmSoundOption(rawValue: raw), raw)
        }
    }

    func testEveryWakeSoundMakesSound() {
        for sound in AlarmSoundOption.allCases {
            var dsp = WakeToneDSP()
            dsp.reset(rampSeconds: 0.01, sound: sound)
            var peak: Float = 0
            for _ in 0..<44_100 { peak = max(peak, abs(dsp.nextSample())) }
            XCTAssertGreaterThan(peak, 0.01, sound.rawValue)
            XCTAssertLessThanOrEqual(peak, 1, sound.rawValue)
        }
    }

    func testAlarmSavedBeforeSoundSettingsStillDecodes() throws {
        var old = ForgeAlarm()
        old.label = "Old"
        let json = try JSONEncoder().encode(old)
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        for key in ["maxVolume", "rampCurve", "customSoundFile", "customSoundTitle"] {
            dict.removeValue(forKey: key)
        }
        let stripped = try JSONSerialization.data(withJSONObject: dict)
        let decoded = try JSONDecoder().decode(ForgeAlarm.self, from: stripped)
        XCTAssertEqual(decoded.label, "Old")
        XCTAssertNil(decoded.rampCurve)
        XCTAssertNil(decoded.customSoundFile)
        XCTAssertEqual(decoded.effectiveMaxVolume, 1)
    }

    func testPeakVolumeIsClampedSoAnAlarmCannotBeSilent() {
        var alarm = ForgeAlarm()
        alarm.maxVolume = 0
        XCTAssertEqual(alarm.effectiveMaxVolume, ForgeAlarm.minVolume)
        alarm.maxVolume = 4
        XCTAssertEqual(alarm.effectiveMaxVolume, 1)
    }

    func testImportedSoundKeepsTheBackupSilentUntilEscalation() {
        var dsp = WakeToneDSP()
        dsp.reset(rampSeconds: 0.01, sound: .gentleRise, backupOnly: true)
        var peak: Float = 0
        for _ in 0..<2_000 { peak = max(peak, abs(dsp.nextSample())) }
        XCTAssertEqual(peak, 0)
        dsp.escalateToBackup()
        for _ in 0..<2_000 { peak = max(peak, abs(dsp.nextSample())) }
        XCTAssertGreaterThan(peak, 0.1)
    }

    func testCustomSoundStoreOnlyResolvesItsOwnFiles() {
        XCTAssertNil(AlarmCustomSoundStore.url(named: "../Preferences/x.plist"))
        XCTAssertNil(AlarmCustomSoundStore.url(named: "song.m4a"))
        XCTAssertNotNil(AlarmCustomSoundStore.url(named: "forge-alarm-1.m4a"))
    }

}
