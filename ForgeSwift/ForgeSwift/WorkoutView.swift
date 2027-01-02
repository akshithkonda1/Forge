import SwiftUI
import UIKit
import ForgeCore

struct WorkoutView: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var summaryData: WorkoutSummaryData? = nil
    @State private var showSummary = false

    private var swapAnimation: Animation? { reduceMotion ? nil : ForgeMotion.smooth }

    private func swapTransition(insertion: CGFloat, removal: CGFloat) -> AnyTransition {
        if reduceMotion { return .opacity }
        return .asymmetric(
            insertion: .scale(scale: insertion).combined(with: .opacity),
            removal: .scale(scale: removal).combined(with: .opacity)
        )
    }

    var body: some View {
        ZStack {
            if showSummary, let summary = summaryData {
                WorkoutSummaryView(
                    data: summary,
                    measurementSystem: store.profile.userProfile.measurementSystem,
                    onSendToAria: {
                        let system = store.profile.userProfile.measurementSystem
                        let volumeLabel = summary.totalVolume > 0
                            ? "\(TrainingWeight.volume(summary.totalVolume, system)) \(TrainingWeight.unit(system))"
                            : "bodyweight"
                        let prPart = summary.personalRecords.isEmpty
                            ? ""
                            : ", PRs: \(summary.personalRecords.joined(separator: ", "))"
                        let prompt = "Debrief my \(summary.workoutName) workout: \(summary.totalSets) sets, \(volumeLabel) volume, avg RPE \(String(format: "%.1f", summary.avgRPE))\(prPart). What stood out and what should I adjust next?"
                        withAnimation(swapAnimation) {
                            showSummary = false
                            summaryData = nil
                        }
                        store.openChat(with: prompt)
                    },
                    onDismiss: {
                        withAnimation(swapAnimation) {
                            showSummary = false; summaryData = nil
                        }
                    }
                )
                .transition(swapTransition(insertion: 0.94, removal: 1.04))
                .zIndex(10)
            } else if store.workout.isWorkoutActive {
                ActiveWorkoutView { data in
                    summaryData = data
                    withAnimation(swapAnimation) { showSummary = true }
                }
                .transition(swapTransition(insertion: 0.96, removal: 1.04))
                .zIndex(5)
            } else {
                WorkoutIdleView()
                    .transition(swapTransition(insertion: 0.96, removal: 0.96))
                    .zIndex(1)
            }
        }
        .animation(swapAnimation, value: store.workout.isWorkoutActive)
        .animation(swapAnimation, value: showSummary)
    }
}

struct WorkoutIdleView: View {
    @EnvironmentObject var store: AppStore
    /// Observed so today's Health stats redraw when Health refreshes.
    @ObservedObject private var healthKit = HealthKitManager.shared
    @StateObject private var music = MusicControllerFactory.make(for: .appleMusic)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var selectedExerciseIndex: Int? = nil
    @State private var showLibrary = false
    @State private var showDashboard = false
    @State private var showWeekPicker = false
    @State private var showDevices = false
    @State private var showWarmUp = false
    /// The moves the person was shown, fixed when the warm-up opens, so a plan
    /// refresh mid-warm-up cannot change them under the countdown.
    @State private var warmUpSnapshot: [WarmUpPlan.Move] = []
    @AppStorage(WarmUpPreference.key) private var skipWarmUps = false
    @State private var agingStamp = 0

    private var scaling: PlanScaling {
        AdaptiveEngine.scaling(
            readiness: store.health.readiness,
            experience: store.profile.userProfile.experienceLevel,
            cycle: MenstrualHealthStore.shared.trainingSnapshot
        )
    }

    private var todaySlot: WeeklySplitSlot {
        WeeklySplit.slot(for: WeeklySplit.sun0(from: Date()), in: store.profile.userProfile.weeklySplit)
    }

    private var dayCall: TrainDayCall {
        TrainDayCall.resolve(
            readiness: store.health.readiness.overall,
            isRestDay: todaySlot.isRest,
            intensity: store.workout.todayWorkout?.intensity
        )
    }

    private var aging: AgingSnapshot {
        AgingBridge.snapshot(
            age: store.profile.userProfile.age,
            sexFemale: store.profile.userProfile.biologicalSex == .female ? true
                : store.profile.userProfile.biologicalSex == .male ? false : nil,
            stats: healthKit.todayStats
        )
    }

    /// Ember for a training day, steel for rest and easy.
    private var dayTone: Color {
        dayCall == .train ? Color.ember : Color.steel
    }

    var body: some View {
        VStack(spacing: 0) {
            todayRow
            if let workout = store.workout.todayWorkout {
                scrollContent(workout: workout)
                dock(workout: workout)
            } else {
                WorkoutEmptyState()
            }
        }
        .forgeScreenBackground(accent: .ember)
        .fullScreenCover(isPresented: $showWarmUp) {
            WarmUpView(moves: warmUpSnapshot) {
                showWarmUp = false
                beginSession()
            }
        }
        .sheet(isPresented: $showLibrary) { ExerciseLibraryView() }
        .sheet(isPresented: $showWeekPicker) {
            WeekSessionPicker { weekday in
                store.adoptSplitSession(weekday: weekday)
                showWeekPicker = false
            }
        }
        .sheet(item: Bindable(store.workout).pendingShowHow) { def in
            ExerciseDetailSheet(def: def)
        }
        .sheet(isPresented: $showDashboard) {
            if let workout = store.workout.todayWorkout {
                ARIADashboardView(snapshot: Self.plannedSnapshot(workout, readiness: store.health.readiness),
                                  isPreWorkout: true)
            }
        }
        .sheet(isPresented: $showDevices) {
            ConnectedDevicesLibraryView()
                .environmentObject(store)
        }
        .onAppear {
            if let current = store.workout.todayWorkout, !current.autoScaled, scaling.isModified {
                store.workout.todayWorkout = store.scaledWorkout(
                    current,
                    readiness: store.health.readiness,
                    experience: store.profile.userProfile.experienceLevel
                )
            }
            Task {
                await AriaAgingNorms.refresh()
                agingStamp += 1
            }
        }
    }

