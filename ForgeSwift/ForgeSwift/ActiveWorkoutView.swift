import SwiftUI
import UIKit
import ForgeCore

@MainActor
struct ActiveWorkoutView: View {
    @EnvironmentObject var store: AppStore
    /// Nothing pulses while idle in-session; Reduce Motion also removes the event motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    let onWorkoutEnd: (WorkoutSummaryData) -> Void

    // Bio metrics
    @State private var elapsedSecs:    Int    = 0
    /// Last live sample, 0 until one arrives. Drives display only — engines get `liveHeartRate`.
    @State private var simulatedHR:    Int    = 0
    @State private var liveHeartRate:  Int?   = nil
    @State private var heartRateIsLive = false
    @State private var peakHR:         Int    = 72
    @State private var hrHistory:      [Int]  = []
    @State private var liveReadings:   [AriaHeartReading] = []
    @State private var shownReadingAt: Date?
    @State private var estimatedCals:  Double = 0

    // Rest
    @State private var isResting:      Bool   = false
    @State private var restTimeLeft:   Int    = 0
    @State private var restTotal:      Int    = 90

    // Set logging
    @State private var setLog:         [SetLogEntry] = []
    @State private var showSetLogger:  Bool   = false
    @State private var loggedReps:     Int    = 0
    @State private var currentWeight:  Int    = 0
    @State private var loggedRPE:      Int    = 7
    @State private var showPRBanner:   Bool   = false
    @State private var prExerciseName: String = ""

    // Pain
    @State private var painLog:        [PainEntry] = []
    @State private var showPainLogger: Bool   = false

    // Adaptive / ARIA
    @State private var voiceCoach = VoiceCoachManager()
    @State private var autoRegLog:     [String] = []
    @State private var muscleVolume:   [TargetMuscle: Double] = [:]
    @State private var pendingSwap:    ExerciseDefinition? = nil
    @State private var swapReason:     String = ""
    @State private var showSwapBanner: Bool   = false
    @State private var showFormCoach:  Bool   = false

    // End
    @State private var showEndConfirm: Bool   = false
    @State private var sessionStartedAt: Date = Date()
    @State private var didWarnHR: Bool        = false

    // Session survival: initialize once per session, not once per appear.
    // Tabbing away and back used to reset the clock and re-announce start.
    @State private var didInitializeSession: Bool = false
    @State private var pendingResume: WorkoutSessionSnapshot? = nil
    @State private var showResumeOffer: Bool = false
    /// Wall-clock rest end. The countdown reads from this date, so locking
    /// the phone mid-rest cannot freeze it.
    @State private var restEndsAt: Date? = nil
    @State private var lastCalTick: Date? = nil

    // Volume
    @State private var totalVolume:    Int    = 0

    // Demo & Queue
    @State private var selectedDemoTab: ExerciseDemoTab = .video
    @State private var showDemo: Bool = false
    @State private var showQueue: Bool = false

    // Event moment: the set ring glows once per logged set.
    @State private var setLoggedPulse: Bool = false

    // Music
    @StateObject private var music = MusicControllerFactory.make(for: .appleMusic)

    // Tasks
    @State private var elapsedTask:    Task<Void, Never>? = nil
    @State private var calTask:        Task<Void, Never>? = nil
    @State private var restTask:       Task<Void, Never>? = nil
    @State private var prBannerTask:   Task<Void, Never>? = nil
    @State private var setPulseTask:   Task<Void, Never>? = nil
    @State private var endConfirmTask: Task<Void, Never>? = nil

    private var exercises:       [Exercise] { store.workout.todayWorkout?.exercises ?? [] }
    private var currentExercise: Exercise?  { exercises.indices.contains(store.workout.currentExerciseIndex) ? exercises[store.workout.currentExerciseIndex] : nil }
    private var currentZone: WorkoutHRZone { WorkoutHRZone.zone(for: simulatedHR) }
    /// Zone for the engines — nil without a live sample, never "Rest" from a 0 bpm placeholder.
    private var liveZone: Int? { heartRateIsLive ? currentZone.index : nil }
    private var currentDef: ExerciseDefinition? { currentExercise.flatMap { ExerciseLibrary.definition(for: $0) } }
    /// No real-time SpO₂ source exists during a workout (HealthKit only gives a
    /// daily average), so the coach gets nil — "no reading" — never a stand-in value.
    private var liveSpO2: Int? { nil }

    private var currentExerciseBestWeight: Int {
        guard let ex = currentExercise else { return 0 }
        return setLog.filter { $0.exerciseName == ex.name }.map(\.weightUsed).max() ?? 0
    }

    /// Live auto-regulation read for the current exercise.
    private var recommendation: SetRecommendation {
        let ex = currentExercise
        let prev = ex.map { e in setLog.filter { $0.exerciseName == e.name } } ?? []
        let target = ex?.reps.repMidpoint ?? 8
        let pain = ex.flatMap { e in painLog.filter { $0.exerciseName == e.name }.map { $0.severity }.max() }
        let painLoc = ex.flatMap { e in painLog.filter { $0.exerciseName == e.name }.last?.location }
        return AdaptiveEngine.recommend(
            definition: currentDef, targetReps: target, targetRPE: currentDef?.rpeTarget ?? 8,
            baseRest: ex?.restSeconds ?? 90, currentWeight: currentWeight,
            lastRPE: prev.last?.rpe, lastReps: prev.last?.repsPerformed,
            readiness: store.health.readiness, experience: store.profile.userProfile.experienceLevel,
            currentHR: liveHeartRate, hrZone: liveZone, spO2: liveSpO2,
            painSeverity: pain, painLocation: painLoc)
    }

    // MARK: Motion helpers

    private var motionStandard: Animation? { reduceMotion ? nil : ForgeMotion.smooth }
    private var motionSnap: Animation? { reduceMotion ? nil : ForgeMotion.snappy }

    /// Every state change in this view goes through here, so Reduce Motion is honoured in one place.
    private func withMotion(_ animation: Animation = ForgeMotion.smooth, _ change: () -> Void) {
        withAnimation(reduceMotion ? nil : animation) { change() }
    }

