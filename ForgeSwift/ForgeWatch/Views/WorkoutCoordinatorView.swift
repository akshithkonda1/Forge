import SwiftUI
import WatchKit
import ForgeCore

// MARK: - WorkoutCoordinatorView
//
// The wrist workout experience: readiness-aware start screen → 3-2-1
// countdown → in-session vertical pages (Controls / Metrics / Exercise,
// the watchOS Workout-app idiom) → summary that hands off into a
// mindfulness reset. Effort guidance is informational, never bossy.

struct WorkoutCoordinatorView: View {
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(ARIAWatchService.self) private var aria
    @Environment(MindfulnessSessionManager.self) private var mindfulness
    @Binding var path: [WatchRoute]

    var body: some View {
        switch workout.phase {
        case .idle:
            WorkoutStartView()
        case .countdown:
            CountdownView()
        case .active, .resting, .paused:
            InSessionView()
        case .summary:
            WorkoutSummaryView(path: $path)
        }
    }
}

// MARK: - Start

private struct WorkoutStartView: View {
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(ARIAWatchService.self) private var aria

    @State private var showAriaSheet = false
    @State private var ariaPulsing = false
    private let telemetry = PhoneLinkService.shared.telemetry

    private var suggestion: WorkoutSuggestion {
        WorkoutSuggestionEngine.suggest(for: aria.lastContext ?? WatchARIAContext())
    }

    private var linkTint: Color {
        switch telemetry.phase {
        case .live:    return ForgePalette.success
        case .queued:  return ForgePalette.steelLight
        case .standby: return ForgePalette.steel
        case .offline: return ForgePalette.textTertiary
        case .issue:   return ForgePalette.amber
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.md) {
                HapticButton(haptic: .click) {
                    withForgeMotion(ForgeMotion.snappy) { ariaPulsing = true }
                    showAriaSheet = true
                    Task {
                        try? await Task.sleep(nanoseconds: 650_000_000)
                        withForgeMotion(ForgeMotion.smooth) { ariaPulsing = false }
                    }
                } label: {
                    HStack(spacing: ForgeDS.Spacing.xs) {
                        AriaNestBadgeWatch(size: 16, isPulsing: ariaPulsing)
                        Text("ARIA · Ready pick")
                            .font(ForgeType.Compact.micro)
                            .foregroundStyle(ForgePalette.ember)
                        Spacer(minLength: 0)
                        Circle().fill(linkTint).frame(width: 5, height: 5)
                        Text(telemetry.phase.label)
                            .font(ForgeType.Compact.micro)
                            .foregroundStyle(linkTint)
                    }
                    .padding(.horizontal, ForgeDS.Spacing.sm)
                    .padding(.vertical, 5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(ForgePalette.surface)
                            .overlay(Capsule(style: .continuous).stroke(ForgePalette.ember.opacity(0.24), lineWidth: 0.5))
                    )
                }
                .buttonStyle(WatchCardPressStyle(scale: 0.97))
                .accessibilityLabel("ARIA suggestion and iPhone link: \(telemetry.phase.label)")

                let suggested = suggestion
                ContextCard(
                    systemImage: suggested.type.symbolName,
                    title: "Today: \(suggested.type.displayName) · Zone \(suggested.targetZone)",
                    body_: suggested.reason,
                    accent: suggested.type.accentColor,
                    accessibilityHint: "Starts the suggested session."
                ) {
                    workout.start(type: suggested.type)
                }

                if suggested.type == .strength || suggested.type == .hiit {
                    ForgeActionButton(
                        title: "Guided: \(StructuredWorkout.starterStrength.name)",
                        systemImage: "list.bullet.rectangle",
                        tint: ForgePalette.ember,
                        accessibilityHint: "Starts the structured plan with sets, reps, and rest timers."
                    ) {
                        workout.start(type: .strength, plan: .starterStrength)
                    }
                }

                Text("Pick an activity")
                    .font(ForgeType.Compact.micro)
                    .tracking(0.8)
                    .foregroundStyle(ForgePalette.textTertiary)
                    .textCase(.uppercase)

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: ForgeDS.Spacing.xs), GridItem(.flexible(), spacing: ForgeDS.Spacing.xs)],
                    spacing: ForgeDS.Spacing.xs
                ) {
                    ForEach(ForgeWorkoutType.allCases) { type in
                        HapticButton(haptic: .click) {
                            workout.start(type: type)
                        } label: {
                            VStack(spacing: ForgeDS.Spacing.xs) {
                                ZStack {
                                    Circle()
                                        .fill(type.accentColor.opacity(0.18))
                                        .frame(width: 28, height: 28)
                                    Image(systemName: type.symbolName)
                                        .font(.system(size: ForgeDS.Icon.xs, weight: .semibold))
                                        .foregroundStyle(type.accentColor)
                                }
                                Text(type.displayName)
                                    .font(ForgeType.caption(12))
                                    .foregroundStyle(ForgePalette.textPrimary)
                                    .lineLimit(1)
                                Text("Zone \(type.targetZone)")
                                    .font(ForgeType.Compact.micro)
                                    .foregroundStyle(ForgePalette.textTertiary)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, ForgeDS.Spacing.sm)
                            .background(
                                RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                                    .fill(ForgePalette.surface)
                                    .overlay(
                                        RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                                            .stroke(
                                                LinearGradient(
                                                    colors: [type.accentColor.opacity(0.35), ForgePalette.border],
                                                    startPoint: .top,
                                                    endPoint: .bottom
                                                ),
                                                lineWidth: 0.75
                                            )
                                    )
                            )
                        }
                        .buttonStyle(WatchCardPressStyle(scale: 0.96))
                        .accessibilityLabel("Start \(type.displayName) workout, target zone \(type.targetZone)")
                    }
                }
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("Workout")
        .sheet(isPresented: $showAriaSheet) {
            NavigationStack {
                WatchAriaSheet()
            }
        }
    }
}

