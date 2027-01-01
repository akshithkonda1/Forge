import MediaPlayer
import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import ForgeCore

@MainActor
final class ForgeAlarmStore: ObservableObject {
    static let shared = ForgeAlarmStore()

    @Published var alarms: [ForgeAlarm]
    @Published var sunriseEnabled = true
    @Published var volumeRamp: VolumeRampCurve = .gradual
    @Published var sleeperDepth: SleeperDepth = .standard
    @Published var routine: [RoutineItem]
    @Published var delivery: SleepAlarmDelivery = .unknown

    private let alarmsKey = "forge.sleep.alarms.v1"
    private let sunriseKey = "forge.sleep.sunrise.enabled.v1"
    private let rampKey = "forge.sleep.volumeRamp.v1"
    private let depthKey = "forge.sleep.sleeperDepth.v1"
    private let routineKey = "forge.sleep.routine.v1"
    private let defaults = UserDefaults.standard
    private static let sharedAlarmEncoder = JSONEncoder()
    private static let sharedAlarmDecoder = JSONDecoder()

    private init() {
        if let data = defaults.data(forKey: alarmsKey),
           let saved = try? Self.sharedAlarmDecoder.decode([ForgeAlarm].self, from: data) {
            alarms = saved
        } else {
            alarms = [
                ForgeAlarm(
                    label: "Weekdays",
                    time: Calendar.current.date(from: DateComponents(hour: 7, minute: 0)) ?? Date(),
                    days: [2, 3, 4, 5, 6],
                    isEnabled: true
                )
            ]
        }
        sunriseEnabled = defaults.object(forKey: sunriseKey) as? Bool ?? true
        if let raw = defaults.string(forKey: rampKey),
           let ramp = VolumeRampCurve(rawValue: raw) {
            volumeRamp = ramp
        }
        if let raw = defaults.string(forKey: depthKey),
           let depth = SleeperDepth(rawValue: raw) {
            sleeperDepth = depth
        }
        if let data = defaults.data(forKey: routineKey),
           let saved = try? Self.sharedAlarmDecoder.decode([RoutineItem].self, from: data) {
            routine = saved
        } else {
            routine = RoutineItem.defaults
        }
        SleepAlarmScheduler.registerCategories()
        // Do not touch AlarmKit / UN scheduling here. ForgeAlarmStore can
        // construct while Home mounts under the splash; a silent sync on
        // that hop delayed cold/prep first_frame past the launch gate.
        // ContentView releases the launch gate after firstFrameSettle.
    }

    func upsert(_ alarm: ForgeAlarm) {
        if let i = alarms.firstIndex(where: { $0.id == alarm.id }) {
            alarms[i] = alarm
        } else {
            alarms.append(alarm)
        }
        persistAndSchedule()
    }

    func setEnabled(id: UUID, enabled: Bool) {
        guard let i = alarms.firstIndex(where: { $0.id == id }) else { return }
        alarms[i].isEnabled = enabled
        persistAndSchedule()
    }

    func remove(at offsets: IndexSet) {
        alarms.remove(atOffsets: offsets)
        persistAndSchedule()
    }

    func remove(id: UUID) {
        alarms.removeAll { $0.id == id }
        persistAndSchedule()
    }

    func setSunriseEnabled(_ on: Bool) {
        sunriseEnabled = on
        defaults.set(on, forKey: sunriseKey)
    }

    func setVolumeRamp(_ ramp: VolumeRampCurve) {
        volumeRamp = ramp
        defaults.set(ramp.rawValue, forKey: rampKey)
    }

    func setSleeperDepth(_ depth: SleeperDepth) {
        sleeperDepth = depth
        defaults.set(depth.rawValue, forKey: depthKey)
    }

    func setRoutine(_ items: [RoutineItem]) {
        routine = items
        if let data = try? Self.sharedAlarmEncoder.encode(items) {
            defaults.set(data, forKey: routineKey)
        }
    }

    var next: ForgeAlarm? { SleepWakeEngine.nextAlarm(in: alarms) }

    func alarm(id: UUID?) -> ForgeAlarm? {
        guard let id else { return nil }
        return alarms.first { $0.id == id }
    }

    func persistAndSchedule() {
        if let data = try? Self.sharedAlarmEncoder.encode(alarms) {
            defaults.set(data, forKey: alarmsKey)
        }
        Task {
            await ForgeNotificationScheduler.promptAuthorization()
            await SleepAlarmScheduler.sync(alarms, promptIfUndetermined: true)
        }
    }
}

enum SleepAlarmScheduler {
    private static let center = UNUserNotificationCenter.current()
    private static let pendingRearmLock = NSLock()
    nonisolated(unsafe) private static var pendingRearmAlarms: [ForgeAlarm]?
    /// Silent AlarmKit / Live Activity work stays off until ContentView
    /// opens this after `LaunchPromptGate.wakeSyncSettle`.
    nonisolated(unsafe) private static var launchGateOpen = false

    /// Launch used to ask here via `ForgeAlarmStore` init and cover the splash.
    /// The system sheet now waits for onboarding after sign-in.
    static let promptsWhenUndetermined = false

    /// True once the launch wake-sync window is past — silent wake sync
    /// and Sleep Live Activity may run.
    static var allowsLaunchDeferredWork: Bool {
        pendingRearmLock.lock()
        defer { pendingRearmLock.unlock() }
        return launchGateOpen
    }

