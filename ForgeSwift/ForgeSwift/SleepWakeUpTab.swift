import SwiftUI
import ForgeCore

@MainActor
final class SleepWakeStore: ObservableObject {
    static let shared = SleepWakeStore()

    @Published var isRinging = false
    @Published private(set) var current: ForgeAlarm?
    @Published private(set) var snoozeCount = 0
    @Published private(set) var startedAt = Date()

    var remainingSnoozes: Int { max(0, SleepWakeEngine.maxSnoozes - snoozeCount) }

    func ring(_ alarm: ForgeAlarm) {
        if isRinging, current?.id == alarm.id {
            SleepWakePlayer.shared.ensurePlaying(for: alarm)
            return
        }
        current = alarm
        snoozeCount = 0
        startedAt = Date()
        isRinging = true
        UIApplication.shared.isIdleTimerDisabled = true
        SleepWindDownPlayer.shared.stop(deactivateSession: false)
        SleepWakePlayer.shared.start(for: alarm)
        ForgeHaptics.play(.warning)
        Task { await SleepAlarmScheduler.scheduleFailsafe(alarm: alarm) }
    }

    func ringFromNotification(alarmID: UUID?) {
        let alarm = ForgeAlarmStore.shared.alarm(id: alarmID)
            ?? ForgeAlarmStore.shared.next
            ?? ForgeAlarm()
        ring(alarm)
    }

    func dismiss() {
        WakeStruggleStore.record(snoozes: snoozeCount, on: startedAt)
        isRinging = false
        if let id = current?.id {
            SleepAlarmScheduler.cancelFailsafe(alarmID: id)
        }
        current = nil
        UIApplication.shared.isIdleTimerDisabled = false
        SleepWakePlayer.shared.stop()
    }

    func snooze() {
        guard let alarm = current, SleepWakeEngine.canSnooze(count: snoozeCount) else { return }
        snoozeCount += 1
        isRinging = false
        SleepAlarmScheduler.cancelFailsafe(alarmID: alarm.id)
        UIApplication.shared.isIdleTimerDisabled = false
        SleepWakePlayer.shared.stop()
        Task {
            let scheduled = await SleepAlarmScheduler.scheduleSnooze(alarm: alarm)
            if !scheduled {
                await MainActor.run { self.ring(alarm) }
            }
        }
    }

    func handleSnoozeAction(alarmID: UUID?) async {
        let alarm = ForgeAlarmStore.shared.alarm(id: alarmID)
            ?? current
            ?? ForgeAlarmStore.shared.next
            ?? ForgeAlarm()
        if !SleepWakeEngine.canSnooze(count: snoozeCount) {
            ring(alarm)
            return
        }
        snoozeCount += 1
        isRinging = false
        SleepAlarmScheduler.cancelFailsafe(alarmID: alarm.id)
        UIApplication.shared.isIdleTimerDisabled = false
        SleepWakePlayer.shared.stop()
        let scheduled = await SleepAlarmScheduler.scheduleSnooze(alarm: alarm)
        if !scheduled {
            await MainActor.run { ring(alarm) }
        }
    }
}

enum WakeScreenPreferences {
    private static let greetingKey = "forge.wake.greeting"
    private static let weatherKey = "forge.wake.showWeather"
    private static let workoutKey = "forge.wake.showWorkout"
    private static let sleepKey = "forge.wake.showSleepScore"

    static var greeting: String {
        get { UserDefaults.standard.string(forKey: greetingKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: greetingKey) }
    }

    static var showWeather: Bool {
        get { UserDefaults.standard.object(forKey: weatherKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: weatherKey) }
    }

    static var showWorkout: Bool {
        get { UserDefaults.standard.object(forKey: workoutKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: workoutKey) }
    }

    static var showSleepScore: Bool {
        get { UserDefaults.standard.object(forKey: sleepKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: sleepKey) }
    }
}

