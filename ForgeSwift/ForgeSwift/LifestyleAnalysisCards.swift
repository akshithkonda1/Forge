import SwiftUI
import UIKit
import HealthKit
import ForgeCore

// MARK: - Local status maps (spec §5)
//
// `InsightStatus.color` and `ImpactLevel.color` live in LifestyleModels.swift,
// which this area does not own, so the spec's status map is applied here.

/// excellent → vitality, good → steel, warning → amber, poor → miss (never red).
private func lifestyleInsightStatusColor(_ status: InsightStatus) -> Color {
    switch status {
    case .excellent: return Color.vitality
    case .good:      return Color.steel
    case .warning:   return Color.amber
    case .poor:      return ForgeProgressChrome.miss
    }
}

/// Recommendation impact: high is the ARIA action color, medium amber, low steel.
/// `warning` stays reserved for "connection needed".
private func lifestyleImpactColor(_ impact: ImpactLevel) -> Color {
    switch impact {
    case .high:   return Color.ember
    case .medium: return Color.amber
    case .low:    return Color.steel
    }
}

struct AILifeAnalysisCard: View {
    let metrics: LifestyleMetrics
    /// Today's targets and logs, the same read "Your life today" uses.
    let today: LifeBreakdownInput
    var analysis: String? = nil
    var isLive: Bool = false
    @EnvironmentObject private var store: AppStore
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    typealias Row = (icon: String, label: String, current: String, optimal: String, status: InsightStatus)

    private var rows: [Row] {
        Self.rows(
            metrics: metrics,
            stepTarget: store.lifestyleTargets.stepTarget,
            hrv: store.health.dailyMetrics.hrv,
            today: today
        )
    }

    /// One row per pillar, judged against the user's own targets. A pillar with
    /// no data says so instead of showing a default ("Medium" stress without
    /// any HRV, "0% whole foods" with nothing logged).
    static func rows(metrics: LifestyleMetrics, stepTarget: Int, hrv: Int, today: LifeBreakdownInput) -> [Row] {
        let steps = max(stepTarget, 1)
        let nutrition = Int((metrics.nutritionQuality * 100).rounded())
        let sleep: Row = metrics.sleepAverage > 0
            ? ("moon.zzz.fill", "Sleep", String(format: "%.1fh avg", metrics.sleepAverage),
               String(format: "%.0fh target", metrics.sleepTarget),
               metrics.sleepAverage >= metrics.sleepTarget ? .excellent
                   : metrics.sleepAverage >= metrics.sleepTarget * 0.9 ? .good : .warning)
            : ("moon.zzz.fill", "Sleep", "No sleep yet", String(format: "%.0fh target", metrics.sleepTarget), .good)
        // A 0–100 score from what's logged, not a share of whole foods.
        let food: Row = nutrition > 0
            ? ("fork.knife", "Nutrition", "Score \(nutrition)", "85+",
               nutrition >= 85 ? .excellent : nutrition >= 75 ? .good : .warning)
            : ("fork.knife", "Nutrition", "No meals logged", "85+", .good)
        let movement: Row = ("figure.walk", "Movement", "\(metrics.dailySteps.formatted()) steps",
                             "\(steps.formatted()) steps",
                             metrics.dailySteps >= steps ? .excellent
                                 : Double(metrics.dailySteps) >= Double(steps) * 0.8 ? .good : .warning)
        let stress: Row
        if hrv > 0 {
            let level: StressLevel = hrv < 30 ? .high : hrv < 50 ? .medium : .low
            stress = ("brain.fill", "Stress", "\(level.rawValue) · HRV \(hrv) ms", "Low",
                      level == .low ? .excellent : level == .medium ? .warning : .poor)
        } else {
            stress = ("brain.fill", "Stress", "No HRV yet", "Low", .good)
        }
        return [sleep, food, protein(today), hydration(today), movement, training(today), recovery(today), stress]
    }

    /// Intake rows are judged against how much of the day has passed, the same
    /// pace "Your life today" uses: 40 g by 10 AM is on pace, not behind.
    private static func intakeStatus(_ value: Double, target: Int, hour: Int) -> InsightStatus {
        let target = Double(max(target, 1))
        if value >= target { return .excellent }
        return value >= target * LifeBreakdown.expectedShare(hour: hour) ? .good : .warning
    }

