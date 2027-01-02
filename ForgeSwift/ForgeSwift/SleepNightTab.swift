import SwiftUI
import UIKit
import ForgeCore

struct SleepDayTab: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService
    @State private var showMindfulnessSounds = false

    private var presence: SleepSurfacePresence { store.sleepSurface }

    private var isInitialLoading: Bool {
        presence.kind == .loading
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                if isInitialLoading {
                    ForgeSkeletonBlock(height: 88, cornerRadius: FDS.Radius.xl)
                    ForgeSkeletonBlock(height: 160, cornerRadius: FDS.Radius.xl)
                    ForgeSkeletonBlock(height: 120, cornerRadius: FDS.Radius.xl)
                } else if presence.showsEmptyCard {
                    SleepSourceStrip(presence: presence)
                    SleepLearningCalibrationCard()
                    ForgeEmptyStateCard(
                        icon: "moon.zzz.fill",
                        title: presence.emptyTitle,
                        message: presence.emptyMessage,
                        accent: Color.indigo,
                        cta: presence.emptyCTA,
                        action: {
                            Task {
                                if store.health.healthKitLive {
                                    await hkService.refreshFromAppleHealth(into: store, force: true)
                                } else {
                                    await store.reconnectHealthKit()
                                    await hkService.refreshFromAppleHealth(into: store, force: true)
                                }
                                hkService.refreshLearningStatus(from: store)
                            }
                        }
                    )
                    if let window = hkService.lastInBedWindow {
                        SleepInBedFact(window: window)
                    }
                    SleepMindfulnessCard(mode: .day, onOpenSounds: { showMindfulnessSounds = true })
                    SleepLifestyleCaption()
                } else {
                    SleepSourceStrip(presence: presence)
                    SleepLearningCalibrationCard(compact: true)
                    EnergyScheduleCard()
                    SleepDebtMeterCard()
                    SleepLastNightStrip()
                    SleepMorningSummaryCard()
                    SleepFeelingCheckIn()
                    AISleepPredictionCard()
                    AIPersonalizedGoalsView()
                    AISmartRecommendationsView()
                    SleepMindfulnessCard(mode: .day, onOpenSounds: { showMindfulnessSounds = true })
                    SleepStreakCard()
                    SleepLifestyleCaption()
                }
            }
            .forgeScreenInsets(top: ForgeLayout.screenTop)
        }
        .sheet(isPresented: $showMindfulnessSounds) {
            NavigationStack {
                SleepSoundsTab(initialFilter: .mindfulness)
                    .environmentObject(store)
                    .background(Color.background.ignoresSafeArea())
                    .navigationTitle("Sounds")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showMindfulnessSounds = false }
                                .foregroundStyle(Color.steel)
                                .fontWeight(.semibold)
                        }
                    }
            }
            .presentationDragIndicator(.visible)
        }
    }
}

struct SleepNightTab: View {
    @EnvironmentObject var store: AppStore
    @Binding var showPersonalization: Bool
    @State private var showSounds = false
    @State private var soundFilter: SoundLibraryFilter = .all
    @State private var showTonightDetails = false
    @State private var showMoreNight = false

    private var tonightDecision: SleepTonightDecision {
        SleepTonightDecision.from(store: store)
    }

    private var coach: SleepBedtimeCoach {
        let softDay = store.health.readiness.overall < 60 || tonightDecision.softerWake
        return SleepBedtimeCoach.make(from: store.health.sleepData, lowEnergyDay: softDay)
    }

    @EnvironmentObject var hkService: HealthKitSleepService

    private var hkInBedActive: Bool { hkService.inBedStartedAt != nil }

    private func openSounds(_ filter: SoundLibraryFilter = .all) {
        soundFilter = filter
        showSounds = true
    }

    private var askAriaButton: some View {
        Button {
            store.openChat(with: tonightDecision.ariaLine, voice: false)
        } label: {
            HStack(spacing: ForgeLayout.rowGap) {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 22, amplitude: 0.24, showsPresence: true)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("ARIA walks tonight's move")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    Text(tonightDecision.receiptLine)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
                Spacer(minLength: ForgeLayout.pairGap)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(Color.textTertiary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: ForgeUX.minTap)
            .forgeContentCard(tint: .aurora, padding: ForgeLayout.compactCardPadding)
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityHint("Opens a chat with ARIA")
    }

    var body: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                SleepSourceStrip(presence: store.sleepSurface)
                if !store.sleepSurface.isPredictionReady {
                    SleepLearningCalibrationCard()
                }

                SleepNightFlagship()

                SleepChapterHeader(
                    eyebrow: "TONIGHT",
                    lead: "Bedtime, then the wind-down if you want it."
                )
                SleepTonightHero(coach: coach, decision: tonightDecision)
                if hkInBedActive {
                    SleepInBedCard()
                }
                ForgeTextLink(
                    title: "Wind-down, sounds, and in-bed",
                    accent: .steel,
                    expanded: showTonightDetails
                ) {
                    withForgeMotion(ForgeMotion.smooth) { showTonightDetails.toggle() }
                }
                if showTonightDetails {
                    SleepTonightPrimaryNudge(decision: tonightDecision, onSounds: { openSounds(.all) })
                    if !hkInBedActive {
                        SleepInBedCard()
                    }
                    SleepEveningStoryCard(store: store, coach: coach, decision: tonightDecision)
                    SleepWindDownRitual(coach: coach, onSounds: { openSounds(.sleep) })
                    SleepTonightSoundDock(
                        onMore: { openSounds(.all) },
                        onAppleMusic: { openSounds(.appleMusic) }
                    )
                    SleepMindfulnessCard(mode: .tonight, onOpenSounds: { openSounds(.mindfulness) })
                    askAriaButton
                }

                SleepChapterHeader(
                    eyebrow: "MORE",
                    lead: "Room, rhythm, and the longer notes."
                )
                ForgeTextLink(
                    title: "Sleep details",
                    accent: .steel,
                    expanded: showMoreNight
                ) {
                    withForgeMotion(ForgeMotion.smooth) { showMoreNight.toggle() }
                }
                if showMoreNight {
                    AISleepEnvironmentView()
                    ChronotypeBadge(onTap: { showPersonalization = true })
                    SleepLifestyleCaption()
                }
            }
            .forgeScreenInsets(top: ForgeLayout.screenTop)
        }
        .sheet(isPresented: $showSounds) {
            NavigationStack {
                SleepSoundsTab(initialFilter: soundFilter)
                    .environmentObject(store)
                    .background(Color.background.ignoresSafeArea())
                    .navigationTitle("Sounds")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { showSounds = false }
                                .foregroundStyle(Color.steel)
                                .fontWeight(.semibold)
                        }
                    }
            }
            .presentationDragIndicator(.visible)
        }
    }
}