struct SleepWakeScreen: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var wake = SleepWakeStore.shared
    @ObservedObject private var alarms = ForgeAlarmStore.shared
    @State private var doneRoutine: Set<UUID> = []
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .largeTitle) private var clockSize: CGFloat = 48
    private let player = SleepWakePlayer.shared

    private var alarm: ForgeAlarm { wake.current ?? ForgeAlarm() }

    private func progress(at date: Date) -> Double {
        min(1, date.timeIntervalSince(wake.startedAt) / 24)
    }

    private var morningPrompt: String {
        SleepWakeCoach.morningPrompt(
            sleepScore: SleepData.lastNight(in: store.health.sleepData)?.score,
            lastNightHours: SleepData.lastNight(in: store.health.sleepData)?.totalHours
        )
    }

    var body: some View {
        TimelineView(.periodic(
            from: .now,
            by: Date().timeIntervalSince(wake.startedAt) < 24 ? 1 : 60
        )) { context in
            let now = context.date
            let progress = progress(at: now)
            ZStack {
                sunrise(progress: progress)
                VStack(spacing: 0) {
                    GeometryReader { geo in
                        ScrollView(showsIndicators: false) {
                            upperContent(progress: progress, date: now)
                                .frame(maxWidth: .infinity, minHeight: geo.size.height)
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .scrollBounceBehavior(.basedOnSize)
                    }
                    controls
                }
            }
            .interactiveDismissDisabled()
            .onAppear {
                SleepWakePlayer.shared.ensurePlaying(for: alarm)
            }
        }
    }

    // MARK: Upper content (scrolls when space runs out)

    private func upperContent(progress: Double, date: Date) -> some View {
        VStack(spacing: FDS.Spacing.xl) {
            VStack(spacing: FDS.Spacing.sm) {
                clockRing(progress: progress, date: date)
                Text(alarm.label)
                    .font(FDS.TypeScale.Dynamic.headline)
                    .foregroundColor(.white.opacity(0.82))
                    .multilineTextAlignment(.center)
                statusLines
            }
            routineRows
        }
        .padding(.horizontal, FDS.Spacing.xl)
        .padding(.vertical, FDS.Spacing.lg)
    }

    private func clockRing(progress: Double, date: Date) -> some View {
        ZStack {
            SleepWakeRing(progress: progress)
            Text(date.formatted(date: .omitted, time: .shortened))
                .font(ForgeFont.sans(ForgeLayout.scaledCap(clockSize, base: 48, maxGrowth: 1.3), weight: .semibold))
                .foregroundColor(.white)
                .monospacedDigit()
                .forgeGlanceText()
                .contentTransition(.numericText())
                .padding(.horizontal, FDS.Spacing.xl)
        }
    }

    @ViewBuilder
    private var statusLines: some View {
        if player.stage != .primary {
            Text(player.stage == .insistent
                 ? "Backup tone + pulse. Hold I'm up."
                 : "Backup tone. Still time to get up.")
                .font(HomeType.body)
                .foregroundColor(.white.opacity(0.88))
                .multilineTextAlignment(.center)
                .forgeWrapping()
        }
        if player.fault.isFailClosed {
            Text(player.fault.coachLine)
                .font(HomeType.body)
                .foregroundColor(.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .forgeWrapping()
                .padding(.top, FDS.Spacing.xs)
        }
        if !WakeScreenPreferences.greeting.isEmpty {
            Text(WakeScreenPreferences.greeting)
                .font(HomeType.body)
                .foregroundColor(.white.opacity(0.88))
                .multilineTextAlignment(.center)
                .forgeWrapping()
        }
        if WakeScreenPreferences.showSleepScore {
            Text(morningPrompt)
                .font(HomeType.body)
                .foregroundColor(.white.opacity(0.84))
                .multilineTextAlignment(.center)
                .forgeWrapping()
                .padding(.top, FDS.Spacing.sm)
        }
        if WakeScreenPreferences.showWorkout, let name = store.workout.todayWorkout?.name {
            Text(name)
                .font(HomeType.label)
                .foregroundColor(.white.opacity(0.8))
                .multilineTextAlignment(.center)
                .forgeWrapping()
        }
    }

    private var routineRows: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            ForEach(alarms.routine.filter(\.isEnabled).prefix(3)) { item in
                routineRow(item)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func routineRow(_ item: RoutineItem) -> some View {
        let done = doneRoutine.contains(item.id)
        return Button {
            ForgeHaptics.play(.selection)
            if done { doneRoutine.remove(item.id) }
            else { doneRoutine.insert(item.id) }
        } label: {
            HStack(spacing: FDS.Spacing.md) {
                Image(systemName: done ? "checkmark.circle.fill" : item.icon)
                    .foregroundStyle(done ? Color.vitality : Color.white.opacity(0.78))
                    .accessibilityHidden(true)
                Text(item.name)
                    .font(HomeType.status)
                    .foregroundStyle(done ? Color.white.opacity(0.72) : Color.white)
                    .strikethrough(done)
                    .lineLimit(2)
                    .layoutPriority(1)
                Spacer(minLength: FDS.Spacing.xs)
                Text("\(item.duration) min")
                    .font(HomeType.label)
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.78))
                    .forgeSingleLine()
            }
            .padding(.horizontal, FDS.Spacing.lg)
            .padding(.vertical, FDS.Spacing.md)
            .frame(minHeight: ForgeUX.minTap)
            .background(Color.white.opacity(done ? 0.20 : 0.10))
            .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                    .strokeBorder(Color.white.opacity(done ? 0.28 : 0.12), lineWidth: ForgeUX.hairline)
            )
        }
        .buttonStyle(ForgePressStyle(scale: 0.98))
        .forgeAnimation(ForgeMotion.snappy, value: done)
        .accessibilityLabel("\(item.name), \(item.duration) minutes")
        .accessibilityHint(done ? "Marks as not done" : "Marks as done")
        .accessibilityAddTraits(done ? .isSelected : [])
    }

    // MARK: Controls (always visible)

    private var controls: some View {
        VStack(spacing: FDS.Spacing.md) {
            HoldToWakeButton { wake.dismiss() }
            snoozeControl
            askAriaButton
        }
        .padding(.horizontal, FDS.Spacing.xl)
        .padding(.top, FDS.Spacing.sm)
        .padding(.bottom, FDS.Spacing.lg)
    }

    @ViewBuilder
    private var snoozeControl: some View {
        if wake.remainingSnoozes > 0 {
            Button {
                ForgeHaptics.play(.selection)
                wake.snooze()
            } label: {
                Text("Snooze \(alarm.snoozeMinutes) min · \(wake.remainingSnoozes) left")
                    .font(HomeType.status)
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.92))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Capsule().fill(Color.white.opacity(0.10)))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: ForgeUX.hairline))
                    .contentShape(Capsule())
            }
            .buttonStyle(ForgePressStyle(scale: 0.97))
            .accessibilityLabel("Snooze \(alarm.snoozeMinutes) minutes. \(wake.remainingSnoozes) remaining.")
        } else {
            Text("No snoozes left. Get up.")
                .font(HomeType.body)
                .foregroundStyle(Color.white.opacity(0.84))
                .multilineTextAlignment(.center)
                .forgeWrapping()
        }
    }

    private var askAriaButton: some View {
        Button {
            let prompt = morningPrompt
            wake.dismiss()
            store.openChat(with: prompt, voice: false)
        } label: {
            HStack(spacing: FDS.Spacing.sm) {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 18, amplitude: 0.22, showsPresence: true)
                    .accessibilityHidden(true)
                Text("Ask ARIA to start the morning")
                    .font(HomeType.label)
                    .multilineTextAlignment(.leading)
            }
            .foregroundStyle(Color.white.opacity(0.92))
            .frame(minHeight: ForgeUX.minTap)
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.97))
        .accessibilityHint("Dismisses the alarm and opens chat with ARIA")
    }

    private func sunrise(progress: Double) -> some View {
        let t = alarms.sunriseEnabled ? min(1, max(0, progress)) : 0.12
        return ZStack {
            LinearGradient(
                colors: [
                    SleepPalette.wakeNavy,
                    SleepPalette.wakeSlate,
                    SleepPalette.sunriseWarm.opacity(0.45 + 0.55 * t)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [ForgeProgressChrome.plate.opacity(0.16 + 0.34 * t), .clear],
                center: UnitPoint(x: 0.5, y: 0.22),
                startRadius: 8,
                endRadius: 220
            )
            RadialGradient(
                colors: [SleepPalette.sunriseMid.opacity(0.08 + 0.34 * t), Color.ember.opacity(0.10 + 0.40 * t), .clear],
                center: UnitPoint(x: 0.5, y: 0.80),
                startRadius: 10,
                endRadius: 300
            )
        }
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : Animation.easeInOut(duration: 1.0), value: t)
    }
}