    private func overlayTransition(edge: Edge) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: edge).combined(with: .opacity)
    }

    private var expandTransition: AnyTransition {
        reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.97, anchor: .top))
    }

    private var restTransition: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: 0.9).combined(with: .opacity)
    }

    private var cardTransition: AnyTransition {
        reduceMotion
            ? .opacity
            : .asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity),
                          removal: .move(edge: .leading).combined(with: .opacity))
    }

    var body: some View {
        ZStack {
            WorkoutBackground(accentColor: currentZone.color).ignoresSafeArea()

            if let exercise = currentExercise {
                sessionLayout(exercise: exercise)
            } else {
                emptyLayout
            }

            overlays
        }
        .sheet(isPresented: $showFormCoach) {
            if let exercise = currentExercise {
                FormCheckCameraView(exercise: exercise, definition: currentDef, liveContext: liveContext(for: exercise))
            }
        }
        .sheet(item: Bindable(store.workout).pendingShowHow) { def in
            ExerciseDetailSheet(def: def)
        }
        .sheet(isPresented: $showQueue) {
            SessionQueueSheet(
                exercises: exercises,
                currentIndex: store.workout.currentExerciseIndex,
                setLog: setLog,
                units: units
            ) { idx in
                jumpToExercise(at: idx)
                showQueue = false
            }
        }
        .onAppear  {
            if store.workout.todayWorkout == nil {
                store.rebuildTodayPlanFromLife()
            }
            if didInitializeSession {
                // Tab return mid-session: clocks are date-anchored, just
                // re-read them and restart the tickers onAppear stopped.
                refreshClocksFromAnchors()
                startTasks()
                startHealthHeartRate()
                publishLiveActivity()
                return
            }
            // A snapshot from a killed session today gets a resume offer
            // before anything initializes over it.
            if setLog.isEmpty,
               let snapshot = WorkoutSessionSnapshotStore.load(),
               snapshot.isResumable() {
                pendingResume = snapshot
                showResumeOffer = true
                return
            }
            if store.workout.isWorkoutActive, let startedAt = WorkoutCardiacSession.startedAt() {
                initializeSession(
                    startedAt: startedAt,
                    announce: !WorkoutCardiacSession.hasInitialized()
                )
                return
            }
            initializeSession(startedAt: Date(), announce: true)
        }
        .onDisappear {
            cancelTasks()
            HealthKitManager.shared.stopLiveHeartRateUpdates()
        }
        .onChange(of: scenePhase) { _, phase in
            guard didInitializeSession else { return }
            if phase == .active {
                refreshClocksFromAnchors()
            } else if phase == .background {
                persistSnapshot()
            }
        }
        .confirmationDialog(
            "Resume your workout?",
            isPresented: $showResumeOffer,
            titleVisibility: .visible
        ) {
            Button("Resume session") {
                if let snapshot = pendingResume { restoreSession(from: snapshot) }
                pendingResume = nil
            }
            Button("Discard", role: .destructive) {
                WorkoutSessionSnapshotStore.clear()
                pendingResume = nil
                let startedAt = Date()
                _ = WorkoutCardiacSession.begin(startedAt: startedAt)
                initializeSession(startedAt: startedAt, announce: true)
            }
        } message: {
            if let snapshot = pendingResume {
                Text("\(snapshot.setLog.count) sets logged earlier today. Pick up where you left off?")
            }
        }
        .animation(motionStandard, value: showPRBanner)
        .animation(motionStandard, value: showSwapBanner)
        .animation(motionStandard, value: showSetLogger)
        .animation(motionStandard, value: showPainLogger)
    }

    private func sessionLayout(exercise: Exercise) -> some View {
        VStack(spacing: 0) {
            sessionHeader
            exerciseProgressRow
            if !dynamicTypeSize.isAccessibilitySize {
                liveMetricsBar
            }
            MusicControlBar(controller: music, compact: true)
                .padding(.horizontal, ForgeLayout.screenInset)
                .padding(.vertical, FDS.Spacing.sm)
            mainContent(exercise: exercise)
            voiceCoachBar
        }
    }

    private var emptyLayout: some View {
        VStack(spacing: ForgeLayout.sectionGap) {
            ForgeEmptyStateCard(
                icon: "figure.strengthtraining.traditional",
                title: "Today’s session",
                message: "ARIA writes this from how you live — sleep, cycle, gear, readiness. Not a catalog.",
                cta: "Write session",
                action: { store.startLifeShapedSession() }
            )
            .padding(.horizontal, ForgeLayout.screenInset)
            voiceCoachBar
        }
    }

    /// Overlays — highest zIndex first.
    @ViewBuilder
    private var overlays: some View {
        if showSwapBanner, let swap = pendingSwap {
            SubstitutionBanner(target: swap, reason: swapReason,
                               onApply: { applySwap(swap) },
                               onDismiss: { withMotion { showSwapBanner = false } })
            .transition(overlayTransition(edge: .top)).zIndex(30)
        }
        if showPRBanner {
            PRBannerView(exerciseName: prExerciseName)
                .transition(overlayTransition(edge: .top)).zIndex(20)
        }
        if showSetLogger, let exercise = currentExercise {
            SetLoggerPanel(
                exercise: exercise, definition: currentDef, currentSet: store.workout.currentSet,
                recommendation: recommendation,
                proposedReps: $loggedReps, proposedWeight: $currentWeight, proposedRPE: $loggedRPE,
                units: units,
                previousBestWeight: currentExerciseBestWeight,
                onConfirm: { confirmSet(exercise: exercise) },
                onCancel: { withMotion { showSetLogger = false } }
            )
            .transition(overlayTransition(edge: .bottom)).zIndex(15)
        }
        if let emergency = store.health.activeCardiacEmergency {
            VStack(alignment: .leading, spacing: 10) {
                Text(emergency.title)
                    .font(ForgeType.bodyStrong)
                    .foregroundStyle(.white)
                Text(emergency.provenance.summaryLine)
                    .font(ForgeType.caption)
                    .foregroundStyle(.white.opacity(0.9))
                Text("Stop the session. Tap Call 911 if you need help. iPhone asks you to confirm.")
                    .font(ForgeType.caption)
                    .foregroundStyle(.white.opacity(0.9))
                Button("Call 911") { AriaSafetyDialer.dial("911") }
                    .font(ForgeType.bodyStrong)
                    .foregroundStyle(.white)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.red.opacity(0.92), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .padding()
            .zIndex(40)
        }
        if showPainLogger, let exercise = currentExercise {
            PainLoggerPanel(
                exerciseName: exercise.name,
                onLog: { entry in handlePain(entry, exercise: exercise) },
                onCancel: { withMotion { showPainLogger = false } }
            )
            .transition(overlayTransition(edge: .bottom)).zIndex(15)
        }
    }

    private func liveContext(for exercise: Exercise) -> ARIALiveContext {
        ARIALiveContext(
            exerciseName: exercise.name,
            setLabel: "Set \(store.workout.currentSet) of \(exercise.sets)",
            weight: currentWeight, reps: exercise.reps,
            heartRate: liveHeartRate, hrZone: liveZone, spO2: liveSpO2,
            elapsed: formatTime(elapsedSecs, flashColon: true),
            cues: currentDef?.cues ?? [])
    }

    // MARK: Session header

    private var sessionHeader: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack(alignment: .center, spacing: FDS.Spacing.md) {
                elapsedTime
                Spacer(minLength: FDS.Spacing.sm)
                endButton
            }
            HStack(alignment: .top, spacing: FDS.Spacing.md) {
                zoneAccentBar
                headerTitleBlock
            }
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.top, ForgeLayout.screenTop)
        .padding(.bottom, FDS.Spacing.sm)
    }

    private var zoneAccentBar: some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(currentZone.color)
            .frame(width: 4, height: 36)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.8), value: currentZone.label)
            .accessibilityHidden(true)
    }

    private var headerTitleBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text(store.workout.todayWorkout?.name ?? "")
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .lineLimit(2)
            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.chipGap) {
                if let type = store.workout.todayWorkout?.type.label, !type.isEmpty {
                    Text(type)
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                        .padding(.vertical, FDS.Spacing.xs)
                }
                if let intensity = store.workout.todayWorkout?.intensity {
                    ForgeVibeChip(
                        label: intensity.label,
                        energy: TrainIntensityChrome.tone(intensity)
                    )
                }
                let watchMonitor = WorkoutActivityCoordinator.shared.monitor
                if watchMonitor.isReachable || watchMonitor.isLiveActivityActive {
                    ForgeVibeChip(
                        label: watchMonitor.isReachable ? "Watch · Live" : "Live Activity",
                        energy: .vitality
                    )
                }
                if heartRateIsLive {
                    ForgeVibeChip(
                        label: currentZone.label,
                        energy: currentZone.color
                    )
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(sessionTitleLabel)
    }

    private var sessionTitleLabel: String {
        let name = store.workout.todayWorkout?.name ?? "Session"
        let type = store.workout.todayWorkout?.type.label ?? ""
        let intensity = store.workout.todayWorkout?.intensity.label ?? ""
        let watchMonitor = WorkoutActivityCoordinator.shared.monitor
        let watchText = watchMonitor.isReachable ? "Watch live" : (watchMonitor.isLiveActivityActive ? "Live Activity active" : "")
        return [name, type, intensity, watchText].filter { !$0.isEmpty }.joined(separator: ", ")
    }

    /// The clock is the live glance. Reduce Motion keeps the digits still between seconds.
    private var elapsedTime: some View {
        Text(formatTime(elapsedSecs, flashColon: true))
            .font(dynamicTypeSize.isAccessibilitySize ? HomeType.metric : HomeType.heroScore)
            .monospacedDigit()
            .foregroundStyle(Color.textPrimary)
            .forgeSingleLine()
            .contentTransition(reduceMotion ? .identity : .numericText())
            .layoutPriority(1)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Elapsed time")
            .accessibilityValue(spokenDuration(elapsedSecs))
    }

    private var endFill: Color {
        showEndConfirm ? Color.danger.opacity(0.16) : Color.chipFill
    }

    private var endStroke: Color {
        showEndConfirm ? Color.danger.opacity(0.32) : Color.chipBorder
    }

    private var endButton: some View {
        Button(action: handleEnd) {
            Text(showEndConfirm ? "Confirm?" : "End")
                .font(HomeType.label)
                .foregroundStyle(showEndConfirm ? Color.danger : Color.textPrimary)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                .padding(.horizontal, FDS.Spacing.md)
                .frame(minWidth: ForgeUX.minTap, minHeight: ForgeUX.minTap)
                .background(endFill)
                .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                        .stroke(endStroke, lineWidth: ForgeUX.hairline)
                )
        }
        .buttonStyle(ForgePressStyle(scale: 0.96))
        .animation(motionSnap, value: showEndConfirm)
        .accessibilityLabel(showEndConfirm ? "Confirm end session" : "End session")
        .accessibilityHint(showEndConfirm ? "Ends and saves this session to Apple Health" : "Activate twice to end and save this session")
    }

    // MARK: Exercise progress

    /// A 5 pt segmented row: vitality for completed, ember for active, quiet for upcoming,
    /// paired with a compact queue switcher so you can jump movements when a rack is taken.
    private var exerciseProgressRow: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            HStack(spacing: FDS.Spacing.sm) {
                Text("EXERCISE \(min(store.workout.currentExerciseIndex + 1, max(1, exercises.count))) OF \(max(1, exercises.count))")
                    .font(HomeType.micro)
                    .monospacedDigit()
                    .foregroundStyle(Color.textTertiary)
                    .tracking(1.2)
                    .accessibilityHidden(true)
                Spacer(minLength: FDS.Spacing.xs)
                if exercises.count > 1 {
                    Button {
                        ForgeHaptics.play(.selection)
                        showQueue = true
                    } label: {
                        HStack(spacing: FDS.Spacing.xxs) {
                            Image(systemName: "list.bullet")
                                .forgeIconFont(FDS.Icon.xxs, weight: .semibold)
                                .accessibilityHidden(true)
                            Text("Queue")
                                .font(HomeType.micro)
                        }
                        .foregroundStyle(Color.ember)
                        .forgeTapOutset(vertical: 10, horizontal: 8)
                    }
                    .buttonStyle(ForgePressStyle(scale: 0.96))
                    .accessibilityLabel("Exercise queue")
                    .accessibilityHint("Shows all exercises in this workout and lets you switch order")
                }
            }
            HStack(spacing: 3) {
                ForEach(exercises.indices, id: \.self) { idx in
                    let fill: Color = {
                        if idx < store.workout.currentExerciseIndex { return Color.vitality }
                        if idx == store.workout.currentExerciseIndex { return Color.ember }
                        return Color.trackFill
                    }()
                    Capsule()
                        .fill(fill)
                        .frame(height: 5)
                }
            }
            .animation(motionSnap, value: store.workout.currentExerciseIndex)
            .accessibilityElement()
            .accessibilityLabel("Exercise \(store.workout.currentExerciseIndex + 1) of \(exercises.count)")
            .accessibilityValue(currentExercise?.name ?? "")
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.bottom, FDS.Spacing.sm)
    }

    // MARK: Live Metrics Bar

    /// Fixed chrome: three equal columns that never re-column, so the height stays bounded.
    private var liveMetricsBar: some View {
        ForgeEqualColumnsLayout(columns: 3, spacing: ForgeLayout.tileGap) {
            liveMetricTiles
        }
        .environment(\.forgeFillsCell, true)
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.vertical, FDS.Spacing.sm)
    }

    @ViewBuilder
    private var liveMetricTiles: some View {
        heartRateTile
        energyTile
        volumeTile
    }

    /// Zone is derived from heart rate, so it reads as the tile's unit, not a second chip.
    private var heartRateTile: some View {
        ForgeStatTile(
            label: "Heart rate",
            value: simulatedHR > 0 ? "\(simulatedHR)" : "—",
            unit: heartRateIsLive ? currentZone.label : nil,
            energy: currentZone.color
        )
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.7), value: currentZone.label)
        .accessibilityLabel("Heart rate")
        .accessibilityValue(simulatedHR > 0
            ? "\(simulatedHR) beats per minute, \(currentZone.label)"
            : "No live heart rate from Apple Health")
    }

    private var energyTile: some View {
        ForgeStatTile(label: "Energy", value: "\(Int(estimatedCals))", unit: "kcal", energy: Color.ember)
            .accessibilityLabel("Energy burned")
            .accessibilityValue("\(Int(estimatedCals)) calories")
    }

    private var units: MeasurementSystem { store.profile.userProfile.measurementSystem }

    private var volumeTile: some View {
        ForgeStatTile(label: "Volume", value: TrainingWeight.volume(totalVolume, units), unit: TrainingWeight.unit(units), energy: Color.steel)
            .accessibilityLabel("Session volume")
            .accessibilityValue("\(TrainingWeight.volume(totalVolume, units)) \(TrainingWeight.spokenUnit(units))")
    }

    // MARK: Main Content

    @ViewBuilder
    private func mainContent(exercise: Exercise) -> some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: ForgeLayout.sectionGap) {
                if dynamicTypeSize.isAccessibilitySize {
                    ForgeStatGrid(columns: 3) { liveMetricTiles }
                        .padding(.horizontal, ForgeLayout.screenInset)
                        .padding(.top, ForgeLayout.screenTop)
                }
                if isResting {
                    RestTimerView(
                        restTimeLeft: restTimeLeft,
                        totalRest: restTotal,
                        nextLabel: restUpNextLabel(exercise: exercise),
                        nextDetail: restUpNextDetail(exercise: exercise),
                        onSkip: skipRest,
                        onAdjust: { delta in adjustRest(by: delta) }
                    )
                    .transition(restTransition)
                } else {
                    exerciseCard(exercise: exercise)
                        .transition(cardTransition)
                }
            }
        }
        .animation(motionStandard, value: isResting)
        .animation(motionStandard, value: store.workout.currentExerciseIndex)
    }

    // MARK: Exercise Card

    /// Session order: the set hero (load and reps), the Log Set primary, then coaching.
    private func exerciseCard(exercise: Exercise) -> some View {
        VStack(spacing: ForgeLayout.sectionGap) {
            setHeroPlate(exercise: exercise)
            actionButtons(exercise: exercise)
            coachingCard(exercise: exercise)
        }
        .padding(.horizontal, ForgeLayout.screenInset)
        .padding(.top, dynamicTypeSize.isAccessibilitySize ? 0 : ForgeLayout.screenTop)
        .padding(.bottom, ForgeLayout.scrollBottomClearance)
    }

    // MARK: Set hero

    private func setHeroPlate(exercise: Exercise) -> some View {
        let isPRLoad = exercise.weight != nil && currentWeight > currentExerciseBestWeight && currentExerciseBestWeight > 0
        return VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            Text(exercise.name)
                .font(HomeType.sessionTitle)
                .foregroundStyle(Color.textPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            setProgressRow(exercise: exercise)
            if exercise.weight != nil {
                loadBlock(exercise: exercise)
                weightStepperRow
            } else {
                repsBlock(exercise: exercise)
            }
            ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.chipGap) {
                ForgeChip(label: "\(recommendation.restSeconds)s rest", icon: "clock.fill")
                ForgeChip(label: "Target RPE \(recommendation.rpeTarget)", icon: "bolt.fill")
                if isPRLoad {
                    ForgeVibeChip(label: "PR load", energy: .amber)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard()
        .accessibilityElement(children: .contain)
    }

    private func setProgressPercent(exercise: Exercise) -> Int {
        let done = max(0, store.workout.currentSet - 1)
        return min(100, done * 100 / max(1, exercise.sets))
    }

    private func setProgressRow(exercise: Exercise) -> some View {
        HStack(alignment: .center, spacing: ForgeLayout.rowGap) {
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text("Set \(store.workout.currentSet) of \(exercise.sets)")
                    .font(HomeType.cta)
                    .foregroundStyle(Color.ember)
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                setDots(exercise: exercise)
            }
            Spacer(minLength: ForgeLayout.rowGap)
            ForgeProgressRing(
                progress: setProgressPercent(exercise: exercise),
                energy: Color.ember,
                size: 56,
                stroke: ForgeProgressChrome.compactStroke,
                eventGlow: setLoggedPulse
            ) { EmptyView() }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Set \(store.workout.currentSet) of \(exercise.sets)")
        .accessibilityValue("\(max(0, store.workout.currentSet - 1)) sets done")
    }

    private func setDotColor(_ index: Int) -> Color {
        if index < store.workout.currentSet - 1 { return Color.vitality }
        if index == store.workout.currentSet - 1 { return Color.ember }
        return Color.trackFill
    }

    private func setDots(exercise: Exercise) -> some View {
        let shown = min(max(exercise.sets, 0), 10)
        let extra = max(0, exercise.sets - shown)
        return HStack(spacing: ForgeLayout.pairGap) {
            ForEach(0..<shown, id: \.self) { i in
                Circle()
                    .fill(setDotColor(i))
                    .frame(width: 10, height: 10)
                    .animation(motionSnap, value: store.workout.currentSet)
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

    private func isNumericReps(_ reps: String) -> Bool {
        !reps.isEmpty && reps.allSatisfy { $0.isNumber || $0 == "-" || $0 == "–" }
    }

    /// Numeric reps read as "× 8–10 reps"; anything else (a time, AMRAP) is shown as written.
    private func repsTargetLabel(_ reps: String) -> String {
        guard isNumericReps(reps) else { return "Target · \(reps)" }
        return "× \(reps.replacingOccurrences(of: "-", with: "–")) reps"
    }

    /// The in-session numeral exception: 58 pt rounded bold, one line, shrinks before it wraps.
    private func heroNumeral(_ text: String) -> some View {
        Text(text)
            .font(ForgeFont.sans(58, weight: .bold))
            .monospacedDigit()
            .foregroundStyle(Color.textPrimary)
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .contentTransition(.numericText())
            .layoutPriority(1)
    }

    private func loadBlock(exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.sm) {
                heroNumeral(TrainingWeight.value(currentWeight, units))
                    .animation(motionSnap, value: currentWeight)
                Text(TrainingWeight.unit(units).uppercased())
                    .forgeSectionLabel(tint: Color.ember)
                    .lineLimit(1)
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Working weight")
            .accessibilityValue(TrainingWeight.spoken(currentWeight, units))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: currentWeight = TrainingWeight.stepped(currentWeight, up: true, units)
                case .decrement: currentWeight = TrainingWeight.stepped(currentWeight, up: false, units)
                @unknown default: break
                }
            }
            .forgeHaptic(.selection, trigger: currentWeight)
            Text(repsTargetLabel(exercise.reps))
                .font(HomeType.metric)
                .foregroundStyle(Color.textSecondary)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
    }

    private func repsBlock(exercise: Exercise) -> some View {
        let numeric = isNumericReps(exercise.reps)
        return VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            heroNumeral(exercise.reps)
            Text(numeric ? "REPS" : "TARGET")
                .forgeSectionLabel(tint: Color.ember)
                .lineLimit(1)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(numeric ? "Target reps" : "Target")
        .accessibilityValue(exercise.reps)
    }

    private var weightStepperRow: some View {
        HStack(spacing: ForgeLayout.tileGap) {
            weightStepButton(up: false)
            weightStepButton(up: true)
        }
    }

    private func weightStepButton(up isPlus: Bool) -> some View {
        let tint: Color = isPlus ? Color.ember : Color.textPrimary
        let fill: Color = isPlus ? Color.ember.opacity(0.14) : Color.chipFill
        let edge: Color = isPlus ? Color.ember.opacity(0.32) : Color.chipBorder
        return Button {
            currentWeight = TrainingWeight.stepped(currentWeight, up: isPlus, units)
        } label: {
            Image(systemName: isPlus ? "plus" : "minus")
                .forgeIconFont(FDS.Icon.xl, weight: .bold)
                .foregroundStyle(tint)
                .frame(maxWidth: .infinity, minHeight: 56)
                .background(fill)
                .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                        .stroke(edge, lineWidth: ForgeUX.hairline)
                )
        }
        .buttonStyle(ForgePressStyle())
        .accessibilityLabel("\(isPlus ? "Increase" : "Decrease") weight by \(units == .metric ? "2.5 kilograms" : "5 pounds")")
    }

    // MARK: Coaching card

    private func coachingCard(exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Coaching", tint: Color.ember)
            referenceBlock(exercise: exercise)
            Rectangle()
                .fill(Color.forgeSeparator)
                .frame(height: 0.5)
                .accessibilityHidden(true)
            evidenceBlock(exercise: exercise)
            Rectangle()
                .fill(Color.forgeSeparator)
                .frame(height: 0.5)
                .accessibilityHidden(true)
            demoBlock(exercise: exercise)
        }
        .forgeContentCard(tint: Color.ember)
    }

    private func referenceBlock(exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeSecondaryButton(title: "Show me how", icon: "books.vertical", accent: Color.ember) {
                ForgeHaptics.play(.selection)
                store.showHowToPerform(exercise.name)
            }
            if let def = currentDef {
                muscleChips(def)
            }
            if let notes = exercise.notes {
                Text(notes)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
    }

    private func muscleChips(_ def: ExerciseDefinition) -> some View {
        ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.chipGap) {
            ForEach(def.primary.prefix(3)) { m in
                ForgeChip(label: m.label, energy: m.accent, selected: true)
            }
            ForgeChip(label: "Tempo \(def.tempo)", icon: "metronome.fill")
        }
    }

    private func evidenceBlock(exercise: Exercise) -> some View {
        let prevSets = setLog.filter { $0.exerciseName == exercise.name }
        return VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            if !prevSets.isEmpty {
                ledgerBlock(entries: prevSets)
            }
            AutoRegStrip(recommendation: recommendation, units: units)
        }
    }

    private func ledgerBlock(entries: [SetLogEntry]) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text("Previous sets")
                .forgeSectionLabel(tint: Color.textTertiary)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                ForEach(entries) { entry in
                    ledgerRow(entry)
                }
            }
        }
    }

    private func ledgerSummary(_ entry: SetLogEntry) -> String {
        if entry.weightUsed > 0 {
            return "Set \(entry.setNumber) · \(TrainingWeight.label(entry.weightUsed, units)) × \(entry.repsPerformed)"
        }
        return "Set \(entry.setNumber) · \(entry.repsPerformed) reps"
    }

    private func ledgerRow(_ entry: SetLogEntry) -> some View {
        let rpeText = Text("RPE \(entry.rpe)").foregroundStyle(rpeColor(entry.rpe))
        return HStack(spacing: FDS.Spacing.sm) {
            Text("\(ledgerSummary(entry)) · \(rpeText)")
                .font(HomeType.label)
                .monospacedDigit()
                .foregroundStyle(Color.textPrimary)
                .lineLimit(2)
            Spacer(minLength: FDS.Spacing.sm)
            if entry.isPersonalRecord {
                Image(systemName: "crown.fill")
                    .forgeIconFont(FDS.Icon.xs)
                    .foregroundStyle(Color.amber)
                    .accessibilityLabel("Personal record")
            }
        }
        .padding(.vertical, ForgeLayout.rowVerticalPadding)
        .accessibilityElement(children: .combine)
    }

    private func demoBlock(exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeTextLink(title: "Technique", accent: Color.ember, expanded: showDemo) {
                withMotion { showDemo.toggle() }
            }
            if showDemo {
                ExerciseDemonstrationView(exercise: exercise, definition: currentDef, selectedTab: $selectedDemoTab,
                                          onLaunchCamera: { showFormCoach = true })
                    .transition(expandTransition)
            }
        }
    }

    // MARK: Action Buttons

    private func actionButtons(exercise: Exercise) -> some View {
        let isLastSet = store.workout.currentSet >= exercise.sets
        let isLastEx  = store.workout.currentExerciseIndex >= exercises.count - 1
        let isFinish  = isLastSet && isLastEx
        let title = isFinish ? "Log & Finish" : isLastSet ? "Log Set · Next Exercise" : "Log Set"
        let icon = isFinish ? "checkmark.circle.fill" : "pencil.and.list.clipboard"
        let subtitle: String? = (isLastSet && !isLastEx) ? nextLabel(exercise: exercise) : nil
        return VStack(spacing: ForgeLayout.tileGap) {
            ForgePrimaryButton(title: title, icon: icon, accent: Color.ember, subtitle: subtitle) {
                beginSetLog(exercise: exercise)
            }
            ForgeSecondaryButton(title: "I feel another set", icon: "plus.circle.fill", accent: Color.steel) {
                ForgeHaptics.play(.selection)
                store.addFeltSet(exerciseId: exercise.id)
            }
            .accessibilityLabel("Add a set because you feel it")
            .accessibilityHint("Adds one working set to this movement without undoing ARIA's scale")
            secondaryActionRow
        }
    }

    private var secondaryActionRow: some View {
        ForgeAdaptiveStack(spacing: ForgeLayout.tileGap, threshold: .xxxLarge) {
            ForgeSecondaryButton(title: "Skip", accent: Color.textSecondary) { skipExercise() }
                .accessibilityHint("Skips to the next exercise")
            ForgeSecondaryButton(title: painLog.isEmpty ? "Pain" : "Pain (\(painLog.count))", accent: Color.amber) {
                withMotion { showPainLogger = true }
            }
            .accessibilityHint("Logs joint discomfort or pain")
            ForgeSecondaryButton(title: "Form", accent: Color.vitality) { showFormCoach = true }
                .accessibilityHint("Opens ARIA live camera form check")
        }
    }

    private func beginSetLog(exercise: Exercise) {
        loggedReps = recommendation.repTarget > 0 ? recommendation.repTarget : (Int(exercise.reps) ?? exercise.reps.repMidpoint)
        loggedRPE  = recommendation.rpeTarget
        withMotion { showSetLogger = true }
    }

    // MARK: Coach Bar (contextual, data-driven)

    private var liveCoachCues: [String] {
        var cues: [String] = []
        let voice = AriaVoiceEngine.speak(
            intent: .trainingPlan,
            context: store.makeTrainerContext(),
            input: currentExercise.map { "Cue me through \($0.name)" } ?? "What's the next set?",
            facts: AriaSpeechFacts()
        )
        if !voice.isEmpty { cues.append(voice) }
        cues.append(recommendation.rationale)
        if let def = currentDef { cues.append(contentsOf: def.cues) }
        if heartRateIsLive, currentZone.index >= 4 {
            cues.append("Heart rate is climbing — keep technique tight as you fatigue.")
        }
        return cues
    }

    private func syncVoiceCoach() {
        voiceCoach.updateContext(WorkoutContext(
            workoutName: store.workout.todayWorkout?.name ?? "",
            exerciseName: currentExercise?.name ?? "",
            currentSet: store.workout.currentSet,
            sets: currentExercise?.sets ?? 1,
            reps: currentExercise?.reps ?? "",
            weight: currentWeight > 0 ? "\(currentWeight)" : "",
            elapsedTime: formatTime(elapsedSecs, flashColon: false),
            heartRate: liveHeartRate,
            hrZone: liveZone,
            calories: Int(estimatedCals),
            restSeconds: currentExercise?.restSeconds ?? 90,
            notes: currentDef?.cues.first ?? liveCoachCues.first ?? ""
        ))
    }

    private func publishLiveActivity() {
        let type: ForgeWorkoutType = {
            switch store.workout.todayWorkout?.type {
            case .cardio: return .cardio
            case .hiit: return .hiit
            case .yoga: return .yoga
            case .mobility: return .mobility
            default: return .strength
            }
        }()
        let state = WorkoutLiveState(
            workoutType: type,
            phase: isResting ? .resting : .active,
            startedAt: sessionStartedAt,
            elapsedSeconds: TimeInterval(elapsedSecs),
            heartRate: liveHeartRate.map { Double($0) },
            zoneNumber: liveZone,
            activeCalories: estimatedCals,
            currentExerciseName: currentExercise?.name,
            currentExerciseIndex: store.workout.currentExerciseIndex,
            totalExercises: exercises.count,
            currentSetIndex: store.workout.currentSet,
            totalSetsInExercise: currentExercise?.sets,
            restSecondsRemaining: isResting ? restTimeLeft : nil
        )
        Task { await WorkoutActivityCoordinator.shared.startOrUpdate(state) }
    }

    private var voiceCoachBar: some View {
        VoiceCoachBar(coach: voiceCoach)
            .padding(.horizontal, ForgeLayout.screenInset)
            .padding(.vertical, FDS.Spacing.sm)
            .onChange(of: store.workout.currentExerciseIndex) { _, _ in
                syncVoiceCoach()
                publishLiveActivity()
            }
            .onChange(of: store.workout.currentSet) { _, _ in
                syncVoiceCoach()
                publishLiveActivity()
            }
    }

    // MARK: Logic

    /// Effort ramp: quiet, then amber, then ember. Never an error red.
    private func rpeColor(_ rpe: Int) -> Color { rpe <= 4 ? Color.textTertiary : rpe <= 7 ? Color.amber : Color.ember }
    private func setupCurrentWeight() { currentWeight = currentExercise?.weight ?? 0 }

    private func confirmSet(exercise: Exercise) {
        withMotion { showSetLogger = false }
        voiceCoach.announceSetComplete(
            setNumber: store.workout.currentSet,
            totalSets: exercise.sets,
            restSeconds: exercise.restSeconds
        )
        syncVoiceCoach()
        let prev = setLog.filter { $0.exerciseName == exercise.name }
        let existingMax = prev.map { $0.weightUsed }.max() ?? 0
        let isPR = currentWeight > existingMax && currentWeight > 0

        // Auto-regulation logging: did load change vs the previous set on this lift?
        if let last = prev.last, last.weightUsed != currentWeight, currentWeight > 0 {
            let dir = currentWeight > last.weightUsed ? "↑" : "↓"
            autoRegLog.append("\(exercise.name): load \(last.weightUsed)→\(currentWeight) \(dir) (\(last.rpe >= 9 ? "RPE-capped" : "RPE-driven"))")
        }

        let entry = SetLogEntry(exerciseName: exercise.name, setNumber: store.workout.currentSet,
                                repsPerformed: loggedReps, weightUsed: currentWeight, rpe: loggedRPE, isPersonalRecord: isPR)
        setLog.append(entry)
        totalVolume += entry.volume
        accrueMuscleVolume(for: exercise, volume: Double(max(entry.volume, loggedReps)))

        if isPR {
            prExerciseName = exercise.name
            withMotion(ForgeMotion.gentle) { showPRBanner = true }
            prBannerTask?.cancel()
            prBannerTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(2.5))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.4)) { showPRBanner = false }
            }
        }
        let isLastSet = store.workout.currentSet >= exercise.sets
        let isLastEx  = store.workout.currentExerciseIndex >= exercises.count - 1
        if isLastSet && isLastEx {
            voiceCoach.announceWorkoutComplete(
                duration: formatTime(elapsedSecs, flashColon: false),
                calories: Int(estimatedCals)
            )
            // The summary plays the success for the finished workout.
            endWorkout()
            return
        }
        // Event moment: a logged set (or PR) fires the ring pulse and a success haptic.
        ForgeHaptics.play(.success)
        setLoggedPulse = true
        setPulseTask?.cancel()
        setPulseTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            guard !Task.isCancelled else { return }
            setLoggedPulse = false
        }
        let restFor = recommendation.restSeconds
        if isLastSet { store.nextExercise(); setupCurrentWeight() } else { store.nextSet() }
        startRest(seconds: restFor)
        persistSnapshot()
    }

    private func accrueMuscleVolume(for exercise: Exercise, volume: Double) {
        guard let def = ExerciseLibrary.definition(for: exercise) else { muscleVolume[.fullBody, default: 0] += volume; return }
        for m in def.primary { muscleVolume[m, default: 0] += volume }
        for m in def.secondary { muscleVolume[m, default: 0] += volume * 0.4 }
    }

    private func handlePain(_ entry: PainEntry, exercise: Exercise) {
        painLog.append(entry)
        persistSnapshot()
        withMotion { showPainLogger = false }
        ForgeHaptics.play(.warning)
        let def = ExerciseLibrary.definition(for: exercise)
        let contraindicated = def?.painContraindications.contains(entry.location) ?? false
        if entry.severity >= 7 || (entry.severity >= 5 && contraindicated) {
            if let swap = AdaptiveEngine.substitution(for: exercise, painLocation: entry.location) {
                pendingSwap = swap
                swapReason = "\(entry.location) at \(entry.severity)/10"
                withMotion { showSwapBanner = true }
                autoRegLog.append("\(entry.location) pain \(entry.severity)/10 → ARIA proposed \(swap.name)")
            }
        }
    }

    private func applySwap(_ def: ExerciseDefinition) {
        guard exercises.indices.contains(store.workout.currentExerciseIndex) else { return }
        let old = exercises[store.workout.currentExerciseIndex].name
        let new = Exercise(id: UUID().uuidString, name: def.name, sets: exercises[store.workout.currentExerciseIndex].sets,
                           reps: def.repRangeLabel.replacingOccurrences(of: "–", with: "-"),
                           weight: def.equipment == .bodyweight ? nil : max(20, (exercises[store.workout.currentExerciseIndex].weight ?? 45) * 7 / 10),
                           restSeconds: def.restSeconds, notes: def.cues.first, videoURL: nil, has3DModel: false)
        withMotion {
            store.workout.todayWorkout?.exercises[store.workout.currentExerciseIndex] = new
            store.workout.currentSet = 1
            showSwapBanner = false
        }
        autoRegLog.append("Swapped \(old) → \(def.name) (\(swapReason))")
        setupCurrentWeight()
        persistSnapshot()
        ForgeHaptics.play(.success)
    }

    private func endWorkout() {
        HealthKitManager.shared.stopLiveHeartRateUpdates()
        WorkoutCardiacSession.clear()
        AriaCardiacEmergencyCoordinator.resetWorkoutEmergencyLatch()
        refreshClocksFromAnchors(announceRest: false)
        cancelTasks()
        ForgeNotificationScheduler.cancelRestEnd()
        // No live samples → no heart-rate numbers. `peakHR` starts at a placeholder;
        // it is not workout data.
        let avgHR  = hrHistory.isEmpty ? 0 : hrHistory.reduce(0, +) / hrHistory.count
        let sessionPeakHR = hrHistory.max() ?? 0
        let rpes   = setLog.map { Double($0.rpe) }
        let avgRPE = rpes.isEmpty ? 0 : rpes.reduce(0, +) / Double(rpes.count)
        let prs    = Array(Set(setLog.filter { $0.isPersonalRecord }.map { $0.exerciseName }))
        let painFlags = Array(Set(painLog.map { "\($0.location) (\($0.severity)/10)" }))
        var mvStr: [String: Double] = [:]
        for (m, v) in muscleVolume { mvStr[m.rawValue] = v }
        let data = WorkoutSummaryData(
            duration: elapsedSecs, totalVolume: totalVolume, totalSets: setLog.count,
            totalReps: setLog.reduce(0) { $0 + $1.repsPerformed }, peakHR: sessionPeakHR, avgHR: avgHR,
            peakO2: 0, minO2: 0, caloriesBurned: Int(estimatedCals), personalRecords: prs,
            exercisesCompleted: min(store.workout.currentExerciseIndex + 1, exercises.count), avgRPE: avgRPE, hrHistory: hrHistory,
            muscleVolume: mvStr, autoRegLog: autoRegLog, painFlags: painFlags,
            readiness: store.health.readiness.overall, workoutName: store.workout.todayWorkout?.name ?? "Train")
        store.endWorkout(
            startedAt: sessionStartedAt,
            elapsedSeconds: elapsedSecs,
            energyKilocalories: estimatedCals,
            setLog: setLog.map {
                PersistedSetLog(exerciseName: $0.exerciseName, setNumber: $0.setNumber,
                                repsPerformed: $0.repsPerformed, weightUsed: $0.weightUsed,
                                rpe: $0.rpe, isPersonalRecord: $0.isPersonalRecord,
                                timestamp: $0.timestamp)
            }
        )
        Task { await WorkoutActivityCoordinator.shared.finishActivity() }
        onWorkoutEnd(data)
    }

    private func skipExercise() {
        if store.workout.currentExerciseIndex >= exercises.count - 1 { endWorkout() }
        else {
            store.nextExercise()
            finishRest(announce: false)
            setupCurrentWeight()
            persistSnapshot()
        }
    }
    private func skipRest() {
        ForgeHaptics.play(.press)
        finishRest(announce: true)
    }
    private func handleEnd() {
        if showEndConfirm { endWorkout() }
        else {
            showEndConfirm = true; ForgeHaptics.play(.warning)
            endConfirmTask?.cancel()
            endConfirmTask = Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                guard !Task.isCancelled else { return }
                showEndConfirm = false
            }
        }
    }
    private func startRest(seconds: Int) {
        restTotal = max(1, seconds)
        restTimeLeft = restTotal
        let endsAt = Date().addingTimeInterval(TimeInterval(restTotal))
        restEndsAt = endsAt
        withMotion { isResting = true }
        // Locked phone still gets the cue, at the wall-clock end.
        ForgeNotificationScheduler.scheduleRestEnd(
            at: endsAt, nextExerciseName: currentExercise?.name ?? "next lift")
        startRestLoop(until: endsAt)
    }

    private func adjustRest(by delta: Int) {
        guard isResting else { return }
        let baseEnd = restEndsAt ?? Date().addingTimeInterval(TimeInterval(restTimeLeft))
        let newEnd = baseEnd.addingTimeInterval(TimeInterval(delta))
        if WorkoutClockMath.restIsOver(restEndsAt: newEnd) {
            ForgeHaptics.play(.press)
            finishRest(announce: true)
            return
        }
        ForgeHaptics.play(.selection)
        let remaining = WorkoutClockMath.restSecondsRemaining(restEndsAt: newEnd)
        restEndsAt = newEnd
        restTimeLeft = remaining
        if remaining > restTotal {
            restTotal = remaining
        }
        ForgeNotificationScheduler.scheduleRestEnd(
            at: newEnd, nextExerciseName: currentExercise?.name ?? "next lift")
        startRestLoop(until: newEnd)
        publishLiveActivity()
    }

    private func startRestLoop(until endsAt: Date) {
        restTask?.cancel()
        restTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                if WorkoutClockMath.restIsOver(restEndsAt: endsAt) {
                    finishRest(announce: true)
                    return
                }
                restTimeLeft = WorkoutClockMath.restSecondsRemaining(restEndsAt: endsAt)
            }
        }
    }

    private func nextLabel(exercise: Exercise) -> String {
        let isLastSet = store.workout.currentSet >= exercise.sets
        let isLastEx  = store.workout.currentExerciseIndex >= exercises.count - 1
        if isLastSet && isLastEx { return "Session complete" }
        if isLastSet {
            let next = exercises.indices.contains(store.workout.currentExerciseIndex + 1) ? exercises[store.workout.currentExerciseIndex + 1].name : "Done"
            return "Next: \(next)"
        }
        return "Set \(store.workout.currentSet + 1) of \(exercise.sets)"
    }

    private func restUpNextLabel(exercise: Exercise) -> String {
        "Set \(store.workout.currentSet) of \(exercise.sets) · \(exercise.name)"
    }

    private func restUpNextDetail(exercise: Exercise) -> String {
        var parts: [String] = []
        if exercise.weight != nil && currentWeight > 0 {
            let loadValue = max(0, currentWeight + recommendation.weightDelta)
            parts.append(TrainingWeight.label(loadValue, units))
        }
        let repsPart = isNumericReps(exercise.reps)
            ? "\(exercise.reps.replacingOccurrences(of: "-", with: "–")) reps"
            : exercise.reps
        parts.append(repsPart)
        parts.append("RPE \(recommendation.rpeTarget)")
        return parts.joined(separator: " · ")
    }

    private func jumpToExercise(at index: Int) {
        guard exercises.indices.contains(index), index != store.workout.currentExerciseIndex else { return }
        ForgeHaptics.play(.selection)
        finishRest(announce: false)
        let target = exercises[index]
        let loggedCount = setLog.filter { $0.exerciseName == target.name }.count
        withMotion {
            store.workout.currentExerciseIndex = index
            store.workout.currentSet = min(max(1, loggedCount + 1), max(1, target.sets))
        }
        setupCurrentWeight()
        persistSnapshot()
        publishLiveActivity()
    }

    private func startHealthHeartRate() {
        // Only samples from this session count as live — an older one is
        // usually a resting reading and would be coached on as workout HR.
        let liveSince = sessionStartedAt.addingTimeInterval(-60)
        Task {
            // The stream's first batch holds everything since `liveSince`, so
            // there is no separate seed that could skip the source choice.
            HealthKitManager.shared.startLiveHeartRateUpdates(since: liveSince) { readings in
                Task { @MainActor in
                    applyLiveReadings(readings)
                }
            }
        }
    }

    private func applyLiveHeartRate(_ bpm: Int) {
        guard store.workout.isWorkoutActive, WorkoutCardiacSession.current() != nil else { return }
        liveHeartRate = bpm
        heartRateIsLive = true
        simulatedHR = bpm
        hrHistory.append(bpm)
        if bpm > peakHR { peakHR = bpm }
        if bpm >= 175, !didWarnHR {
            didWarnHR = true
            voiceCoach.announceHRWarning(hr: bpm)
        }
    }

    private func applyLiveReadings(_ readings: [AriaHeartReading]) {
        guard store.workout.isWorkoutActive, let sessionID = WorkoutCardiacSession.current() else { return }
        liveReadings = AriaVitalsFusion.mergedLiveReadings(
            liveReadings,
            incoming: readings,
            limit: AriaVitalsFusion.workoutReadingLimit
        )
        AriaCardiacEmergencyCoordinator.considerWorkoutReadings(
            liveReadings,
            ageYears: store.profile.userProfile.age,
            sessionID: sessionID,
            store: store
        )
        // Show and coach on the reading that fits a workout, not just the newest.
        // A batch from another source must not count the same reading again.
        if let chosen = AriaVitalsFusion.status(liveReadings, activity: .hardExercise).chosen,
           chosen.bpm > 30, chosen.bpm < 230,
           shownReadingAt.map({ chosen.at > $0 }) ?? true {
            shownReadingAt = chosen.at
            applyLiveHeartRate(chosen.bpm)
        }
    }

    // MARK: Session survival

    private func initializeSession(startedAt: Date, announce: Bool) {
        didInitializeSession = true
        sessionStartedAt = startedAt
        _ = WorkoutCardiacSession.begin(startedAt: startedAt)
        WorkoutCardiacSession.markInitialized()
        refreshClocksFromAnchors()
        startTasks()
        setupCurrentWeight()
        startHealthHeartRate()
        syncVoiceCoach()
        voiceCoach.setVoiceEnabled(AriaTrainVoice.isEnabled)
        if announce { voiceCoach.announceWorkoutStart() }
        publishLiveActivity()
    }

    /// Put a killed session back exactly where it stopped. No start
    /// announcement — this is a continuation, not a new workout.
    private func restoreSession(from snapshot: WorkoutSessionSnapshot) {
        setLog = snapshot.setLog.map {
            SetLogEntry(exerciseName: $0.exerciseName, setNumber: $0.setNumber,
                        repsPerformed: $0.repsPerformed, weightUsed: $0.weightUsed,
                        rpe: $0.rpe, isPersonalRecord: $0.isPersonalRecord,
                        timestamp: $0.timestamp)
        }
        painLog = snapshot.painLog.map {
            PainEntry(location: $0.location, severity: $0.severity, exerciseName: $0.exerciseName)
        }
        totalVolume = snapshot.totalVolume
        estimatedCals = snapshot.estimatedCalories
        autoRegLog = snapshot.autoRegLog
        muscleVolume = Dictionary(uniqueKeysWithValues: snapshot.muscleVolume.compactMap { key, value in
            TargetMuscle(rawValue: key).map { ($0, value) }
        })
        store.workout.currentExerciseIndex = min(
            max(0, snapshot.currentExerciseIndex), max(0, exercises.count - 1))
        store.workout.currentSet = max(1, snapshot.currentSet)
        store.workout.isWorkoutActive = true
        initializeSession(startedAt: snapshot.startedAt, announce: false)
    }

    /// Snapshot on every meaningful change so termination loses nothing
    /// past the last logged set.
    private func persistSnapshot() {
        guard didInitializeSession, !setLog.isEmpty else { return }
        var mv: [String: Double] = [:]
        for (muscle, value) in muscleVolume { mv[muscle.rawValue] = value }
        WorkoutSessionSnapshotStore.save(WorkoutSessionSnapshot(
            startedAt: sessionStartedAt,
            workoutName: store.workout.todayWorkout?.name ?? "Train",
            currentExerciseIndex: store.workout.currentExerciseIndex,
            currentSet: store.workout.currentSet,
            setLog: setLog.map {
                PersistedSetLog(exerciseName: $0.exerciseName, setNumber: $0.setNumber,
                                repsPerformed: $0.repsPerformed, weightUsed: $0.weightUsed,
                                rpe: $0.rpe, isPersonalRecord: $0.isPersonalRecord,
                                timestamp: $0.timestamp)
            },
            painLog: painLog.map {
                PersistedPainEntry(location: $0.location, severity: $0.severity,
                                   exerciseName: $0.exerciseName)
            },
            totalVolume: totalVolume,
            estimatedCalories: estimatedCals,
            autoRegLog: autoRegLog,
            muscleVolume: mv
        ))
    }

    /// Re-read elapsed/rest from their date anchors. Called on foreground
    /// and tab return; suspension time counts, because it really passed.
    private func refreshClocksFromAnchors(announceRest: Bool = true) {
        elapsedSecs = WorkoutClockMath.elapsedSeconds(startedAt: sessionStartedAt)
        lastCalTick = Date()
        if isResting, let restEndsAt {
            if WorkoutClockMath.restIsOver(restEndsAt: restEndsAt) {
                finishRest(announce: announceRest)
            } else {
                restTimeLeft = WorkoutClockMath.restSecondsRemaining(restEndsAt: restEndsAt)
            }
        }
    }

    private func finishRest(announce: Bool) {
        restTask?.cancel(); restTask = nil
        restEndsAt = nil
        restTimeLeft = 0
        withMotion { isResting = false }
        ForgeNotificationScheduler.cancelRestEnd()
        if announce {
            ForgeHaptics.play(.success)
            voiceCoach.announceRestOver(nextExerciseName: currentExercise?.name ?? "next lift")
            publishLiveActivity()
        }
    }

    // MARK: Tasks

    private func startTasks() {
        // Cancel-before-start: onAppear used to stack a second pair of
        // tickers on every tab return and double-count.
        elapsedTask?.cancel()
        calTask?.cancel()
        lastCalTick = Date()
        elapsedTask = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard !Task.isCancelled else { return }
                elapsedSecs = WorkoutClockMath.elapsedSeconds(startedAt: sessionStartedAt)
                if elapsedSecs % 5 == 0 { publishLiveActivity() }
            }
        }
        calTask = Task {
            let weightKg = store.profile.userProfile.weight ?? 80
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1)); guard !Task.isCancelled else { return }
                // MET-based expenditure: kcal/sec = MET · 3.5 · kg / 200 / 60, scaled by HR drive.
                // Scaled by real elapsed time since the last tick, so a
                // backgrounded stretch accrues instead of vanishing.
                let now = Date()
                let dt = min(3600, max(0, now.timeIntervalSince(lastCalTick ?? now)))
                lastCalTick = now
                let met = isResting ? 1.5 : (currentDef?.met ?? 5.0)
                let hrScale = simulatedHR > 150 ? 1.15 : simulatedHR > 130 ? 1.05 : 1.0
                estimatedCals += (met * 3.5 * weightKg / 200 / 60) * hrScale * dt
            }
        }
    }
    private func cancelTasks() {
        [elapsedTask, calTask, restTask, prBannerTask, setPulseTask, endConfirmTask].forEach { $0?.cancel() }
        elapsedTask = nil; calTask = nil; restTask = nil
        prBannerTask = nil; setPulseTask = nil; endConfirmTask = nil
    }
    private func formatTime(_ s: Int, flashColon: Bool = true) -> String {
        // A plain space would give the clock a line-break opportunity, so a tight
        // header renders "00 / 14" stacked. U+00A0 blinks identically and can't wrap.
        let sep = flashColon ? ":" : "\u{00A0}"
        return String(format: "%02d\(sep)%02d", s / 60, s % 60)
    }

    /// VoiceOver reads "14 minutes 5 seconds" rather than spelling out "00:14:05".
    private func spokenDuration(_ s: Int) -> String {
        let minutes = s / 60, seconds = s % 60
        if minutes == 0 { return "\(seconds) second\(seconds == 1 ? "" : "s")" }
        return "\(minutes) minute\(minutes == 1 ? "" : "s") \(seconds) second\(seconds == 1 ? "" : "s")"
    }
}

