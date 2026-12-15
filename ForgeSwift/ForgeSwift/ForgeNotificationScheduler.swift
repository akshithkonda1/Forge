import Foundation
import UserNotifications
import ForgeCore

/// Idempotent notification scheduling driven by Settings toggles.
@MainActor
enum ForgeNotificationScheduler {
    private static let center = UNUserNotificationCenter.current()

    /// Cycle reminders. With previews hidden (iOS's default while locked) the
    /// title is hidden too and this neutral placeholder shows instead.
    static let cycleCategory = "forge.cycle"
    static let cycleNotificationCategory = UNNotificationCategory(
        identifier: cycleCategory,
        actions: [],
        intentIdentifiers: [],
        hiddenPreviewsBodyPlaceholder: "A Cycle Health update",
        options: []
    )

    enum ID {
        static let workout = "forge.notification.workout"
        /// Rest timer finishing while the phone is locked/backgrounded.
        static let restEnd = "forge.notification.restEnd"
        static let recovery = "forge.notification.recovery"
        static let weeklySummary = "forge.notification.weeklySummary"
        static let lifestyleHydration = "forge.notification.lifestyle.hydration"
        static let lifestyleLunch = "forge.notification.lifestyle.lunch"
        static let lifestyleDinner = "forge.notification.lifestyle.dinner"
        static let lifestyleSleep = "forge.notification.lifestyle.sleep"
        /// Life tab duplicates (SmartNotificationManager), no longer scheduled.
        static let retiredLifestyle = ["hydration-repeating", "meal-Lunch", "meal-Dinner"]
        static let briefMorning = "forge.notification.brief.morning"
        static let briefEvening = "forge.notification.brief.evening"
        static let weeklyAriaReview = "forge.notification.aria.weekly"
        // Cycle health
        static let cycleBBTReminder = "forge.notif.cycle.bbt"
        static let cycleOPKWindow = "forge.notif.cycle.opk"
        static let cycleFertileWindow = "forge.notif.cycle.fertile"
        static let cyclePeriodReminder = "forge.notif.cycle.period"
        /// Local, on the supporter's phone. Body is lock-safe — never a phase.
        static let partnerSupport = "forge.notif.partner.support"
    }

    /// The system sheet waits for onboarding, after sign-in. `sync` itself
    /// never prompts; a fresh install must not sit on that alert through launch.
    static let promptPolicy = "onboarding-after-sign-in"
    static let syncPromptsWhenUndetermined = false

    /// Onboarding calls this once the person is signed in.
    static func promptAuthorization() async -> Bool {
        await requestAuthorizationIfNeeded(promptIfUndetermined: true)
    }

    /// Launch / prep must not show the system permission sheet. A fresh
    /// simulator install otherwise sits on that alert until the launch
    /// first-frame window expires. Settings toggles pass `promptIfUndetermined: true`.
    nonisolated enum AuthorizationIntent: Equatable {
        case alreadyGranted
        case denied
        case prompt
        case skipPrompt
    }

    /// Pure status mapping. SleepAlarmScheduler.arm is not on MainActor,
    /// so this cannot inherit the enum's actor isolation.
    nonisolated static func authorizationIntent(
        status: UNAuthorizationStatus,
        promptIfUndetermined: Bool
    ) -> AuthorizationIntent {
        switch status {
        case .authorized, .provisional, .ephemeral:
            return .alreadyGranted
        case .denied:
            return .denied
        case .notDetermined:
            return promptIfUndetermined ? .prompt : .skipPrompt
        @unknown default:
            return .denied
        }
    }