    /// Wait out the launch main-thread sample windows, then silently re-arm.
    /// AlarmKit is weak-linked; first symbol use loads the framework — that
    /// must not land inside launch-stability's `sample` windows.
    static func releaseLaunchGateAndSync() async {
        let remain = max(
            0,
            LaunchPromptGate.wakeSyncSettle - AriaForgePrep.elapsedSinceProcessStartForTests()
        )
        if remain > 0 {
            try? await Task.sleep(nanoseconds: UInt64((remain * 1_000_000_000).rounded()))
        }
        pendingRearmLock.lock()
        launchGateOpen = true
        pendingRearmLock.unlock()
        let alarms = await MainActor.run { ForgeAlarmStore.shared.alarms }
        await sync(alarms, promptIfUndetermined: false)
    }

    static func registerCategories() {
        let snooze = UNNotificationAction(
            identifier: SleepWakeEngine.actionSnooze,
            title: "Snooze",
            options: []
        )
        let up = UNNotificationAction(
            identifier: SleepWakeEngine.actionUp,
            title: "I'm up",
            options: [.foreground]
        )
        let category = UNNotificationCategory(
            identifier: SleepWakeEngine.category,
            actions: [up, snooze],
            intentIdentifiers: [],
            options: [.customDismissAction]
        )
        // Add, don't replace: other features register categories too.
        ForgeNotificationCategories.add(category)
    }

    static func sync(_ alarms: [ForgeAlarm], promptIfUndetermined: Bool = false) async {
        // User-driven Wake save / tab always proceeds. Silent probes wait for
        // the launch gate so AlarmKit does not contend with first paint.
        if !promptIfUndetermined, !allowsLaunchDeferredWork {
            return
        }
        let health = await arm(alarms, promptIfUndetermined: promptIfUndetermined)
        await MainActor.run { ForgeAlarmStore.shared.delivery = health }
    }

    /// Schedules every enabled alarm, then fail-closes if iPhone cannot deliver.
    /// Hard wake → AlarmKit. Smart window → UserNotifications. If notifications
    /// are not granted, remember the alarms and re-arm after `LaunchPromptGate`.
    private static func arm(
        _ alarms: [ForgeAlarm],
        promptIfUndetermined: Bool
    ) async -> SleepAlarmDelivery {
        let settings = await center.notificationSettings()
        let authorization = settings.authorizationStatus
        let timeSensitive = settings.timeSensitiveSetting
        let enabledCount = alarms.filter(\.isEnabled).count

        let kit = await SleepAlarmKitBridge.syncHardAlarms(
            alarms,
            requestAuth: promptIfUndetermined
        )
        // Skip UN hard duplicates whenever AlarmKit still holds standing wakes
        // (including preserved wakes during a denied / notDetermined probe).
        let systemArmed = !kit.schedulesHardUserNotificationBackup(enabledCount: enabledCount)
        let expected = SleepAlarmScheduleMath.expectedPendingCount(
            in: alarms,
            systemAlarmArmed: systemArmed
        )

        let pending = await center.pendingNotificationRequests()
        let stale = pending.map(\.identifier).filter(SleepWakeEngine.isWakeNotification)
        center.removePendingNotificationRequests(withIdentifiers: stale)

        guard authorization == .authorized else {
            rememberPendingRearm(alarms)
            return SleepAlarmScheduleMath.delivery(
                kit: kit,
                enabledAlarmCount: enabledCount,
                authorization: authorization,
                timeSensitive: timeSensitive,
                expected: expected,
                pending: 0,
                addFailures: 0
            )
        }
        rememberPendingRearm(nil)

        let windows: [UUID: Int] = await MainActor.run {
            Dictionary(alarms.map { alarm in
                (alarm.id, HealthKitSleepService.shared.adaptiveSmartWakeMinutes(base: alarm.smartWakeWindow, depth: ForgeAlarmStore.shared.sleeperDepth))
            }, uniquingKeysWith: { first, _ in first })
        }

        var addFailures = 0
        for alarm in alarms where alarm.isEnabled {
            addFailures += await schedule(
                alarm,
                smartWindow: windows[alarm.id] ?? alarm.smartWakeWindow,
                systemAlarmArmed: systemArmed
            )
        }

        let remaining = await center.pendingNotificationRequests()
        let standing = remaining.map(\.identifier).filter(SleepAlarmScheduleMath.isStandingWakeNotification).count
        return SleepAlarmScheduleMath.delivery(
            kit: kit,
            enabledAlarmCount: enabledCount,
            authorization: authorization,
            timeSensitive: timeSensitive,
            expected: expected,
            pending: standing,
            addFailures: addFailures
        )
    }

    private static func rememberPendingRearm(_ alarms: [ForgeAlarm]?) {
        pendingRearmLock.lock()
        pendingRearmAlarms = alarms
        pendingRearmLock.unlock()
    }

    /// After `LaunchPromptGate` opens and the person grants notifications.
    static func rearmAfterPromptGateIfNeeded() async {
        pendingRearmLock.lock()
        let alarms = pendingRearmAlarms
        pendingRearmLock.unlock()
        guard let alarms else { return }
        _ = await arm(alarms, promptIfUndetermined: true)
    }

    @discardableResult
    static func scheduleSnooze(alarm: ForgeAlarm) async -> Bool {
        let fire = Date().addingTimeInterval(TimeInterval(max(1, alarm.snoozeMinutes)) * 60)
        return await add(
            id: SleepWakeEngine.snoozeNotificationId(for: alarm.id),
            title: alarm.label,
            body: "Snooze is over. Get up.",
            date: fire,
            repeats: false,
            alarmID: alarm.id.uuidString,
            kind: "hard"
        )
    }

