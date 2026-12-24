import SwiftUI
import WatchKit
import ForgeCore

// MARK: - HomeView (watch)
//
// The glanceable overview: readiness ring, a warm ARIA greeting,
// today's highest-leverage action (usually the recommended reset), and
// quick paths to context + sleep. Everything above the fold in one crown
// scroll or less — launch → meaning in under 1.5s.

struct HomeView: View {
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(ContextEngine.self) private var contextEngine
    @Environment(ARIAWatchService.self) private var aria
    @Environment(MindfulnessSessionManager.self) private var session
    @Environment(WorkoutSessionManager.self) private var workout
    @Environment(HydrationManager.self) private var hydration
    @Environment(CompanionGate.self) private var companionGate
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var luminanceReduced

    @Binding var path: [WatchRoute]

    @State private var showAriaSheet = false
    @State private var ariaBadgePulsing = false
    private let telemetry = PhoneLinkService.shared.telemetry

    var body: some View {
        ScrollView {
            VStack(spacing: ForgeDS.Spacing.md) {
                linkStatusPill

                readinessHeader

                vitalsTriadStrip

                ariaBriefCard

                if let banner = companionGate.independenceBanner {
                    CompanionIndependenceBanner(message: banner)
                }

                if let suggestion = contextEngine.suggestedMode {
                    suggestedModeBanner(suggestion)
                }

                if let rec = aria.recommendation {
                    ContextCard(
                        systemImage: rec.practice.symbolName,
                        title: "\(rec.durationLabel) \(rec.practice.displayName)",
                        body_: rec.reason,
                        accent: rec.practice.accentColor,
                        accessibilityHint: "Opens the guided session, pre-filled."
                    ) {
                        path.append(.mindfulness)
                    }
                }

                quickActions
                HydrationCard()
                CycleGlanceCard(snapshot: WatchSnapshotStore.load())
                sleepGlance
                weekLink
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("Forge")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                HapticButton(haptic: .click) {
                    path.append(.context)
                } label: {
                    Image(systemName: contextEngine.currentMode?.symbolName ?? "person.crop.circle")
                        .foregroundStyle(contextEngine.currentMode?.accentColor ?? ForgePalette.textSecondary)
                }
                .accessibilityLabel(contextEngine.currentMode.map { "Context: \($0.displayName)" } ?? "Set your context")
                .accessibilityHint("Choose what part of your day you're in, like desk work or wind-down.")
            }
        }
        .sheet(isPresented: $showAriaSheet) {
            NavigationStack {
                WatchAriaSheet {
                    path.append(.mindfulness)
                }
            }
        }
        .task { await initialLoad() }
        .onChange(of: contextEngine.revision) {
            aria.refresh(health: health, context: contextEngine, sessionsToday: session.sessionsCompletedToday, recentSkip: session.recentSkipReason)
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            Task {
                await health.refreshAll()
                await refreshHydration()
                await contextEngine.evaluate(recentHeartRate: health.recentHeartRate)
                aria.refresh(health: health, context: contextEngine, sessionsToday: session.sessionsCompletedToday, recentSkip: session.recentSkipReason)
            }
        }
    }

    // MARK: Link & Vitals Telemetry

    private var linkTint: Color {
        switch telemetry.phase {
        case .live:    return ForgePalette.success
        case .queued:  return ForgePalette.steelLight
        case .standby: return ForgePalette.steel
        case .offline: return ForgePalette.textTertiary
        case .issue:   return ForgePalette.amber
        }
    }