struct SleepInBedFact: View {
    let window: InBedWindow
    /// True when the fact sits inside another card; it then renders as a well
    /// instead of a second glass card.
    var nested: Bool = false

    private var windowLine: String {
        let start = window.start.formatted(date: .omitted, time: .shortened)
        let end = window.end.formatted(date: .omitted, time: .shortened)
        return "\(start) → \(end) · \(EnergySchedule.durationLabel(window.hours))"
    }

    private var factContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text("Last in-bed window")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .accessibilityAddTraits(.isHeader)
            Text(windowLine)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .monospacedDigit()
                .forgeWrapping()
            Text("In-bed is not a sleep score. Stages land when Apple Watch or iPhone records the night.")
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var body: some View {
        if nested {
            factContent.forgeWell()
        } else {
            factContent.forgeContentCard(tint: .steel)
        }
    }
}

struct SleepInBedCard: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService
    @Environment(\.scenePhase) private var scenePhase
    @State private var showLogSheet = false
    @State private var logStart = Calendar.current.date(byAdding: .hour, value: -8, to: Date()) ?? Date()
    @State private var logEnd = Date()
    @State private var writeFailed = false
    @State private var isSaving = false

    private var logDurationHours: Double {
        max(0, logEnd.timeIntervalSince(logStart) / 3600)
    }

    private var isValidLogRange: Bool {
        logEnd.timeIntervalSince(logStart) >= 60
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "IN BED") {
                if hkService.inBedStartedAt != nil {
                    ForgeCardMeta(text: "Active", color: .steel)
                }
            }

            if let start = hkService.inBedStartedAt {
                activeContent(since: start)
            } else {
                idleContent
            }

            if writeFailed {
                Text("Connect Apple Health to save this window. The clock stays until it writes.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.warning)
                    .forgeWrapping()
            }
        }
        .forgeContentCard(tint: .steel)
        .sheet(isPresented: $showLogSheet) {
            logSheet
        }
    }

    private func activeContent(since start: Date) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            TimelineView(.animation(minimumInterval: 30, paused: scenePhase != .active)) { context in
                let hours = context.date.timeIntervalSince(start) / 3600
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("In bed since \(start.formatted(date: .omitted, time: .shortened))")
                        .font(HomeType.sessionTitle)
                        .foregroundStyle(Color.textPrimary)
                        .monospacedDigit()
                        .forgeWrapping()
                    Text("\(EnergySchedule.durationLabel(hours)) so far. Tap I'm up to write this window to Apple Health.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .monospacedDigit()
                        .forgeWrapping()
                }
                .accessibilityElement(children: .combine)
            }
            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                ForgeSecondaryButton(title: "I'm up", icon: "checkmark", accent: .steel, isLoading: isSaving) {
                    Task {
                        isSaving = true
                        writeFailed = false
                        let ok = await hkService.endInBed()
                        writeFailed = !ok
                        if ok {
                            ForgeHaptics.play(.success)
                            await hkService.refreshFromAppleHealth(into: store)
                        }
                        isSaving = false
                    }
                }
                ForgeSecondaryButton(title: "Cancel", icon: "xmark", accent: .steel) {
                    ForgeHaptics.play(.selection)
                    hkService.cancelInBed()
                }
            }
        }
    }

    private var idleContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            Text("Log the window you were actually in bed. Apple Health still owns stages.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                ForgeSecondaryButton(title: "I'm in bed", icon: "bed.double.fill", accent: .steel) {
                    ForgeHaptics.play(.press)
                    hkService.beginInBed()
                    writeFailed = false
                }
                ForgeSecondaryButton(title: "Log a window", icon: "clock.badge.checkmark", accent: .steel) {
                    logEnd = Date()
                    logStart = Calendar.current.date(byAdding: .hour, value: -8, to: logEnd) ?? logEnd
                    writeFailed = false
                    showLogSheet = true
                }
            }
            if let window = hkService.lastInBedWindow {
                SleepInBedFact(window: window, nested: true)
            }
        }
    }

    private var logSheet: some View {
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                    VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                        ForgeCardHeader(
                            "IN-BED WINDOW",
                            meta: isValidLogRange ? EnergySchedule.durationLabel(logDurationHours) : "Check times",
                            metaColor: isValidLogRange ? .steel : .warning,
                            tint: .steel
                        )
                        DatePicker("Got in bed", selection: $logStart)
                            .font(HomeType.status)
                            .tint(.steel)
                            .forgeWell()
                        DatePicker("Got up", selection: $logEnd)
                            .font(HomeType.status)
                            .tint(.steel)
                            .forgeWell()
                        if !isValidLogRange {
                            Text("Got up must be at least 1 minute after got in bed.")
                                .font(HomeType.body)
                                .foregroundStyle(Color.warning)
                                .forgeWrapping()
                        }
                    }
                    .forgeContentCard(tint: .steel)
                }
                .forgeScreenInsets(top: FDS.Spacing.lg)
            }
            .background(Color.background.ignoresSafeArea())
            .navigationTitle("Log in-bed")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { showLogSheet = false }
                        .foregroundStyle(Color.textSecondary)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            isSaving = true
                            writeFailed = false
                            let ok = await hkService.logInBedWindow(startedAt: logStart, endedAt: logEnd)
                            writeFailed = !ok
                            if ok {
                                ForgeHaptics.play(.success)
                                showLogSheet = false
                                await hkService.refreshFromAppleHealth(into: store)
                            }
                            isSaving = false
                        }
                    }
                    .disabled(!isValidLogRange || isSaving)
                    .fontWeight(.semibold)
                    .foregroundStyle(isValidLogRange ? Color.steel : Color.textTertiary)
                }
            }
        }
        .presentationDetents([.medium])
        .presentationDragIndicator(.visible)
    }
}

