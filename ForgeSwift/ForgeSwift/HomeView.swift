import SwiftUI
import ForgeCore

struct HomeView: View {
    @EnvironmentObject var store: AppStore
    /// Observed so cycle details redraw when the cycle store refreshes.
    @ObservedObject private var cycle = MenstrualHealthStore.shared
    @ObservedObject private var ariaContext = AriaContextStore.shared
    @State private var showHeaderBlur = false
    @State private var showTrend = false
    @State private var showMoreToday = false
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
                        if auraStore.showMorningCard {
                            HomeMorningCard()
                        }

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

                        ForgeTextLink(title: "The rest of today", accent: .steel, expanded: showMoreToday) {
                            if reduceMotion {
                                showMoreToday.toggle()
                            } else {
                                withForgeMotion(ForgeMotion.smooth) { showMoreToday.toggle() }
                            }
                        }
                        .padding(.top, FDS.Spacing.xs)

                        if showMoreToday {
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
                            ReadinessForecastCard()
                            HomeLifestylePreviewCard()
                            HomeWidgetBoard()
                            TodaysStoryCard()
                            HomeAgendaCard()
                            HomeWinCard()
                            HomeDayPreviewStrip()
                            StreakCalendarSection()
                            HomeTrendSection(isExpanded: $showTrend)
                            LoadTimelineView()
                        }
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
    /// Observed so ARIA's context (habits, life tags) redraws when it changes.
    @ObservedObject private var ariaContext = AriaContextStore.shared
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
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)

                HStack(spacing: FDS.Spacing.xs) {
                    HomeDataStatusPill(
                        isLive: store.health.healthKitLive,
                        updatedAt: store.health.lastMetricsRefresh
                    )

                    Button {
                        ForgeHaptics.play(.selection)
                        store.chat.showContextInspector = true
                    } label: {
                        HStack(spacing: FDS.Spacing.xxs) {
                            Image(systemName: "lock.shield.fill")
                                .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                            Text("On-device")
                                .font(HomeType.micro)
                        }
                        .foregroundStyle(Color.vitality)
                        .padding(.horizontal, FDS.Spacing.sm)
                        .padding(.vertical, FDS.Spacing.xs)
                        .background(
                            LinearGradient(
                                colors: [Color.vitality.opacity(0.16), Color.steel.opacity(0.10)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .clipShape(Capsule())
                        .overlay(Capsule().stroke(Color.vitality.opacity(0.32), lineWidth: 1))
                        .forgeTapOutset(vertical: 14, horizontal: 6)
                    }
                    .buttonStyle(ForgePressStyle(scale: 0.94))
                    .accessibilityLabel("On-device privacy")
                    .accessibilityHint("Shows what ARIA sees and confirms health data stays on your iPhone")
                }
                .padding(.top, FDS.Spacing.xs)
                if let ingestError = ingestErrorText, !ingestError.isEmpty {
                    Text(ingestError)
                        .font(HomeType.micro)
                        .foregroundColor(.warning)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                        .accessibilityLabel(ingestError)
                }
                if !store.health.metricSources.isEmpty {
                    Text(store.health.metricSources.prefix(3).map { CloudSourceLabel.displayName(for: $0) }.joined(separator: " · "))
                        .font(HomeType.micro)
                        .foregroundColor(.textTertiary)
                        .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                }
                if store.health.usingTestReadyHealthPack {
                    let life = AriaLifeRead.from(tags: ariaContext.context.lifestyleTags)
                    Text(life.story ?? "ARIA already has this month.")
                        .font(HomeType.body)
                        .foregroundColor(.textSecondary)
                        .lineLimit(2)
                        .padding(.top, 2)
                } else if let habit = ariaContext.context.deepHabits.first {
                    Text("\(habit.category.rawValue.capitalized) · \(habit.evidence)")
                        .font(HomeType.micro)
                        .foregroundColor(.textTertiary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 8)

            Button {
                ForgeHaptics.play(.selection)
                onOpenStudio()
            } label: {
                Image(systemName: "sparkles")
                    .font(.system(size: FDS.Icon.md, weight: .semibold))
                    .foregroundStyle(ForgeAuraStore.shared.aura.primary)
                    .frame(width: 40, height: 40)
                    .background(
                        LinearGradient(
                            colors: [
                                ForgeAuraStore.shared.aura.primary.opacity(0.18),
                                ForgeAuraStore.shared.aura.secondary.opacity(0.10)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(Circle())
                    .overlay(Circle().stroke(ForgeAuraStore.shared.aura.primary.opacity(0.35), lineWidth: 1))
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
                        if isLive && ForgeAuraStore.shared.orbitalMotionEnabled {
                            Circle()
                                .stroke(Color.vitality.opacity(0.45), lineWidth: 1)
                                .frame(width: 11, height: 11)
                        }
                        Circle()
                            .fill(isLive ? Color.vitality : Color.warning)
                            .frame(width: 6, height: 6)
                            .shadow(color: (isLive ? Color.vitality : Color.warning).opacity(0.6), radius: 3)
                    }
                }
                Text(statusText(now: now))
                    .font(HomeType.micro)
                    .foregroundColor(isLive ? Color.vitality : .warning)
            }
            .padding(.horizontal, FDS.Spacing.sm)
            .padding(.vertical, FDS.Spacing.xs)
            .background(Color.white.opacity(0.05))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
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
                    .background(store.health.readiness.hasScore && store.health.readiness.overall < HomeReadinessTokens.Band.fair.minScore ? AnyShapeStyle(FDS.Gradient.steel) : AnyShapeStyle(FDS.Gradient.ember))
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