    static func sync(
        settings: AppNotificationSettings,
        briefEnabled: Bool,
        brief: BriefNotificationSettings,
        promptIfUndetermined: Bool = false
    ) async {
        guard await requestAuthorizationIfNeeded(promptIfUndetermined: promptIfUndetermined) else { return }

        await removeAllForgeNotifications()

        if settings.workoutReminders {
            await scheduleWeekly(
                id: ID.workout,
                weekday: 2, hour: 7, minute: 0,
                title: "Training Day",
                body: "Your scheduled workout is today. Open Forge to start strong."
            )
        }

        if settings.recoveryAlerts {
            await scheduleDaily(
                id: ID.recovery,
                hour: 9, minute: 30,
                title: "Sleep check-in",
                body: "Look at last night's sleep and HRV before you pick today's intensity."
            )
        }

        if settings.weeklySummary {
            await scheduleWeekly(
                id: ID.weeklySummary,
                weekday: 1, hour: 18, minute: 0,
                title: "Weekly Summary",
                body: "Your Forge week in review is ready."
            )
        }

        SleepNudgePolicy.setQuietWeek(settings.sleepQuietWeek)
        if settings.lifestyleReminders {
            await scheduleInterval(
                id: ID.lifestyleHydration,
                hours: 2,
                title: "Water",
                body: "A glass of water is a good idea about now.",
                destination: "forge://hydration"
            )
            await scheduleDaily(
                id: ID.lifestyleLunch,
                hour: 12, minute: 0,
                title: "Lunch",
                body: "When you eat, log it so today's protein and calories stay accurate.",
                destination: "forge://lifestyle/nutrition"
            )
            await scheduleDaily(
                id: ID.lifestyleDinner,
                hour: 18, minute: 30,
                title: "Dinner",
                body: "When you eat, log it so tomorrow's plan has the whole day.",
                destination: "forge://lifestyle/nutrition"
            )
            await scheduleSleepNudges(
                bedtimeHour: SleepWindDownNotice.inferredBedtimeHour(),
                quietWeek: settings.sleepQuietWeek,
                lowEnergyDay: false
            )
        } else {
            SleepNudgePolicy.setPhoneWindDownScheduled(false)
            WatchAriaConfigBridge.sync(force: true)
        }

        if briefEnabled {
            await scheduleDaily(
                id: ID.briefMorning,
                hour: brief.morningHour, minute: brief.morningMinute,
                title: "ARIA Morning Brief",
                body: "Your personalized morning coaching brief is ready.",
                destination: "forge://aria"
            )
            await scheduleDaily(
                id: ID.briefEvening,
                hour: brief.eveningHour, minute: brief.eveningMinute,
                title: "ARIA Evening Brief",
                body: "Review today's signals and tomorrow's focus.",
                destination: "forge://sleep/night"
            )
        }

        // Weekly evaluation is its own loop — not tied to the daily brief toggle.
        await scheduleWeekly(
            id: ID.weeklyAriaReview,
            weekday: 1, hour: 10, minute: 0,
            title: "ARIA weekly evaluation",
            body: "Five questions. ARIA files the answers as standing context for the week ahead.",
            destination: "forge://aria/weekly"
        )
    }

    private static func removeAllForgeNotifications() async {
        let ids = [
            ID.workout, ID.recovery, ID.weeklySummary,
            ID.lifestyleHydration, ID.lifestyleLunch, ID.lifestyleDinner, ID.lifestyleSleep,
            SleepWindDownNotice.phoneIdentifier,
            ID.briefMorning, ID.briefEvening, ID.weeklyAriaReview,
            ID.cycleBBTReminder, ID.cycleOPKWindow, ID.cycleFertileWindow,
            ID.cyclePeriodReminder,
        ]
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
        center.removePendingNotificationRequests(withIdentifiers: SleepWindDownNotice.retiredPhoneIdentifiers)
        center.removeDeliveredNotifications(withIdentifiers: SleepWindDownNotice.retiredPhoneIdentifiers)
        // The Life tab used to schedule its own hydration and meal reminders
        // under these ids, alongside these and ignoring the Lifestyle
        // reminders switch. Clear any still on the phone.
        center.removePendingNotificationRequests(withIdentifiers: ID.retiredLifestyle)
        center.removeDeliveredNotifications(withIdentifiers: ID.retiredLifestyle)
    }

    /// One phone wind-down. Replaces both the old 21:00 lifestyle id and
    /// LifestyleServices `sleep-wind-down`. Watch `WindDownScheduler` stays.
    /// Quiet week is the App Group flag — never force it off from this path.
    static func schedulePhoneWindDown(bedtimeHour: Double?) async {
        await scheduleSleepNudges(
            bedtimeHour: bedtimeHour,
            quietWeek: SleepNudgePolicy.isQuietWeek(),
            lowEnergyDay: false
        )
    }

