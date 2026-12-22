import SwiftUI
import ForgeCore

// MARK: - SleepSummaryView
//
// The morning glance: duration + quality header, a lite stage timeline
// (one Canvas, colored segments — no charting framework), last night's
// story, tonight's plan with a one-tap wind-down reminder, and
// zero-judgment factor chips. Deep-linked from the SleepQuality
// complication (forgewatch://sleep).

struct SleepSummaryView: View {
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(ContextEngine.self) private var contextEngine
    @Environment(ARIAWatchService.self) private var aria
    @Environment(MindfulnessSessionManager.self) private var session

    @State private var reminderScheduled = false
    @State private var showAriaSheet = false
    @State private var ariaPulsing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.md) {
                header

                if let night = health.sleepSummary, !night.segments.isEmpty {
                    sleepArchitectureBar(night: night)
                    SleepTimelineCanvas(night: night)
                        .frame(height: 34)
                    legend
                }

                ContextCard(
                    systemImage: "text.book.closed.fill",
                    title: "Last night's story",
                    body_: story,
                    accent: ForgePalette.indigo
                )

                HapticButton(haptic: .click) {
                    withForgeMotion(ForgeMotion.snappy) { ariaPulsing = true }
                    showAriaSheet = true
                    Task {
                        try? await Task.sleep(nanoseconds: 650_000_000)
                        withForgeMotion(ForgeMotion.smooth) { ariaPulsing = false }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: ForgeDS.Spacing.xs) {
                        HStack(spacing: ForgeDS.Spacing.xs) {
                            AriaNestBadgeWatch(size: 16, isPulsing: ariaPulsing)
                            Text("ARIA's pick tonight")
                                .font(ForgeType.caption(13))
                                .foregroundStyle(ForgePalette.textPrimary)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right")
                                .font(.system(size: ForgeDS.Icon.xxs, weight: .semibold))
                                .foregroundStyle(ForgePalette.textTertiary)
                        }
                        Text(tonightDecision.briefingBeat)
                            .font(ForgeFont.sans(12))
                            .foregroundStyle(ForgePalette.textSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(ForgeDS.Spacing.md)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                            .fill(ForgePalette.surface)
                            .overlay(
                                RoundedRectangle(cornerRadius: ForgeDS.Radius.lg, style: .continuous)
                                    .stroke(ForgePalette.ember.opacity(ariaPulsing ? 0.6 : 0.35), lineWidth: 1)
                            )
                    )
                }
                .buttonStyle(WatchCardPressStyle(scale: 0.97))
                .accessibilityElement(children: .combine)
                .accessibilityLabel("ARIA's pick tonight. \(tonightDecision.briefingBeat)")
                .accessibilityHint("Opens interactive ARIA coaching and link monitor.")

                ContextCard(
                    systemImage: "text.bubble",
                    title: "Tonight's plan",
                    body_: tonightPlan,
                    accent: ForgePalette.indigo
                )

                if let plan = health.windDownPlan {
                    reminderButton(plan: WindDownPredictor.applyingDecision(plan, decision: tonightDecision))
                }

                factorChips
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("Sleep")
        .sheet(isPresented: $showAriaSheet) {
            NavigationStack {
                WatchAriaSheet()
            }
        }
    }

    private func sleepArchitectureBar(night: SleepNight) -> some View {
        let total = max(1, night.deepMinutes + night.coreMinutes + night.remMinutes + night.awakeMinutes)
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    if night.deepMinutes > 0 {
                        Capsule()
                            .fill(SleepStage.deep.color)
                            .frame(width: max(4, geo.size.width * CGFloat(night.deepMinutes / total)))
                    }
                    if night.coreMinutes > 0 {
                        Capsule()
                            .fill(SleepStage.core.color)
                            .frame(width: max(4, geo.size.width * CGFloat(night.coreMinutes / total)))
                    }
                    if night.remMinutes > 0 {
                        Capsule()
                            .fill(SleepStage.rem.color)
                            .frame(width: max(4, geo.size.width * CGFloat(night.remMinutes / total)))
                    }
                    if night.awakeMinutes > 0 {
                        Capsule()
                            .fill(SleepStage.awake.color)
                            .frame(width: max(3, geo.size.width * CGFloat(night.awakeMinutes / total)))
                    }
                }
            }
            .frame(height: 6)

            Text("\(Int(night.deepMinutes.rounded()))m deep · \(Int(night.remMinutes.rounded()))m REM")
                .font(ForgeType.Compact.micro)
                .foregroundStyle(ForgePalette.textTertiary)
        }
        .accessibilityHidden(true)
    }

    // MARK: Pieces

    private var story: String {
        SleepStoryEngine.story(
            night: health.sleepSummary,
            readiness: health.readiness,
            factors: contextEngine.todaySleepFactors
        )
    }

    private var morningFeeling: SleepFeeling? {
        // Phone check-in keys nights as yyyy-MM-dd (HealthKit night date). Prefer
        // the Watch night's start with the same noon-ish shift used in SleepNight
        // grouping; fall back to yesterday's local calendar day.
        let calendar = Calendar.current
        let anchor: Date
        if let start = health.sleepSummary?.start {
            anchor = start.addingTimeInterval(-12 * 3600)
        } else if let yesterday = calendar.date(byAdding: .day, value: -1, to: calendar.startOfDay(for: Date())) {
            anchor = yesterday
        } else {
            return nil
        }
        let day = calendar.startOfDay(for: anchor)
        let parts = calendar.dateComponents([.year, .month, .day], from: day)
        let key = String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        return SleepFeelingStore.feeling(on: key)
    }

    private var tonightDecision: SleepTonightDecision {
        SleepTonightDecision.make(
            feeling: morningFeeling,
            factors: contextEngine.todaySleepFactors,
            highCognitiveLoad: contextEngine.isHighCognitiveLoadDay,
            quietWeek: SleepNudgePolicy.isQuietWeek()
        )
    }

    private var tonightPlan: String {
        let plan = health.windDownPlan.map {
            WindDownPredictor.applyingDecision($0, decision: tonightDecision)
        }
        return SleepStoryEngine.tonightPlan(
            plan: plan,
            night: health.sleepSummary,
            highCognitiveLoadDay: contextEngine.isHighCognitiveLoadDay,
            feeling: morningFeeling
        )
    }

    private var header: some View {
        HStack(alignment: .center, spacing: ForgeDS.Spacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(health.sleepSummary?.durationLabel ?? HomeWidgetSleepDisplay.emptyCopy)
                    .font(ForgeType.metric(28))
                    .minimumScaleFactor(0.7)
                    .lineLimit(1)
                    .foregroundStyle(ForgePalette.textPrimary)
                if let start = health.sleepSummary?.start, let end = health.sleepSummary?.end {
                    Text("\(start.formatted(date: .omitted, time: .shortened)) – \(end.formatted(date: .omitted, time: .shortened))")
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(ForgePalette.textTertiary)
                }
            }
            Spacer(minLength: 0)
            if let quality = health.sleepQuality, quality > 0 {
                ZStack {
                    Circle()
                        .stroke(ForgePalette.indigo.opacity(0.24), lineWidth: 3.5)
                    Circle()
                        .trim(from: 0, to: CGFloat(min(100, quality)) / 100)
                        .stroke(ForgePalette.indigo, style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                    VStack(spacing: -1) {
                        Text("\(quality)")
                            .font(ForgeType.metric(13))
                            .foregroundStyle(ForgePalette.textPrimary)
                        Text(HomeWidgetSleepDisplay.estimateLabel)
                            .font(ForgeType.Compact.micro)
                            .foregroundStyle(ForgePalette.indigo)
                    }
                }
                .frame(width: 40, height: 40)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(headerAccessibility)
    }

    private var headerAccessibility: String {
        guard let night = health.sleepSummary else {
            return HomeWidgetSleepDisplay.emptyCopy
        }
        var text = "Slept \(night.durationLabel)"
        if let quality = health.sleepQuality, quality > 0 {
            text += ", quality \(quality) out of 100"
        }
        return text
    }

    private var legend: some View {
        HStack(spacing: ForgeDS.Spacing.sm) {
            ForEach(SleepStage.allCases, id: \.self) { stage in
                HStack(spacing: 3) {
                    Circle().fill(stage.color).frame(width: 5, height: 5)
                    Text(stage.displayName)
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(ForgePalette.textTertiary)
                }
            }
        }
        .accessibilityHidden(true) // stage minutes are in the story text
    }

    private func reminderButton(plan: WindDownPlan) -> some View {
        ForgeActionButton(
            title: reminderScheduled ? "Reminder set ✓" : "Remind me at wind-down",
            systemImage: reminderScheduled ? "bell.fill" : "bell",
            tint: ForgePalette.aurora,
            accessibilityHint: "Schedules one gentle reminder at tonight's suggested wind-down time."
        ) {
            Task {
                reminderScheduled = await WindDownScheduler.schedule(plan: plan)
            }
        }
        .disabled(reminderScheduled)
    }

    private var factorChips: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
            Text("Anything shape last night? (just context, never judged)")
                .font(ForgeType.Compact.caption)
                .foregroundStyle(ForgePalette.textTertiary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: ForgeDS.Spacing.sm) {
                    ForEach(SleepFactor.allCases) { factor in
                        let selected = contextEngine.todaySleepFactors.contains(factor)
                        HapticButton(haptic: .click) {
                            contextEngine.toggleSleepFactor(factor)
                        } label: {
                            Label(factor.label, systemImage: factor.symbolName)
                                .font(ForgeType.Compact.caption)
                                .lineLimit(1)
                                .padding(.horizontal, ForgeDS.Spacing.sm)
                                .padding(.vertical, 5)
                                .background(
                                    Capsule().fill(selected
                                        ? ForgePalette.indigo.opacity(0.45)
                                        : ForgePalette.surface)
                                )
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(factor.label)
                        .accessibilityValue(selected ? "Logged" : "Not logged")
                        .accessibilityHint("Adds context to your sleep story. Tap again to remove.")
                    }
                }
            }
        }
    }
}