    private var linkStatusPill: some View {
        HapticButton(haptic: .click) {
            openAriaWithPulse()
        } label: {
            HStack(spacing: ForgeDS.Spacing.xs) {
                Circle()
                    .fill(linkTint)
                    .frame(width: 6, height: 6)
                Text("iPhone · \(telemetry.phase.label)")
                    .font(ForgeType.Compact.micro)
                    .foregroundStyle(ForgePalette.textSecondary)
                if let rtt = telemetry.lastRoundTripMs {
                    Text("\(rtt)ms")
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(linkTint)
                        .monospacedDigit()
                } else if telemetry.packetsSent > 0 {
                    Text("↑\(telemetry.packetsSent)")
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(ForgePalette.textTertiary)
                        .monospacedDigit()
                }
                Spacer(minLength: 0)
                Image(systemName: "waveform.path.ecg")
                    .font(.system(size: ForgeDS.Icon.xxs))
                    .foregroundStyle(linkTint)
            }
            .padding(.horizontal, ForgeDS.Spacing.sm)
            .padding(.vertical, 4)
            .background(
                Capsule(style: .continuous)
                    .fill(ForgePalette.surface)
                    .overlay(Capsule(style: .continuous).stroke(linkTint.opacity(0.28), lineWidth: 0.5))
            )
        }
        .buttonStyle(WatchCardPressStyle(scale: 0.97))
        .accessibilityLabel("iPhone link status: \(telemetry.phase.label)")
        .accessibilityHint("Opens ARIA coaching and live device stream monitor.")
    }

    private var vitalsTriadStrip: some View {
        let hrvDelta = health.hrvRecentMs.flatMap { recent in
            health.hrvBaselineMs.map { Int((recent - $0).rounded()) }
        }
        let rhrDelta = health.restingHeartRate.flatMap { current in
            health.restingHeartRateBaseline.map { Int((current - $0).rounded()) }
        }
        return HStack(spacing: ForgeDS.Spacing.xs) {
            vitalCapsule(
                label: "Sleep",
                value: health.sleepSummary?.durationLabel ?? "–",
                sublabel: health.readiness.flatMap { $0.sleepQuality > 0 ? "Q\($0.sleepQuality)" : nil },
                tint: ForgePalette.indigo
            ) {
                path.append(.sleep)
            }

            vitalCapsule(
                label: "HRV",
                value: health.hrvRecentMs.map { "\(Int($0.rounded()))" } ?? "–",
                unit: health.hrvRecentMs != nil ? "ms" : nil,
                sublabel: hrvDelta.map { $0 >= 0 ? "+\($0)" : "\($0)" },
                tint: ForgePalette.aurora
            ) {
                openAriaWithPulse()
            }

            vitalCapsule(
                label: "RHR",
                value: health.restingHeartRate.map { "\(Int($0.rounded()))" } ?? "–",
                unit: health.restingHeartRate != nil ? "bpm" : nil,
                sublabel: rhrDelta.map { $0 >= 0 ? "+\($0)" : "\($0)" },
                tint: ForgePalette.ember
            ) {
                openAriaWithPulse()
            }
        }
    }

