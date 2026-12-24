import SwiftUI
import ForgeCore

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    /// Observed so cycle details redraw when the cycle store refreshes.
    @ObservedObject private var cycle = MenstrualHealthStore.shared
    @ObservedObject private var ariaContext = AriaContextStore.shared
    @State private var showHeaderBlur = false
    @State private var showTrend = false
    @State private var showStudio = false
    @State private var proactiveInsight: String?
    @State private var celebrationKey: Int?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let auraStore = ForgeAuraStore.shared
    private var primaryAction: HomePrimaryAction {
        HomePrimaryAction.resolve(store: store)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
                .forgeScreenBackground()
                .ignoresSafeArea()

            ScrollView(showsIndicators: false) {
                // Lazy: Home has a dozen cards and most start below the fold.
                ForgeScreenStack(lazy: true) {
                        HomeHeaderView(onOpenStudio: { showStudio = true })

                        HomeTodayHero(action: primaryAction) {
                            celebrationKey = Int(Date().timeIntervalSince1970)
                        }

                        AriaCardiacEmergencyBanner()

                        if !cycle.consentedPeople.isEmpty {
                            HomeSupportPulseCard {
                                store.openCycleHealth(pane: "partner")
                            }
                        }

                        // Cycle entry lives on Home for everyone who may track self or support someone.
                        if auraStore.showCycleCard {
                            HomeCycleModule {
                                store.openCycleHealth()
                            }
                        }

                        HomeChapterHeader(
                            eyebrow: "TODAY",
                            lead: "What this morning asks of you."
                        )

                        if auraStore.showMorningCard {
                            HomeMorningCard()
                        }

                        if store.profile.quietMode {
                            Text("Quiet mode is on, so extra suggestions stay tucked away. The briefing is still here.")
                                .font(HomeType.body)
                                .foregroundStyle(Color.textSecondary)
                                .forgeWrapping()
                        }
                        if !store.profile.quietMode {
                            if let habit = ariaContext.context.deepHabits.first {
                                HabitProactiveCard(habit: habit) {
                                    store.openChat(
                                        with: "Help me with: \(habit.breaker)",
                                        voice: false,
                                        isProactive: true
                                    )
                                }
                            }
                            if let insight = proactiveInsight, ariaContext.shouldBeProactive() {
                                ProactiveCardView(
                                    insight: insight,
                                    relationshipLevel: ariaContext.context.relationshipLevel,
                                    onTap: {
                                        HomeInsightFlow.open(insight, store: store)
                                    }
                                )
                            }
                            HomeARIABriefingCard()
                        } else {
                            HomeARIABriefingCard(compact: true)
                        }

                        HomeChapterHeader(
                            eyebrow: "THE DAY",
                            lead: "The next few hours, in order."
                        )
                        HomeAgendaCard()
                        ReadinessForecastCard()
                        HomeLifestylePreviewCard()
                        HomeWidgetBoard()
                        HomeDayPreviewStrip()

                        HomeChapterHeader(
                            eyebrow: "THIS WEEK",
                            lead: "How the week is filling in."
                        )
                        TodaysStoryCard()
                        HomeWinCard()
                        StreakCalendarSection()
                        HomeTrendSection(isExpanded: $showTrend)
                        LoadTimelineView()
                }
                .background {
                    GeometryReader { geo in
                        Color.clear.preference(
                            key: ScrollOffsetKey.self,
                            value: geo.frame(in: .named("home-scroll")).minY
                        )
                    }
                }
            }
            .coordinateSpace(name: "home-scroll")
            .onPreferenceChange(ScrollOffsetKey.self) { value in
                // Starts at 0 and goes negative. Wait until the greeting has
                // actually left before pinning a compact bar over it.
                let pinned = value < -88
                if pinned != showHeaderBlur {
                    if reduceMotion {
                        showHeaderBlur = pinned
                    } else {
                        withAnimation(.easeInOut(duration: 0.2)) { showHeaderBlur = pinned }
                    }
                }
            }
            .refreshable { await refreshData() }

            if showHeaderBlur {
                HomeScrollMiniHeader()
                    .forgeTransition(.opacity.combined(with: .move(edge: .top)))
            }

            if let celebrationKey {
                CelebrationOverlay(key: celebrationKey) {
                    self.celebrationKey = nil
                }
                .zIndex(20)
            }

        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: showHeaderBlur)
        .task {
            // Launch hydrate is owned by AppStore.init. Home only reads
            // after that pass — do not start a second refreshDailyData here.
            AriaPersonalPatternStore.shared.refresh(store: store)
            speakMorningCardIfNeeded()
            proactiveInsight = await AriaService.shared.fetchProactiveMessage(store: store)
            cycle.refresh(from: store)
        }
        .sheet(isPresented: Bindable(store.chat).showContextInspector) {
            ContextInspectorSheet()
        }
        .sheet(isPresented: $showStudio) {
            HomeStudioSheet()
                .preferredColorScheme(.dark)
        }
    }

    @MainActor
    private func refreshData() async {
        await store.refreshDailyData(force: true)
        AriaPersonalPatternStore.shared.refresh(store: store)
        speakMorningCardIfNeeded()
        proactiveInsight = await AriaService.shared.fetchProactiveMessage(store: store)
    }

    private func speakMorningCardIfNeeded() {
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        guard let line = AriaPersonalPatternStore.shared.consumeSpokenLine() else { return }
        AriaPresence.shared.speak(line, interrupt: false)
    }
}