    static func scheduleFailsafe(alarm: ForgeAlarm) async {
        center.removePendingNotificationRequests(
            withIdentifiers: [SleepWakeEngine.failsafeNotificationId(for: alarm.id)]
        )
        let content = UNMutableNotificationContent()
        content.title = alarm.label
        content.body = "Still time to get up. The wake is still on."
        content.sound = SleepAlarmAppleAPI.notificationSound
        content.categoryIdentifier = SleepWakeEngine.category
        content.interruptionLevel = SleepAlarmAppleAPI.interruptionLevel
        content.userInfo = [
            "destination": "forge://wake",
            "alarmID": alarm.id.uuidString,
            "kind": "failsafe"
        ]
        let trigger = UNTimeIntervalNotificationTrigger(
            timeInterval: SleepAlarmAppleAPI.failsafePingSeconds,
            repeats: true
        )
        let request = UNNotificationRequest(
            identifier: SleepWakeEngine.failsafeNotificationId(for: alarm.id),
            content: content,
            trigger: trigger
        )
        try? await center.add(request)
    }

    static func cancelFailsafe(alarmID: UUID) {
        center.removePendingNotificationRequests(
            withIdentifiers: [SleepWakeEngine.failsafeNotificationId(for: alarmID)]
        )
        center.removeDeliveredNotifications(
            withIdentifiers: [SleepWakeEngine.failsafeNotificationId(for: alarmID)]
        )
    }

    /// Identifier `schedule` passes to UserNotifications for one hard backup.
    /// Nil when AlarmKit is standing, so the hard notice is not added.
    static func hardBackupIdentifier(
        alarm: ForgeAlarm,
        weekday: Int,
        systemAlarmStanding: Bool
    ) -> String? {
        guard alarm.isEnabled, !systemAlarmStanding else { return nil }
        let days = alarm.days.isEmpty ? Array(1...7) : alarm.days
        guard days.contains(weekday) else { return nil }
        return SleepWakeEngine.hardNotificationId(for: alarm.id) + ".\(weekday)"
    }

    @discardableResult
    private static func schedule(
        _ alarm: ForgeAlarm,
        smartWindow: Int,
        systemAlarmArmed: Bool
    ) async -> Int {
        let (hour, minute) = SleepWakeEngine.hourMinute(of: alarm.time)
        let days = alarm.days.isEmpty ? Array(1...7) : alarm.days
        var failures = 0
        for weekday in days {
            // AlarmKit owns the hard wake when armed — avoid a double ring.
            if let hardID = hardBackupIdentifier(
                alarm: alarm,
                weekday: weekday,
                systemAlarmStanding: systemAlarmArmed
            ) {
                let hardOK = await addRepeating(
                    id: hardID,
                    weekday: weekday,
                    hour: hour,
                    minute: minute,
                    title: alarm.label,
                    body: "Get up. The day already started.",
                    alarmID: alarm.id.uuidString,
                    kind: "hard"
                )
                if !hardOK { failures += 1 }
            }
            if alarm.isSmartWake {
                let smart = SleepWakeEngine.repeatingSmartClock(
                    weekday: weekday,
                    hour: hour,
                    minute: minute,
                    windowMinutes: smartWindow
                )
                let smartOK = await addRepeating(
                    id: SleepWakeEngine.smartNotificationId(for: alarm.id) + ".\(smart.weekday)",
                    weekday: smart.weekday,
                    hour: smart.hour,
                    minute: smart.minute,
                    title: "Smart wake · \(alarm.label)",
                    body: systemAlarmArmed
                        ? "If Apple has you in light sleep, get up now. System alarm still fires at the set time."
                        : "If Apple has you in light sleep, get up now. Hard alarm still fires at the set time.",
                    alarmID: alarm.id.uuidString,
                    kind: "smart"
                )
                if !smartOK { failures += 1 }
            }
        }
        return failures
    }