    // MARK: - Pinned Train header

    private var todayRow: some View {
        ForgePageHeader(title: "Train", accent: dayTone) {
            // Stats left the tab bar; history, PRs and streaks open from here.
            ForgeIconButton(
                systemImage: TabItem.progress.systemImage,
                accent: Color.steel,
                accessibilityLabel: TabItem.progress.shortLabel
            ) {
                store.navigation.activeTab = .progress
            }
            AriaTrainMuteButton()
        }
        .padding(.horizontal, ForgeLayout.screenInset)
    }

    // MARK: - Scroll content

    private func scrollContent(workout: WorkoutPlan) -> some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                idleHero(workout: workout)

                if scaling.isModified {
                    AdaptiveScalingCard(
                        scaling: scaling,
                        applied: workout.autoScaled,
                        cyclePhaseLabel: MenstrualHealthStore.shared.settings.enabled && MenstrualHealthStore.shared.snapshot.phase != .unknown
                            ? MenstrualHealthStore.shared.snapshot.phase.shortLabel
                            : nil
                    )
                }

                exerciseList(workout: workout)

                TrainDiscoveryCard()

                if typeSize.isAccessibilitySize {
                    compactToolbar(columns: 2)
                }
            }
            .forgeScreenInsets(top: FDS.Spacing.sm, bottom: ForgeLayout.rowGap)
        }
        // Pull to refresh re-reads today's readiness, which sets the session.
        .refreshable { await store.refreshDailyData(force: true) }
    }

    // MARK: - Dock (the Train exception: Start lives here)

    private func dock(workout: WorkoutPlan) -> some View {
        VStack(spacing: ForgeLayout.tileGap) {
            startButton(workout: workout)
            if !typeSize.isAccessibilitySize {
                compactToolbar(columns: 4)
            }
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.top, FDS.Spacing.sm)
        .padding(.bottom, FDS.Spacing.sm)
        .forgeBarChrome(edge: .bottom)
    }

    private func compactToolbar(columns: Int) -> some View {
        ForgeEqualColumnsLayout(columns: columns, spacing: ForgeLayout.tileGap) {
            toolbarCell(icon: "calendar", title: "Week", label: "Pick a session from this week") {
                showWeekPicker = true
            }
            toolbarCell(icon: "arrow.uturn.backward", title: "Yesterday", label: "Repeat yesterday's session") {
                store.adoptSplitSession(replayPrior: true)
            }
            toolbarCell(icon: "books.vertical.fill", title: "Library", label: "Open the exercise library") {
                showLibrary = true
            }
            toolbarCell(icon: "doc.text", title: "Brief", label: "Open the ARIA session brief") {
                showDashboard = true
            }
        }
    }

    private func toolbarCell(icon: String, title: String, label: String, action: @escaping () -> Void) -> some View {
        Button {
            ForgeHaptics.play(.selection)
            action()
        } label: {
            VStack(spacing: ForgeLayout.pairGap) {
                Image(systemName: icon)
                    .font(.system(size: FDS.Icon.md, weight: .semibold))
                    .accessibilityHidden(true)
                Text(title)
                    .font(HomeType.micro)
                    .forgeSingleLine(minScale: 0.8)
            }
            .foregroundStyle(Color.textSecondary)
            .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, maxHeight: .infinity)
            .forgeWell(padding: FDS.Spacing.sm)
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityLabel(label)
    }

    private func startButton(workout: WorkoutPlan) -> some View {
        ForgePrimaryButton(
            title: dayCall.cta,
            icon: "play.fill",
            accent: dayTone
        ) {
            if skipWarmUps {
                beginSession()
            } else {
                warmUpSnapshot = warmUpMoves
                showWarmUp = true
            }
        }
    }

    /// Today's warm-up, from the muscles the plan trains.
    private var warmUpMoves: [WarmUpPlan.Move] {
        WarmUpPlan.make(areas: store.workout.todayWorkout.map(WarmUpPreference.areas(for:)) ?? [])
    }

    private func beginSession() {
        if music.nowPlaying?.isPlaying == false { music.togglePlayPause() }
        withAnimation(reduceMotion ? nil : ForgeMotion.smooth) { store.startWorkout() }
    }

    // MARK: - Hero

    private func idleHero(workout: WorkoutPlan) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            heroEyebrowRow

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(workout.name)
                    .font(ForgeType.pageTitle)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(headerWhy(workout))
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }

            trainWedgeChips

            ariaLine()

            factStrip(workout: workout)

            sessionTuningRow(workout: workout)

            if aging.showsOnTrain {
                AgeCompareChip(snapshot: aging)
                    .id(agingStamp)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard(tint: dayTone)
        .forgeLuminousBorder(cornerRadius: FDS.Radius.xl)
        .accessibilityElement(children: .contain)
    }

    private var trainWedgeChips: some View {
        let sources = store.health.metricSources.prefix(2).map { CloudSourceLabel.displayName(for: $0) }
        let sourcesLabel = sources.isEmpty
            ? (store.health.healthKitLive ? "Apple Health" : "Connect Sources")
            : sources.joined(separator: " · ")
        let hrv = store.health.dailyMetrics.hrv

        return ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.chipGap) {
            // Connected Platforms & Resources (Apple Health, Oura, Watch, wearables)
            Button {
                ForgeHaptics.play(.selection)
                showDevices = true
            } label: {
                HStack(spacing: FDS.Spacing.xxs) {
                    Image(systemName: store.health.healthKitLive ? "applewatch" : "link.circle.fill")
                        .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                    Text(sourcesLabel)
                        .font(HomeType.micro)
                        .lineLimit(1)
                }
                .foregroundStyle(Color.steel)
                .padding(.horizontal, FDS.Spacing.sm)
                .padding(.vertical, FDS.Spacing.xs)
                .background(Color.steel.opacity(0.12))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.steel.opacity(0.28), lineWidth: 1))
            }
            .buttonStyle(ForgePressStyle(scale: 0.94))
            .accessibilityLabel("Connected platforms and resources: \(sourcesLabel)")

            // ARIA Biometric & Gear Context
            Button {
                ForgeHaptics.play(.selection)
                showDashboard = true
            } label: {
                HStack(spacing: FDS.Spacing.xxs) {
                    Image(systemName: "waveform.path.ecg")
                        .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                    Text(hrv > 0 ? "HRV \(hrv) ms · \(store.profile.userProfile.trainingEquipment.label)" : "ARIA · \(store.profile.userProfile.trainingEquipment.label)")
                        .font(HomeType.micro)
                        .monospacedDigit()
                        .lineLimit(1)
                }
                .foregroundStyle(Color.ember)
                .padding(.horizontal, FDS.Spacing.sm)
                .padding(.vertical, FDS.Spacing.xs)
                .background(Color.ember.opacity(0.12))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.ember.opacity(0.28), lineWidth: 1))
            }
            .buttonStyle(ForgePressStyle(scale: 0.94))
            .accessibilityLabel("ARIA biometric brief and equipment")

            // On-device AI privacy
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
                .background(Color.vitality.opacity(0.12))
                .clipShape(Capsule())
                .overlay(Capsule().stroke(Color.vitality.opacity(0.28), lineWidth: 1))
            }
            .buttonStyle(ForgePressStyle(scale: 0.94))
            .accessibilityLabel("On-device AI plan")
        }
    }

    private func sessionTuningRow(workout: WorkoutPlan) -> some View {
        ForgeAdaptiveStack(spacing: FDS.Spacing.sm, threshold: .accessibility3) {
            HStack(spacing: FDS.Spacing.xs) {
                Button {
                    adjustSessionSets(delta: -1)
                } label: {
                    Label("Lighter", systemImage: "minus.circle.fill")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.steel)
                        .padding(.horizontal, FDS.Spacing.sm)
                        .padding(.vertical, FDS.Spacing.xs)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(Color.steel.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous)
                                .stroke(Color.steel.opacity(0.24), lineWidth: 1)
                        )
                }
                .buttonStyle(ForgePressStyle(scale: 0.96))
                .accessibilityLabel("Make session lighter, subtract one set per exercise")

                Button {
                    adjustSessionSets(delta: 1)
                } label: {
                    Label("Push", systemImage: "plus.circle.fill")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.ember)
                        .padding(.horizontal, FDS.Spacing.sm)
                        .padding(.vertical, FDS.Spacing.xs)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(Color.ember.opacity(0.10))
                        .clipShape(RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous)
                                .stroke(Color.ember.opacity(0.24), lineWidth: 1)
                        )
                }
                .buttonStyle(ForgePressStyle(scale: 0.96))
                .accessibilityLabel("Push session harder, add one set per exercise")
            }

            Button {
                ForgeHaptics.play(.selection)
                store.openChat(
                    with: "Adapt today's \(workout.name) (\(workout.duration) min, \(workout.exercises.count) exercises) to how I'm feeling right now.",
                    voice: false
                )
            } label: {
                HStack(spacing: FDS.Spacing.xs) {
                    ARIAIdentityMark(state: .idle, mood: .energized, size: 14, amplitude: 0.22)
                        .environment(\.forgeMinimalAnimation, true)
                    Text("Adapt with ARIA")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textPrimary)
                }
                .padding(.horizontal, FDS.Spacing.md)
                .padding(.vertical, FDS.Spacing.xs)
                .frame(maxWidth: .infinity, minHeight: 36)
                .background(Color.wellFill)
                .clipShape(RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: HomeMetrics.innerRadius, style: .continuous)
                        .stroke(Color.wellBorder, lineWidth: 1)
                )
            }
            .buttonStyle(ForgePressStyle(scale: 0.96))
            .accessibilityLabel("Ask ARIA to adapt today's session")
        }
    }

    private func adjustSessionSets(delta: Int) {
        guard var plan = store.workout.todayWorkout, !plan.exercises.isEmpty else { return }
        ForgeHaptics.play(.selection)
        withForgeMotion(ForgeMotion.snappy) {
            plan.exercises = plan.exercises.map { ex in
                var updated = ex
                updated.sets = max(1, min(8, ex.sets + delta))
                return updated
            }
            let totalSets = plan.exercises.reduce(0) { $0 + $1.sets }
            plan.duration = max(12, totalSets * 3)
            plan.intensity = delta > 0 ? .high : (plan.intensity == .high ? .moderate : plan.intensity)
            store.workout.todayWorkout = plan
        }
    }

    private var heroEyebrowRow: some View {
        let score = store.health.readiness.overall
        return ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
            Text(dayCall.title)
                .forgeSectionLabel(tint: dayTone)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                .frame(maxWidth: .infinity, alignment: .leading)
            // Unmeasured readiness reads "—", never a 0 score.
            ForgeVibeChip(
                label: store.health.readiness.hasScore ? "\(score) · \(HomeReadiness.label(score))" : "Readiness —",
                energy: store.health.readiness.hasScore ? HomeReadiness.color(score) : ForgeProgressChrome.miss
            )
                .lineLimit(1)
                .layoutPriority(1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(store.health.readiness.hasScore ? HomeReadiness.voiceOverLabel(score) : "Readiness not measured yet")
        }
    }

    private func factStrip(workout: WorkoutPlan) -> some View {
        ForgeStatGrid(columns: 3) {
            ForgeStatTile(label: "Duration", value: "\(workout.duration)", unit: "min", energy: .steel, icon: "clock.fill")
            ForgeStatTile(label: "Exercises", value: "\(workout.exercises.count)", energy: .steel, icon: "list.bullet")
            ForgeStatTile(label: "Intensity", value: workout.intensity.label, energy: TrainIntensityChrome.tone(workout.intensity), icon: "flame.fill")
        }
    }

    private func headerWhy(_ workout: WorkoutPlan) -> String {
        if dayCall == .rest {
            return todaySlot.isRest
                ? "The week called rest. Easy core is on the board if you want it — nothing to prove."
                : "Today is rest-shaped. Move well or skip."
        }
        if let headline = workout.scaleHeadline, workout.autoScaled {
            return headline
        }
        return "\(workout.type.label) · ~\(workout.duration) min. One session, then you’re done."
    }

    private func ariaLine() -> some View {
        let line: String = {
            if !aging.trainingHint.isEmpty { return aging.trainingHint }
            let facts = AriaSpeechFacts()
            return AriaVoiceEngine.speak(
                intent: .trainingPlan,
                context: store.makeTrainerContext(),
                input: "What's on my board?",
                facts: facts
            )
        }()
        return Text(line)
            .font(HomeType.body)
            .foregroundStyle(Color.textTertiary)
            .forgeWrapping()
            .task { store.shareWorkoutInsightsIfNeeded([line]) }
    }

    // MARK: - Exercise list

    private func toggleExercise(_ idx: Int) {
        ForgeHaptics.play(.selection)
        withAnimation(reduceMotion ? nil : ForgeMotion.smooth) {
            selectedExerciseIndex = selectedExerciseIndex == idx ? nil : idx
        }
    }

    private func exerciseList(workout: WorkoutPlan) -> some View {
        let totalSets = workout.exercises.reduce(0) { $0 + $1.sets }
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Exercises", meta: "\(totalSets) sets")
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(Array(workout.exercises.enumerated()), id: \.element.id) { idx, ex in
                    WorkoutExerciseRow(
                        exercise: ex,
                        index: idx,
                        isExpanded: selectedExerciseIndex == idx,
                        onTap: { toggleExercise(idx) }
                    )
                    if idx < workout.exercises.count - 1 {
                        Rectangle()
                            .fill(Color.forgeSeparator)
                            .frame(height: 0.5)
                            .accessibilityHidden(true)
                    }
                }
            }
        }
        .forgeContentCard(tint: .ember)
    }

    /// Build a pre-workout snapshot purely from the plan (estimated muscle distribution).
    static func plannedSnapshot(_ workout: WorkoutPlan, readiness: ReadinessData) -> ARIASessionSnapshot {
        var mv: [TargetMuscle: Double] = [:]
        var volume = 0
        for ex in workout.exercises {
            let reps = Int(ex.reps) ?? ex.reps.repMidpoint
            volume += ex.sets * reps * (ex.weight ?? 0)
            let setLoad = Double(ex.sets) * (ex.weight.map { Double($0) } ?? 8)
            if let def = ExerciseLibrary.definition(for: ex) {
                for m in def.primary { mv[m, default: 0] += setLoad }
                for m in def.secondary { mv[m, default: 0] += setLoad * 0.4 }
            } else {
                mv[.fullBody, default: 0] += setLoad
            }
        }
        return ARIASessionSnapshot(
            title: workout.name, durationSec: workout.duration * 60, totalVolume: volume,
            totalSets: workout.exercises.reduce(0) { $0 + $1.sets },
            totalReps: workout.exercises.reduce(0) { $0 + $1.sets * (Int($1.reps) ?? $1.reps.repMidpoint) },
            exercisesCompleted: workout.exercises.count, avgHR: 0, peakHR: 0, minO2: 98, avgRPE: 0,
            calories: workout.estimatedCalories, readiness: readiness.overall, muscleVolume: mv,
            zoneSeconds: [0, 0, 0, 0, 0], autoRegLog: [], painFlags: [], personalRecords: [])
    }
}