struct SleepWakeRing: View {
    var progress: Double
    @ScaledMetric(relativeTo: .largeTitle) private var ringSize: CGFloat = 220

    var body: some View {
        let side = ForgeLayout.scaledCap(ringSize, base: 220, maxGrowth: 1.15)
        let clamped = min(1, max(0, progress))
        ZStack {
            Circle()
                .stroke(ForgeProgressChrome.plate.opacity(0.16), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(Color.ember.opacity(0.9), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

struct HoldToWakeButton: View {
    let action: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress: CGFloat = 0
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        Text(progress > 0.05 ? "Keep holding" : "Hold — I'm up")
            .font(FDS.TypeScale.Dynamic.headline)
            .foregroundStyle(Color.white)
            .multilineTextAlignment(.center)
            .padding(.horizontal, FDS.Spacing.lg)
            .padding(.vertical, FDS.Spacing.md)
            .frame(maxWidth: .infinity, minHeight: 58)
            .background(Capsule().fill(Color.white.opacity(0.16)))
            .overlay(alignment: .leading) {
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.ember.opacity(0.55))
                        .frame(width: geo.size.width * progress)
                }
            }
            .overlay(
                Capsule().strokeBorder(Color.white.opacity(progress > 0.05 ? 0.45 : 0.26), lineWidth: ForgeUX.stroke)
            )
            .clipShape(Capsule())
            .contentShape(Capsule())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in beginHold() }
                    .onEnded { _ in cancelHold() }
            )
            .accessibilityLabel("Hold to dismiss. I'm up.")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { action() }
            .onDisappear { cancelHold() }
    }

    private func beginHold() {
        guard holdTask == nil else { return }
        ForgeHaptics.play(.press)
        if reduceMotion {
            progress = 1
        } else {
            withAnimation(.linear(duration: 1.2)) { progress = 1 }
        }
        holdTask = Task {
            try? await Task.sleep(nanoseconds: 1_200_000_000)
            guard !Task.isCancelled else { return }
            ForgeHaptics.play(.success)
            action()
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        if reduceMotion {
            progress = 0
        } else {
            withAnimation(.easeOut(duration: 0.18)) { progress = 0 }
        }
    }
}

struct WakeUpTab: View {
    @EnvironmentObject private var hkService: HealthKitSleepService
    @EnvironmentObject private var appStore: AppStore
    @ObservedObject private var store = ForgeAlarmStore.shared
    @State private var sunriseDuration = 20
    @State private var colorTemp = 0.5