struct HomeHeaderView: View {
    var onOpenStudio: () -> Void = {}
    @EnvironmentObject var store: AppStore
    @ObservedObject private var calendar = CalendarManager.shared
    @ObservedObject private var health = HealthKitManager.shared

    private var ingestErrorText: String? {
        LifeIngestError.combine(
            existing: LifeIngestError.combine(
                existing: store.health.lastLifeIngestError,
                incoming: health.lastPackWriteError
            ),
            incoming: calendar.lastSeedError
        )
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        if h < 12 { return "Good morning" }
        if h < 17 { return "Good afternoon" }
        return "Good evening"
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .autoupdatingCurrent
        f.timeZone = .autoupdatingCurrent
        // Same fields, in the reader's regional order ("Saturday 13 December").
        f.setLocalizedDateFormatFromTemplate("EEEEMMMd")
        return f
    }()

    private var dateString: String {
        Self.dateFormatter.string(from: Date())
    }

    private var firstName: String {
        store.profile.userProfile.name.components(separatedBy: " ").first ?? ""
    }

    var body: some View {
        HStack(alignment: .center, spacing: FDS.Spacing.md) {
            VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                Text(dateString)
                    .forgeSectionLabel()

                Text(greeting + (firstName.isEmpty ? "" : ", \(firstName)"))
                    .font(HomeType.greeting)
                    .foregroundColor(.textPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(ForgeLayout.labelMinScale)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: FDS.Spacing.sm) {
                    HomeDataStatusPill(
                        isLive: store.health.healthKitLive,
                        updatedAt: store.health.lastMetricsRefresh
                    )
                    Button {
                        ForgeHaptics.play(.selection)
                        store.chat.showContextInspector = true
                    } label: {
                        Text("On-device")
                            .font(HomeType.micro)
                            .foregroundStyle(Color.textTertiary)
                            .forgeTapOutset(vertical: 14, horizontal: 6)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("On-device privacy")
                    .accessibilityHint("Shows what ARIA sees and confirms health data stays on your iPhone")
                }
                if let ingestError = ingestErrorText, !ingestError.isEmpty {
                    Text(ingestError)
                        .font(HomeType.micro)
                        .foregroundColor(.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                        .accessibilityLabel(ingestError)
                }
            }

            Spacer(minLength: 8)

            Button {
                ForgeHaptics.play(.selection)
                onOpenStudio()
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: FDS.Icon.md, weight: .semibold))
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 40, height: 40)
                    .background(Color.chipFill)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(Color.chipBorder, lineWidth: 1))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ForgePressStyle(scale: 0.92))
            .accessibilityLabel("Forge Studio")
            .accessibilityHint("Customize your Forge Aura theme and Home cockpit")

            Button {
                ForgeHaptics.play(.selection)
                store.setQuietMode(!store.profile.quietMode)
            } label: {
                Image(systemName: store.profile.quietMode ? "moon.fill" : "moon")
                    .font(.system(size: FDS.Icon.md, weight: .semibold))
                    .foregroundStyle(store.profile.quietMode ? Color.steel : Color.textSecondary)
                    .frame(width: 40, height: 40)
                    .background(store.profile.quietMode ? Color.steel.opacity(0.14) : Color.chipFill)
                    .clipShape(Circle())
                    .overlay(Circle().stroke(store.profile.quietMode ? Color.steel.opacity(0.32) : Color.chipBorder, lineWidth: 1))
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .forgeAnimation(ForgeMotion.snappy, value: store.profile.quietMode)
            }
            .buttonStyle(ForgePressStyle(scale: 0.92))
            .accessibilityLabel("Quiet mode")
            .accessibilityValue(store.profile.quietMode ? "On" : "Off")
            .accessibilityAddTraits(.isToggle)
            .accessibilityHint("Holds back ARIA's suggestions and alerts")

            Button {
                store.navigation.activeTab = .profile
            } label: {
                ProfileAvatarView(
                    fileName: store.profile.userProfile.avatarFileName,
                    initials: String(firstName.prefix(1)).uppercased(),
                    size: 42,
                    showsRing: false
                )
                .overlay(
                    Circle()
                        .stroke(HomeReadiness.color(store.health.readiness.overall).opacity(0.55), lineWidth: 1.5)
                        .padding(-2)
                )
                .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Profile")
            .contextMenu {
                Button { store.chat.showContextInspector = true } label: {
                    Label("What ARIA sees", systemImage: "eye.fill")
                }
            }
        }
        .padding(.top, ForgeLayout.screenTop)
        .homeEntrance(delay: 0.05)
    }
}