    /// At most two sleep nudges a day: caffeine cutoff, then wind-down.
    static func scheduleSleepNudges(
        bedtimeHour: Double?,
        quietWeek: Bool,
        lowEnergyDay: Bool
    ) async {
        let ids = [ID.lifestyleSleep, SleepWindDownNotice.phoneIdentifier, SleepWindDownNotice.caffeineIdentifier]
            + SleepWindDownNotice.retiredPhoneIdentifiers
        center.removePendingNotificationRequests(withIdentifiers: ids)
        SleepNudgePolicy.setQuietWeek(quietWeek)
        let feelingKey = SleepData.lastNight(in: HealthKitSleepService.shared.cachedSleepData)?.date
        let feeling = feelingKey.flatMap { SleepFeelingStore.feeling(on: $0) }
        let decision = SleepTonightDecision.current(
            feeling: feeling,
            lowEnergyDay: lowEnergyDay
        )
        // Decision ranks caffeine vs wind-down; policy still caps at ≤2 and mutes quiet week.
        let allowed = SleepNudgePolicy.allowed(decision: decision)
        SleepNudgePolicy.setPhoneWindDownScheduled(
            allowed.contains(SleepWindDownNotice.phoneIdentifier)
        )

        if allowed.contains(SleepWindDownNotice.phoneIdentifier) {
            let wind = SleepWindDownNotice.fireHourMinute(bedtimeHour: bedtimeHour)
            await scheduleDaily(
                id: SleepWindDownNotice.phoneIdentifier,
                hour: wind.hour,
                minute: wind.minute,
                title: decision.primary == .caffeineCutoff ? "Wind Down" : decision.actionTitle,
                body: decision.primary == .caffeineCutoff
                    ? SleepWindDownNotice.phoneBody(lowReadinessDay: lowEnergyDay)
                    : "\(decision.becauseSentence) \(SleepWindDownNotice.phoneBody(lowReadinessDay: lowEnergyDay))",
                destination: "forge://sleep/night",
                interruptionLevel: .passive
            )
        }
        if allowed.contains(SleepWindDownNotice.caffeineIdentifier) {
            let caffeine = SleepWindDownNotice.caffeineHourMinute(bedtimeHour: bedtimeHour)
            await scheduleDaily(
                id: SleepWindDownNotice.caffeineIdentifier,
                hour: caffeine.hour,
                minute: caffeine.minute,
                title: decision.primary == .caffeineCutoff ? decision.actionTitle : "Last caffeine",
                body: decision.primary == .caffeineCutoff
                    ? "\(decision.becauseSentence) \(SleepWindDownNotice.caffeineBody())"
                    : SleepWindDownNotice.caffeineBody(),
                destination: "forge://sleep/night",
                interruptionLevel: .passive
            )
        }

        WatchAriaConfigBridge.sync(force: true)
    }

    // MARK: - Cycle notifications

    /// True after we have actually talked to `UNUserNotificationCenter` for
    /// cycle ids. Default-disabled launch must not hit that XPC.
    private static var didScheduleCycleNotifications = false

    /// Default-disabled `MenstrualHealthStore` init must not call
    /// `removePendingNotificationRequests` (sync XPC). Disable-after-enable
    /// still clears.
    static func shouldTouchCycleNotificationCenter(
        enabled: Bool,
        previouslyScheduled: Bool
    ) -> Bool {
        enabled || previouslyScheduled
    }

