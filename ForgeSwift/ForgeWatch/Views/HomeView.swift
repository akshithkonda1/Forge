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

    @Binding var path: [WatchRoute]

    var body: some View {
        ScrollView {
            VStack(spacing: ForgeDS.Spacing.md) {
                readinessHeader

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

    // MARK: Header

    private var ariaBriefCard: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
            HStack(spacing: ForgeDS.Spacing.xs) {
                AriaNestBadgeWatch(size: 16)
                Text("ARIA")
                    .font(ForgeType.Compact.micro)
                    .tracking(1.1)
                    .foregroundStyle(ForgePalette.ember)
                Spacer(minLength: 0)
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
                        .stroke(ForgePalette.border, lineWidth: 0.5)
                )
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(aria.dayBrief.isEmpty ? "ARIA says: \(aria.greeting)" : "ARIA says: \(aria.greeting). \(aria.dayBrief)")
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
            Label("Looks like \(mode.displayName.lowercased())?", systemImage: mode.symbolName)
                .font(ForgeType.caption(12))
                .foregroundStyle(ForgePalette.textPrimary)
            HStack(spacing: ForgeDS.Spacing.sm) {
                HapticButton(haptic: .click) {
                    contextEngine.acceptSuggestedMode()
                } label: {
                    Text("Yes").font(ForgeFont.sans(12, weight: .semibold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .tint(mode.accentColor.opacity(0.5))
                .accessibilityLabel("Yes, set context to \(mode.displayName)")

                HapticButton(haptic: .click) {
                    contextEngine.dismissSuggestedMode()
                } label: {
                    Text("No").font(ForgeFont.sans(12)).frame(maxWidth: .infinity)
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
                        .stroke(mode.accentColor.opacity(0.35), lineWidth: 0.5)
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
            } else {
                ForgeActionButton(
                    title: "Start session",
                    systemImage: "figure.run",
                    tint: ForgePalette.ember,
                    accessibilityHint: "Opens workout options, with today's suggested session first."
                ) {
                    path.append(.workout)
                }
            }

            ForgeActionButton(
                title: "Reset now",
                systemImage: "leaf.fill",
                tint: ForgePalette.success,
                accessibilityHint: "Starts the recommended breathing practice."
            ) {
                path.append(.mindfulness)
            }
            .primaryDoubleTapShortcut() // Double Tap from Home = instant reset

            if session.sessionsCompletedToday > 0 || health.mindfulMinutesToday > 0 {
                Text(consistencyLine)
                    .font(ForgeFont.sans(10.5))
                    .foregroundStyle(ForgePalette.textTertiary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityLabel(consistencyLine)
            }
        }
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
            HStack(spacing: ForgeDS.Spacing.sm) {
                Image(systemName: "bed.double.fill")
                    .font(.system(size: ForgeDS.Icon.xs))
                    .foregroundStyle(ForgePalette.indigo)
                Text(health.sleepSummary.map(sleepLine) ?? "Sleep summary")
                    .font(ForgeFont.sans(11.5))
                    .foregroundStyle(ForgePalette.textSecondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: ForgeDS.Icon.xxs))
                    .foregroundStyle(ForgePalette.textTertiary)
            }
            .padding(ForgeDS.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                    .fill(ForgePalette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                            .stroke(ForgePalette.border, lineWidth: 0.5)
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
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: ForgeDS.Icon.xxs))
                    .foregroundStyle(ForgePalette.textTertiary)
                Text("This week")
                    .font(ForgeFont.sans(11.5))
                    .foregroundStyle(ForgePalette.textSecondary)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: ForgeDS.Icon.xxs))
                    .foregroundStyle(ForgePalette.textTertiary)
            }
            .padding(.horizontal, ForgeDS.Spacing.md)
            .padding(.vertical, ForgeDS.Spacing.sm)
            .background(
                RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                    .fill(ForgePalette.surface.opacity(0.65))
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