struct SleepTonightHero: View {
    let coach: SleepBedtimeCoach
    var decision: SleepTonightDecision
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 30, paused: scenePhase != .active)) { context in
            let live = coach.advancing(now: context.date)
            VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
                ForgeCardHeader(title: "TONIGHT", tint: .steel) {
                    if let badge = phaseBadge(live.phase) {
                        ForgeCardMeta(text: badge, color: phaseColor(live.phase))
                    }
                }
                Text(live.headline)
                    .font(HomeType.sessionTitle)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
                    Text(live.bedtimeLabel)
                        .font(HomeType.heroScore)
                        .foregroundStyle(Color.steel)
                        .monospacedDigit()
                        .forgeSingleLine()
                        .layoutPriority(1)
                    Text(live.countdownLabel == "now" ? "lights out" : "in \(live.countdownLabel)")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .monospacedDigit()
                        .forgeWrapping()
                }
                if let progress = windDownProgress(live: live, now: context.date) {
                    VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                        ForgeProgressBar(fraction: progress, tint: phaseColor(live.phase), height: 6)
                        HStack {
                            Text("Wind-down \(live.windDownStart.formatted(date: .omitted, time: .shortened))")
                            Spacer()
                            Text("Lights out \(live.bedtimeLabel)")
                        }
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .monospacedDigit()
                    }
                }
                Text(decision.receiptLine)
                    .font(HomeType.status)
                    .foregroundStyle(Color.ember)
                    .forgeWrapping()
                Text(live.cue)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeContentCard()
            .accessibilityElement(children: .combine)
            .accessibilityLabel("Tonight. \(live.headline). Bedtime \(live.bedtimeLabel), \(live.countdownLabel == "now" ? "lights out now" : "in \(live.countdownLabel)"). \(decision.receiptLine). \(live.cue)")
        }
        .transaction { transaction in
            if reduceMotion { transaction.animation = nil }
        }
    }

    private func phaseBadge(_ phase: SleepBedtimePhase) -> String? {
        switch phase {
        case .dayplan: return nil
        case .approaching: return "Soon"
        case .windDown: return "Wind-down"
        case .lightsOut: return "Lights out"
        case .overdue: return "Past window"
        }
    }

    private func phaseColor(_ phase: SleepBedtimePhase) -> Color {
        switch phase {
        case .dayplan, .approaching: return .steel
        case .windDown: return .aurora
        case .lightsOut, .overdue: return .ember
        }
    }

    private func windDownProgress(live: SleepBedtimeCoach, now: Date) -> Double? {
        guard live.phase == .windDown || live.phase == .lightsOut || live.phase == .overdue else {
            return nil
        }
        let span = live.bedtime.timeIntervalSince(live.windDownStart)
        guard span > 0 else { return 1 }
        return min(1, max(0, now.timeIntervalSince(live.windDownStart) / span))
    }
}

/// Ranked primary evening nudge — caffeine or wind-down — then sound dock payoff.
/// ARIA owns the pick; the dock is the ritual payoff.
struct SleepTonightPrimaryNudge: View {
    let decision: SleepTonightDecision
    var onSounds: () -> Void
    @EnvironmentObject private var store: AppStore

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(
                title: decision.quietWeek ? "ARIA · QUIET WEEK" : "ARIA'S PICK TONIGHT",
                tint: .ember
            )
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(decision.actionTitle)
                    .font(HomeType.sessionTitle)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(decision.because)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                Text(decision.dockPayoffHint)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
            .accessibilityElement(children: .combine)

            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                if decision.primary != .caffeineCutoff {
                    ForgeSecondaryButton(title: "Open sound dock", icon: "speaker.wave.2.fill", accent: .steel) {
                        onSounds()
                    }
                    .accessibilityHint("Opens the wind-down sound library")
                }
                Button {
                    store.openChat(with: decision.ariaLine, voice: false)
                } label: {
                    HStack(spacing: ForgeLayout.rowGap) {
                        ARIAIdentityMark(state: .idle, mood: .energized, size: 20, amplitude: 0.22, showsPresence: true)
                            .accessibilityHidden(true)
                        Text("Walk it with ARIA")
                            .font(HomeType.status)
                            .foregroundStyle(Color.textPrimary)
                            .lineLimit(2)
                        Spacer(minLength: 0)
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: FDS.Icon.xs, weight: .semibold))
                            .foregroundStyle(Color.textTertiary)
                            .accessibilityHidden(true)
                    }
                    .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
                    .forgeWell()
                }
                .buttonStyle(ForgePressStyle())
                .accessibilityLabel("Walk it with ARIA")
                .accessibilityHint("Opens chat so ARIA guides tonight's one move")
            }
        }
        .forgeContentCard(tint: .ember)
        .accessibilityElement(children: .contain)
    }
}

struct SleepEveningStoryCard: View {
    let store: AppStore
    let coach: SleepBedtimeCoach
    var decision: SleepTonightDecision