private struct AdaptiveScalingCard: View {
    let scaling: PlanScaling
    let applied: Bool
    var cyclePhaseLabel: String? = nil

    private var volumeLabel: String { "Volume \((scaling.volumeMultiplier * 100).forgeRoundedInt)%" }
    private var hasIntensityShift: Bool { abs(scaling.intensityMultiplier - 1) > 0.01 }
    private var intensityLabel: String { "Load \((scaling.intensityMultiplier * 100).forgeRoundedInt)%" }

    private var appliedLine: String {
        applied
            ? "ARIA already scaled this session. Add a set if you feel good."
            : "ARIA scaled this from readiness — it's already on the board."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .center) {
                HStack(spacing: FDS.Spacing.sm) {
                    ARIAIdentityMark(state: .idle, mood: .energized, size: 20, amplitude: 0.22)
                        .accessibilityHidden(true)
                    Text("ARIA auto-scale")
                        .forgeSectionLabel(tint: .textTertiary)
                        .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.chipGap) {
                    ForgeChip(label: volumeLabel, energy: scaling.tone, selected: true)
                    if hasIntensityShift {
                        ForgeChip(label: intensityLabel, energy: .steel, selected: true)
                    }
                    if let cyclePhaseLabel {
                        ForgeChip(label: "Cycle · \(cyclePhaseLabel)", energy: .indigo, selected: true)
                    }
                }
            }

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(scaling.headline)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(scaling.detail)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }

            HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: FDS.Icon.sm, weight: .semibold))
                    .foregroundStyle(Color.steel)
                    .accessibilityHidden(true)
                Text(appliedLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeWell(padding: ForgeLayout.tilePadding)
        }
        .forgeContentCard(tint: cyclePhaseLabel == nil ? .steel : .indigo)
        .overlay {
            if cyclePhaseLabel != nil {
                RoundedRectangle(cornerRadius: FDS.Radius.xl, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color.indigo.opacity(0.45), Color.steel.opacity(0.22)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
        }
    }
}