    private func vitalCapsule(
        label: String,
        value: String,
        unit: String? = nil,
        sublabel: String? = nil,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        HapticButton(haptic: .click, action: action) {
            VStack(spacing: 1) {
                HStack(spacing: 2) {
                    Text(label.uppercased())
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(tint)
                    if let sublabel {
                        Text(sublabel)
                            .font(ForgeType.Compact.micro)
                            .foregroundStyle(ForgePalette.textTertiary)
                            .monospacedDigit()
                    }
                }
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text(value)
                        .font(ForgeType.metric(13))
                        .foregroundStyle(ForgePalette.textPrimary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let unit {
                        Text(unit)
                            .font(ForgeType.Compact.micro)
                            .foregroundStyle(ForgePalette.textTertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .padding(.horizontal, 4)
            .background(
                RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                    .fill(ForgePalette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [tint.opacity(0.38), ForgePalette.border],
                                    startPoint: .top,
                                    endPoint: .bottom
                                ),
                                lineWidth: 0.75
                            )
                    )
            )
        }
        .buttonStyle(WatchCardPressStyle(scale: 0.96))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(label) \(value) \(unit ?? "") \(sublabel ?? "")")
    }

    // MARK: Header

    private var ariaBriefCard: some View {
        HapticButton(haptic: .click) {
            openAriaWithPulse()
        } label: {
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
                HStack(spacing: ForgeDS.Spacing.xs) {
                    AriaNestBadgeWatch(size: 18, isPulsing: ariaBadgePulsing)
                    Text("ARIA")
                        .font(ForgeType.Compact.micro)
                        .tracking(1.1)
                        .foregroundStyle(ForgePalette.ember)
                    Spacer(minLength: 0)
                    Text("Tap")
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(ForgePalette.textTertiary)
                    Image(systemName: "chevron.right")
                        .font(.system(size: ForgeDS.Icon.xxs, weight: .semibold))
                        .foregroundStyle(ForgePalette.textTertiary)
                }

                Text(aria.greeting)
                    .font(ForgeType.Compact.body)
                    .foregroundStyle(ForgePalette.textPrimary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)

                if !aria.dayBrief.isEmpty {
                    Text(aria.dayBrief)
                        .font(ForgeType.Compact.caption)
                        .foregroundStyle(ForgePalette.textSecondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(ForgeDS.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                    .fill(ForgePalette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                            .stroke(ForgePalette.ember.opacity(ariaBadgePulsing ? 0.55 : 0.24), lineWidth: 0.75)
                    )
            )
        }
        .buttonStyle(WatchCardPressStyle(scale: 0.97))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(aria.dayBrief.isEmpty ? "ARIA says: \(aria.greeting)" : "ARIA says: \(aria.greeting). \(aria.dayBrief)")
        .accessibilityHint("Opens interactive ARIA coaching and iPhone stream monitor.")
    }

    private func openAriaWithPulse() {
        withForgeMotion(ForgeMotion.snappy) {
            ariaBadgePulsing = true
        }
        showAriaSheet = true
        Task {
            try? await Task.sleep(nanoseconds: 650_000_000)
            withForgeMotion(ForgeMotion.smooth) {
                ariaBadgePulsing = false
            }
        }
    }

    private var readinessHeader: some View {
        VStack(spacing: ForgeDS.Spacing.sm) {
            HapticButton(haptic: .click) {
                path.append(.mindfulness)
            } label: {
                // Ring and number only. The nest stays on onboarding.
                WatchReadinessHero(
                    score: health.readiness?.overall,
                    confidence: health.readiness?.confidence ?? 0
                )
                .frame(maxWidth: .infinity)
                .padding(.top, ForgeDS.Spacing.xs)
            }
            .buttonStyle(WatchCardPressStyle(scale: 0.96))
            .sensoryFeedback(.selection, trigger: health.readiness?.overall)
            .accessibilityAddTraits(.isButton)
            .accessibilityHint("Opens the guided reset. Workout and sleep are further down Home.")

            if let tomorrow = ReadinessGlanceCopy.homeTomorrowLine(
                score: WatchSnapshotStore.load()?.tomorrowPredictedScore,
                postureRaw: WatchSnapshotStore.load()?.tomorrowPosture
            ) {
                Text(tomorrow)
                    .font(ForgeFont.sans(11, weight: .medium))
                    .foregroundStyle(ForgePalette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .accessibilityLabel(tomorrow)
            }
        }
    }

    // MARK: Sections

    private func suggestedModeBanner(_ mode: LifestyleMode) -> some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
            HStack(spacing: ForgeDS.Spacing.sm) {
                ZStack {
                    Circle()
                        .fill(mode.accentColor.opacity(0.2))
                        .frame(width: 24, height: 24)
                    Image(systemName: mode.symbolName)
                        .font(.system(size: ForgeDS.Icon.xs, weight: .semibold))
                        .foregroundStyle(mode.accentColor)
                }
                Text("Looks like \(mode.displayName.lowercased())?")
                    .font(ForgeType.caption(12.5))
                    .foregroundStyle(ForgePalette.textPrimary)
                    .lineLimit(2)
            }
            HStack(spacing: ForgeDS.Spacing.sm) {
                HapticButton(haptic: .click) {
                    contextEngine.acceptSuggestedMode()
                } label: {
                    Label("Yes", systemImage: "checkmark")
                        .font(ForgeFont.sans(12, weight: .semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(mode.accentColor.opacity(0.75))
                .accessibilityLabel("Yes, set context to \(mode.displayName)")

                HapticButton(haptic: .click) {
                    contextEngine.dismissSuggestedMode()
                } label: {
                    Label("No", systemImage: "xmark")
                        .font(ForgeFont.sans(12))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("No, dismiss suggestion")
            }
        }
        .padding(ForgeDS.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                .fill(ForgePalette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [mode.accentColor.opacity(0.45), ForgePalette.border],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                )
        )
    }

    private var quickActions: some View {
        VStack(spacing: ForgeDS.Spacing.sm) {
            if workout.phase != .idle && workout.phase != .summary {
                ContextCard(
                    systemImage: workout.workoutType.symbolName,
                    title: "Workout in progress",
                    body_: "Tap to return to your live session.",
                    accent: workout.workoutType.accentColor,
                    accessibilityHint: "Returns to the live workout."
                ) {
                    path.append(.workout)
                }
            }

            HStack(spacing: ForgeDS.Spacing.sm) {
                bentoActionTile(
                    title: workout.phase != .idle && workout.phase != .summary ? "Resume" : "Workout",
                    systemImage: "figure.run",
                    tint: ForgePalette.ember
                ) {
                    path.append(.workout)
                }

                bentoActionTile(
                    title: "Reset",
                    systemImage: "leaf.fill",
                    tint: ForgePalette.success
                ) {
                    path.append(.mindfulness)
                }
                .primaryDoubleTapShortcut()
            }

            if session.sessionsCompletedToday > 0 || health.mindfulMinutesToday > 0 {
                Text(consistencyLine)
                    .font(ForgeFont.sans(10.5))
                    .foregroundStyle(ForgePalette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(consistencyLine)
            }
        }
    }

    private func bentoActionTile(
        title: String,
        systemImage: String,
        tint: Color,
        action: @escaping () -> Void
    ) -> some View {
        HapticButton(haptic: .click, action: action) {
            VStack(spacing: ForgeDS.Spacing.xs) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(0.18))
                        .frame(width: 30, height: 30)
                    Image(systemName: systemImage)
                        .font(.system(size: ForgeDS.Icon.sm, weight: .semibold))
                        .foregroundStyle(tint)
                }
                Text(title)
                    .font(ForgeType.caption(12))
                    .foregroundStyle(ForgePalette.textPrimary)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, ForgeDS.Spacing.sm)
            .background(
                RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                    .fill(ForgePalette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                            .stroke(tint.opacity(0.3), lineWidth: 0.75)
                    )
            )
        }
        .buttonStyle(WatchCardPressStyle(scale: 0.96))
        .accessibilityLabel(title)
    }

    /// Consistency framed as accumulated benefit — never a streak to break.
    private var consistencyLine: String {
        let minutes = Int(health.mindfulMinutesToday.rounded())
        if minutes > 0 {
            return "\(minutes) mindful min today — it all compounds."
        }
        return "Every reset counts, whenever it happens."
    }

    private var sleepGlance: some View {
        HapticButton(haptic: .click) {
            path.append(.sleep)
        } label: {
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
                HStack(spacing: ForgeDS.Spacing.sm) {
                    ZStack {
                        Circle()
                            .fill(ForgePalette.indigo.opacity(0.18))
                            .frame(width: 24, height: 24)
                        Image(systemName: "bed.double.fill")
                            .font(.system(size: ForgeDS.Icon.xs, weight: .semibold))
                            .foregroundStyle(ForgePalette.indigo)
                    }
                    Text(health.sleepSummary.map(sleepLine) ?? "Sleep summary")
                        .font(ForgeFont.sans(11.5, weight: .medium))
                        .foregroundStyle(ForgePalette.textPrimary)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: ForgeDS.Icon.xxs, weight: .semibold))
                        .foregroundStyle(ForgePalette.textTertiary)
                }

                if let night = health.sleepSummary {
                    let total = max(1, night.deepMinutes + night.coreMinutes + night.remMinutes + night.awakeMinutes)
                    GeometryReader { geo in
                        HStack(spacing: 1.5) {
                            if night.deepMinutes > 0 {
                                Capsule().fill(SleepStage.deep.color)
                                    .frame(width: max(3, geo.size.width * CGFloat(night.deepMinutes / total)))
                            }
                            if night.coreMinutes > 0 {
                                Capsule().fill(SleepStage.core.color)
                                    .frame(width: max(3, geo.size.width * CGFloat(night.coreMinutes / total)))
                            }
                            if night.remMinutes > 0 {
                                Capsule().fill(SleepStage.rem.color)
                                    .frame(width: max(3, geo.size.width * CGFloat(night.remMinutes / total)))
                            }
                            if night.awakeMinutes > 0 {
                                Capsule().fill(SleepStage.awake.color)
                                    .frame(width: max(2, geo.size.width * CGFloat(night.awakeMinutes / total)))
                            }
                        }
                    }
                    .frame(height: 4)
                }
            }
            .padding(ForgeDS.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                    .fill(ForgePalette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [ForgePalette.indigo.opacity(0.35), ForgePalette.border],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 0.75
                            )
                    )
            )
        }
        .buttonStyle(WatchCardPressStyle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(
            health.sleepSummary.map { "Last night: \(sleepLine($0))" } ?? "Sleep summary"
        )
        .accessibilityHint("Opens the full sleep summary with tonight's plan.")
        .accessibilityAddTraits(.isButton)
    }

    /// Deliberately last and deliberately quiet. Looking back is a thing you
    /// go and do, not a thing that should compete with today's one action.
    private var weekLink: some View {
        HapticButton(haptic: .click) {
            path.append(.week)
        } label: {
            HStack(spacing: ForgeDS.Spacing.sm) {
                ZStack {
                    Circle()
                        .fill(ForgePalette.steel.opacity(0.16))
                        .frame(width: 22, height: 22)
                    Image(systemName: "chart.line.uptrend.xyaxis")
                        .font(.system(size: ForgeDS.Icon.xxs, weight: .semibold))
                        .foregroundStyle(ForgePalette.steelLight)
                }
                Text("This week")
                    .font(ForgeFont.sans(11.5, weight: .medium))
                    .foregroundStyle(ForgePalette.textSecondary)
                Spacer(minLength: 0)
                if !health.recentNights.isEmpty {
                    Text("\(min(7, health.recentNights.count))d")
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(ForgePalette.steelLight)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ForgePalette.steel.opacity(0.14)))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: ForgeDS.Icon.xxs))
                    .foregroundStyle(ForgePalette.textTertiary)
            }
            .padding(.horizontal, ForgeDS.Spacing.md)
            .padding(.vertical, ForgeDS.Spacing.sm)
            .background(
                RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                    .fill(ForgePalette.surface.opacity(0.75))
                    .overlay(
                        RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                            .stroke(ForgePalette.border, lineWidth: 0.5)
                    )
            )
        }
        .buttonStyle(WatchCardPressStyle())
        .accessibilityLabel("This week")
        .accessibilityHint("Sleep trend, resets and time since your last session.")
        .accessibilityAddTraits(.isButton)
    }

    private func sleepLine(_ sleep: SleepNight) -> String {
        if let quality = health.readiness?.sleepQuality, quality > 0 {
            return "\(sleep.durationLabel) · quality \(quality)"
        }
        return "\(sleep.durationLabel) last night"
    }

    // MARK: Load

    private func initialLoad() async {
        await health.requestAuthorization()
        await health.refreshAll()
        await refreshHydration()
        await contextEngine.evaluate(recentHeartRate: health.recentHeartRate)
        aria.refresh(health: health, context: contextEngine, sessionsToday: session.sessionsCompletedToday, recentSkip: session.recentSkipReason)
    }

    /// Hydration needs the day's shape from two other managers — how much was
    /// burned, when the night starts, when this morning did — so it refreshes
    /// after health rather than owning queries of its own.
    private func refreshHydration() async {
        await hydration.refresh(
            activeCalories: workout.activeCalories ?? 0,
            windDown: health.windDownPlan,
            lastNight: health.sleepSummary
        )
    }
}