    private var tonightDecision: SleepTonightDecision {
        SleepTonightDecision.from(store: appStore)
    }

    private var coach: SleepWakeCoach {
        SleepWakeCoach.make(
            alarms: store.alarms,
            sleepScore: SleepData.lastNight(in: appStore.health.sleepData)?.score,
            lastNightHours: SleepData.lastNight(in: appStore.health.sleepData)?.totalHours,
            smartWindowMinutes: store.next.map {
                hkService.adaptiveSmartWakeMinutes(base: $0.smartWakeWindow, depth: store.sleeperDepth)
            }
        )
    }

    var body: some View {
        VStack(spacing: ForgeLayout.sectionGap) {
            NextWakePlanCard(coach: coach, decision: tonightDecision)

            SleeperDepthCard(
                depth: Binding(
                    get: { store.sleeperDepth },
                    set: { store.setSleeperDepth($0) }
                )
            )

            if store.next != nil {
                SmartWakeCard(
                    enabled: Binding(
                        get: { store.next?.isSmartWake ?? false },
                        set: { on in
                            guard var next = store.next else { return }
                            next.isSmartWake = on
                            store.upsert(next)
                        }
                    ),
                    windowMinutes: Binding(
                        get: { store.next?.smartWakeWindow ?? store.sleeperDepth.defaultWindow },
                        set: { mins in
                            guard var next = store.next else { return }
                            next.smartWakeWindow = mins
                            store.upsert(next)
                        }
                    ),
                    adaptedMinutes: store.next.map {
                        hkService.adaptiveSmartWakeMinutes(base: $0.smartWakeWindow, depth: store.sleeperDepth)
                    } ?? store.sleeperDepth.defaultWindow,
                    windowChoices: store.sleeperDepth.windowChoices
                )
            }

            AdaptiveSunriseCard(
                config: hkService.currentSunriseConfig,
                enabled: Binding(
                    get: { store.sunriseEnabled },
                    set: { store.setSunriseEnabled($0) }
                ),
                duration: $sunriseDuration,
                colorTemp: $colorTemp
            )
            .onChange(of: sunriseDuration) { _, value in
                hkService.applySunriseOverrides(durationMinutes: value, colorTemp: colorTemp)
            }
            .onChange(of: colorTemp) { _, value in
                hkService.applySunriseOverrides(durationMinutes: sunriseDuration, colorTemp: value)
            }

            WakeGreetingCard()

            VolumeRampCard(curve: Binding(
                get: { store.volumeRamp },
                set: { store.setVolumeRamp($0) }
            ))

            MorningRoutineCard(items: Binding(
                get: { store.routine },
                set: { store.setRoutine($0) }
            ))
        }
        .onAppear {
            let config = hkService.currentSunriseConfig
            sunriseDuration = config.durationMinutes
            colorTemp = config.colorTemp
        }
    }
}

/// The Wake tab's hero: the next alarm time, the cue and the one Ask ARIA entry point.
struct NextWakePlanCard: View {
    let coach: SleepWakeCoach
    var decision: SleepTonightDecision = SleepTonightDecision.make()
    @EnvironmentObject private var store: AppStore

    private var smartHardLine: String? {
        guard let smart = coach.smartFire, let hard = coach.hardFire else { return nil }
        let smartText = smart.formatted(date: .omitted, time: .shortened)
        let hardText = hard.formatted(date: .omitted, time: .shortened)
        return "Smart \(smartText)  ·  Hard \(hardText)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            ForgeCardHeader(title: "This wake", tint: .steel) {
                if coach.smartFire != nil {
                    ForgeVibeChip(label: "Smart wake", energy: .steel)
                }
            }
            leadBlock
            if decision.softerWake {
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(decision.receiptLine)
                        .font(HomeType.status)
                        .foregroundStyle(Color.ember)
                        .forgeWrapping()
                    Text("Softer wake window · same hard floor.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
            }
            Text(coach.cue)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            if let line = smartHardLine {
                HStack(spacing: ForgeLayout.rowGap) {
                    Image(systemName: "sunrise.fill")
                        .font(.system(size: FDS.Icon.xs, weight: .semibold))
                        .foregroundStyle(Color.steel)
                        .accessibilityHidden(true)
                    Text(line)
                        .font(HomeType.label)
                        .monospacedDigit()
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                    Spacer(minLength: 0)
                }
                .forgeWell()
            }
            if !store.sleepSurface.isPredictionReady {
                HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: FDS.Icon.xs, weight: .semibold))
                        .foregroundStyle(Color.steel)
                        .padding(.top, 2)
                        .accessibilityHidden(true)
                    Text("\(store.sleepSurface.learning.badgeLabel) · Hard alarm fires on time while Smart Wake learns from your first \(store.sleepSurface.requiredCalibrationDays) nights.")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                    Spacer(minLength: 0)
                }
            }
            askAriaButton
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard()
        .accessibilityElement(children: .contain)
    }

    private var leadBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            if let hard = coach.hardFire {
                Text(hard.formatted(date: .omitted, time: .shortened))
                    .font(HomeType.heroScore)
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
                    .forgeSingleLine()
                    .contentTransition(.numericText())
                Text(coach.headline)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            } else {
                Text(coach.headline)
                    .font(HomeType.sessionTitle)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
            }
        }
    }

    private var askAriaButton: some View {
        Button {
            let prompt = decision.softerWake
                ? "\(decision.receiptLine). \(coach.ariaPrompt)"
                : coach.ariaPrompt
            store.openChat(with: prompt, voice: false)
        } label: {
            HStack(spacing: FDS.Spacing.sm) {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 20, amplitude: 0.22, showsPresence: true)
                    .accessibilityHidden(true)
                Text(decision.softerWake ? "ARIA softens this wake" : "Ask ARIA about this morning")
                    .font(HomeType.label)
                    .foregroundStyle(Color.textPrimary)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: FDS.Spacing.xs)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap - 2 * ForgeLayout.tilePadding, alignment: .leading)
            .forgeWell()
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityHint("Opens chat with ARIA about this morning")
    }
}