/// Static ambient wash. Active workout tints it by heart-rate zone; the
/// color change fades unless Reduce Motion is on. No idle animation.
struct WorkoutBackground: View {
    let accentColor: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Color.background
            mesh
                .allowsHitTesting(false)
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 1.6), value: accentColor)
    }

    private var mesh: some View {
        Canvas { ctx, size in
            let x1 = size.width  * 0.15
            let y1 = size.height * 0.12
            let r1 = size.width  * 0.55
            var p1 = Path(); p1.addEllipse(in: CGRect(x: x1-r1/2, y: y1-r1/2, width: r1, height: r1))
            ctx.fill(p1, with: .color(accentColor.opacity(0.045)))
            let x2 = size.width  * 0.82
            let y2 = size.height * 0.75
            let r2 = size.width  * 0.48
            var p2 = Path(); p2.addEllipse(in: CGRect(x: x2-r2/2, y: y2-r2/2, width: r2, height: r2))
            ctx.fill(p2, with: .color(Color.steel.opacity(0.028)))
            let x3 = size.width  * 0.5
            let y3 = size.height * 0.45
            let r3 = size.width  * 0.38
            var p3 = Path(); p3.addEllipse(in: CGRect(x: x3-r3/2, y: y3-r3/2, width: r3, height: r3))
            ctx.fill(p3, with: .color(accentColor.opacity(0.025)))
        }
    }
}