    static func syncCycleNotifications(
        settings: MenstrualTrackingSettings,
        snapshot: MenstrualCycleSnapshot
    ) async {
        guard await requestAuthorizationIfNeeded(promptIfUndetermined: false) else { return }
        let cycleIds = [
            ID.cycleBBTReminder, ID.cycleOPKWindow, ID.cycleFertileWindow,
            ID.cyclePeriodReminder,
        ]
        // `removePendingNotificationRequests` is a synchronous XPC wait on
        // `UNUserNotificationServiceConnection`. Calling it from MainActor
        // during MenstrualHealthStore.init → recompute hid the main thread
        // from `sample` (idle=missing) and stalled first layout.
        if !shouldTouchCycleNotificationCenter(
            enabled: settings.enabled,
            previouslyScheduled: didScheduleCycleNotifications
        ) {
            return
        }
        await clearCycleRequests(cycleIds)
        guard settings.enabled else {
            didScheduleCycleNotifications = false
            return
        }
        didScheduleCycleNotifications = true
        if settings.discretionMode == .stealth { return }

        let kind = settings.discretionMode == .kind
        ForgeNotificationCategories.add(cycleNotificationCategory)

        // 1. Daily BBT reminder at user-configured hour
        if settings.bbtReminderEnabled {
            await scheduleDaily(
                id: ID.cycleBBTReminder,
                hour: settings.bbtReminderHour,
                minute: 0,
                title: kind ? "Morning log" : "Cycle Health",
                body: kind
                    ? "A quiet morning reading when you have a moment."
                    : "Log your BBT: take your temperature before getting up. A steady time keeps your estimates accurate.",
                category: cycleCategory
            )
        }

        // 2. OPK window alert — 3 days before predicted ovulation
        if settings.highAccuracyMode, !kind,
           let ovulationDayKey = snapshot.nextOvulationDayKey,
           let ovulationDate = CycleDayKey.date(from: ovulationDayKey) {
            let opkStart = Calendar.current.date(byAdding: .day, value: -3, to: ovulationDate) ?? ovulationDate
            if opkStart > Date() {
                await scheduleOnce(
                    id: ID.cycleOPKWindow,
                    date: opkStart,
                    title: "Cycle Health",
                    body: "Ovulation test window open. Predicted ovulation is in about 3 days, so LH tests now give the clearest read.",
                    category: cycleCategory
                )
            }
        }

        // 3. Fertile window alert — 2 days before window opens
        if settings.fertileWindowAlertEnabled, !kind,
           let nextPeriodMedian = snapshot.nextPeriod.flatMap({ CycleDayKey.date(from: $0.medianDayKey) }) {
            let luteal = settings.typicalLutealDays
            let ovulationDate = Calendar.current.date(byAdding: .day, value: -luteal, to: nextPeriodMedian) ?? nextPeriodMedian
            let fertileOpen = Calendar.current.date(byAdding: .day, value: -5, to: ovulationDate) ?? ovulationDate
            let alertDate = Calendar.current.date(byAdding: .day, value: -2, to: fertileOpen) ?? fertileOpen
            if alertDate > Date() {
                await scheduleOnce(
                    id: ID.cycleFertileWindow,
                    date: alertDate,
                    title: "Cycle Health",
                    body: "Your fertile window is predicted to open in about 2 days.",
                    category: cycleCategory
                )
            }
        }

        // 4. Period reminder — 1 day before predicted start
        if settings.periodReminderEnabled {
            guard let nextPeriod = snapshot.nextPeriod,
                  let nextPeriodDate = CycleDayKey.date(from: nextPeriod.medianDayKey) else { return }
            let reminderDate = Calendar.current.date(byAdding: .day, value: -1, to: nextPeriodDate) ?? nextPeriodDate
            if reminderDate > Date() {
                await scheduleOnce(
                    id: ID.cyclePeriodReminder,
                    date: reminderDate,
                    title: kind ? "Take it easy tomorrow" : "Cycle Health",
                    body: kind
                        ? "A little extra care may land well. Open Forge for the rest."
                        : "Period predicted tomorrow (\(nextPeriod.earliestDayKey) – \(nextPeriod.latestDayKey)).",
                    category: cycleCategory
                )
            }
        }
    }

    /// XPC off MainActor. `removePending` uses
    /// `dispatch_lane_barrier_sync` + `xpc_connection_send_message_with_reply_sync`.
    private static func clearCycleRequests(_ ids: [String]) async {
        await Task.detached(priority: .utility) {
            let center = UNUserNotificationCenter.current()
            center.removePendingNotificationRequests(withIdentifiers: ids)
            center.removeDeliveredNotifications(withIdentifiers: ids)
        }.value
    }

