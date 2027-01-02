import SwiftUI
import ForgeCore

struct SleepView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject private var hkService = HealthKitSleepService.shared
    @State private var storedTab: SleepTab = SleepTab.suggested(
        hour: Calendar.current.component(.hour, from: Date())
    )
    @State private var showSleepPersonalization = false

    @ObservedObject private var alarmStore = ForgeAlarmStore.shared

    /// Show a waiting deep link's page from the first render. The environment
    /// store isn't available in init; onAppear stores this page and clears it.
    private var selectedTab: SleepTab {
        get {
            SleepTab.requested(by: store.navigation.pendingSleepTab) ?? storedTab
        }
        nonmutating set {
            storedTab = newValue
        }
    }

    private var presence: SleepSurfacePresence { store.sleepSurface }

    /// Nil when the newest stored night is older than yesterday.
    private var lastNight: SleepData? { SleepData.lastNight(in: store.health.sleepData) }

    private var tonightDecision: SleepTonightDecision {
        SleepTonightDecision.from(store: store)
    }

    private var tonightCoach: SleepBedtimeCoach {
        SleepBedtimeCoach.make(
            from: store.health.sleepData,
            lowEnergyDay: store.health.readiness.overall < 60 || tonightDecision.softerWake
        )
    }

    private var wakeCoach: SleepWakeCoach {
        SleepWakeCoach.make(
            alarms: alarmStore.alarms,
            sleepScore: lastNight?.score,
            lastNightHours: lastNight?.totalHours,
            smartWindowMinutes: alarmStore.next.map {
                hkService.adaptiveSmartWakeMinutes(base: $0.smartWakeWindow, depth: alarmStore.sleeperDepth)
            }
        )
    }

    private var headerSubtitle: String {
        if selectedTab == .alarms {
            if alarmStore.delivery.needsAttention {
                return alarmStore.delivery.headline
            }
            return wakeCoach.headline
        }
        let coach = tonightCoach
        return coach.phase == .dayplan
            ? "Energy first. Night second."
            : coach.headline
    }

    /// Pull to refresh on Day and Night: re-reads Apple Health now (a new
    /// night, a late Watch sync) instead of waiting for the next automatic pull.
    private func pullFromAppleHealth() async {
        await hkService.refreshFromAppleHealth(into: store, force: true)
        hkService.refreshLearningStatus(from: store)
    }

    private func consumePendingSleepTab() {
        guard let leaf = store.navigation.pendingSleepTab else { return }
        if let tab = SleepTab.requested(by: leaf) {
            storedTab = tab
        }
        store.navigation.pendingSleepTab = nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            SleepBackground().ignoresSafeArea()

            VStack(spacing: 0) {
                SleepHeaderView(
                    selectedTab: selectedTab,
                    subtitle: headerSubtitle,
                    presence: presence,
                    onAskAria: {
                        let decision = tonightDecision
                        let prompt: String
                        if selectedTab == .alarms {
                            let wake = wakeCoach
                            prompt = decision.softerWake
                                ? "\(decision.receiptLine). \(wake.ariaPrompt)"
                                : wake.ariaPrompt
                        } else {
                            prompt = decision.ariaLine
                        }
                        store.openChat(with: prompt, voice: false)
                    },
                    onPersonalize: { showSleepPersonalization = true },
                    onTabSelect: { selectedTab = $0 }
                )

                TabView(selection: Binding(
                    get: { selectedTab },
                    set: { selectedTab = $0 }
                )) {
                    SleepDayTab()
                        .environmentObject(hkService)
                        .refreshable { await pullFromAppleHealth() }
                        .tag(SleepTab.day)

                    SleepNightTab(
                        showPersonalization: $showSleepPersonalization
                    )
                    .environmentObject(hkService)
                    .refreshable { await pullFromAppleHealth() }
                    .tag(SleepTab.night)

                    AlarmTab()
                        .environmentObject(hkService)
                        .environmentObject(store)
                        .tag(SleepTab.alarms)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(reduceMotion ? nil : ForgeMotion.smooth, value: selectedTab)
            }
        }
        .sheet(isPresented: $showSleepPersonalization) {
            SleepPersonalizationSheet()
                .environmentObject(hkService)
                .environmentObject(store)
        }
        .onAppear {
            consumePendingSleepTab()
            hkService.refreshLearningStatus(from: store)
        }
        .onChange(of: store.navigation.pendingSleepTab) { _, _ in consumePendingSleepTab() }
        .onChange(of: store.health.sleepData.count) { _, _ in
            hkService.refreshLearningStatus(from: store)
        }
        .onChange(of: hkService.lastInBedWindow) { _, _ in
            hkService.refreshLearningStatus(from: store)
        }
        .task {
            await hkService.refreshFromAppleHealth(into: store)
            hkService.refreshLearningStatus(from: store)
            let debt = hkService.computeSleepDebt(from: store.health.sleepData)
            let recentScore = lastNight?.score
            _ = hkService.computeAdaptiveSunrise(
                debt: debt,
                recentScore: recentScore,
                profile: hkService.userProfile
            )
        }
    }
}