struct AgeCompareChip: View {
    let snapshot: AgingSnapshot

    private var line: String {
        snapshot.oneBreathLine.isEmpty ? snapshot.comparisonLine : snapshot.oneBreathLine
    }

    var body: some View {
        ForgeAdaptiveStack(spacing: ForgeLayout.rowGap, alignment: .center) {
            sentenceBlock
                .frame(maxWidth: .infinity, alignment: .leading)
            ageNumbers
        }
        .padding(.horizontal, ForgeLayout.compactCardPadding)
        .padding(.vertical, ForgeLayout.tilePadding)
        .background(tone.opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous)
                .stroke(tone.opacity(0.28), lineWidth: ForgeUX.hairline)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            snapshot.oneBreathLine.isEmpty
                ? "Training age compared with calendar age. \(snapshot.comparisonLine)"
                : snapshot.oneBreathLine
        )
    }

    private var sentenceBlock: some View {
        HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            Image(systemName: "clock.arrow.2.circlepath")
                .font(.system(size: FDS.Icon.sm, weight: .semibold))
                .foregroundStyle(tone)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text("Heart")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                Text(line)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                if AgingNorms.webConfirmed {
                    Text("Public cardio norms")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                }
            }
        }
    }

    @ViewBuilder
    private var ageNumbers: some View {
        if let chrono = snapshot.chronologicalAge, let bio = snapshot.biologicalAge, snapshot.confidence > 0.25 {
            HStack(alignment: .firstTextBaseline, spacing: ForgeLayout.pairGap) {
                Text("\(bio.forgeRoundedInt)")
                    .font(HomeType.metric)
                    .foregroundStyle(tone)
                    .forgeSingleLine()
                    .layoutPriority(1)
                Text("/ \(chrono.forgeRoundedInt)")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .forgeSingleLine()
                    .layoutPriority(1)
            }
        }
    }

    private var tone: Color {
        switch snapshot.state {
        case .younger: return Color.vitality
        case .older: return Color.amber
        case .matched, .unknown: return Color.steel
        }
    }
}

/// Train intensity color. The word carries the level. Max is not an alert.
enum TrainIntensityChrome {
    static func tone(_ intensity: WorkoutIntensity) -> Color {
        switch intensity {
        case .low: return .steel
        case .moderate: return .amber
        case .high, .max: return .ember
        }
    }
}