// MARK: - Timeline canvas

private struct SleepTimelineCanvas: View {
    let night: SleepNight

    var body: some View {
        Canvas { context, size in
            guard
                let start = night.start,
                let end = night.end,
                end > start
            else { return }
            let total = end.timeIntervalSince(start)
            let barHeight = size.height * 0.62

            for segment in night.segments {
                let x = segment.start.timeIntervalSince(start) / total * size.width
                let width = max(1, segment.end.timeIntervalSince(segment.start) / total * size.width)
                // Awake pops above the baseline band, sleep sits in it —
                // reads like a night at a glance.
                let y = segment.stage == .awake ? 0 : size.height - barHeight
                let height = segment.stage == .awake ? size.height * 0.3 : barHeight
                let rect = CGRect(x: x, y: y, width: width, height: height)
                context.fill(
                    Path(roundedRect: rect, cornerRadius: 1.5),
                    with: .color(segment.stage.color.opacity(segment.stage == .awake ? 0.7 : 0.9))
                )
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(timelineAccessibility)
    }

    private var timelineAccessibility: String {
        "Sleep stages: \(Int(night.deepMinutes)) minutes deep, \(Int(night.remMinutes)) minutes REM, \(Int(night.coreMinutes)) minutes core, \(Int(night.awakeMinutes)) minutes awake."
    }
}