extension SleepTonightDecision {
    @MainActor
    static func from(store: AppStore, overrideFeeling: SleepFeeling? = nil) -> SleepTonightDecision {
        let nights = store.health.sleepData
        let last = SleepData.lastNight(in: nights)
        let feeling = overrideFeeling ?? last.flatMap { SleepFeelingStore.feeling(on: $0.date) }
        var asleep: [Double] = []
        var nightPairs: [(String, Double)] = []
        asleep.reserveCapacity(nights.count)
        nightPairs.reserveCapacity(nights.count)
        for night in nights {
            nightPairs.append((night.date, night.totalHours))
        }
        for night in nights.reversed() {
            asleep.append(night.totalHours)
        }
        let stretch: Double = {
            guard !asleep.isEmpty else { return 0 }
            let need = CircadianRhythm.sleepNeedHours(fromAsleepHours: asleep)
            let byDate = SleepDebtMeter.uniquedNightsByDate(nightPairs)
            return SleepDebtMeter.make(
                nightsByDate: byDate,
                needHours: need,
                asleepHoursOldestFirst: asleep
            ).stretchHours
        }()
        return SleepTonightDecision.current(
            feeling: feeling,
            shortStretchHours: stretch,
            lowEnergyDay: store.health.readiness.overall < 60
        )
    }
}

/// Nocturnal bioluminescent field tuned to the user's active Forge Aura.
struct SleepBackground: View {
    private let auraStore = ForgeAuraStore.shared

    var body: some View {
        let boost = auraStore.glowIntensity.washOpacity
        ZStack(alignment: .top) {
            Color.background.ignoresSafeArea()
            RadialGradient(
                colors: [
                    Color.indigo.opacity(0.14 * boost),
                    auraStore.aura.primary.opacity(0.07 * boost),
                    Color.clear
                ],
                center: .top,
                startRadius: 16,
                endRadius: 460
            )
            .ignoresSafeArea()
            .allowsHitTesting(false)
        }
    }
}

struct SleepHeaderView: View {
    let selectedTab: SleepTab
    var subtitle: String = "Energy first. Night second."
    var presence: SleepSurfacePresence
    let onAskAria: () -> Void
    let onPersonalize: () -> Void
    let onTabSelect: (SleepTab) -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private static let tabIcon: [SleepTab: String] = [
        .day: "chart.line.uptrend.xyaxis",
        .night: "moon.stars.fill",
        .alarms: "alarm.fill"
    ]

    private var tabOptions: [ForgeSegmentOption<SleepTab>] {
        SleepTab.allCases.map { tab in
            ForgeSegmentOption(value: tab, title: tab.title, icon: Self.tabIcon[tab])
        }
    }

    private var tabSelection: Binding<SleepTab> {
        Binding(
            get: { selectedTab },
            set: { onTabSelect($0) }
        )
    }

    private var calibrationTint: Color {
        presence.isPredictionReady ? .vitality : .steel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.md) {
            ForgePageHeader(title: "Sleep", subtitle: subtitle, accent: .steel) {
                askAriaButton
                ForgeIconButton(
                    systemImage: "slider.horizontal.3",
                    accessibilityLabel: "Sleep preferences",
                    tinted: false,
                    action: onPersonalize
                )
            }
            // Live source dot, caption, and 2-day learning/prediction-ready badge.
            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .center) {
                HStack(spacing: FDS.Spacing.sm) {
                    SleepStatusDot(kind: presence.liveDot)
                        .accessibilityHidden(true)
                    if dynamicTypeSize.isAccessibilitySize {
                        Text(presence.statusCaption)
                            .font(FDS.TypeScale.Dynamic.caption)
                            .foregroundStyle(Color.textTertiary)
                            .forgeWrapping()
                    } else {
                        Text(presence.statusCaption)
                            .font(FDS.TypeScale.Dynamic.caption)
                            .foregroundStyle(Color.textTertiary)
                            .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                    }
                }
                Spacer(minLength: 0)
                ForgeVibeChip(label: presence.learning.badgeLabel, energy: calibrationTint)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(presence.statusCaption). \(presence.learning.badgeLabel)")

            ForgeSegmentedControl(
                tabOptions,
                selection: tabSelection,
                accent: .steel,
                bleed: 0,
                animatesSelection: false
            )
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.bottom, FDS.Spacing.md)
    }

    private var askAriaButton: some View {
        Button {
            onAskAria()
        } label: {
            ARIAIdentityMark(state: .idle, mood: .energized, size: 28, amplitude: 0.22, showsPresence: true)
                .frame(width: ForgeUX.minTap, height: ForgeUX.minTap)
                .background(Circle().fill(Color.wellFill))
                .overlay(Circle().stroke(Color.wellBorder, lineWidth: ForgeUX.stroke))
                .contentShape(Circle())
        }
        .buttonStyle(AriaNestPressStyle())
        .accessibilityLabel("Ask ARIA about sleep")
        .accessibilityHint("Opens chat with ARIA for sleep guidance")
    }
}