struct WorkoutExerciseRow: View {
    let exercise: Exercise; let index: Int
    let isExpanded: Bool; let onTap: () -> Void
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .body) private var wellSize: CGFloat = 36
    @State private var showFormCheck = false

    private var def: ExerciseDefinition? { ExerciseLibrary.definition(for: exercise) }
    private var accent: Color { def?.accent ?? Color.ember }

    private var metaLine: String {
        var parts: [String] = ["\(exercise.sets) × \(exercise.reps)"]
        if let w = exercise.weight { parts.append(TrainingWeight.label(w, store.profile.userProfile.measurementSystem)) }
        if let muscle = def?.primary.first?.label, !muscle.isEmpty { parts.append(muscle) }
        return parts.joined(separator: " · ")
    }

    private var expandTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Button(action: onTap) {
                header
            }
            .buttonStyle(ForgePressStyle(scale: 0.985))
            .accessibilityLabel("\(index + 1), \(exercise.name), \(metaLine)")
            .accessibilityValue(isExpanded ? "Expanded" : "Collapsed")
            .accessibilityHint(isExpanded ? "Hides details" : "Shows form cues and equipment")

            if isExpanded {
                expandedContent
                    .transition(expandTransition)
            }
        }
        .animation(reduceMotion ? nil : ForgeMotion.smooth, value: isExpanded)
    }

    // MARK: Header (the only part that toggles)

    private var header: some View {
        HStack(spacing: ForgeLayout.rowGap) {
            indexWell
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text(exercise.name)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(isExpanded ? nil : 2)
                Text(metaLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .monospacedDigit()
                    .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                plannedSetMarks
            }
            .layoutPriority(1)
            Spacer(minLength: FDS.Spacing.xs)
            Image(systemName: "chevron.down")
                .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                .foregroundStyle(Color.textMuted)
                .rotationEffect(.degrees(isExpanded ? 180 : 0))
                .accessibilityHidden(true)
        }
        .padding(.vertical, ForgeLayout.rowVerticalPadding)
        .frame(maxWidth: .infinity, minHeight: ForgeUX.minTap, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var indexWell: some View {
        let size = ForgeLayout.scaledCap(wellSize, base: 36)
        return ZStack {
            Circle().fill(accent.opacity(0.16))
            Circle().strokeBorder(accent.opacity(0.28), lineWidth: ForgeUX.hairline)
            Text("\(index + 1)")
                .font(HomeType.label)
                .foregroundStyle(accent)
                .monospacedDigit()
                .forgeGlanceText()
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    /// Planned sets, not logged ones. Idle Train has not started the session.
    private var plannedSetMarks: some View {
        let shown = min(max(exercise.sets, 0), 8)
        let extra = max(0, exercise.sets - shown)
        return HStack(spacing: 3) {
            ForEach(0..<shown, id: \.self) { _ in
                Capsule()
                    .fill(accent.opacity(0.55))
                    .frame(width: 14, height: 4)
            }
            if extra > 0 {
                Text("+\(extra)")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .monospacedDigit()
            }
        }
        .accessibilityHidden(true)
    }

    // MARK: Expanded content (a sibling of the toggle, never inside it)

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            if let def {
                mechanics(def)
            }
            if let notes = exercise.notes {
                cueRow(icon: "info.circle.fill", color: Color.steel, text: notes)
            }
            HStack(spacing: FDS.Spacing.sm) {
                restLine
                Spacer()
                setStepperPills
            }
            ForgeAdaptiveStack(spacing: FDS.Spacing.sm, threshold: .accessibility3) {
                ForgeSecondaryButton(title: "Show me how", icon: "play.circle", accent: .ember) {
                    ForgeHaptics.play(.selection)
                    store.showHowToPerform(exercise.name)
                }
                ForgeSecondaryButton(title: "Check Form", icon: "camera.viewfinder", accent: .vitality) {
                    ForgeHaptics.play(.selection)
                    showFormCheck = true
                }
                ForgeSecondaryButton(title: "Swap", icon: "arrow.triangle.2.circlepath", accent: .steel) {
                    ForgeHaptics.play(.selection)
                    let target = def?.primary.first?.label ?? "similar"
                    store.openChat(
                        with: "Swap \(exercise.name) for a different \(target) exercise that fits my \(store.profile.userProfile.trainingEquipment.label).",
                        voice: false
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
        .sheet(isPresented: $showFormCheck) {
            FormCheckCameraView(exercise: exercise, definition: def, liveContext: nil)
        }
    }

    private var setStepperPills: some View {
        HStack(spacing: FDS.Spacing.xs) {
            Button {
                updateSets(delta: -1)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: FDS.Icon.xxs, weight: .bold))
                    .foregroundStyle(Color.textSecondary)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.chipFill))
                    .overlay(Circle().stroke(Color.chipBorder, lineWidth: 1))
            }
            .buttonStyle(ForgePressStyle(scale: 0.92))
            .accessibilityLabel("Decrease sets for \(exercise.name)")

            Text("\(exercise.sets) sets")
                .font(HomeType.micro)
                .monospacedDigit()
                .foregroundStyle(Color.textPrimary)

            Button {
                updateSets(delta: 1)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: FDS.Icon.xxs, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(accent.opacity(0.14)))
                    .overlay(Circle().stroke(accent.opacity(0.32), lineWidth: 1))
            }
            .buttonStyle(ForgePressStyle(scale: 0.92))
            .accessibilityLabel("Increase sets for \(exercise.name)")
        }
    }

    private func updateSets(delta: Int) {
        guard var plan = store.workout.todayWorkout,
              plan.exercises.indices.contains(index) else { return }
        ForgeHaptics.play(.selection)
        withForgeMotion(ForgeMotion.snappy) {
            plan.exercises[index].sets = max(1, min(10, plan.exercises[index].sets + delta))
            let totalSets = plan.exercises.reduce(0) { $0 + $1.sets }
            plan.duration = max(12, totalSets * 3)
            store.workout.todayWorkout = plan
        }
    }

    @ViewBuilder
    private func mechanics(_ def: ExerciseDefinition) -> some View {
        ForgeFlowLayout {
            ForgeChip(label: def.pattern.label, icon: "arrow.triangle.branch")
            ForgeChip(label: def.equipment.label, icon: def.equipment.icon)
            ForgeChip(label: def.isCompound ? "Compound" : "Isolation", icon: "square.stack.3d.up.fill")
            ForgeChip(label: "Tempo \(def.tempo)", icon: "metronome.fill")
            ForgeChip(label: "RPE \(def.rpeTarget)", icon: "bolt.fill")
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        if let cue = def.cues.first {
            cueRow(icon: "checkmark.circle.fill", color: def.accent, text: cue)
        }
        if let fault = def.faults.first {
            cueRow(icon: "exclamationmark.triangle.fill", color: Color.amber, text: "Avoid: \(fault)")
        }
    }

    private var restLine: some View {
        HStack(spacing: FDS.Spacing.sm) {
            Image(systemName: "clock.fill")
                .font(.system(size: FDS.Icon.xs))
                .foregroundStyle(Color.textTertiary)
                .accessibilityHidden(true)
            Text("\(exercise.restSeconds)s rest between sets")
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .monospacedDigit()
        }
    }

    private func cueRow(icon: String, color: Color, text: String) -> some View {
        HStack(alignment: .top, spacing: FDS.Spacing.sm) {
            Image(systemName: icon)
                .font(.system(size: FDS.Icon.sm))
                .foregroundStyle(color)
                .accessibilityHidden(true)
            Text(text)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
    }
}

struct WeekSessionPicker: View {
    @EnvironmentObject private var store: AppStore
    @Environment(\.dismiss) private var dismiss
    let onPick: (Int) -> Void

    var body: some View {
        NavigationStack {
            List {
                let slots = WeeklySplit.normalized(store.profile.userProfile.weeklySplit)
                let plan = Self.plan(slots: slots, workouts: store.health.workoutHistory)
                if !plan.summary.isEmpty {
                    Text(plan.summary)
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .listRowBackground(Color.clear)
                        .accessibilityAddTraits(.isHeader)
                }
                ForEach(slots) { slot in
                    weekRow(slot, state: plan.rows.first { $0.weekday == slot.weekday }?.state)
                        .listRowBackground(Color.wellFill)
                }
            }
            .scrollContentBackground(.hidden)
            .forgeScreenBackground(accent: .ember)
            .navigationTitle("This week")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Close") { dismiss() }
                        .foregroundStyle(Color.ember)
                        .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private func weekRow(_ slot: WeeklySplitSlot, state: WeekPlan.State?) -> some View {
        let isToday = slot.weekday == WeeklySplit.sun0(from: Date())
        let subtitle = slot.isRest ? "Rest · easy core if you want it" : "\(slot.title) · \(slot.exerciseCount) exercises"
        let done = state == .done
        return Button {
            ForgeHaptics.play(.selection)
            onPick(slot.weekday)
        } label: {
            ForgeListRow(
                icon: done ? "checkmark.circle.fill" : (slot.isRest ? "moon.zzz.fill" : "dumbbell.fill"),
                iconColor: done ? Color.vitality : (slot.isRest ? Color.steel : Color.ember),
                title: WeeklySplit.dayNames[slot.weekday],
                subtitle: subtitle,
                trailing: done ? "Done" : (isToday ? "Today" : nil),
                showChevron: true
            )
        }
        .buttonStyle(.plain)
    }

    /// The week's states from the saved split and the sessions finished so far.
    static func plan(
        slots: [WeeklySplitSlot],
        workouts: [WorkoutHistory],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> WeekPlan {
        WeekPlan.make(
            days: slots.map { WeekPlan.Day(weekday: $0.weekday, isRest: $0.isRest) },
            doneWeekdays: doneWeekdays(workouts, now: now, calendar: calendar),
            todayWeekday: weekday(of: now, calendar: calendar)
        )
    }

    /// Days of this week (Sunday = 0) that have a finished session. A bare
    /// day key comes from Health in UTC, so it is read against the UTC week.
    static func doneWeekdays(
        _ workouts: [WorkoutHistory],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Set<Int> {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        var days: Set<Int> = []
        for workout in workouts {
            let isDayKey = workout.date.count == 10 && !workout.date.contains("T")
            let zone = isDayKey ? utc : calendar
            guard let date = WorkoutHistoryDate.parse(workout.date, calendar: zone),
                  let ago = zone.dateComponents(
                    [.day],
                    from: zone.startOfDay(for: date),
                    to: zone.startOfDay(for: now)
                  ).day,
                  ago >= 0, ago <= weekday(of: now, calendar: zone) else { continue }
            days.insert(weekday(of: date, calendar: zone))
        }
        return days
    }

    /// Sunday = 0 ... Saturday = 6, the numbering the saved split uses.
    private static func weekday(of date: Date, calendar: Calendar) -> Int {
        calendar.component(.weekday, from: date) - 1
    }
}

struct WorkoutEmptyState: View {
    @EnvironmentObject var store: AppStore
    /// Observed so today's Health stats redraw when Health refreshes.
    @ObservedObject private var healthKit = HealthKitManager.shared
    @State private var showLibrary = false
    @State private var agingStamp = 0

    private var aging: AgingSnapshot {
        AgingBridge.snapshot(
            age: store.profile.userProfile.age,
            sexFemale: store.profile.userProfile.biologicalSex == .female ? true
                : store.profile.userProfile.biologicalSex == .male ? false : nil,
            stats: healthKit.todayStats
        )
    }

    var body: some View {
        GeometryReader { proxy in
            ScrollView {
                content
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
            }
            .scrollBounceBehavior(.basedOnSize)
        }
        .sheet(isPresented: $showLibrary) { ExerciseLibraryView() }
        .onAppear {
            Task {
                await AriaAgingNorms.refresh()
                agingStamp += 1
            }
        }
    }

    private var content: some View {
        VStack(spacing: ForgeLayout.sectionGap) {
            VStack(spacing: ForgeLayout.blockGap) {
                ForgeMosaicStrip(
                    lit: Array(repeating: false, count: ForgeMosaicTracks.count),
                    energy: .ember
                )
                VStack(spacing: FDS.Spacing.md) {
                    Text("No session on the board")
                        .font(ForgeType.pageTitle)
                        .foregroundStyle(Color.textPrimary)
                        .multilineTextAlignment(.center)
                        .forgeWrapping()
                        .accessibilityAddTraits(.isHeader)
                    Text("ARIA writes a session from sleep, readiness, and the week you actually have — preview it here, then start when you’re ready.")
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .multilineTextAlignment(.center)
                        .forgeWrapping()
                }
            }
            .forgeContentCard()
            if aging.showsOnTrain {
                AgeCompareChip(snapshot: aging)
                    .id(agingStamp)
            }
            VStack(spacing: ForgeLayout.tileGap) {
                ForgePrimaryButton(title: "Write today’s session", icon: "square.and.pencil") {
                    store.rebuildTodayPlanFromLife()
                }
                ForgeSecondaryButton(title: "Browse the library", icon: "books.vertical.fill", accent: .steel) {
                    showLibrary = true
                }
            }
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.vertical, ForgeLayout.sectionGap)
    }
}

/// Rank unused catalog moves that fit gym and gear. Inspectable score.
struct TrainDiscoveryCard: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var memory = ForgeExerciseDiscovery.Memory()
    @State private var ranked: [ForgeExerciseDiscovery.Candidate] = []

    private static let storageKey = "forge.exercise.discovery.v1"

    var body: some View {
        Group {
            if let top = ranked.first {
                VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                    ForgeCardHeader("New exercise", meta: savedMeta)
                    Text(ForgeExerciseDiscovery.suggestLine)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()

                    Button {
                        ForgeHaptics.play(.selection)
                        store.showHowToPerform(top.name)
                    } label: {
                        HStack(spacing: ForgeLayout.rowGap) {
                            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                                Text(top.name)
                                    .font(ForgeType.title)
                                    .foregroundStyle(Color.textPrimary)
                                    .multilineTextAlignment(.leading)
                                    .forgeWrapping()
                                Text(top.reasons.joined(separator: " · "))
                                    .font(HomeType.micro)
                                    .foregroundStyle(Color.textTertiary)
                                    .multilineTextAlignment(.leading)
                                    .forgeWrapping()
                                    .accessibilityValue(top.scoreLabel)
                            }
                            Spacer(minLength: FDS.Spacing.xs)
                            Image(systemName: "chevron.right")
                                .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                                .foregroundStyle(Color.textMuted)
                                .accessibilityHidden(true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .forgeWell()
                    }
                    .buttonStyle(ForgePressStyle(scale: 0.985))
                    .accessibilityLabel("\(top.name), \(top.reasons.joined(separator: ", "))")
                    .accessibilityHint("Shows form cues and movement details")

                    VStack(spacing: ForgeLayout.tileGap) {
                        ForgeEqualColumnsLayout(
                            columns: typeSize.isAccessibilitySize ? 1 : 2,
                            spacing: ForgeLayout.tileGap
                        ) {
                            ForgeSecondaryButton(title: "Tried it", icon: "checkmark", accent: .ember) {
                                ForgeHaptics.play(.selection)
                                apply(.tried, id: top.id)
                            }
                            ForgeSecondaryButton(title: "Save for later", icon: "bookmark", accent: .steel) {
                                ForgeHaptics.play(.selection)
                                apply(.saved, id: top.id)
                            }
                        }
                        ForgeSecondaryButton(title: "Not interested", accent: .textSecondary) {
                            ForgeHaptics.play(.selection)
                            apply(.notInterested, id: top.id)
                        }
                    }
                }
                .forgeContentCard()
                .animation(reduceMotion ? nil : ForgeMotion.smooth, value: top.id)
                .accessibilityElement(children: .contain)
            }
        }
        .onAppear(perform: reload)
    }

    private var savedMeta: String {
        memory.saved.isEmpty ? "" : "\(memory.saved.count) saved"
    }

    private func reload() {
        if ForgeRuntimeGuard.shouldShed(
            thermal: thermalLabel,
            memoryWarning: false
        ) {
            ranked = []
            return
        }
        if let data = UserDefaults.standard.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(ForgeExerciseDiscovery.Memory.self, from: data) {
            memory = decoded
        }
        memory.gymType = store.profile.userProfile.trainingEquipment.rawValue
        memory.equipmentNotes = store.profile.userProfile.equipmentNotes
        let catalog = catalogFromLibrary()
        ranked = Array(ForgeExerciseDiscovery.rank(
            catalog: catalog,
            memory: memory,
            trainingModel: store.profile.userProfile.coachingPersonality.adaptiveTrainingModel,
            goals: store.profile.userProfile.fitnessGoals.map(\.rawValue) + store.profile.userProfile.fitnessGoals.map(\.label),
            readiness: store.health.readiness.overall,
            load: min(100, store.health.workoutHistory.count * 8),
            engagement: min(1, Double(memory.tried.count) / 10.0),
            conditions: store.profile.userProfile.lifestyleProfile.healthConstraints,
            freeform: store.profile.userProfile.lifestyleProfile.healthNote
        ).prefix(8))
    }

    private func catalogFromLibrary() -> [ForgeExerciseDiscovery.Exercise] {
        ExerciseLibrary.all.map {
            ForgeExerciseDiscovery.Exercise(
                id: $0.id,
                name: $0.name,
                equipment: $0.equipment.rawValue,
                triedBefore: memory.tried.contains($0.id)
            )
        }
    }

    private func apply(_ feedback: ForgeExerciseDiscovery.Feedback, id: String) {
        memory = ForgeExerciseDiscovery.applyFeedback(
            memory, id: id, feedback: feedback, catalog: catalogFromLibrary()
        )
        if let data = try? JSONEncoder().encode(memory) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
        reload()
    }

    private var thermalLabel: String {
        switch ProcessInfo.processInfo.thermalState {
        case .serious: return "serious"
        case .critical: return "critical"
        default: return "nominal"
        }
    }
}