/// When the Apple Health pill may be tapped. A live reading that is more
/// than a day old used to say "pull to refresh" on a disabled control.
enum HomeHealthStatus {
    static let staleAfter: TimeInterval = 24 * 60 * 60

    static func readingIsStale(updatedAt: Date?, now: Date) -> Bool {
        guard let updatedAt else { return false }
        return now.timeIntervalSince(updatedAt) >= staleAfter
    }

    static func pillCanRefresh(isLive: Bool, updatedAt: Date?, now: Date) -> Bool {
        !isLive || readingIsStale(updatedAt: updatedAt, now: now)
    }
}

private struct HomeDataStatusPill: View {
    @EnvironmentObject private var store: AppStore
    let isLive: Bool
    let updatedAt: Date?
    @State private var reconnecting = false

    var body: some View {
        // Re-render each minute so "Xm ago" keeps counting without a refresh.
        TimelineView(.periodic(from: .now, by: 60)) { context in
            pill(now: context.date)
        }
    }

    private func pill(now: Date) -> some View {
        let canRefresh = HomeHealthStatus.pillCanRefresh(isLive: isLive, updatedAt: updatedAt, now: now)
        return Button {
            guard canRefresh else { return }
            reconnecting = true
            Task {
                await store.reconnectHealthKit()
                reconnecting = false
                ForgeHaptics.play(store.health.healthKitLive ? .success : .warning)
            }
        } label: {
            HStack(spacing: FDS.Spacing.xs) {
                if reconnecting {
                    ProgressView().controlSize(.mini)
                } else {
                    ZStack {
                        Circle()
                            .fill(isLive ? Color.vitality : Color.warning)
                            .frame(width: 6, height: 6)
                    }
                }
                Text(statusText(now: now))
                    .font(HomeType.micro)
                    .foregroundColor(isLive ? Color.vitality : .warning)
            }
            .forgeTapOutset(vertical: 14, horizontal: 8)
        }
        .buttonStyle(.plain)
        .disabled(!canRefresh || reconnecting)
        .accessibilityLabel(statusText(now: now))
        .accessibilityHint(canRefresh ? "Refreshes Apple Health" : "")
    }