    @discardableResult
    private static func addRepeating(
        id: String,
        weekday: Int,
        hour: Int,
        minute: Int,
        title: String,
        body: String,
        alarmID: String,
        kind: String
    ) async -> Bool {
        var comps = DateComponents()
        comps.weekday = weekday
        comps.hour = hour
        comps.minute = minute
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: true)
        return await add(id: id, title: title, body: body, trigger: trigger, alarmID: alarmID, kind: kind)
    }

    @discardableResult
    private static func add(
        id: String,
        title: String,
        body: String,
        date: Date,
        repeats: Bool,
        alarmID: String,
        kind: String
    ) async -> Bool {
        guard date > Date() else { return false }
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: repeats)
        return await add(id: id, title: title, body: body, trigger: trigger, alarmID: alarmID, kind: kind)
    }

    @discardableResult
    private static func add(
        id: String,
        title: String,
        body: String,
        trigger: UNNotificationTrigger,
        alarmID: String,
        kind: String
    ) async -> Bool {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = SleepAlarmAppleAPI.notificationSound
        content.categoryIdentifier = SleepWakeEngine.category
        content.interruptionLevel = SleepAlarmAppleAPI.interruptionLevel
        content.userInfo = [
            "destination": "forge://wake",
            "alarmID": alarmID,
            "kind": kind
        ]
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        do {
            try await center.add(request)
            return true
        } catch {
            print("SleepWakeEngine: failed to add \(id): \(error.localizedDescription)")
            return false
        }
    }

    /// React to a HealthKit-delivered stage. Not a live stream — Apple's
    /// sample is the event. One early fire per alarm per morning.
    @MainActor
    static func considerDeliveredSleep(
        stage: SleepStage,
        sampleEnd: Date,
        now: Date = Date()
    ) async {
        let alarms = ForgeAlarmStore.shared.alarms
        guard let alarm = SleepWakeEngine.nextAlarm(in: alarms, now: now), alarm.isSmartWake else { return }
        let window = HealthKitSleepService.shared.adaptiveSmartWakeMinutes(base: alarm.smartWakeWindow, depth: ForgeAlarmStore.shared.sleeperDepth)
        guard let hard = SleepWakeEngine.nextHardFire(alarm: alarm, now: now) else { return }
        let smart = SleepWakeEngine.smartWakeFire(hard: hard, windowMinutes: window)
        let decision = SmartWakeEarlyFire.decide(
            now: now,
            smartFire: smart,
            hardFire: hard,
            sampleEnd: sampleEnd,
            stage: stage
        )
        guard decision == .fireEarly else { return }
        let dayKey = WakeStruggleStore.dayKey(for: now)
        guard !SmartWakeEarlyFireStore.alreadyFired(alarmId: alarm.id.uuidString, dayKey: dayKey) else { return }
        SmartWakeEarlyFireStore.markFired(alarmId: alarm.id.uuidString, dayKey: dayKey)
        await addImmediate(
            id: SleepWakeEngine.liveNotificationId(for: alarm.id, dayKey: dayKey),
            title: "Smart wake · \(alarm.label)",
            body: "Apple just delivered light sleep. Get up now if you can — the hard alarm still stands.",
            alarmID: alarm.id.uuidString,
            kind: "smart-live"
        )
        AriaKnowledgeLedgerStore.file(AriaKnowledgeFact(
            category: .appleHealth,
            kind: "smart_wake_early",
            summary: "Smart wake fired early — Apple delivered \(stage.displayName.lowercased()) sleep in the window.",
            source: "sleep-live"
        ))
    }

    @MainActor
    static func considerWatchSleep(_ payload: WatchSleepSamplePayload, now: Date = Date()) async {
        guard let stage = payload.sleepStage else { return }
        await considerDeliveredSleep(stage: stage, sampleEnd: payload.end, now: now)
    }

    private static func addImmediate(
        id: String,
        title: String,
        body: String,
        alarmID: String,
        kind: String
    ) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = SleepAlarmAppleAPI.notificationSound
        content.categoryIdentifier = SleepWakeEngine.category
        content.interruptionLevel = SleepAlarmAppleAPI.interruptionLevel
        content.userInfo = [
            "destination": "forge://wake",
            "alarmID": alarmID,
            "kind": kind
        ]
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        let request = UNNotificationRequest(identifier: id, content: content, trigger: trigger)
        try? await center.add(request)
    }
}

private enum AlarmDayText {
    /// "Mon · Tue · Wed" for the screen.
    static func visible(_ days: [Int]) -> String {
        if days.isEmpty || Set(days).count >= 7 { return "Every day" }
        var names: [String] = []
        for day in days.sorted() {
            if let weekday = Weekday(rawValue: day) {
                names.append(String(weekday.full.prefix(3)))
            }
        }
        return names.joined(separator: " · ")
    }

    /// Full weekday names for VoiceOver, so "T" is never ambiguous.
    static func spoken(_ days: [Int]) -> String {
        if days.isEmpty || Set(days).count >= 7 { return "Every day" }
        var names: [String] = []
        for day in days.sorted() {
            if let weekday = Weekday(rawValue: day) {
                names.append(weekday.full)
            }
        }
        return names.joined(separator: ", ")
    }
}

struct WakeReliabilityBanner: View {
    let delivery: SleepAlarmDelivery

    private var iconName: String {
        delivery.isFailClosed ? "exclamationmark.triangle.fill" : "bell.badge.fill"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                Image(systemName: iconName)
                    .forgeIconFont(FDS.Icon.sm, weight: .semibold)
                    .foregroundStyle(Color.warning)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(delivery.headline)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(delivery.cue)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
            }
            ForgeSecondaryButton(title: "Open Settings", icon: "gearshape.fill", accent: .warning) {
                guard let url = URL(string: UIApplication.openSettingsURLString) else { return }
                UIApplication.shared.open(url)
            }
            .accessibilityHint("Opens Settings so this wake can fire")
        }
        .forgeContentCard(tint: .warning)
        .accessibilityElement(children: .contain)
    }
}

struct AlarmTab: View {
    @ObservedObject private var store = ForgeAlarmStore.shared
    @State private var showEditor = false
    @State private var editingAlarm: ForgeAlarm? = nil

    private func startNewAlarm() {
        editingAlarm = ForgeAlarm()
        showEditor = true
    }

    private func startEditing(_ alarm: ForgeAlarm) {
        editingAlarm = alarm
        showEditor = true
    }

    private func isExisting(_ alarm: ForgeAlarm) -> Bool {
        store.alarms.contains { $0.id == alarm.id }
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                if store.delivery.needsAttention {
                    WakeReliabilityBanner(delivery: store.delivery)
                }

                nextBlock

                testWakeCard

                if !store.alarms.isEmpty {
                    alarmsCard
                }

                WakeUpTab()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeScreenInsets(top: ForgeLayout.screenTop)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear {
            Task {
                await ForgeNotificationScheduler.promptAuthorization()
                await SleepAlarmScheduler.sync(store.alarms, promptIfUndetermined: true)
            }
        }
        .sheet(isPresented: $showEditor) {
            if let alarm = editingAlarm {
                AlarmEditorSheet(
                    alarm: alarm,
                    onSave: { updated in
                        store.upsert(updated)
                    },
                    onDelete: isExisting(alarm) ? {
                        store.remove(id: alarm.id)
                    } : nil
                )
            }
        }
    }

    @ViewBuilder
    private var nextBlock: some View {
        if let next = store.next {
            NextAlarmHero(alarm: next, onEdit: { startEditing(next) })
        } else {
            ForgeEmptyStateCard(
                icon: "alarm.fill",
                title: "No wake set",
                message: "Add one — it will actually fire.",
                accent: .steel,
                cta: "Add a wake",
                action: { startNewAlarm() }
            )
        }
    }