// MARK: - Countdown

private struct CountdownView: View {
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The manager owns the countdown. This view used to run a second, parallel
    /// timer, so the number shown and the session's actual start agreed only by
    /// coincidence — and any re-render restarted the display from 3 while the
    /// manager kept counting down underneath it.
    private var count: Int {
        workout.countdownRemaining ?? WorkoutSessionManager.countdownSeconds
    }

    private var fraction: CGFloat {
        CGFloat(count) / CGFloat(max(1, WorkoutSessionManager.countdownSeconds))
    }

    var body: some View {
        VStack(spacing: ForgeDS.Spacing.md) {
            ZStack {
                Circle()
                    .stroke(workout.workoutType.accentColor.opacity(0.2), lineWidth: 6)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(
                        workout.workoutType.accentColor,
                        style: StrokeStyle(lineWidth: 6, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : ForgeMotion.smooth, value: count)

                Text("\(count)")
                    .font(ForgeType.metric(48))
                    .foregroundStyle(workout.workoutType.accentColor)
                    .contentTransition(.numericText())
                    .scaleEffect(reduceMotion ? 1 : 1 + CGFloat(WorkoutSessionManager.countdownSeconds - count) * 0.05)
                    .animation(reduceMotion ? nil : ForgeMotion.snappy, value: count)
            }
            .frame(width: 96, height: 96)

            Label(workout.workoutType.displayName, systemImage: workout.workoutType.symbolName)
                .font(ForgeType.caption(13))
                .foregroundStyle(ForgePalette.textSecondary)
        }
        .navigationBarBackButtonHidden(true)
        .accessibilityLabel("Starting \(workout.workoutType.displayName) in \(count)")
    }
}

// MARK: - In session

private struct InSessionView: View {
    @Environment(WorkoutSessionManager.self) private var workout

    var body: some View {
        TabView {
            SessionControlsPage()
            SessionMetricsPage()
            if workout.plan != nil {
                SessionExercisePage()
            }
        }
        .tabViewStyle(.verticalPage)
        .navigationBarBackButtonHidden(true)
        .overlay {
            if let emergency = WatchCardiacEmergencyStore.shared.active {
                VStack(spacing: 8) {
                    Text(emergency.title)
                        .font(ForgeType.Compact.micro)
                    Text("Tap Call 911. Watch asks you to confirm.")
                        .font(ForgeType.Compact.micro)
                    Button("Call 911") { WatchCardiacEmergencyBridge.dial911() }
                }
                .padding(8)
                .background(Color.red.opacity(0.9))
            }
        }
    }
}

private struct SessionControlsPage: View {
    @Environment(WorkoutSessionManager.self) private var workout