struct SleeperDepthCard: View {
    @Binding var depth: SleeperDepth

    private var depthOptions: [ForgeSegmentOption<SleeperDepth>] {
        SleeperDepth.allCases.map { ForgeSegmentOption(value: $0, title: $0.title) }
    }

    var body: some View {
        WakeUpSection(icon: "bed.double.fill", title: "How you sleep", color: .steel) {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                Text("Deep and super-deep sleepers get a longer Smart Wake lead and a slower volume climb. Lifestyle coaching — iPhone cannot read live stage.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                ForgeSegmentedControl(
                    depthOptions,
                    selection: $depth,
                    accent: .steel,
                    bleed: ForgeLayout.cardPadding
                )
            }
        }
    }
}

struct SmartWakeCard: View {
    @Binding var enabled: Bool
    @Binding var windowMinutes: Int
    var adaptedMinutes: Int
    var windowChoices: [Int] = [15, 30, 45]

    @State private var showDetail = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var leadOptions: [ForgeSegmentOption<Int>] {
        windowChoices.map { ForgeSegmentOption(value: $0, title: "\($0) min") }
    }

    private var detailText: String {
        "iPhone cannot stream live stage. Tonight's lead is \(adaptedMinutes) min from last night's score, debt, and how heavy you sleep — your pick is the base. The hard alarm still stands."
    }

    var body: some View {
        WakeUpSection(icon: "waveform.path.ecg", title: "Smart Wake", color: .steel) {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                Toggle(isOn: $enabled) {
                    Text("Earlier nudge, then the hard alarm")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                }
                .tint(.steel)
                .frame(minHeight: ForgeUX.minTap)

                explanation

                if enabled {
                    leadWindow
                        .forgeTransition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                }
            }
            .forgeAnimation(ForgeMotion.snappy, value: enabled)
        }
    }

    private var explanation: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text("When Apple delivers a sample in the window, Forge can nudge earlier if you're in light or core sleep.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            if showDetail {
                Text(detailText)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                    .transition(.opacity)
            }
            ForgeTextLink(title: "How Smart Wake works", accent: .steel, expanded: showDetail) {
                withAnimation(reduceMotion ? nil : ForgeMotion.smooth) { showDetail.toggle() }
            }
        }
    }

    private var leadWindow: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(alignment: .firstTextBaseline) {
                Text("Lead window")
                    .font(HomeType.label)
                    .foregroundStyle(Color.textSecondary)
                Spacer(minLength: FDS.Spacing.xs)
                Text(adaptedMinutes == windowMinutes
                     ? "\(windowMinutes) min tonight"
                     : "\(adaptedMinutes) min tonight (base \(windowMinutes)m)")
                    .font(HomeType.micro)
                    .monospacedDigit()
                    .foregroundStyle(Color.steel)
            }
            ForgeSegmentedControl(
                leadOptions,
                selection: $windowMinutes,
                accent: .steel,
                bleed: ForgeLayout.cardPadding + ForgeLayout.tilePadding
            )
            leadTimeline
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
    }

    private var leadTimeline: some View {
        let maxWindow = CGFloat(max(1, windowChoices.last ?? 45))
        let fraction = min(1, CGFloat(adaptedMinutes) / maxWindow)
        return HStack(spacing: FDS.Spacing.sm) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.trackFill)
                    Capsule()
                        .fill(Color.steel)
                        .frame(width: geo.size.width * fraction)
                }
            }
            .frame(height: 8)
            .forgeAnimation(ForgeMotion.snappy, value: adaptedMinutes)
            VStack(spacing: ForgeLayout.labelValueGap) {
                Image(systemName: "alarm.fill")
                    .font(.system(size: FDS.Icon.xs))
                    .foregroundStyle(Color.steel)
                Text("Alarm")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Smart Wake opens \(adaptedMinutes) minutes before the alarm")
    }
}