    private var testWakeCard: some View {
        Button {
            ForgeHaptics.play(.press)
            SleepWakeStore.shared.ring(store.next ?? ForgeAlarm())
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: "sun.max.fill", tint: .steel)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Test wake now")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text("Sunrise, rising tone, backup if you sleep through. The real thing.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
                .layoutPriority(1)
                Spacer(minLength: ForgeLayout.pairGap)
                Image(systemName: "chevron.right")
                    .forgeIconFont(FDS.Icon.xs, weight: .semibold)
                    .foregroundStyle(Color.textTertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: ForgeUX.minTap)
            .forgeContentCard(tint: .steel)
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityLabel("Test the wake-up screen now")
        .accessibilityHint("Rings the full wake screen with sound right away")
    }

    private var alarmsCard: some View {
        let activeCount = store.alarms.filter(\.isEnabled).count
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "Alarms", tint: .steel) {
                HStack(spacing: FDS.Spacing.sm) {
                    ForgeCardMeta(text: "\(activeCount)/\(store.alarms.count) on", color: .textTertiary)
                    ForgeTextLink(title: "New", accent: .steel) {
                        startNewAlarm()
                    }
                    .accessibilityHint("Adds an alarm")
                }
            }
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(store.alarms) { alarm in
                    AlarmRow(
                        alarm: alarm,
                        onToggle: { store.setEnabled(id: alarm.id, enabled: $0) },
                        onEdit: { startEditing(alarm) }
                    )
                }
            }
        }
        .forgeContentCard(tint: .steel)
    }
}

struct NextAlarmHero: View {
    let alarm: ForgeAlarm
    var onEdit: (() -> Void)? = nil
    @ObservedObject private var hk = HealthKitSleepService.shared
    @ObservedObject private var store = ForgeAlarmStore.shared
    @Environment(\.scenePhase) private var scenePhase

    private var timeString: String {
        alarm.time.formatted(date: .omitted, time: .shortened)
    }

    private var daysString: String {
        AlarmDayText.visible(alarm.days)
    }

    private var soundTitle: String {
        alarm.customTone?.title ?? alarm.sound.rawValue
    }

    private func untilString(at now: Date) -> String {
        guard let fire = SleepWakeEngine.nextHardFire(alarm: alarm, now: now) else { return alarm.label }
        return "\(alarm.label) · \(SleepWakeEngine.countdownLabel(until: fire, now: now))"
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 30, paused: scenePhase != .active)) { context in
            let until = untilString(at: context.date)
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader(title: "Next", tint: .steel) {
                    if let onEdit {
                        ForgeTextLink(title: "Edit", accent: .steel, action: onEdit)
                            .accessibilityHint("Edits this alarm")
                    }
                }
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(timeString)
                        .font(HomeType.metric)
                        .foregroundStyle(Color.textPrimary)
                        .monospacedDigit()
                        .forgeSingleLine()
                        .contentTransition(.numericText())
                    Text("\(until) · \(daysString)")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .monospacedDigit()
                        .forgeWrapping()
                    HStack(spacing: FDS.Spacing.xs) {
                        Image(systemName: alarm.customTone?.icon ?? alarm.sound.icon)
                            .forgeIconFont(FDS.Icon.xxs, weight: .semibold)
                            .foregroundStyle(Color.steel)
                            .accessibilityHidden(true)
                        Text(soundTitle)
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                            .lineLimit(1)
                    }
                }
                if alarm.isSmartWake {
                    let lead = hk.adaptiveSmartWakeMinutes(base: alarm.smartWakeWindow, depth: store.sleeperDepth)
                    Text("Smart wake opens \(lead) min earlier tonight. Hard alarm still fires.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
            }
            .forgeContentCard(tint: .steel)
            .accessibilityElement(children: .contain)
        }
    }
}

struct AlarmRow: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let alarm: ForgeAlarm
    let onToggle: (Bool) -> Void
    let onEdit: () -> Void

    private var timeStr: String {
        alarm.time.formatted(date: .omitted, time: .shortened)
    }

    private var daysStr: String {
        AlarmDayText.visible(alarm.days)
    }

    private var daysSpoken: String {
        AlarmDayText.spoken(alarm.days)
    }

    private var soundTitle: String {
        alarm.customTone?.title ?? alarm.sound.rawValue
    }

    private var timeColor: Color {
        alarm.isEnabled ? Color.textPrimary : Color.textTertiary
    }

    private var detailColor: Color {
        alarm.isEnabled ? Color.textSecondary : Color.textTertiary
    }

    private var enabledBinding: Binding<Bool> {
        Binding(
            get: { alarm.isEnabled },
            set: { on in
                ForgeHaptics.play(.selection)
                onToggle(on)
            }
        )
    }

    var body: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            Button(action: onEdit) {
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    ForgeFlowLayout(spacing: ForgeLayout.rowGap, lineSpacing: ForgeLayout.pairGap) {
                        Text(timeStr)
                            .font(HomeType.metric)
                            .foregroundStyle(timeColor)
                            .monospacedDigit()
                            .forgeSingleLine()
                        if alarm.isSmartWake {
                            ForgeVibeChip(label: "Smart", energy: .steel)
                        }
                    }
                    Text("\(alarm.label) · \(daysStr) · \(soundTitle)")
                        .font(HomeType.body)
                        .foregroundStyle(detailColor)
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.985))
            .accessibilityLabel("Edit \(alarm.label) alarm, \(timeStr), \(daysSpoken), sound \(soundTitle). \(alarm.isSmartWake ? "Smart wake on." : "") \(alarm.isEnabled ? "Enabled." : "Off.")")
            .accessibilityHint("Opens the alarm editor")
            Toggle("", isOn: enabledBinding)
                .tint(.steel)
                .labelsHidden()
                .accessibilityLabel("\(alarm.label) alarm, \(timeStr), \(daysSpoken). \(alarm.isEnabled ? "On" : "Off")")
        }
        .opacity(alarm.isEnabled ? 1 : 0.6)
        .animation(reduceMotion ? nil : ForgeMotion.snappy, value: alarm.isEnabled)
    }
}