    static func protein(_ today: LifeBreakdownInput) -> Row {
        let target = max(today.proteinTarget, 1)
        guard let grams = today.proteinToday, grams > 0 else {
            return ("bolt.fill", "Protein", "No protein logged", "\(target)g target", .good)
        }
        return ("bolt.fill", "Protein", "\(Int(grams.rounded()))g today", "\(target)g target",
                intakeStatus(grams, target: target, hour: today.hour))
    }

    static func hydration(_ today: LifeBreakdownInput) -> Row {
        let target = max(today.waterTarget, 1)
        guard let glasses = today.waterGlassesToday, glasses > 0 else {
            return ("drop.fill", "Hydration", "No water logged", "\(target) glasses", .good)
        }
        let count = Int(glasses.rounded())
        return ("drop.fill", "Hydration", "\(count) \(count == 1 ? "glass" : "glasses")", "\(target) glasses",
                intakeStatus(glasses, target: target, hour: today.hour))
    }

    /// Days trained in the last 7 against the weekly plan.
    static func training(_ today: LifeBreakdownInput) -> Row {
        let planned = max(today.plannedSessionsPerWeek, 1)
        let done = max(today.sessionsLast7Days, 0)
        let status: InsightStatus = done >= planned ? .excellent : done >= planned - 1 ? .good : .warning
        return ("figure.strengthtraining.traditional", "Training", "\(done) of \(planned) in 7 days",
                "\(planned) per week", status)
    }

    /// Today's readiness. 0 means "not measured", so it says so instead of "Low".
    static func recovery(_ today: LifeBreakdownInput) -> Row {
        guard let score = today.readiness, score > 0 else {
            return ("heart.fill", "Readiness", "No readiness yet", "75+", .good)
        }
        return ("heart.fill", "Readiness", "Readiness \(score)", "75+",
                score >= 75 ? .excellent : score >= 50 ? .good : .warning)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            // Block 1: eyebrow + lead line
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                HStack(spacing: FDS.Spacing.sm) {
                    ARIAIdentityMark(state: .idle, mood: .energized, size: 18, amplitude: 0.22)
                        .accessibilityHidden(true)
                    ForgeCardHeader(title: "ARIA Life Analysis") {
                        if analysis != nil { liveBadge }
                    }
                }
                Text("Behavioral pattern analysis")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }

            // Block 2: one agenda row per pillar, status carried by the icon well
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    AnalysisInsightRow(
                        icon: row.icon, label: row.label,
                        current: row.current, optimal: row.optimal, status: row.status
                    )
                }
            }

            // Block 3: disclosure footer
            ForgeTextLink(
                title: expanded ? "Hide Full Analysis" : "View Full Analysis",
                accent: .aurora,
                expanded: expanded
            ) {
                if reduceMotion {
                    expanded.toggle()
                } else {
                    withForgeMotion(ForgeMotion.smooth) { expanded.toggle() }
                }
            }

            if expanded {
                // The toggle above is unanimated under Reduce Motion, so this
                // transition only plays when motion is allowed.
                fullAnalysisSection
                    .forgeTransition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
        .forgeContentCard(tint: .aurora)
    }

    private var liveBadge: some View {
        ForgeVibeChip(label: isLive ? "LIVE" : "ARIA", energy: .aurora)
    }

    @ViewBuilder
    private var fullAnalysisSection: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack(spacing: FDS.Spacing.sm) {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 18, amplitude: 0.22)
                    .accessibilityHidden(true)
                Text(isLive ? "ARIA's analysis" : "Summary")
                    .font(HomeType.label)
                    .foregroundStyle(Color.textPrimary)
                    .accessibilityAddTraits(.isHeader)
            }
            if let analysis {
                Text(analysis)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            } else {
                Text("Connect ARIA to unlock a personalized breakdown of how your sleep, food, hydration, training, rest and stress are interacting today.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
    }
}