    private var lastNight: SleepNight? {
        guard let night = SleepData.lastNight(in: store.health.sleepData) else { return nil }
        let start = night.onset ?? Date().addingTimeInterval(-night.totalHours * 3600)
        var cursor = start
        var segments: [SleepStageSegment] = []
        func add(_ minutes: Int, _ stage: SleepStage) {
            guard minutes > 0 else { return }
            let end = cursor.addingTimeInterval(Double(minutes) * 60)
            segments.append(SleepStageSegment(start: cursor, end: end, stage: stage))
            cursor = end
        }
        add(night.deepMinutes, .deep)
        add(night.remMinutes, .rem)
        add(night.lightMinutes, .core)
        add(night.awakeMinutes, .awake)
        return segments.isEmpty ? nil : SleepNight(segments: segments)
    }

    private var morningFeeling: SleepFeeling? {
        guard let key = SleepData.lastNight(in: store.health.sleepData)?.date else { return nil }
        return SleepFeelingStore.feeling(on: key)
    }

    private var windDown: WindDownPlan? {
        let onsets = store.health.sleepData.compactMap(\.onset)
        let minutes = store.health.sleepData.map { $0.totalHours * 60 }
        guard let base = WindDownPredictor.plan(
            recentOnsets: onsets,
            recentSleepMinutes: minutes
        ) else { return nil }
        return WindDownPredictor.applyingDecision(base, decision: decision)
    }

    var body: some View {
        let story = SleepStoryEngine.story(
            night: lastNight,
            readiness: ReadinessScore(
                overall: store.health.readiness.overall,
                sleepQuality: store.health.readiness.sleepQuality,
                recovery: store.health.readiness.recoveryScore,
                confidence: store.health.healthKitLive ? 0.8 : 0.4
            )
        )
        let plan = SleepStoryEngine.tonightPlan(
            plan: windDown,
            night: lastNight,
            highCognitiveLoadDay: SleepCognitiveLoad.isHighDay(),
            feeling: morningFeeling
        )
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("EVENING NARRATIVE")
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                Text(story)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(decision.receiptLine)
                    .font(HomeType.status)
                    .foregroundStyle(Color.ember)
                    .forgeWrapping()
                Text(plan)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            HStack(spacing: ForgeLayout.rowGap) {
                Image(systemName: "moon.stars.fill")
                    .font(.system(size: FDS.Icon.xs, weight: .semibold))
                    .foregroundStyle(Color.steel)
                    .accessibilityHidden(true)
                Text("Wind-down \(coach.countdownLabel == "now" ? "is now" : "in \(coach.countdownLabel)") · lights out \(coach.bedtimeLabel)")
                    .font(HomeType.label)
                    .monospacedDigit()
                    .foregroundStyle(Color.steel)
                    .forgeWrapping()
                Spacer(minLength: 0)
            }
            .forgeWell()
        }
        .forgeContentCard(tint: .aurora)
        .accessibilityElement(children: .combine)
    }
}

struct SleepWindDownRitual: View {
    let coach: SleepBedtimeCoach
    var onSounds: () -> Void
    @State private var dimmed = false
    @State private var parked = false
    @State private var previousBrightness: CGFloat?
    @ScaledMetric(relativeTo: .caption) private var stepBadgeSize: CGFloat = 28
    private let player = SleepWindDownPlayer.shared

    private var phoneDetail: String {
        if parked {
            return "Wind-down sound is on. Charge it outside the bed."
        }
        if coach.phase == .overdue || coach.phase == .lightsOut {
            return "Charge it outside the bed. A short wind-down still counts."
        }
        return "Set it down when the sound starts. Bed is the next room, not the next tab."
    }