    /// Morning “how to help” on the supporter's phone. Uses the lock-safe line
    /// so a lock screen never names a period. Cleared when the share is empty,
    /// paused, or stale.
    static func syncPartnerSupport(_ glance: PartnerSupportGlance?) async {
        guard await requestAuthorizationIfNeeded(promptIfUndetermined: false) else { return }
        center.removePendingNotificationRequests(withIdentifiers: [ID.partnerSupport])
        center.removeDeliveredNotifications(withIdentifiers: [ID.partnerSupport])
        guard let glance, !glance.isPaused, !glance.isStale else { return }
        guard await requestAuthorizationIfNeeded(promptIfUndetermined: false) else { return }
        await scheduleDaily(
            id: ID.partnerSupport,
            hour: 8, minute: 0,
            title: glance.notificationTitle,
            body: glance.notificationBody,
            destination: ForgeWidgetLink.support.absoluteString
        )
    }

    static func requestAuthorizationIfNeeded(promptIfUndetermined: Bool = false) async -> Bool {
        let leftover = AriaForgePrepHandoff.needsPrep(
            isOnboarded: AriaForgePrepHandoff.readBool(AriaForgePrepHandoff.onboardedKey),
            isAuthenticated: true
        )
        let allowPrompt = promptIfUndetermined && LaunchPromptGate.allowsPresentation(
            leftoverPrep: leftover,
            splashVisible: false,
            elapsed: AriaForgePrep.elapsedSinceProcessStartForTests()
        )
        let status = await center.notificationSettings().authorizationStatus
        switch authorizationIntent(status: status, promptIfUndetermined: allowPrompt) {
        case .alreadyGranted:
            return true
        case .denied, .skipPrompt:
            return false
        case .prompt:
            do {
                return try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                print("ForgeNotificationScheduler: authorization failed: \(error.localizedDescription)")
                return false
            }
        }
    }

    private static func scheduleDaily(
        id: String,
        hour: Int,
        minute: Int,
        title: String,
        body: String,
        destination: String? = nil,
        interruptionLevel: UNNotificationInterruptionLevel = .active,
        category: String? = nil
    ) async {
        var components = DateComponents()
        components.hour = hour
        components.minute = minute
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        if let category { content.categoryIdentifier = category }
        if interruptionLevel != .passive {
            content.sound = .default
        }
        content.interruptionLevel = interruptionLevel
        if let destination {
            content.userInfo = ["destination": destination]
        }
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await center.add(request)
    }

    private static func scheduleWeekly(
        id: String,
        weekday: Int,
        hour: Int,
        minute: Int,
        title: String,
        body: String,
        destination: String? = nil
    ) async {
        var components = DateComponents()
        components.weekday = weekday
        components.hour = hour
        components.minute = minute
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let destination {
            content.userInfo = ["destination": destination]
        }
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: true)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await center.add(request)
    }

    private static func scheduleOnce(
        id: String,
        date: Date,
        title: String,
        body: String,
        category: String? = nil
    ) async {
        guard date > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let category { content.categoryIdentifier = category }
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await center.add(request)
    }

    /// Rest ends at a wall-clock date, not after N foreground seconds:
    /// locking the phone during rest used to freeze the countdown and
    /// the "rest over" cue fired minutes late. One pending request,
    /// replaced on each new rest, cancelled on skip/end.
    static func scheduleRestEnd(at date: Date, nextExerciseName: String) {
        cancelRestEnd()
        let interval = date.timeIntervalSinceNow
        guard interval > 1 else { return }
        let content = UNMutableNotificationContent()
        content.title = "Rest over"
        content.body = "Next: \(nextExerciseName)"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(identifier: ID.restEnd, content: content, trigger: trigger)
        center.add(request)
    }

    static func cancelRestEnd() {
        center.removePendingNotificationRequests(withIdentifiers: [ID.restEnd])
    }

    private static func scheduleInterval(
        id: String,
        hours: Int,
        title: String,
        body: String,
        destination: String? = nil
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        if let destination {
            content.userInfo = ["destination": destination]
        }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(hours * 3600), repeats: true)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await center.add(request)
    }
}

/// `setNotificationCategories` replaces the whole set, so two features each
/// registering their own category erased each other (the wake alarm's
/// Snooze / I'm up actions, the cycle placeholder). This adds or replaces one.
enum ForgeNotificationCategories {
    static func add(_ category: UNNotificationCategory) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationCategories { existing in
            var merged = existing.filter { $0.identifier != category.identifier }
            merged.insert(category)
            center.setNotificationCategories(merged)
        }
    }
}