struct VolumeRampCard: View {
    @Binding var curve: VolumeRampCurve

    var body: some View {
        WakeUpSection(icon: "speaker.wave.3.fill", title: "Volume Ramp", color: .steel) {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                VStack(spacing: ForgeLayout.tileGap) {
                    ForEach(VolumeRampCurve.allCases, id: \.self) { option in
                        rampRow(option)
                    }
                }

                Text(WakeStruggleStore.isRepeatStruggler()
                     ? "Mornings have been sticky, so this wake starts loud and a backup tone takes over sooner."
                     : "Volume climbs, then a backup tone if you're still down.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()

                VolumeRampPreview(curve: curve)
            }
        }
    }

    private func rampRow(_ option: VolumeRampCurve) -> some View {
        let selected = curve == option
        return Button {
            curve = option
            ForgeHaptics.play(.selection)
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(
                    systemImage: option.icon,
                    tint: selected ? Color.steel : Color.textTertiary
                )
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(option.rawValue)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    Text(option.description)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .lineLimit(2)
                }
                .layoutPriority(1)
                Spacer(minLength: FDS.Spacing.xs)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: FDS.Icon.lg))
                        .foregroundStyle(Color.steel)
                        .accessibilityHidden(true)
                }
            }
            .forgeWell()
            .overlay(selectionStroke(selected))
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .forgeAnimation(ForgeMotion.snappy, value: curve)
        .accessibilityLabel("\(option.rawValue), \(option.description)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func selectionStroke(_ selected: Bool) -> some View {
        RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
            .strokeBorder(selected ? Color.steel.opacity(0.45) : Color.clear, lineWidth: ForgeUX.stroke)
    }
}

struct VolumeRampPreview: View {
    let curve: VolumeRampCurve
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private func height(for x: CGFloat) -> CGFloat {
        CGFloat(SleepVolumeRamp.gain(
            elapsed: TimeInterval(x) * curve.rampSeconds,
            seconds: curve.rampSeconds
        ))
    }

    private var climbLabel: String {
        curve == .instant ? "Immediate" : "\(Int(curve.rampSeconds.rounded()))s climb"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack {
                Text("Volume preview")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                Spacer(minLength: FDS.Spacing.xs)
                Text(climbLabel)
                    .font(HomeType.micro)
                    .monospacedDigit()
                    .foregroundStyle(Color.steel)
            }
            GeometryReader { geo in
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(0..<80, id: \.self) { i in
                        let x = CGFloat(i) / 79
                        let h = height(for: x)
                        Rectangle()
                            .fill(Color.steel.opacity(0.3 + h * 0.5))
                            .frame(width: geo.size.width / 80, height: geo.size.height * h)
                    }
                }
                .animation(reduceMotion ? nil : ForgeMotion.smooth, value: curve)
            }
            .frame(height: 44)
            .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.xs, style: .continuous))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Volume preview, \(curve.rawValue). \(curve.description)")
    }
}

struct MorningRoutineCard: View {
    @Binding var items: [RoutineItem]
    @State private var editMode = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var totalMinutes: Int { items.filter { $0.isEnabled }.reduce(0) { $0 + $1.duration } }
    private var enabledCount: Int { items.filter { $0.isEnabled }.count }

    private var motion: Animation? { reduceMotion ? nil : ForgeMotion.smooth }