    private var completedSteps: Int {
        (dimmed ? 1 : 0) + (player.isPlaying ? 1 : 0) + (parked ? 1 : 0)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("GET TO BED", meta: "\(completedSteps)/3", metaColor: completedSteps == 3 ? .vitality : .steel)
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                dimRow
                soundRow
                phoneRow
            }
        }
        .forgeContentCard(tint: .steel)
        .onDisappear {
            restoreBrightnessIfNeeded()
        }
    }

    private var dimRow: some View {
        Button {
            ForgeHaptics.play(.press)
            if !dimmed {
                previousBrightness = ForegroundScreenBrightness.current
                ForegroundScreenBrightness.set(min(ForegroundScreenBrightness.current, 0.18))
                withForgeMotion(ForgeMotion.snappy) { dimmed = true }
            } else if let previousBrightness {
                ForegroundScreenBrightness.set(previousBrightness)
                withForgeMotion(ForgeMotion.snappy) { dimmed = false }
            }
        } label: {
            ritualRow(
                step: "1",
                title: dimmed ? "Room dimmed" : "Dim the room",
                detail: dimmed
                    ? "Brightness is down. Tap again to restore."
                    : SleepLifestyleCopy.dimRoomCue,
                done: dimmed
            )
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .accessibilityValue(dimmed ? "Dimmed" : "Normal")
        .accessibilityHint(dimmed ? "Restores the screen brightness" : "Lowers the screen brightness")
    }

    private var soundRow: some View {
        let musicPlaying = SleepMusicSession.shared.isPlaying
        let soundActive = player.isPlaying || musicPlaying
        let activeLabel = player.isPlaying
            ? player.activeMixTitle
            : (SleepMusicSession.shared.pick?.title ?? "Apple Music")
        return Button(action: onSounds) {
            ritualRow(
                step: "2",
                title: soundActive ? "Sound is playing" : "Start a sound",
                detail: soundActive
                    ? "\(activeLabel) · tap to open the library."
                    : "Stereo sleep mixes, mindfulness drones, or your Apple Music playlists — thirty minutes, then bed.",
                done: soundActive
            )
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .accessibilityHint("Opens the sound library")
    }

    private var phoneRow: some View {
        Button {
            ForgeHaptics.play(.press)
            withForgeMotion(ForgeMotion.snappy) { parked = true }
            if !player.isPlaying {
                player.start(kind: .brown, minutes: 30)
            }
        } label: {
            ritualRow(
                step: "3",
                title: parked ? "Phone is parked" : "Phone stays here",
                detail: phoneDetail,
                done: parked
            )
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .accessibilityHint("Starts thirty minutes of brown noise if no sound is playing")
    }

    private func restoreBrightnessIfNeeded() {
        guard dimmed, let previousBrightness else { return }
        ForegroundScreenBrightness.set(previousBrightness)
        dimmed = false
    }

    private func stepBadge(step: String, done: Bool) -> some View {
        let badge = ForgeLayout.scaledCap(stepBadgeSize, base: 28)
        let tint: Color = done ? .vitality : .steel
        return ZStack {
            Circle()
                .fill(tint.opacity(done ? 0.22 : 0.14))
            Circle()
                .strokeBorder(tint.opacity(done ? 0.42 : 0.28), lineWidth: ForgeUX.hairline)
            if done {
                Image(systemName: "checkmark")
                    .font(.system(size: FDS.Icon.xs, weight: .bold))
                    .foregroundStyle(tint)
            } else {
                Text(step)
                    .font(HomeType.label)
                    .foregroundStyle(tint)
                    .forgeGlanceText()
            }
        }
        .frame(width: badge, height: badge)
        .accessibilityHidden(true)
    }

    private func ritualRow(step: String, title: String, detail: String, done: Bool) -> some View {
        HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            stepBadge(step: step, done: done)
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(title)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                Text(detail)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityAddTraits(done ? AccessibilityTraits.isSelected : AccessibilityTraits())
    }
}

struct SleepTonightSoundDock: View {
    var onMore: () -> Void
    var onAppleMusic: (() -> Void)? = nil
    private let player = SleepWindDownPlayer.shared
    private let musicSession = SleepMusicSession.shared

    private var featuredPresets: [SoundMixPreset] {
        Array(SoundLibraryCatalog.presets.prefix(3))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "WIND-DOWN SOUND") {
                if player.isPlaying || musicSession.isPlaying {
                    HStack(spacing: FDS.Spacing.sm) {
                        SoundWaveformBadge(playing: player.isPlaying || musicSession.isPlaying)
                        ForgeTextLink(title: "Library", accent: .steel, action: onMore)
                    }
                } else {
                    ForgeTextLink(title: "Library", accent: .steel, action: onMore)
                }
            }

            if player.isPlaying {
                playingContent
            } else if musicSession.isPlaying, let pick = musicSession.pick {
                appleMusicPlayingContent(pick)
            } else {
                pickerContent
            }
        }
        .forgeContentCard(tint: .steel)
    }

    private var playingContent: some View {
        @Bindable var bindablePlayer = player
        let leadTint = player.activeTrack?.tint ?? player.kind.color
        let leadIcon = player.activeTrack?.icon ?? player.kind.icon
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: leadIcon, tint: leadTint)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(player.activeMixTitle)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    SleepCountdownLabel(player: player)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .monospacedDigit()
                        .forgeWrapping()
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            HStack(spacing: ForgeLayout.rowGap) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: FDS.Icon.xs))
                    .foregroundStyle(Color.textTertiary)
                    .accessibilityHidden(true)
                Slider(value: $bindablePlayer.volume, in: 0...1)
                    .tint(leadTint)
                    .accessibilityLabel("Sound volume")
                Image(systemName: "speaker.wave.3.fill")
                    .font(.system(size: FDS.Icon.xs))
                    .foregroundStyle(Color.textTertiary)
                    .accessibilityHidden(true)
            }

            ForgeSecondaryButton(title: "Stop", icon: "stop.fill", accent: .steel) {
                ForgeHaptics.play(.selection)
                player.stop()
            }
        }
    }

    private func appleMusicPlayingContent(_ pick: MusicPick) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: pick.icon, tint: .steel)
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text(pick.title)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                    if let range = musicSession.countdownRange {
                        Text(timerInterval: range, countsDown: true)
                            .font(HomeType.body)
                            .foregroundStyle(Color.steel)
                            .monospacedDigit()
                    } else {
                        Text("Apple Music · Playing")
                            .font(HomeType.body)
                            .foregroundStyle(Color.textTertiary)
                    }
                }
                Spacer(minLength: 0)
            }
            .accessibilityElement(children: .combine)

            ForgeSecondaryButton(title: "Stop Apple Music", icon: "stop.fill", accent: .steel) {
                ForgeHaptics.play(.selection)
                musicSession.stop()
            }
        }
    }

    private var pickerContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.interactiveChipLineGap) {
                ForEach(featuredPresets) { preset in
                    ForgeChipButton(label: preset.title, icon: preset.icon, energy: preset.tint) {
                        player.startPreset(preset, minutes: 30)
                    }
                    .accessibilityLabel("Start \(preset.title)")
                    .accessibilityHint(preset.subtitle)
                }
                ForEach(SleepSoundKind.tonightPicks.prefix(2)) { kind in
                    ForgeChipButton(label: kind.displayName, icon: kind.icon, energy: .steel) {
                        player.start(kind: kind, minutes: 30)
                    }
                    .accessibilityLabel("Start \(kind.displayName)")
                    .accessibilityHint(kind.blurb)
                }
                if let onAppleMusic {
                    ForgeChipButton(label: "Apple Music", icon: "music.note", energy: .steel) {
                        onAppleMusic()
                    }
                    .accessibilityHint("Opens your Apple Music library with the sleep timer")
                }
            }
            Text("Stereo procedural mixes on this phone, plus your Apple Music playlists and full Mindfulness library.")
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
    }
}

/// Stage colors are a categorical data palette with no design token, so the
/// one literal is declared once here. Awake uses the miss steel, never red.
private enum SleepStagePalette {
    static let deep = Color.steel
    static let rem = Color.aurora
    static let light = SleepPalette.lightStage
    static let awake = ForgeProgressChrome.miss
}