    private func statusText(now: Date) -> String {
        if store.health.isHealthKitPulling { return "Pulling…" }
        if reconnecting { return "Reconnecting…" }
        if let error = store.health.lastCloudSyncError, !isLive {
            return error
        }
        if store.health.usingTestReadyHealthPack {
            return "Sample data · connect Apple Health"
        }
        if isLive {
            if let updatedAt {
                let mins = max(0, Int(now.timeIntervalSince(updatedAt) / 60))
                if mins < 1 { return "Apple Health live · just now" }
                if mins < 60 { return "Apple Health live · \(mins)m ago" }
                // Past an hour, say how old it is; "live" alone hid an 8h-old read.
                if mins < 24 * 60 { return "Apple Health · \(mins / 60)h ago" }
                return "Apple Health · over a day old, tap to refresh"
            }
            return "Apple Health live"
        }
        return "Apple Health offline · tap to reconnect"
    }
}

private struct HomeScrollMiniHeader: View {
    @EnvironmentObject var store: AppStore

    private var firstName: String {
        store.profile.userProfile.name.components(separatedBy: " ").first ?? "Forge"
    }

    var body: some View {
        HStack(spacing: FDS.Spacing.md) {
            VStack(alignment: .leading, spacing: 1) {
                Text(firstName)
                    .font(HomeType.status)
                    .foregroundColor(.textPrimary)
                Text(store.workout.todayWorkout?.name ?? homeStatusLine(store: store))
                    .font(HomeType.micro)
                    .foregroundColor(.textTertiary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                if store.workout.isWorkoutActive {
                    store.startExistingWorkout()
                } else {
                    store.openTrainHome()
                }
            } label: {
                Text(store.workout.isWorkoutActive ? "Continue" : "Train")
                    .font(HomeType.label)
                    .foregroundColor(.white)
                    .padding(.horizontal, FDS.Spacing.md)
                    .padding(.vertical, FDS.Spacing.sm)
                    .background(store.health.readiness.hasScore && store.health.readiness.overall < HomeReadinessTokens.Band.fair.minScore ? Color.steel : Color.ember)
                    .clipShape(Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.16), lineWidth: 1))
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(store.workout.isWorkoutActive ? "Continue session" : "Train")
        }
        .padding(.horizontal, HomeMetrics.inset)
        .padding(.top, FDS.Spacing.sm)
        .padding(.bottom, FDS.Spacing.sm)
        .background {
            Color.background.opacity(0.94)
                .background { ForgeMaterialFill(solid: .background) }
                .ignoresSafeArea(edges: .top)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)
        }
    }
}

/// Named chapter on Home. The lead line is stronger than the cards under it.
private struct HomeChapterHeader: View {
    let eyebrow: String
    let lead: String

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            Text(eyebrow)
                .forgeSectionLabel()
            Text(lead)
                .font(HomeType.chapterLead)
                .foregroundStyle(Color.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, FDS.Spacing.sm)
    }
}

// MARK: - Forge Studio (Live Aura & Cockpit Customization)