/// Agenda-row anatomy: a status-tinted icon well, the pillar name over its
/// target, and the current value trailing (it drops under the name at
/// accessibility sizes so neither truncates). Status is drawn once, by the well.
struct AnalysisInsightRow: View {
    let icon: String
    let label: String
    let current: String
    let optimal: String
    let status: InsightStatus

    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var withoutColor

    private var tint: Color { lifestyleInsightStatusColor(status) }

    /// The status the icon colour carries, in words.
    private var statusWord: String {
        switch status {
        case .excellent: return "On target"
        case .good: return "Close"
        case .warning: return "Below target"
        case .poor: return "Off target"
        }
    }

    var body: some View {
        HStack(alignment: .center, spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: icon, tint: tint)
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text(label)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                // Differentiate Without Color: say what the tint means.
                if withoutColor {
                    Text(statusWord)
                        .font(HomeType.micro)
                        .foregroundStyle(tint)
                        .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                }
                targetLine
                if typeSize.isAccessibilitySize {
                    currentValue
                }
            }
            .layoutPriority(1)
            Spacer(minLength: FDS.Spacing.sm)
            if !typeSize.isAccessibilitySize {
                currentValue
            }
        }
        .padding(.vertical, ForgeLayout.rowVerticalPadding)
        .frame(minHeight: ForgeUX.minTap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(statusWord). \(current), \(optimal)")
    }

    private var currentValue: some View {
        Text(current)
            .font(HomeType.label)
            .foregroundStyle(Color.textPrimary)
            .monospacedDigit()
            .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
            .contentTransition(.numericText())
    }

    private var targetLine: some View {
        HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.xs) {
            Image(systemName: "arrow.right")
                .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                .foregroundStyle(Color.textMuted)
                .accessibilityHidden(true)
            Text(optimal)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .lineLimit(2)
        }
    }
}

struct AIRecommendationsCard: View {
    let recommendations: [AIRecommendation]
    @ObservedObject var store: AppStore

    private var ariaPrompt: String {
        if let top = recommendations.first {
            return "Based on my lifestyle data, help me act on this: \(top.title). \(top.description)"
        }
        return "Review my lifestyle optimization metrics and suggest one high-impact change for today."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            // Block 1: eyebrow + tinted count chip
            HStack(spacing: FDS.Spacing.sm) {
                ARIAIdentityMark(state: .idle, mood: .energized, size: 18, amplitude: 0.22)
                    .accessibilityHidden(true)
                ForgeCardHeader(title: "ARIA Recommendations") {
                    ForgeVibeChip(label: "\(recommendations.count) active", energy: .aurora)
                }
            }

            // Block 2: the recommendations, or a calm in-card empty note
            if recommendations.isEmpty {
                ForgeEmptyNote(
                    title: "You're doing great! No new recommendations.",
                    systemImage: "checkmark.circle.fill",
                    tint: .vitality
                )
            } else {
                VStack(alignment: .leading, spacing: ForgeLayout.tileGap) {
                    ForEach(recommendations) { rec in
                        RecommendationCard(recommendation: rec)
                    }
                }
            }

            // Block 3: footer action, after the list it acts on
            ForgeTextLink(title: "Ask ARIA to optimize", accent: .ember) {
                store.openChat(with: ariaPrompt)
            }
        }
        .forgeContentCard(tint: .aurora)
    }
}

/// One expandable recommendation in a well: category eyebrow and chevron,
/// then the title with its impact chip (stacks at accessibility sizes so the
/// two never collide), then the description when expanded.
struct RecommendationCard: View {
    let recommendation: AIRecommendation
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var impactTint: Color { lifestyleImpactColor(recommendation.impact) }

    private var stateDescription: String { expanded ? "Expanded" : "Collapsed" }