struct SleepLastNightStrip: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService
    @State private var stage = "Deep"

    private var night: SleepData? { SleepData.lastNight(in: store.health.sleepData) }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            if let night {
                if night.hasStages {
                    ForgeCardHeader(
                        "Last night",
                        meta: "\(night.efficiencyPercent)% efficient",
                        metaColor: .steel
                    )
                } else {
                    ForgeCardHeader("Last night")
                }
                headline(for: night)
                if night.hasStages {
                    SleepHypnogram(night: night, height: 72, selected: stage) { picked in
                        withForgeMotion(ForgeMotion.smooth) { stage = picked }
                    }
                    SleepStageLegend(night: night, selected: $stage)
                } else {
                    Text("Sleep stages not recorded")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                if let flag = hkService.lastDepthResult?.headline {
                    Text(flag)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
            } else {
                ForgeCardHeader("Last night")
                ForgeEmptyNote(
                    title: "No night on file",
                    message: store.sleepSurface.lastNightEmptyOrStaleMessage,
                    systemImage: "moon.zzz.fill",
                    tint: .steel
                )
            }
        }
        .forgeContentCard(tint: .steel)
    }

    private var scoreReady: Bool {
        store.health.sleepData.count >= SleepCalibrationState.readyNights
    }

    private func headline(for night: SleepData) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            if scoreReady {
                ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
                    Text("\(night.score)")
                        .font(HomeType.heroScore)
                        .foregroundStyle(HomeReadiness.color(night.score))
                        .monospacedDigit()
                        .forgeSingleLine()
                        .layoutPriority(1)
                    Text(HomeReadiness.label(night.score))
                        .font(HomeType.body)
                        .foregroundStyle(HomeReadiness.color(night.score))
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Sleep score \(night.score) out of 100, \(HomeReadiness.label(night.score))")
            } else {
                Text(SleepCalibrationState.from(scoredNights: store.health.sleepData.count).caption)
                    .font(HomeType.body)
                    .foregroundStyle(Color.steel)
                    .forgeWrapping()
            }
            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
                Text(EnergySchedule.durationLabel(night.totalHours))
                    .font(scoreReady ? HomeType.metric : HomeType.heroScore)
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
                    .forgeSingleLine()
                    .layoutPriority(1)
                Text("asleep")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
            }
            Text("\(night.clock(night.onset)) → \(night.clock(night.wake))")
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .monospacedDigit()
                .forgeWrapping()
        }
    }
}

struct SleepLastNightDetail: View {
    @EnvironmentObject var store: AppStore
    @State private var stage = "Deep"

    private var night: SleepData? { SleepData.lastNight(in: store.health.sleepData) }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Night detail · est.")
            if let night {
                detailContent(for: night)
            } else {
                emptyContent
            }
        }
        .forgeContentCard(tint: .steel)
    }

    private func detailContent(for night: SleepData) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeAdaptiveStack(spacing: ForgeLayout.rowGap, alignment: .firstTextBaseline) {
                Text(EnergySchedule.durationLabel(night.totalHours))
                    .font(HomeType.metric)
                    .foregroundStyle(Color.textPrimary)
                    .monospacedDigit()
                    .forgeSingleLine()
                    .layoutPriority(1)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: ForgeLayout.labelValueGap) {
                    if store.health.sleepData.count >= SleepCalibrationState.readyNights {
                        Text("\(night.score)")
                            .font(HomeType.metric)
                            .foregroundStyle(HomeReadiness.color(night.score))
                            .monospacedDigit()
                            .forgeSingleLine()
                        Text("score")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                        Text("50/30/20")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                    } else {
                        Text(SleepCalibrationState.from(scoredNights: store.health.sleepData.count).caption)
                            .font(HomeType.body)
                            .foregroundStyle(Color.steel)
                            .forgeWrapping()
                        Text("no score yet")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel(
                    store.health.sleepData.count >= SleepCalibrationState.readyNights
                        ? "Sleep score \(night.score) out of 100. Fifty percent time asleep versus need, thirty percent bedtime consistency, twenty percent interruptions."
                        : "No sleep score yet. \(SleepCalibrationState.from(scoredNights: store.health.sleepData.count).caption)"
                )
            }
            if night.hasStages {
                Text("\(night.clock(night.onset))  →  \(night.clock(night.wake))   ·   \(night.efficiencyPercent)% of time in bed was sleep · stages est.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
                SleepHypnogram(night: night, height: 92, selected: stage) { picked in
                    withForgeMotion(ForgeMotion.smooth) { stage = picked }
                }
                stageStats(for: night)
            } else {
                Text("\(night.clock(night.onset))  →  \(night.clock(night.wake))   ·   Sleep stages not recorded")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
    }

    private func stageStats(for night: SleepData) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeStatGrid(columns: 4) {
                stageCell("Deep", night.deepMinutes, SleepStagePalette.deep)
                stageCell("REM", night.remMinutes, SleepStagePalette.rem)
                stageCell("Light", night.lightMinutes, SleepStagePalette.light)
                stageCell("Awake", night.awakeMinutes, SleepStagePalette.awake)
            }
            Text(SurfaceTalk.sleepStage(name: stage, minutes: stageMinutes(stage, night: night)))
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func stageCell(_ name: String, _ minutes: Int, _ color: Color) -> some View {
        let selected = stage == name
        return Button {
            ForgeHaptics.play(.selection)
            withForgeMotion(ForgeMotion.smooth) { stage = name }
        } label: {
            ForgeStatTile(label: name, value: "\(minutes)m", energy: color, icon: "circle.fill")
                .overlay(
                    RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                        .stroke(selected ? color.opacity(0.55) : Color.clear, lineWidth: ForgeUX.stroke)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.97))
        .accessibilityHint("Explains this part of the night")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func stageMinutes(_ name: String, night: SleepData) -> Int {
        switch name {
        case "Deep": return night.deepMinutes
        case "REM": return night.remMinutes
        case "Light": return night.lightMinutes
        default: return night.awakeMinutes
        }
    }

    private var emptyContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeEmptyNote(
                title: "No night on file",
                message: store.sleepSurface.lastNightEmptyOrStaleMessage,
                systemImage: "moon.zzz.fill",
                tint: .steel
            )
            SleepLifestyleCaption()
        }
    }
}