struct AlarmEditorSheet: View {
    @State private var alarm: ForgeAlarm
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var dayCircleSize: CGFloat = 36
    let onSave: (ForgeAlarm) -> Void
    var onDelete: (() -> Void)? = nil
    @State private var selectedSoundCategory = "All"
    @State private var showSongPicker = false
    @State private var showFileImporter = false
    @State private var showMusicPicker = false
    @State private var preparingTone = false
    @State private var toneMessage: String?
    private let preview = SleepAlarmPreviewPlayer.shared

    private var previewVolume: Double { alarm.effectiveMaxVolume }

    private var volumeBinding: Binding<Double> {
        Binding(get: { alarm.effectiveMaxVolume }, set: { alarm.maxVolume = $0 })
    }

    init(alarm: ForgeAlarm, onSave: @escaping (ForgeAlarm) -> Void, onDelete: (() -> Void)? = nil) {
        _alarm = State(initialValue: alarm)
        self.onSave = onSave
        self.onDelete = onDelete
    }

    var filteredSounds: [AlarmSoundOption] {
        if selectedSoundCategory == "All" { return AlarmSoundOption.allCases }
        return AlarmSoundOption.allCases.filter { $0.category == selectedSoundCategory }
    }

    private var soundCategoryChoices: [ForgeSegmentOption<String>] {
        (["All"] + AlarmSoundOption.categories).map { ForgeSegmentOption(value: $0, title: $0) }
    }