    var body: some View {
        WakeUpSection(icon: "checklist", title: "Morning Routine", color: .steel) {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                summaryRow

                VStack(spacing: ForgeLayout.rowGap) {
                    ForEach(Array(items.indices), id: \.self) { index in
                        routineRow(index: index)
                    }
                }
                .animation(motion, value: items.map { $0.id })
            }
        }
    }

    private var summaryRow: some View {
        HStack(spacing: FDS.Spacing.md) {
            Text("\(enabledCount) active · \(totalMinutes) min")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .monospacedDigit()
                .contentTransition(.numericText())
            Spacer(minLength: FDS.Spacing.sm)
            ForgeTextLink(title: editMode ? "Done" : "Edit", accent: .steel) {
                withAnimation(motion) { editMode.toggle() }
            }
            .accessibilityHint(editMode ? "Finishes editing morning routine" : "Edits routine order and durations")
        }
    }

    private func routineRow(index: Int) -> some View {
        let item = $items[index]
        let enabled = item.wrappedValue.isEnabled
        return VStack(alignment: .leading, spacing: ForgeLayout.tileGap) {
            Toggle(isOn: item.isEnabled) {
                HStack(spacing: ForgeLayout.rowGap) {
                    ForgeIconWell(
                        systemImage: item.wrappedValue.icon,
                        tint: enabled ? Color.steel : Color.textMuted
                    )
                    VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                        Text(item.wrappedValue.name)
                            .font(HomeType.status)
                            .foregroundStyle(enabled ? Color.textPrimary : Color.textTertiary)
                            .lineLimit(2)
                        Text("\(item.wrappedValue.duration) min")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                            .monospacedDigit()
                    }
                }
            }
            .tint(.steel)

            if editMode {
                Stepper(value: item.duration, in: 1...60, step: 1) {
                    Text("Duration")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                }
                .tint(.steel)
                .accessibilityLabel("\(item.wrappedValue.name) duration")
                .accessibilityValue("\(item.wrappedValue.duration) minutes")

                if items.count > 1 {
                    HStack(spacing: ForgeLayout.chipGap) {
                        ForgeChipButton(label: "Move up", icon: "chevron.up", energy: .steel) {
                            moveItem(from: index, by: -1)
                        }
                        .disabled(index == 0)
                        .opacity(index == 0 ? ForgeDS.disabledOpacity : 1)
                        .accessibilityLabel("Move \(item.wrappedValue.name) up")

                        ForgeChipButton(label: "Move down", icon: "chevron.down", energy: .steel) {
                            moveItem(from: index, by: 1)
                        }
                        .disabled(index == items.count - 1)
                        .opacity(index == items.count - 1 ? ForgeDS.disabledOpacity : 1)
                        .accessibilityLabel("Move \(item.wrappedValue.name) down")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .animation(motion, value: enabled)
    }

    private func moveItem(from index: Int, by offset: Int) {
        let target = index + offset
        guard items.indices.contains(index), items.indices.contains(target) else { return }
        withAnimation(motion) {
            items.swapAt(index, target)
        }
    }
}

struct WakeGreetingCard: View {
    @EnvironmentObject private var store: AppStore
    @ObservedObject private var alarms = ForgeAlarmStore.shared

    @State private var greeting = WakeScreenPreferences.greeting
    @State private var showWeather = WakeScreenPreferences.showWeather
    @State private var showWorkout = WakeScreenPreferences.showWorkout
    @State private var showSleepScore = WakeScreenPreferences.showSleepScore

    private var firstName: String {
        store.profile.userProfile.name.components(separatedBy: " ").first ?? ""
    }

    /// The greeting this person would write for themselves, not the one the
    /// demo shipped with. It used to read "Good morning, Akshith" for everybody.
    private var defaultGreeting: String {
        firstName.isEmpty ? "Good morning 🌅" : "Good morning, \(firstName) 🌅"
    }

    private var previewTime: String {
        let time = alarms.next?.time ?? ForgeAlarm().time
        return time.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        WakeUpSection(icon: "hand.wave.fill", title: "Wake Screen", color: .steel) {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                preview

                TextField("Wake greeting…", text: $greeting)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textPrimary)
                    .tint(Color.steel)
                    .submitLabel(.done)
                    .accessibilityLabel("Wake greeting")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .forgeWell()

                VStack(spacing: 0) {
                    WakeToggle(label: "Show sleep score", value: $showSleepScore, color: .steel)
                    WakeToggle(label: "Show weather", value: $showWeather, color: .steel)
                    WakeToggle(label: "Show today's workout", value: $showWorkout, color: .steel)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeWell()
            }
        }
        .onAppear {
            if greeting.isEmpty { greeting = defaultGreeting }
        }
        .onChange(of: greeting) { _, value in WakeScreenPreferences.greeting = value }
        .onChange(of: showWeather) { _, value in WakeScreenPreferences.showWeather = value }
        .onChange(of: showWorkout) { _, value in WakeScreenPreferences.showWorkout = value }
        .onChange(of: showSleepScore) { _, value in WakeScreenPreferences.showSleepScore = value }
    }

    private var preview: some View {
        VStack(spacing: FDS.Spacing.md) {
            Text(previewTime)
                .font(HomeType.heroScore)
                .foregroundStyle(Color.white)
                .monospacedDigit()
                .forgeSingleLine()
            Text(greeting)
                .font(HomeType.body)
                .foregroundStyle(Color.white.opacity(0.88))
                .multilineTextAlignment(.center)
                .forgeWrapping()
            ForgeFlowLayout(spacing: FDS.Spacing.sm, lineSpacing: ForgeLayout.chipGap, alignment: .center) {
                if showSleepScore {
                    Label(sleepScoreText, systemImage: "moon.stars.fill")
                        .foregroundStyle(Color.steel)
                }
                if showWeather {
                    Label("Local weather", systemImage: "sun.max.fill")
                        .foregroundStyle(Color.amber)
                }
                if showWorkout {
                    Label(store.workout.todayWorkout?.name ?? "Rest day", systemImage: "dumbbell.fill")
                        .foregroundStyle(Color.ember)
                }
            }
            .font(HomeType.micro)
        }
        .padding(FDS.Spacing.lg)
        .frame(maxWidth: .infinity, minHeight: 140)
        .background(
            RoundedRectangle(cornerRadius: FDS.Radius.lg, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            SleepPalette.wakeNavy,
                            SleepPalette.wakeSlate,
                            SleepPalette.sunriseWarm.opacity(0.28)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
        )
        .overlay(
            RoundedRectangle(cornerRadius: FDS.Radius.lg, style: .continuous)
                .strokeBorder(Color.wellBorder, lineWidth: ForgeUX.hairline)
        )
        .accessibilityElement(children: .combine)
    }

    private var sleepScoreText: String {
        SleepData.lastNight(in: store.health.sleepData).map { "Sleep \($0.score)" } ?? "Sleep"
    }
}

struct WakeToggle: View {
    let label: String
    @Binding var value: Bool
    let color: Color
    var body: some View {
        Toggle(isOn: $value) {
            Text(label)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
        }
        .tint(color)
        .frame(minHeight: ForgeUX.minTap)
    }
}

struct WakeUpSection<Content: View>: View {
    let icon: String
    let title: String
    let color: Color
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title)
            content()
        }
        .forgeContentCard(tint: .steel)
    }
}