private extension SleepSurfacePresence {
    /// `lastNightEmptyMessage` is blank while the feed is live, but the newest
    /// night on file can still be older than yesterday — say so instead of nothing.
    var lastNightEmptyOrStaleMessage: String {
        lastNightEmptyMessage.isEmpty
            ? "No night recorded since yesterday. Last night will land here once it syncs."
            : lastNightEmptyMessage
    }
}

/// Share of the night in each stage. Width is minutes, not the order the
/// night happened — bout samples are not on `SleepData`.
/// `SleepResearchHook.timeline` still waits for that brief.
struct SleepHypnogram: View {
    let night: SleepData
    var height: CGFloat = 64
    var selected: String? = nil
    var onSelect: ((String) -> Void)? = nil
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var resolvedHeight: CGFloat {
        let growth: CGFloat = dynamicTypeSize.isAccessibilitySize ? 1.25 : 1
        return max(44, height * growth)
    }

    private var bands: [SleepStageRibbon.Band] {
        SleepStageRibbon.bands(
            deep: night.deepMinutes,
            rem: night.remMinutes,
            light: night.lightMinutes,
            awake: night.awakeMinutes
        )
    }

    var body: some View {
        GeometryReader { geo in
            let active = bands.filter { $0.minutes > 0 }
            let gaps = SleepStageRibbon.gap * CGFloat(max(0, active.count - 1))
            let innerW = max(0, geo.size.width - FDS.Spacing.sm * 2 - gaps)
            let innerH = max(0, geo.size.height - FDS.Spacing.sm * 2)
            let widths = SleepStageRibbon.widths(
                minutes: bands.map(\.minutes),
                innerWidth: innerW
            )
            let dimmedOpacity: Double = contrast == .increased ? 0.45 : 0.35
            ZStack {
                RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous)
                    .fill(Color.wellFill)
                    .overlay(
                        RoundedRectangle(cornerRadius: FDS.Radius.sm, style: .continuous)
                            .strokeBorder(Color.wellBorder, lineWidth: ForgeUX.hairline)
                    )
                HStack(alignment: .center, spacing: SleepStageRibbon.gap) {
                    ForEach(Array(bands.enumerated()), id: \.element.id) { index, band in
                        let name = SleepStageRibbon.name(for: band.id)
                        let isSelected = selected == nil || selected == name
                        Button {
                            ForgeHaptics.play(.selection)
                            onSelect?(name)
                        } label: {
                            RoundedRectangle(cornerRadius: FDS.Radius.xs, style: .continuous)
                                .fill(SleepStageRibbon.color(for: band.id))
                                .opacity(isSelected ? 1 : dimmedOpacity)
                                .overlay(
                                    RoundedRectangle(cornerRadius: FDS.Radius.xs, style: .continuous)
                                        .strokeBorder(
                                            selected == name ? Color.textPrimary.opacity(0.6) : Color.clear,
                                            lineWidth: ForgeUX.stroke
                                        )
                                )
                        }
                        .buttonStyle(.plain)
                        .frame(width: max(0, widths[index]), height: innerH)
                        .accessibilityHidden(true)
                    }
                }
                .padding(FDS.Spacing.sm)
            }
        }
        .frame(height: resolvedHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(SleepStageRibbon.voiceOver(
            deep: night.deepMinutes,
            rem: night.remMinutes,
            light: night.lightMinutes,
            awake: night.awakeMinutes
        ))
        .accessibilityHint("The stage labels explain each part of the night.")
        .transaction { transaction in
            if reduceMotion { transaction.animation = nil }
        }
    }
}

/// Composition math for the sleep stage ribbon. Order is Deep, REM, light,
/// awake. Empty stages drop out. This is share of time, not a bout timeline.
enum SleepStageRibbon {
    struct Band: Equatable, Identifiable {
        var id: String
        var minutes: Int
    }

    static let gap: CGFloat = 2
    static let minBand: CGFloat = 6

    static func bands(deep: Int, rem: Int, light: Int, awake: Int) -> [Band] {
        [
            Band(id: "deep", minutes: max(0, deep)),
            Band(id: "rem", minutes: max(0, rem)),
            Band(id: "light", minutes: max(0, light)),
            Band(id: "awake", minutes: max(0, awake)),
        ].filter { $0.minutes > 0 }
    }

    /// Display name for a band id. Matches the legend and stat-cell names
    /// the stage selection uses.
    static func name(for id: String) -> String {
        switch id {
        case "deep": return "Deep"
        case "rem": return "REM"
        case "light": return "Light"
        default: return "Awake"
        }
    }

    static func color(for id: String) -> Color {
        switch id {
        case "deep": return SleepStagePalette.deep
        case "rem": return SleepStagePalette.rem
        case "light": return SleepStagePalette.light
        case "awake": return SleepStagePalette.awake
        default: return SleepStagePalette.light
        }
    }

    /// Every recorded stage keeps `minBand`. The rest of the width follows
    /// minutes. If the floor does not fit, bands share the track evenly.
    static func widths(minutes: [Int], innerWidth: CGFloat) -> [CGFloat] {
        let activeCount = minutes.filter { $0 > 0 }.count
        guard activeCount > 0, innerWidth > 0 else {
            return Array(repeating: 0, count: minutes.count)
        }
        let total = minutes.reduce(0, +)
        guard total > 0 else {
            return Array(repeating: 0, count: minutes.count)
        }
        let reserved = minBand * CGFloat(activeCount)
        if reserved >= innerWidth {
            let each = innerWidth / CGFloat(activeCount)
            return minutes.map { $0 > 0 ? each : 0 }
        }
        let flexible = innerWidth - reserved
        return minutes.map { minutes in
            guard minutes > 0 else { return 0 }
            return minBand + flexible * CGFloat(minutes) / CGFloat(total)
        }
    }