    var body: some View {
        VStack(spacing: ForgeDS.Spacing.md) {
            HStack(spacing: ForgeDS.Spacing.xs) {
                Circle()
                    .fill(workout.phase == .paused ? ForgePalette.amber : ForgePalette.success)
                    .frame(width: 6, height: 6)
                Text(workout.phase == .paused ? "Paused" : workout.workoutType.displayName)
                    .font(ForgeType.caption(12.5))
                    .foregroundStyle(ForgePalette.textSecondary)
                Spacer(minLength: 0)
                if let bpm = workout.heartRate {
                    Label("\(Int(bpm))", systemImage: "heart.fill")
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(workout.currentZone?.color ?? ForgePalette.ember)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, ForgeDS.Spacing.xs)

            HStack(spacing: ForgeDS.Spacing.md) {
                controlMedallion(
                    title: workout.phase == .paused ? "Resume" : "Pause",
                    systemImage: workout.phase == .paused ? "play.fill" : "pause.fill",
                    tint: ForgePalette.amber,
                    haptic: .click
                ) {
                    if workout.phase == .paused {
                        workout.resume()
                    } else {
                        workout.pause()
                    }
                }
                .accessibilityLabel(workout.phase == .paused ? "Resume workout" : "Pause workout")

                controlMedallion(
                    title: "End",
                    systemImage: "xmark",
                    tint: ForgePalette.success,
                    haptic: .stop
                ) {
                    Task { await workout.end() }
                }
                .accessibilityLabel("End workout")
                .accessibilityHint("Saves the session to Health and shows your summary.")
            }
        }
        .padding(.horizontal, ForgeDS.Spacing.xs)
    }

    private func controlMedallion(
        title: String,
        systemImage: String,
        tint: Color,
        haptic: WKHapticType,
        action: @escaping () -> Void
    ) -> some View {
        HapticButton(haptic: haptic, action: action) {
            VStack(spacing: ForgeDS.Spacing.xs) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.22))
                        .frame(width: 52, height: 52)
                        .overlay(Circle().stroke(tint.opacity(0.6), lineWidth: 1))
                    Image(systemName: systemImage)
                        .font(.system(size: ForgeDS.Icon.md, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(ForgeType.Compact.caption)
                    .foregroundStyle(ForgePalette.textPrimary)
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(WatchCardPressStyle(scale: 0.94))
    }
}

private struct SessionMetricsPage: View {
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(\.isLuminanceReduced) private var luminanceReduced
    @State private var metricMode: MetricMode = .heart
    @State private var zoneTapFlash = false
    @State private var showAriaSheet = false
    @State private var ariaPulsing = false

    private let telemetry = PhoneLinkService.shared.telemetry

    enum MetricMode { case heart, calories, pace }

    private var streamTint: Color {
        switch telemetry.phase {
        case .live:    return ForgePalette.success
        case .queued:  return ForgePalette.steelLight
        case .standby: return ForgePalette.steel
        case .offline: return ForgePalette.textTertiary
        case .issue:   return ForgePalette.amber
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
            HStack(alignment: .firstTextBaseline) {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    Text(elapsedLabel)
                        .font(ForgeType.metric(30))
                        .foregroundStyle(ForgePalette.textPrimary)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .accessibilityLabel("Elapsed \(elapsedLabel)")
                }
                Spacer(minLength: 0)
                HapticButton(haptic: .click) {
                    withForgeMotion(ForgeMotion.snappy) { ariaPulsing = true }
                    showAriaSheet = true
                    Task {
                        try? await Task.sleep(nanoseconds: 650_000_000)
                        withForgeMotion(ForgeMotion.smooth) { ariaPulsing = false }
                    }
                } label: {
                    HStack(spacing: 4) {
                        Circle().fill(streamTint).frame(width: 5, height: 5)
                        Text("↑\(telemetry.packetsSent)")
                            .font(ForgeType.Compact.micro)
                            .foregroundStyle(streamTint)
                            .monospacedDigit()
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(streamTint.opacity(0.14)))
                }
                .buttonStyle(WatchCardPressStyle(scale: 0.95))
                .accessibilityLabel("iPhone stream: \(telemetry.phase.label), \(telemetry.packetsSent) packets sent")
            }

            // Tap to cycle metric display — HR / calories / zone detail.
            HStack(spacing: ForgeDS.Spacing.sm) {
                Image(systemName: metricIcon)
                    .foregroundStyle(metricColor.opacity(luminanceReduced ? 0.6 : 1))
                    .contentTransition(.symbolEffect(.replace))
                Text(metricText)
                    .font(ForgeType.metric(24))
                    .monospacedDigit()
                    .contentTransition(.numericText())
                if let zone = workout.currentZone, metricMode == .heart {
                    Text(zone.label)
                        .font(ForgeFont.sans(12, weight: .semibold))
                        .foregroundStyle(zone.color)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(heartAccessibility)
            .accessibilityHint("Tap to switch between heart rate, calories, and pace.")
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) {
                    metricMode = nextMode
                }
                WKInterfaceDevice.current().play(.click)
            }

            zoneBar

            if let calories = workout.activeCalories, metricMode == .calories {
                Label("\(Int(calories)) cal", systemImage: "flame.fill")
                    .font(ForgeFont.sans(13))
                    .foregroundStyle(ForgePalette.amber)
                    .transition(.opacity)
            } else if let cue = workout.coachingCue {
                HapticButton(haptic: .click) {
                    withForgeMotion(ForgeMotion.snappy) { ariaPulsing = true }
                    showAriaSheet = true
                    Task {
                        try? await Task.sleep(nanoseconds: 650_000_000)
                        withForgeMotion(ForgeMotion.smooth) { ariaPulsing = false }
                    }
                } label: {
                    HStack(alignment: .top, spacing: ForgeDS.Spacing.xs) {
                        AriaNestBadgeWatch(size: 14, isPulsing: ariaPulsing)
                            .padding(.top, 2)
                        Text(cue)
                            .font(ForgeFont.sans(11))
                            .foregroundStyle(ForgePalette.textSecondary)
                            .lineLimit(3)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("ARIA cue: \(cue)")
                .accessibilityHint("Opens ARIA coaching and stream monitor.")
            }

            // Hint row
            HStack(spacing: ForgeDS.Spacing.xs) {
                Image(systemName: "hand.tap.fill")
                    .font(.system(size: ForgeDS.Icon.xxs))
                    .foregroundStyle(ForgePalette.textTertiary)
                Text("Tap metric to cycle")
                    .font(ForgeType.Compact.micro)
                    .foregroundStyle(ForgePalette.textTertiary)
                Spacer(minLength: 0)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, ForgeDS.Spacing.xs)
        .animation(.easeInOut(duration: 0.2), value: metricMode)
        .sheet(isPresented: $showAriaSheet) {
            NavigationStack {
                WatchAriaSheet()
            }
        }
    }

    private var nextMode: MetricMode {
        switch metricMode {
        case .heart: return .calories
        case .calories: return .pace
        case .pace: return .heart
        }
    }

    private var metricIcon: String {
        switch metricMode {
        case .heart: return "heart.fill"
        case .calories: return "flame.fill"
        case .pace: return "speedometer"
        }
    }

    private var metricColor: Color {
        switch metricMode {
        case .heart: return workout.currentZone?.color ?? ForgePalette.textTertiary
        case .calories: return ForgePalette.amber
        case .pace: return ForgePalette.steel
        }
    }

    private var metricText: String {
        switch metricMode {
        case .heart: return workout.heartRate.map { "\(Int($0))" } ?? "—"
        case .calories: return workout.activeCalories.map { "\(Int($0))" } ?? "—"
        case .pace:
            // Pace not yet tracked live; show zone as proxy with haptic cue.
            return workout.currentZone.map { "Z\($0.zone)" } ?? "—"
        }
    }

    private var elapsedLabel: String {
        let total = Int(workout.elapsed.rounded())
        if total >= 3600 {
            return String(format: "%d:%02d:%02d", total / 3600, (total % 3600) / 60, total % 60)
        }
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private var heartAccessibility: String {
        guard let bpm = workout.heartRate else { return "Heart rate reading" }
        let zoneText = workout.currentZone.map { ", \($0.label)" } ?? ""
        return "Heart rate \(Int(bpm)) beats per minute\(zoneText)"
    }

    /// Five-segment zone bar; the active zone is lit. Epilepsy-safe: the
    /// bar only changes when the zone changes (breath-slow at most).
    /// Tap any segment for haptic zone feedback.
    private var zoneBar: some View {
        HStack(spacing: 3) {
            ForEach(1...5, id: \.self) { number in
                let zone = ForgeHRZones.zone(number: number)
                let isActive = workout.currentZone?.zone == number
                VStack(spacing: 2) {
                    RoundedRectangle(cornerRadius: 2.5)
                        .fill(zone.color.opacity(isActive ? 1 : 0.25))
                        .frame(height: isActive ? 8 : 5)
                    Text("\(number)")
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(isActive ? zone.color : ForgePalette.textTertiary.opacity(0.6))
                }
                .animation(.easeInOut(duration: 0.2), value: workout.currentZone?.zone)
                .contentShape(Rectangle())
                .onTapGesture {
                    WKInterfaceDevice.current().play(isActive ? .success : .click)
                    withForgeMotion(ForgeMotion.snappy) {
                        zoneTapFlash.toggle()
                    }
                }
                .accessibilityLabel("Zone \(number)")
                .accessibilityValue(isActive ? "Active" : "Inactive")
            }
        }
        .accessibilityHidden(false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Heart rate zones, current \(workout.currentZone?.label ?? "unknown")")
    }
}

private struct SessionExercisePage: View {
    @Environment(WorkoutSessionManager.self) private var workout

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
            if workout.phase == .resting, let rest = workout.restRemaining {
                restView(rest)
            } else if let exercise = workout.currentExercise {
                exerciseView(exercise)
            } else if workout.planIsComplete {
                VStack(spacing: ForgeDS.Spacing.sm) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: ForgeDS.Icon.xl))
                        .foregroundStyle(ForgePalette.success)
                    Text("Plan complete — end whenever you're ready.")
                        .font(ForgeFont.sans(12.5))
                        .multilineTextAlignment(.center)
                        .foregroundStyle(ForgePalette.textSecondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .padding(.horizontal, ForgeDS.Spacing.xs)
    }

    private func exerciseView(_ exercise: WorkoutExercise) -> some View {
        let totalEx = workout.plan?.exercises.count ?? 1
        return VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
            if totalEx > 1 {
                Text("EXERCISE \(workout.exerciseIndex + 1) OF \(totalEx)")
                    .font(ForgeType.Compact.micro)
                    .tracking(0.8)
                    .foregroundStyle(ForgePalette.steelLight)
            }

            Text(exercise.name)
                .font(ForgeType.title(17))
                .foregroundStyle(ForgePalette.textPrimary)
                .lineLimit(2)

            Text("Set \(workout.setIndex + 1) of \(exercise.sets.count) · \(exercise.sets[min(workout.setIndex, exercise.sets.count - 1)].reps) reps")
                .font(ForgeFont.sans(12.5))
                .foregroundStyle(ForgePalette.textSecondary)

            // Visual set progress strip
            HStack(spacing: 4) {
                ForEach(0..<exercise.sets.count, id: \.self) { idx in
                    Capsule()
                        .fill(idx < workout.setIndex
                              ? ForgePalette.success
                              : (idx == workout.setIndex ? ForgePalette.ember : ForgePalette.surfaceElevated))
                        .frame(height: 4)
                }
            }

            HapticButton(haptic: .click) {
                workout.completeSet()
            } label: {
                Label("Done", systemImage: "checkmark")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(ForgePalette.steel.opacity(0.85))
            .accessibilityLabel("Set done")
            .accessibilityHint("Logs this set and starts the rest timer.")
        }
        .accessibilityElement(children: .contain)
    }

    private func restView(_ remaining: Int) -> some View {
        let totalRest = max(1, workout.currentExercise?.restSeconds ?? 60)
        let fraction = min(1, max(0, CGFloat(remaining) / CGFloat(totalRest)))
        return VStack(spacing: ForgeDS.Spacing.xs) {
            ZStack {
                Circle()
                    .stroke(ForgePalette.steel.opacity(0.22), lineWidth: 5)
                Circle()
                    .trim(from: 0, to: fraction)
                    .stroke(ForgePalette.steelLight, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.9), value: remaining)

                VStack(spacing: 0) {
                    Text("REST")
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(ForgePalette.textTertiary)
                    Text("\(remaining)")
                        .font(ForgeType.metric(32))
                        .foregroundStyle(ForgePalette.steelLight)
                        .monospacedDigit()
                        .contentTransition(.numericText())
                        .scaleEffect(remaining <= 3 ? 1.08 : 1)
                        .forgeAnimation(ForgeMotion.snappy, value: remaining)
                }
            }
            .frame(width: 86, height: 86)
            .accessibilityLabel("\(remaining) seconds of rest left. Wrist taps count the last three. Turn crown to skip.")

            // Crown-scrub to skip — flick crown to dismiss rest.
            Color.clear
                .frame(height: 0)
                .focusable(true)
                .digitalCrownRotation(
                    Binding(
                        get: { Double(remaining) },
                        set: { newValue in
                            if newValue < Double(remaining) - 1.2 {
                                workout.skipRest()
                                WKInterfaceDevice.current().play(.click)
                            }
                        }
                    ),
                    from: 0,
                    through: Double(remaining),
                    by: 1,
                    sensitivity: .high,
                    isContinuous: false,
                    isHapticFeedbackEnabled: true
                )

            HapticButton(haptic: .click) {
                workout.skipRest()
            } label: {
                Text("Skip rest").font(ForgeFont.sans(12))
            }
            .buttonStyle(.bordered)
            .accessibilityHint("Ends the rest early. Or turn the Digital Crown.")

            HStack(spacing: ForgeDS.Spacing.xs) {
                Image(systemName: "digitalcrown.horizontal.arrow.counterclockwise.fill")
                    .font(.system(size: ForgeDS.Icon.xxs))
                    .foregroundStyle(ForgePalette.textTertiary)
                Text("Crown to skip")
                    .font(ForgeType.Compact.micro)
                    .foregroundStyle(ForgePalette.textTertiary)
            }
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - Summary → mindfulness handoff

private struct WorkoutSummaryView: View {
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(CompanionGate.self) private var companionGate
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(MindfulnessSessionManager.self) private var mindfulness
    @Binding var path: [WatchRoute]

    private let telemetry = PhoneLinkService.shared.telemetry

    var body: some View {
        ScrollView {
            if let summary = workout.summary {
                VStack(alignment: .leading, spacing: ForgeDS.Spacing.md) {
                    ContextCard(
                        systemImage: summary.workoutType.symbolName,
                        title: summaryTitle(summary),
                        body_: summary.debrief,
                        accent: summary.workoutType.accentColor
                    )

                    HStack(spacing: ForgeDS.Spacing.lg) {
                        if let avg = summary.averageHeartRate {
                            statView(value: "\(Int(avg))", label: "avg bpm")
                        }
                        if let calories = summary.activeCalories {
                            statView(value: "\(Int(calories))", label: "cal")
                        }
                        if let zone = summary.dominantZone {
                            statView(value: "Z\(zone)", label: "mostly")
                        }
                    }

                    if !summary.savedToHealth {
                        Text("Couldn't save to Health just now — the effort still counted.")
                            .font(ForgeFont.sans(11))
                            .foregroundStyle(ForgePalette.textTertiary)
                    }

                    // The seamless handoff: effort → ease, one tap.
                    ForgeActionButton(
                        title: "3-min Body Scan reset",
                        systemImage: "figure.mind.and.body",
                        tint: ForgePalette.aurora,
                        haptic: .start,
                        accessibilityHint: "Starts a short reset. Skipping is completely fine too."
                    ) {
                        mindfulness.start(practice: .bodyScan, duration: 180, health: health)
                        workout.dismissSummary()
                        path.append(.mindfulness)
                    }

                    if companionGate.allows(.phoneSyncCTA) {
                        HStack(spacing: ForgeDS.Spacing.xs) {
                            AriaNestBadgeWatch(size: 14)
                            Text(telemetry.packetsSent > 0
                                 ? "Streamed \(telemetry.packetsSent) updates to iPhone."
                                 : "Full review is on your iPhone.")
                                .font(ForgeFont.sans(11))
                                .foregroundStyle(ForgePalette.textTertiary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else if let reason = companionGate.explanation(for: .phoneSyncCTA) {
                        PhoneRequiredCaption(message: reason)
                    }

                    HapticButton(haptic: .click) {
                        workout.dismissSummary()
                        path.removeAll()
                    } label: {
                        Text("Done for now")
                            .font(ForgeType.Compact.caption)
                            .foregroundStyle(ForgePalette.textSecondary)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .accessibilityHint(
                        companionGate.allows(.phoneSyncCTA)
                            ? "Closes the summary. Full review is on your iPhone."
                            : "Closes the summary. Full review needs your iPhone nearby."
                    )
                }
                .padding(.horizontal, 2)
            }
        }
        .navigationBarBackButtonHidden(true)
    }

    private func summaryTitle(_ summary: WorkoutSessionManager.Summary) -> String {
        let minutes = max(1, Int(summary.duration / 60))
        return "\(summary.workoutType.displayName) · \(minutes) min"
    }

    private func statView(value: String, label: String) -> some View {
        VStack(spacing: 0) {
            Text(value)
                .font(ForgeType.metric(18))
                .foregroundStyle(ForgePalette.textPrimary)
                .contentTransition(.numericText())
            Text(label)
                .font(ForgeType.Compact.micro)
                .foregroundStyle(ForgePalette.textTertiary)
        }
        .accessibilityElement(children: .combine)
    }
}