struct ChronotypeBadge: View {
    @EnvironmentObject var hkService: HealthKitSleepService
    let onTap: () -> Void

    var body: some View {
        Button {
            ForgeHaptics.play(.selection)
            onTap()
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: hkService.userProfile.chronotype.icon, tint: .steel)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("\(hkService.userProfile.chronotype.displayName) Chronotype")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    Text(hkService.userProfile.chronotype.tagline)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
                .layoutPriority(1)
                Spacer(minLength: FDS.Spacing.xs)
                Image(systemName: "slider.horizontal.3")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
                    .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
            .forgeContentCard(tint: .steel, padding: ForgeLayout.compactCardPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens Sleep Profile preferences")
    }
}

struct AdaptiveSunriseCard: View {
    let config: AdaptiveSunriseConfig
    @Binding var enabled: Bool
    @Binding var duration: Int
    @Binding var colorTemp: Double

    private var displayColor: Color {
        if colorTemp < 0.3 { return SleepPalette.sunriseWarm }
        if colorTemp < 0.7 { return SleepPalette.sunriseMid }
        return SleepPalette.sunriseCool
    }

    private var temperatureLabel: String {
        colorTemp < 0.3 ? "2700K Warm" : colorTemp < 0.7 ? "3500K Neutral" : "5000K Cool"
    }

    private var temperatureGradient: LinearGradient {
        LinearGradient(
            colors: SleepPalette.sunriseRamp,
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private var intensityStops: [Color] {
        [
            SleepPalette.sunriseWarm,
            SleepPalette.sunriseMid,
            SleepPalette.sunrisePale,
            SleepPalette.sunriseCool,
            Color.steel
        ]
    }

    var body: some View {
        WakeUpSection(icon: "sunrise.fill", title: "Adaptive Sunrise", color: .steel) {
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                Toggle(isOn: $enabled) {
                    Text("Gradual light increase")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                }
                .tint(.steel)
                .frame(minHeight: ForgeUX.minTap)

                Text(config.rationale)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()

                if enabled {
                    sunriseControls
                        .forgeTransition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                }
            }
            .forgeAnimation(ForgeMotion.snappy, value: enabled)
        }
    }

    private var sunriseControls: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Stepper(value: $duration, in: 5...60, step: 5) {
                HStack(spacing: FDS.Spacing.sm) {
                    Text("Duration")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                    Spacer(minLength: FDS.Spacing.xs)
                    Text("\(duration) min")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                }
            }
            .tint(.steel)
            .accessibilityLabel("Duration")
            .accessibilityValue("\(duration) minutes")

            temperatureBlock
            intensityDots
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
    }

    private var temperatureBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeAdaptiveStack(spacing: ForgeLayout.pairGap, alignment: .firstTextBaseline) {
                Text("Color Temperature")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(temperatureLabel)
                    .font(HomeType.label)
                    .foregroundStyle(displayColor)
            }
            ZStack(alignment: .bottom) {
                temperatureGradient
                    .frame(height: 24)
                    .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                            .strokeBorder(Color.wellBorder, lineWidth: ForgeUX.hairline)
                    )
                Slider(value: $colorTemp)
                    .tint(.clear)
                    .padding(.horizontal, 2)
                    .accessibilityLabel("Color temperature")
                    .accessibilityValue(temperatureLabel)
            }
        }
    }

    private var intensityDots: some View {
        HStack(spacing: FDS.Spacing.sm) {
            ForEach(Array(intensityStops.enumerated()), id: \.offset) { index, stopColor in
                let t = Double(index + 1) / Double(intensityStops.count)
                Circle()
                    .fill(stopColor)
                    .frame(width: 8, height: 8)
                    .frame(maxWidth: .infinity)
                    .opacity(0.3 + t * Double(config.intensity))
            }
        }
        .frame(height: 16)
        .accessibilityHidden(true)
    }
}