private struct HomeStudioSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let auraStore = ForgeAuraStore.shared

    private let columns = [
        GridItem(.flexible(), spacing: FDS.Spacing.sm),
        GridItem(.flexible(), spacing: FDS.Spacing.sm)
    ]

    var body: some View {
        @Bindable var store = auraStore
        NavigationStack {
            ScrollView(showsIndicators: false) {
                VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                    livePreviewCard
                    auraPaletteGrid
                    instrumentStyleCard
                    cockpitTogglesCard
                    resetButton
                }
                .forgeScreenInsets(top: FDS.Spacing.md, bottom: FDS.Spacing.xxl)
            }
            .forgeScreenBackground()
            .navigationTitle("Forge Studio")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .font(HomeType.label)
                        .foregroundStyle(auraStore.aura.primary)
                }
            }
        }
    }

    private var livePreviewCard: some View {
        VStack(spacing: FDS.Spacing.sm) {
            ForgeProgressRing(
                progress: 86,
                energy: auraStore.aura.primary,
                size: 132,
                stroke: 10,
                animate: true,
                almostThere: true,
                eventGlow: true
            ) {
                VStack(spacing: 2) {
                    Image(systemName: auraStore.aura.icon)
                        .font(.system(size: FDS.Icon.lg, weight: .semibold))
                        .foregroundStyle(auraStore.aura.primary)
                    Text(auraStore.aura.title)
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textPrimary)
                }
            }

            Text(auraStore.aura.subtitle)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .forgeContentCard(tint: auraStore.aura.primary)
    }

    private var auraPaletteGrid: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("FORGE AURA", meta: "Live palette", tint: auraStore.aura.primary)

            LazyVGrid(columns: columns, spacing: FDS.Spacing.sm) {
                ForEach(ForgeAura.allCases) { aura in
                    let selected = auraStore.aura == aura
                    Button {
                        ForgeHaptics.play(.selection)
                        withForgeMotion(ForgeMotion.smooth) {
                            auraStore.aura = aura
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                            HStack {
                                ZStack {
                                    Circle()
                                        .fill(
                                            LinearGradient(
                                                colors: [aura.primary, aura.secondary],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                        )
                                        .frame(width: 28, height: 28)
                                        .shadow(color: aura.primary.opacity(selected ? 0.55 : 0.2), radius: selected ? 6 : 2)
                                    Image(systemName: aura.icon)
                                        .font(.system(size: FDS.Icon.xs, weight: .semibold))
                                        .foregroundStyle(Color.paper)
                                }
                                Spacer()
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: FDS.Icon.sm, weight: .semibold))
                                        .foregroundStyle(aura.primary)
                                }
                            }
                            Text(aura.title)
                                .font(HomeType.status)
                                .foregroundStyle(Color.textPrimary)
                                .lineLimit(1)
                            Text(aura.subtitle)
                                .font(HomeType.micro)
                                .foregroundStyle(Color.textTertiary)
                                .lineLimit(1)
                        }
                        .padding(FDS.Spacing.sm)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                                .fill(selected ? aura.primary.opacity(0.12) : Color.wellFill)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                                .stroke(selected ? aura.primary.opacity(0.55) : Color.wellBorder, lineWidth: selected ? 1.5 : 1)
                        )
                    }
                    .buttonStyle(ForgePressStyle(scale: 0.96))
                    .accessibilityLabel("\(aura.title), \(aura.subtitle)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
        }
        .forgeContentCard(tint: auraStore.aura.primary)
    }

    private var instrumentStyleCard: some View {
        @Bindable var store = auraStore
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("INSTRUMENT & GLOW", meta: "Dial your look", tint: auraStore.aura.secondary)

            VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                Text("RING GEOMETRY")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .tracking(0.8)
                Picker("Ring geometry", selection: $store.ringStyle) {
                    ForEach(ForgeRingStyle.allCases) { style in
                        Text(style.title).tag(style)
                    }
                }
                .pickerStyle(.segmented)
            }

            VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
                Text("AURA INTENSITY")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .tracking(0.8)
                Picker("Aura intensity", selection: $store.glowIntensity) {
                    ForEach(ForgeGlowIntensity.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented)
            }
        }
        .forgeContentCard(tint: auraStore.aura.secondary)
    }

    private var cockpitTogglesCard: some View {
        @Bindable var store = auraStore
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("HOME COCKPIT", meta: "Customizable", tint: .steel)

            Toggle(isOn: $store.orbitalMotionEnabled) {
                studioToggleLabel("Orbital resonance", "Live counter-rotating telemetry halo on Home")
            }
            .tint(auraStore.aura.primary)

            Toggle(isOn: $store.expandTelemetryByDefault) {
                studioToggleLabel("Auto-expand biometric grid", "Show HRV, Resting HR, Sleep & Readiness on open")
            }
            .tint(auraStore.aura.primary)

            Toggle(isOn: $store.showMorningCard) {
                studioToggleLabel("Morning action call", "ARIA’s 1–3 prioritized moves for today")
            }
            .tint(auraStore.aura.primary)

            Toggle(isOn: $store.showCycleCard) {
                studioToggleLabel("Cycle & partner module", "Show Cycle Health card on Home")
            }
            .tint(auraStore.aura.primary)
        }
        .forgeContentCard(tint: .steel)
    }

    private func studioToggleLabel(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
            Text(subtitle)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var resetButton: some View {
        ForgeSecondaryButton(title: "Reset Studio to Default", icon: "arrow.counterclockwise", accent: .steel) {
            ForgeHaptics.play(.selection)
            withForgeMotion(ForgeMotion.smooth) {
                auraStore.resetDefaults()
            }
        }
    }
}