    var body: some View {
        Button {
            if reduceMotion {
                expanded.toggle()
            } else {
                withForgeMotion(ForgeMotion.smooth) { expanded.toggle() }
            }
        } label: {
            VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
                categoryLine
                titleLine
                if expanded {
                    Text(recommendation.description)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                        .forgeTransition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .forgeWell()
            .contentShape(RoundedRectangle(cornerRadius: ForgeLayout.innerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityValue(stateDescription)
    }

    private var categoryLine: some View {
        HStack(spacing: FDS.Spacing.xs) {
            Image(systemName: recommendation.category.icon)
                .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                .foregroundStyle(impactTint)
                .accessibilityHidden(true)
            Text(recommendation.category.rawValue)
                .font(HomeType.micro)
                .foregroundStyle(impactTint)
                .tracking(1.4)
                .textCase(.uppercase)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
            Spacer(minLength: FDS.Spacing.sm)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                .foregroundStyle(Color.textMuted)
                .accessibilityHidden(true)
        }
    }

    private var titleLine: some View {
        ForgeAdaptiveStack(spacing: FDS.Spacing.sm, alignment: .firstTextBaseline) {
            Text(recommendation.title)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForgeChip(label: recommendation.impact.rawValue, energy: impactTint, selected: true)
                .fixedSize()
        }
    }
}

struct OptimizationGoalsCard: View {
    @ObservedObject var vm: LifestyleViewModel

    // Derived from live HealthKit data (was a hardcoded array).
    // Colors are presentation only: each goal takes its own §5 domain token
    // (sleep steel, mind aurora, nutrition amber, wellbeing vitality).
    private var goals: [(title: String, progress: Double, current: String, target: String, color: Color)] {
        let m = vm.metrics
        let protein = Int(vm.healthStats?.protein ?? 0)
        let mindfulWeek = vm.mindfulMinutesWeek
        let stressProgress: Double = {
            switch m.stressLevel {
            case .low: return 1.0
            case .medium: return 0.6
            case .high: return 0.3
            }
        }()
        return [
            ("Sleep → 8h", min(m.sleepAverage / 8.0, 1.0),
             String(format: "%.1fh avg", m.sleepAverage), "8h", Color.steel),
            ("Lower stress", stressProgress,
             m.stressLevel.rawValue, "Low", Color.aurora),
            ("Daily protein 180g", min(Double(protein) / 180.0, 1.0),
             "\(protein)g", "180g", Color.amber),
            ("Mindfulness 70 min/wk", min(Double(mindfulWeek) / 70.0, 1.0),
             "\(mindfulWeek) min", "70 min", Color.vitality),
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Optimization Goals")

            // Four goals render 2 x 2 and drop to one column at AX3.
            ForgeStatGrid(columns: 2) {
                ForEach(Array(goals.enumerated()), id: \.offset) { i, goal in
                    GoalProgressItem(
                        title: goal.title, progress: goal.progress,
                        current: goal.current, target: goal.target,
                        color: goal.color, appeared: true, index: i
                    )
                }
            }
        }
        .forgeContentCard(tint: .ember)
    }
}

/// One goal as a stat-tile cell (Home's lifestyleChip recipe in a well): the
/// current value in headline with its percent, the goal as a sentence-case
/// label, a clamped progress bar, and the target. `appeared` and `index` are
/// kept for source compatibility; the bar animates value changes itself.
struct GoalProgressItem: View {
    let title: String
    let progress: Double
    let current: String
    let target: String
    let color: Color
    let appeared: Bool
    let index: Int

    private var percent: Int {
        guard progress.isFinite else { return 0 }
        return Int(progress * 100)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.xs) {
                Text(current)
                    .font(FDS.TypeScale.Dynamic.headline)
                    .monospacedDigit()
                    .foregroundStyle(Color.textPrimary)
                    .forgeSingleLine()
                    .contentTransition(.numericText())
                    .layoutPriority(1)
                Spacer(minLength: FDS.Spacing.xs)
                Text("\(percent)%")
                    .font(HomeType.label)
                    .monospacedDigit()
                    .foregroundStyle(color)
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                    .contentTransition(.numericText())
            }
            Text(title)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            ForgeProgressBar(fraction: progress, tint: color)
            HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.xs) {
                Image(systemName: "arrow.right")
                    .font(.system(size: FDS.Icon.xxs, weight: .semibold))
                    .foregroundStyle(Color.textMuted)
                Text(target)
                    .font(HomeType.micro)
                    .foregroundStyle(color)
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .forgeWell()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title), \(current), \(target)")
        .accessibilityValue("\(percent)%")
    }
}