    static func voiceOver(deep: Int, rem: Int, light: Int, awake: Int) -> String {
        "Share of the night, not the order it happened. Deep \(max(0, deep)) minutes, REM \(max(0, rem)), light \(max(0, light)), awake \(max(0, awake))."
    }
}

struct SleepStageLegend: View {
    let night: SleepData
    @Binding var selected: String

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeFlowLayout(lineSpacing: ForgeLayout.interactiveChipLineGap) {
                legend("Deep", night.deepMinutes, SleepStagePalette.deep)
                legend("REM", night.remMinutes, SleepStagePalette.rem)
                legend("Light", night.lightMinutes, SleepStagePalette.light)
                legend("Awake", night.awakeMinutes, SleepStagePalette.awake)
            }
            Text(SurfaceTalk.sleepStage(name: selected, minutes: minutes(selected)))
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func minutes(_ name: String) -> Int {
        switch name {
        case "Deep": return night.deepMinutes
        case "REM": return night.remMinutes
        case "Light": return night.lightMinutes
        default: return night.awakeMinutes
        }
    }

    private func legend(_ name: String, _ minutes: Int, _ color: Color) -> some View {
        let isOn = selected == name
        return Button {
            ForgeHaptics.play(.selection)
            withForgeMotion(ForgeMotion.smooth) { selected = name }
        } label: {
            HStack(spacing: FDS.Spacing.xs) {
                Circle().fill(color).frame(width: 6, height: 6)
                    .accessibilityHidden(true)
                Text("\(name) \(minutes)m")
                    .font(HomeType.micro)
                    .foregroundStyle(isOn ? Color.textPrimary : Color.textTertiary)
                    .monospacedDigit()
                    .forgeSingleLine()
            }
            .padding(.horizontal, FDS.Spacing.sm)
            .padding(.vertical, FDS.Spacing.xs)
            .background(Capsule().fill(isOn ? color.opacity(0.14) : Color.clear))
            .overlay(
                Capsule().stroke(isOn ? color.opacity(0.32) : Color.clear, lineWidth: ForgeUX.hairline)
            )
            .forgeTapOutset(vertical: ForgeLayout.chipTapOutset)
        }
        .buttonStyle(ForgePressStyle(scale: 0.96))
        .accessibilityLabel("\(name), \(minutes) minutes")
        .accessibilityHint("Explains this part of the night")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct SleepDebtMeterCard: View {
    @EnvironmentObject var store: AppStore
    @EnvironmentObject var hkService: HealthKitSleepService
    @ScaledMetric(relativeTo: .caption) private var weekPlotSize: CGFloat = 102

    private var meter: SleepDebtMeter.Result {
        let need = hkService.estimatedSleepNeed(from: store.health.sleepData)
        let byDate = SleepDebtMeter.uniquedNightsByDate(store.health.sleepData.map { ($0.date, $0.totalHours) })
        let hours = Array(store.health.sleepData.map(\.totalHours).reversed())
        return SleepDebtMeter.make(
            nightsByDate: byDate,
            needHours: need,
            asleepHoursOldestFirst: hours
        )
    }

    private var chartVoiceOverSummary: String {
        meter.days.map { day in
            day.hours.map {
                "\(day.weekday) \(SleepDebtMeter.hoursLabel($0))\(day.missed ? " short" : "")"
            } ?? "\(day.weekday) no night on file"
        }.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(
                "14-day stretch",
                meta: meter.headline,
                metaColor: .steel
            )
            if meter.days.isEmpty {
                ForgeEmptyNote(title: "No night on file", systemImage: "moon.zzz.fill", tint: .steel)
            } else {
                chart
                legendRow
            }
            Text(meter.detail)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .forgeContentCard(tint: .steel)
        .accessibilityElement(children: .contain)
    }

    private var chart: some View {
        let plot = ForgeLayout.scaledCap(weekPlotSize, base: 102)
        let maxBar = plot * 0.76
        return VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            ZStack(alignment: .top) {
                // Target sleep-need line at full bar height.
                Rectangle()
                    .fill(Color.wellBorder)
                    .frame(height: ForgeUX.hairline)
                    .padding(.top, max(0, plot - maxBar - FDS.Spacing.lg))
                    .accessibilityHidden(true)

                HStack(alignment: .bottom, spacing: FDS.Spacing.sm) {
                    ForEach(meter.days) { day in
                        VStack(spacing: FDS.Spacing.sm) {
                            Capsule()
                                .fill(day.missed ? ForgeProgressChrome.miss.opacity(0.72) : Color.ember.opacity(0.88))
                                .frame(maxWidth: .infinity)
                                .frame(height: max(10, CGFloat(day.fill) * maxBar))
                            Text(day.weekday)
                                .font(HomeType.micro)
                                .foregroundStyle(Color.textTertiary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: plot, alignment: .bottom)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Last 7 nights against your sleep need. \(chartVoiceOverSummary)")
    }

    private var legendRow: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            legendDot(color: Color.ember.opacity(0.88), label: "Met need")
            legendDot(color: ForgeProgressChrome.miss.opacity(0.72), label: "Short of need")
            Spacer(minLength: 0)
        }
        .accessibilityHidden(true)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: FDS.Spacing.xs) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(label)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
        }
    }
}

/// iOS 27 deprecates `UIScreen.main`. Brightness belongs to the foreground window scene.
enum ForegroundScreenBrightness {
    static var current: CGFloat {
        screen?.brightness ?? 0.5
    }

    static func set(_ value: CGFloat) {
        screen?.brightness = value
    }

    private static var screen: UIScreen? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let foreground = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return foreground?.screen
    }
}