    private var smartWindowChoices: [ForgeSegmentOption<Int>] {
        var values = ForgeAlarmStore.shared.sleeperDepth.windowChoices
        if !values.contains(alarm.smartWakeWindow) {
            values.append(alarm.smartWakeWindow)
            values.sort()
        }
        return values.map { ForgeSegmentOption(value: $0, title: "\($0) min") }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                Color.background.ignoresSafeArea()

                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                        timeCard
                        repeatSection
                        labelCard
                        soundCard
                        snoozeCard
                        volumeCard
                        smartWakeCard
                        if let onDelete {
                            ForgeSecondaryButton(title: "Delete alarm", icon: "trash", accent: .danger) {
                                ForgeHaptics.play(.warning)
                                preview.stop()
                                onDelete()
                                dismiss()
                            }
                            .accessibilityHint("Removes this alarm")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .forgeScreenInsets(top: FDS.Spacing.lg)
                }
                .scrollDismissesKeyboard(.interactively)
            }
            .navigationTitle(onDelete == nil ? "New Alarm" : "Edit Alarm")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .foregroundStyle(Color.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(alarm)
                        ForgeHaptics.play(.success)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(Color.steel)
                }
            }
        }
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showSongPicker) {
            AlarmSongPicker(
                onPick: { item in
                    showSongPicker = false
                    useSong(item)
                },
                onCancel: { showSongPicker = false }
            )
            .ignoresSafeArea()
        }
        .onDisappear { preview.stop() }
        .sheet(isPresented: $showMusicPicker) {
            MusicPickSheet { pick in
                var next = pick
                next.shuffle = alarm.customTone?.music?.shuffle ?? false
                alarm.customTone = AlarmCustomTone(
                    source: .appleMusic,
                    title: next.title,
                    artist: next.subtitle,
                    fileName: nil,
                    storeID: nil,
                    music: next
                )
                toneMessage = nil
            }
        }
        .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.audio]) { result in
            switch result {
            case .success(let url):
                importTone(from: url, title: url.deletingPathExtension().lastPathComponent, artist: nil)
            case .failure:
                toneMessage = AlarmToneImporter.ImportError.unreadable.message
            }
        }
    }

    // MARK: Your sound

    private func openSongPicker() {
        toneMessage = nil
        Task {
            if await SleepWakeMusicPlayer.requestAccess() {
                showSongPicker = true
            } else {
                toneMessage = "Forge needs access to Apple Music and your music library. Turn it on in Settings › Forge › Media & Apple Music."
            }
        }
    }

    private func useSong(_ item: MPMediaItem) {
        let title = item.title ?? "Your song"
        switch AlarmToneImporter.choice(
            assetURL: item.assetURL,
            hasProtectedAsset: item.hasProtectedAsset,
            storeID: item.playbackStoreID
        ) {
        case .file(let url):
            importTone(from: url, title: title, artist: item.artist)
        case .appleMusic(let storeID):
            alarm.customTone = AlarmCustomTone(
                source: .appleMusic,
                title: title,
                artist: item.artist,
                fileName: nil,
                storeID: storeID
            )
            toneMessage = nil
        case .unavailable:
            toneMessage = "That song isn't available to play. Download it in Music, or pick another."
        }
    }

    private func importTone(from url: URL, title: String, artist: String?) {
        preparingTone = true
        toneMessage = nil
        Task {
            do {
                alarm.customTone = try await AlarmToneImporter.importTone(from: url, title: title, artist: artist)
            } catch let error as AlarmToneImporter.ImportError {
                toneMessage = error.message
            } catch {
                toneMessage = AlarmToneImporter.ImportError.unreadable.message
            }
            preparingTone = false
        }
    }

    private var yourSoundSection: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            if let tone = alarm.customTone {
                customToneRow(tone)
            }
            VStack(spacing: ForgeLayout.rowGap) {
                ForgeChipButton(label: "Choose a song", icon: "music.note", energy: .steel, fillsWidth: true) {
                    openSongPicker()
                }
                ForgeChipButton(label: "Playlist or album", icon: "music.note.list", energy: .steel, fillsWidth: true) {
                    toneMessage = nil
                    showMusicPicker = true
                }
                ForgeChipButton(label: "Import a file", icon: "square.and.arrow.down", energy: .steel, fillsWidth: true) {
                    toneMessage = nil
                    showFileImporter = true
                }
            }
            .disabled(preparingTone)
            if preparingTone {
                HStack(spacing: ForgeLayout.pairGap) {
                    ProgressView()
                        .tint(.steel)
                    Text("Preparing your sound…")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                .accessibilityElement(children: .combine)
            }
            if let toneMessage {
                Text(toneMessage)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
    }

    private func customToneRow(_ tone: AlarmCustomTone) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            customToneHeader(tone)
            if tone.music != nil {
                Toggle(isOn: shuffleBinding) {
                    Text("Shuffle")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                }
                .tint(.steel)
                .frame(minHeight: ForgeUX.minTap)
            }
        }
    }

    private var shuffleBinding: Binding<Bool> {
        Binding(
            get: { alarm.customTone?.music?.shuffle ?? false },
            set: { value in alarm.customTone?.music?.shuffle = value }
        )
    }

    private func customToneHeader(_ tone: AlarmCustomTone) -> some View {
        HStack(spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: tone.icon, tint: Color.steel)
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(tone.artist.map { "\(tone.title) · \($0)" } ?? tone.title)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                Text(tone.subtitle)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if tone.source == .file, let name = tone.fileName {
                previewButton(playing: preview.playingID == name, name: tone.title) {
                    preview.toggle(fileName: name, volume: previewVolume)
                }
            }
            Button("Remove") {
                ForgeHaptics.play(.selection)
                preview.stop()
                alarm.customTone = nil
                toneMessage = nil
            }
            .font(HomeType.status)
            .foregroundStyle(Color.steel)
            .frame(minHeight: ForgeUX.minTap)
            .contentShape(Rectangle())
            .accessibilityLabel("Remove \(tone.title)")
        }
    }

    // MARK: Sections

    private var timeCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("ALARM TIME")
            DatePicker("Alarm time", selection: $alarm.time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .tint(.steel)
        }
        .forgeContentCard()
    }

    /// Seven cells need the sheet inset, not a card inset, to stay 44 pt wide.
    private var repeatSection: some View {
        let daySet = Set(alarm.days)
        let isWeekdays = daySet == Set([2, 3, 4, 5, 6])
        let isWeekends = daySet == Set([1, 7])
        let isEveryDay = daySet.isEmpty || daySet.count >= 7
        return VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeCardHeader("REPEAT", meta: AlarmDayText.visible(alarm.days), metaColor: .steel)
            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                ForgeChipButton(label: "Weekdays", energy: .steel, selected: isWeekdays) {
                    alarm.days = [2, 3, 4, 5, 6]
                }
                ForgeChipButton(label: "Weekends", energy: .steel, selected: isWeekends) {
                    alarm.days = [1, 7]
                }
                ForgeChipButton(label: "Every day", energy: .steel, selected: isEveryDay) {
                    alarm.days = [1, 2, 3, 4, 5, 6, 7]
                }
            }
            if dynamicTypeSize.isAccessibilitySize {
                dayChips
            } else {
                dayCircles
            }
        }
    }

    private var dayCircles: some View {
        ForgeEqualColumnsLayout(columns: 7, spacing: ForgeLayout.pairGap) {
            ForEach(Weekday.allCases) { day in
                dayCircleButton(day)
            }
        }
    }

    private var dayChips: some View {
        ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
            ForEach(Weekday.allCases) { day in
                ForgeChipButton(
                    label: day.full,
                    energy: .steel,
                    selected: alarm.days.contains(day.rawValue)
                ) {
                    toggleDay(day)
                }
            }
        }
    }

    private func toggleDay(_ day: Weekday) {
        if alarm.days.contains(day.rawValue) {
            alarm.days.removeAll { $0 == day.rawValue }
        } else {
            alarm.days.append(day.rawValue)
        }
    }

    private func dayCircleButton(_ day: Weekday) -> some View {
        let active = alarm.days.contains(day.rawValue)
        let diameter = min(ForgeLayout.scaledCap(dayCircleSize, base: 36, maxGrowth: 1.15), 40)
        let fill: Color = active ? Color.steel : Color.surfaceElevated
        let edge: Color = active ? Color.steel.opacity(0.48) : Color.wellBorder
        let ink: Color = active ? Color.white : Color.textSecondary
        return Button {
            ForgeHaptics.play(.selection)
            toggleDay(day)
        } label: {
            Text(day.short)
                .font(HomeType.label)
                .foregroundStyle(ink)
                .forgeGlanceText()
                .frame(width: diameter, height: diameter)
                .background(Circle().fill(fill))
                .overlay(Circle().stroke(edge, lineWidth: ForgeUX.hairline))
                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap)
                .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.94))
        .forgeAnimation(ForgeMotion.snappy, value: active)
        .accessibilityLabel(day.full)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var labelCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("LABEL")
            TextField("Alarm label…", text: $alarm.label)
                .font(HomeType.body)
                .foregroundStyle(Color.textPrimary)
                .tint(.steel)
                .submitLabel(.done)
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()
        }
        .forgeContentCard()
    }

    private var soundCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("WAKE SOUND", meta: alarm.customTone?.title ?? alarm.sound.rawValue, metaColor: .steel)
            yourSoundSection
            if alarm.customTone != nil {
                Text("Backup tone: it rings if your sound can't, and takes over if you sleep through.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
            ForgeSegmentedControl(
                soundCategoryChoices,
                selection: $selectedSoundCategory,
                accent: .steel,
                bleed: ForgeLayout.cardPadding
            )
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(filteredSounds, id: \.self) { sound in
                    soundRow(sound)
                }
            }
        }
        .forgeContentCard()
    }

    private func previewButton(playing: Bool, name: String, action: @escaping () -> Void) -> some View {
        Button {
            ForgeHaptics.play(.selection)
            action()
        } label: {
            Image(systemName: playing ? "stop.circle.fill" : "play.circle.fill")
                .forgeIconFont(FDS.Icon.md)
                .foregroundStyle(Color.steel)
                .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.92))
        .accessibilityLabel(playing ? "Stop preview" : "Preview \(name)")
    }

    private func soundRow(_ sound: AlarmSoundOption) -> some View {
        let selected = alarm.sound == sound
        let tint: Color = selected ? Color.steel : Color.textTertiary
        let ink: Color = selected ? Color.textPrimary : Color.textSecondary
        return HStack(spacing: ForgeLayout.pairGap) {
            Button {
                ForgeHaptics.play(.selection)
                alarm.sound = sound
            } label: {
                HStack(spacing: ForgeLayout.rowGap) {
                    ForgeIconWell(systemImage: sound.icon, tint: tint)
                    Text(sound.rawValue)
                        .font(HomeType.status)
                        .foregroundStyle(ink)
                        .lineLimit(2)
                    Spacer(minLength: ForgeLayout.pairGap)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .forgeIconFont(FDS.Icon.md, weight: .semibold)
                            .foregroundStyle(Color.steel)
                            .accessibilityHidden(true)
                    }
                }
                .padding(.horizontal, selected ? FDS.Spacing.sm : 0)
                .padding(.vertical, selected ? FDS.Spacing.xs : 0)
                .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                        .fill(selected ? Color.steel.opacity(0.10) : Color.clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.985))
            .forgeAnimation(ForgeMotion.snappy, value: selected)
            .accessibilityLabel(sound.rawValue)
            .accessibilityAddTraits(selected ? .isSelected : [])
            previewButton(playing: preview.playingID == sound.rawValue, name: sound.rawValue) {
                preview.toggle(sound: sound, volume: previewVolume)
            }
        }
    }

    private var snoozeCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("SNOOZE")
            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("Snooze Duration")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(ForgePlural.count(alarm.snoozeMinutes, "minute"))
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .monospacedDigit()
                        .forgeWrapping()
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Stepper("Snooze Duration", value: $alarm.snoozeMinutes, in: 1...30, step: 1)
                    .labelsHidden()
                    .accessibilityValue(ForgePlural.count(alarm.snoozeMinutes, "minute"))
            }
        }
        .forgeContentCard()
    }

    private var volumeCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("VOLUME")
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                HStack {
                    Text("Peak Volume")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                    Spacer()
                    Text("\((alarm.effectiveMaxVolume * 100).forgeRoundedInt)%")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .monospacedDigit()
                }
                Slider(value: volumeBinding, in: ForgeAlarm.minVolume...1, step: 0.05)
                    .tint(.steel)
                    .accessibilityLabel("Peak volume")
                    .accessibilityValue("\((alarm.effectiveMaxVolume * 100).forgeRoundedInt) percent")
                Text("Of your iPhone volume, in Forge's wake screen. The backup tone always plays at full volume.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
            Toggle(isOn: $alarm.gradualVolume) {
                toggleLabel(
                    "Gradual Volume",
                    "Starts quiet, then a backup tone if you're still down."
                )
            }
            .tint(.steel)
            if alarm.gradualVolume {
                rampBlock
                    .forgeTransition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .forgeContentCard()
        .forgeAnimation(ForgeMotion.snappy, value: alarm.gradualVolume)
    }

    private var rampBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Text("Ramp Length")
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                ForgeChipButton(
                    label: "Wake tab (\(ForgeAlarmStore.shared.volumeRamp.rawValue))",
                    energy: .steel,
                    selected: alarm.rampCurve == nil
                ) {
                    alarm.rampCurve = nil
                }
                ForEach(VolumeRampCurve.allCases.filter { $0 != .instant }, id: \.self) { curve in
                    ForgeChipButton(
                        label: curve.rawValue,
                        energy: .steel,
                        selected: alarm.rampCurve == curve
                    ) {
                        alarm.rampCurve = curve
                    }
                }
            }
            Text((alarm.rampCurve ?? ForgeAlarmStore.shared.volumeRamp).description)
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
    }

    private var smartWakeCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("SMART WAKE")
            Toggle(isOn: $alarm.isSmartWake) {
                toggleLabel(
                    "Smart Wake",
                    "Earlier nudge if you might already be light. Hard alarm still fires."
                )
            }
            .tint(.steel)
            if alarm.isSmartWake {
                smartWindowBlock
                    .forgeTransition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .forgeContentCard()
        .forgeAnimation(ForgeMotion.snappy, value: alarm.isSmartWake)
    }

    private var smartWindowBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Text("Base window: \(alarm.smartWakeWindow) min. Tonight adapts from score, debt, and snooze history.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            ForgeSegmentedControl(
                smartWindowChoices,
                selection: $alarm.smartWakeWindow,
                accent: .steel,
                bleed: ForgeLayout.cardPadding
            )
        }
    }

    private func toggleLabel(_ title: String, _ footnote: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text(title)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
            Text(footnote)
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
    }
}