private struct SessionQueueSheet: View {
    let exercises: [Exercise]
    let currentIndex: Int
    let setLog: [SetLogEntry]
    let units: MeasurementSystem
    let onSelect: (Int) -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(exercises.enumerated()), id: \.element.id) { idx, ex in
                    let doneSets = setLog.filter { $0.exerciseName == ex.name }.count
                    let isCurrent = idx == currentIndex
                    let isCompleted = doneSets >= ex.sets
                    let icon: String = isCompleted ? "checkmark.circle.fill" : (isCurrent ? "play.circle.fill" : "circle")
                    let tint: Color = isCompleted ? .vitality : (isCurrent ? .ember : .textTertiary)
                    let loadPart = ex.weight.map { " · \(TrainingWeight.label($0, units))" } ?? ""
                    let subtitle = "\(doneSets)/\(ex.sets) sets · \(ex.reps)\(loadPart)"
                    Button {
                        onSelect(idx)
                    } label: {
                        ForgeListRow(
                            icon: icon,
                            iconColor: tint,
                            title: "\(idx + 1). \(ex.name)",
                            subtitle: subtitle,
                            trailing: isCurrent ? "Now" : nil,
                            showChevron: !isCurrent
                        )
                    }
                    .buttonStyle(.plain)
                    .listRowBackground(Color.wellFill)
                    .accessibilityLabel("\(idx + 1), \(ex.name), \(subtitle)\(isCurrent ? ", current exercise" : "")")
                }
            }
            .scrollContentBackground(.hidden)
            .forgeScreenBackground(accent: .ember)
            .navigationTitle("Exercise Queue")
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
}
