import SwiftUI
import Combine
import UIKit
import Contacts
import ContactsUI
import ForgeCore

/// Wellbeing segment (spec §14). The DailyHabitsCard plate opens the segment
/// directly under the rail; every other card is a tinted content card at
/// Home's 16 pt section rhythm, with no halos.
struct WellbeingView: View {
    @ObservedObject var vm: LifestyleViewModel
    @EnvironmentObject var store: AppStore

    private var conditionSleepLine: String {
        ForgeConditionAdaptation.line(
            domain: .sleep,
            conditions: store.profile.userProfile.lifestyleProfile.healthConstraints,
            freeform: store.profile.userProfile.lifestyleProfile.healthNote
        )
    }

    private var conditionStressLine: String {
        ForgeConditionAdaptation.line(
            domain: .stress,
            conditions: store.profile.userProfile.lifestyleProfile.healthConstraints,
            freeform: store.profile.userProfile.lifestyleProfile.healthNote
        )
    }

    private var conditionMoodLine: String {
        ForgeConditionAdaptation.line(
            domain: .mood,
            conditions: store.profile.userProfile.lifestyleProfile.healthConstraints,
            freeform: store.profile.userProfile.lifestyleProfile.healthNote
        )
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
            MultiArcQOLCard(metrics: vm.metrics)
            QOLTrendCard(history: vm.qolHistory)
            DailyHabitsCard()
            YourPeopleCard()
            HobbyPathCard()
            HabitLoopListCard(vm: vm)
            MindfulnessCard(vm: vm)
            MindfulTrendCard(trend: vm.mindfulTrend)
            if !conditionMoodLine.isEmpty {
                Text(conditionMoodLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            StressManagementCard(stats: vm.healthStats, conditionLine: conditionStressLine)
            SleepOptimizationCard(
                stats: vm.healthStats,
                metrics: vm.metrics,
                conditionLine: conditionSleepLine
            )
        }
    }
}

struct MindfulTrendCard: View {
    let trend: [MindfulDay]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One-shot bar grow. Reduce Motion ignores this and draws the week still.
    @State private var reveal: CGFloat = 0

    /// Plot height grows with Dynamic Type so the micro axis labels keep room.
    @ScaledMetric(relativeTo: .caption) private var trendPlotSize: CGFloat = 96

    private var total: Int { trend.reduce(0) { $0 + $1.minutes }.forgeTruncatedInt }

    private var hasSessions: Bool {
        !trend.isEmpty && !trend.allSatisfy({ $0.minutes == 0 })
    }

    /// VoiceOver summary: the week's total, then every day's minutes, so the
    /// bars are reachable without reading the plot.
    private var chartSummary: String {
        let days = trend.map { day in
            "\(day.date.formatted(.dateTime.weekday(.abbreviated))) \(day.minutes.forgeRoundedInt) min"
        }
        return "This week, \(total) min: " + days.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("This week", meta: "\(total) min")

            if hasSessions {
                trendChart
            } else {
                ForgeEmptyNote(
                    title: "No sessions yet — 5 minutes still counts.",
                    systemImage: "figure.mind.and.body",
                    tint: .vitality
                )
            }
        }
        .forgeContentCard(tint: .vitality)
    }

    private var trendChart: some View {
        let drawn = reduceMotion ? CGFloat(1) : reveal
        return VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
            Canvas(rendersAsynchronously: true) { context, size in
                let count = trend.count
                guard count > 0 else { return }
                let column = size.width / CGFloat(count)
                let gap = min(6, column * 0.28)
                let maxMinutes = max(trend.map(\.minutes).max() ?? 1.0, 1.0)
                for (index, day) in trend.enumerated() {
                    let height = size.height * CGFloat(day.minutes / maxMinutes) * drawn
                    guard height > 0.5 else { continue }
                    let rect = CGRect(
                        x: CGFloat(index) * column + gap / 2,
                        y: size.height - height,
                        width: max(1, column - gap),
                        height: height
                    )
                    let bar = Path(roundedRect: rect, cornerRadius: min(4, rect.width / 2))
                    context.fill(bar, with: .color(Color.vitality))
                }
            }
            .frame(height: ForgeLayout.scaledCap(trendPlotSize, base: 96))
            HStack(spacing: 0) {
                ForEach(trend) { day in
                    Text(day.date.formatted(.dateTime.weekday(.narrow)))
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .onAppear(perform: revealOnce)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chartSummary)
    }

    private func revealOnce() {
        if reduceMotion {
            reveal = 1
            return
        }
        guard reveal == 0 else { return }
        withAnimation(.easeOut(duration: 0.35)) { reveal = 1 }
    }
}

/// Average and monotone curve for the quality-of-life line.
enum LifestyleQoLChart {
    /// Integer average, rounded. Nil when there is nothing to average.
    static func average(_ scores: [Int]) -> Int? {
        guard !scores.isEmpty else { return nil }
        let sum = scores.reduce(0, +)
        return (Double(sum) / Double(scores.count)).forgeRoundedInt
    }

    /// Samples of a monotone cubic through `scores`. Each sample stays
    /// between its two neighboring scores, so the curve never leaves the
    /// recorded range. Endpoints are the first and last scores.
    static func monotoneSamples(_ scores: [Int], stepsPerSegment: Int = 4) -> [Double] {
        let values = scores.map(Double.init)
        let count = values.count
        guard count > 1 else { return values }
        let steps = max(1, stepsPerSegment)
        var delta = [Double](repeating: 0, count: count - 1)
        for index in 0..<(count - 1) {
            delta[index] = values[index + 1] - values[index]
        }
        var slope = [Double](repeating: 0, count: count)
        slope[0] = delta[0]
        slope[count - 1] = delta[count - 2]
        if count > 2 {
            for index in 1..<(count - 1) {
                if delta[index - 1] * delta[index] <= 0 {
                    slope[index] = 0
                } else {
                    slope[index] = (delta[index - 1] + delta[index]) / 2
                }
            }
        }
        for index in 0..<(count - 1) {
            if delta[index] == 0 {
                slope[index] = 0
                slope[index + 1] = 0
                continue
            }
            var alpha = slope[index] / delta[index]
            var beta = slope[index + 1] / delta[index]
            if alpha < 0 {
                slope[index] = 0
                alpha = 0
            }
            if beta < 0 {
                slope[index + 1] = 0
                beta = 0
            }
            let magnitude = alpha * alpha + beta * beta
            if magnitude > 9 {
                let tau = 3 / magnitude.squareRoot()
                slope[index] = tau * alpha * delta[index]
                slope[index + 1] = tau * beta * delta[index]
            }
        }
        var samples: [Double] = []
        samples.reserveCapacity((count - 1) * steps + 1)
        for index in 0..<(count - 1) {
            let start = values[index]
            let end = values[index + 1]
            let startSlope = slope[index]
            let endSlope = slope[index + 1]
            let pointCount = index == count - 2 ? steps + 1 : steps
            for step in 0..<pointCount {
                let t = Double(step) / Double(steps)
                let t2 = t * t
                let t3 = t2 * t
                samples.append(
                    (2 * t3 - 3 * t2 + 1) * start
                        + (t3 - 2 * t2 + t) * startSlope
                        + (-2 * t3 + 3 * t2) * end
                        + (t3 - t2) * endSlope
                )
            }
        }
        return samples
    }
}

struct QOLTrendCard: View {
    let history: [QOLDay]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// One-shot line draw. Reduce Motion ignores this and draws the line still.
    @State private var reveal: CGFloat = 0

    /// Plot height grows with Dynamic Type so the micro axis labels keep room.
    @ScaledMetric(relativeTo: .caption) private var qolPlotSize: CGFloat = 112

    private var recent: [QOLDay] { Array(history.suffix(30)) }

    /// VoiceOver summary built from the plotted values.
    private var chartSummary: String {
        let scores = recent.map(\.score)
        guard let last = scores.last, let low = scores.min(), let high = scores.max() else {
            return "Quality of Life Trend"
        }
        let average = LifestyleQoLChart.average(scores).map { ", average \($0)" } ?? ""
        return "Quality of Life Trend, last \(recent.count) days: now \(last) of 100, range \(low) to \(high)\(average)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "Quality of Life Trend") {
                if let last = recent.last {
                    ForgeCardMeta(text: "\(last.score)/100", color: HomeReadiness.color(last.score))
                }
            }

            if recent.count < 2 {
                ForgeEmptyNote(
                    title: "Your QOL trend appears after a couple of days of tracking.",
                    systemImage: "chart.line.uptrend.xyaxis",
                    tint: .vitality
                )
            } else {
                qolChart
            }
        }
        .forgeContentCard(tint: .vitality)
    }

    private var qolChart: some View {
        let days = recent
        let scores = days.map(\.score)
        let samples = LifestyleQoLChart.monotoneSamples(scores)
        let average = LifestyleQoLChart.average(scores)
        let drawn = reduceMotion ? CGFloat(1) : reveal
        let plotHeight = ForgeLayout.scaledCap(qolPlotSize, base: 112)
        return VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
            HStack(alignment: .top, spacing: FDS.Spacing.sm) {
                qolScale
                    .frame(height: plotHeight)
                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    Canvas(rendersAsynchronously: true) { context, size in
                        Self.strokeLine(
                            context: &context,
                            size: size,
                            samples: samples,
                            average: average,
                            drawn: drawn
                        )
                    }
                    .frame(maxWidth: .infinity)
                    .frame(height: plotHeight)
                    HStack {
                        Text(Self.dayLabel(days[0].date))
                        Spacer(minLength: FDS.Spacing.xs)
                        if days.count >= 8 {
                            Text(Self.dayLabel(days[days.count / 2].date))
                            Spacer(minLength: FDS.Spacing.xs)
                        }
                        Text(Self.dayLabel(days[days.count - 1].date))
                    }
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                }
            }
        }
        .onAppear(perform: revealOnce)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(chartSummary)
    }

    private var qolScale: some View {
        VStack(alignment: .trailing) {
            Text("100")
            Spacer(minLength: 0)
            Text("50")
            Spacer(minLength: 0)
            Text("0")
        }
        .font(HomeType.micro)
        .foregroundStyle(Color.textTertiary)
        .padding(.vertical, 2)
    }

    private static func dayLabel(_ date: Date) -> String {
        date.formatted(.dateTime.month(.abbreviated).day())
    }

    /// Fixed 0–100 domain, no area fill and no grid. The dashed line is the average.
    private static func strokeLine(
        context: inout GraphicsContext,
        size: CGSize,
        samples: [Double],
        average: Int?,
        drawn: CGFloat
    ) {
        guard samples.count > 1 else { return }
        let inset: CGFloat = 2
        let plot = CGRect(
            x: inset,
            y: inset,
            width: max(0, size.width - inset * 2),
            height: max(0, size.height - inset * 2)
        )
        func yPosition(_ score: Double) -> CGFloat {
            let clamped = min(100, max(0, score))
            return plot.maxY - plot.height * CGFloat(clamped / 100)
        }
        if let average {
            var rule = Path()
            let y = yPosition(Double(average))
            rule.move(to: CGPoint(x: plot.minX, y: y))
            rule.addLine(to: CGPoint(x: plot.maxX, y: y))
            context.stroke(
                rule,
                with: .color(Color.textTertiary.opacity(0.55)),
                style: StrokeStyle(lineWidth: 1, dash: [3, 3])
            )
        }
        let clampedDraw = min(max(drawn, 0), 1)
        let end = Int((CGFloat(samples.count - 1) * clampedDraw).rounded(.down))
        guard end > 0 else { return }
        var line = Path()
        for index in 0...end {
            let x = plot.minX + plot.width * CGFloat(index) / CGFloat(samples.count - 1)
            let point = CGPoint(x: x, y: yPosition(samples[index]))
            if index == 0 {
                line.move(to: point)
            } else {
                line.addLine(to: point)
            }
        }
        context.stroke(
            line,
            with: .color(Color.vitality),
            style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
        )
    }

    private func revealOnce() {
        if reduceMotion {
            reveal = 1
            return
        }
        guard reveal == 0 else { return }
        withAnimation(.easeOut(duration: 0.35)) { reveal = 1 }
    }
}

/// The Wellbeing hero (spec §14): one plate, one ring that answers "how is
/// today going", then the habits themselves. No primary CTA; the rows are the
/// action. The ring glows once, with a success haptic, when the last habit
/// closes (event-only glow, spec §8).
struct DailyHabitsCard: View {
    @State private var habits: [DailyHabit] = LifestyleWellbeingStore.loadHabits()
    /// Presentation only: the one-shot ring glow when every habit is done.
    @State private var eventGlow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .title3) private var habitRingSize: CGFloat = 96

    var completed: Int { habits.filter(\.done).count }

    /// 0–100 for the ring. An empty list reads 0 instead of dividing by zero.
    private var percent: Int {
        habits.isEmpty ? 0 : completed * 100 / habits.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.heroGap) {
            summary
            habitList
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeContentCard()
        .accessibilityElement(children: .contain)
    }

    /// Ring beside the eyebrow and streak; stacks at accessibility sizes so
    /// the streak line never squeezes against the ring.
    private var summary: some View {
        ForgeAdaptiveStack(spacing: FDS.Spacing.lg, alignment: .center) {
            habitRing
            summaryCopy
        }
    }

    private var habitRing: some View {
        ForgeProgressRing(
            progress: percent,
            energy: .vitality,
            size: ForgeLayout.scaledCap(habitRingSize, base: 96),
            stroke: ForgeProgressChrome.compactStroke,
            eventGlow: eventGlow
        ) {
            Text("\(completed)/\(habits.count)")
                .font(HomeType.metric)
                .foregroundStyle(Color.textPrimary)
                .forgeGlanceText()
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Daily habits, \(completed) of \(habits.count) done")
    }

    private var summaryCopy: some View {
        let streak = LifestyleWellbeingStore.habitStreak()
        return VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            Text("Daily Habits")
                .forgeSectionLabel()
                .lineLimit(1)
                .minimumScaleFactor(ForgeLayout.labelMinScale)
                .accessibilityAddTraits(.isHeader)
            Text("\(streak)-day streak")
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .contentTransition(.numericText())
                .forgeWrapping()
            // Encouragement only once there is a streak to keep.
            if streak > 0 {
                Text("Keep it up 🔥")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var habitList: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForEach($habits) { $habit in
                HabitRow(name: habit.name, isDone: habit.done) {
                    if reduceMotion {
                        habit.done.toggle()
                    } else {
                        withForgeMotion(ForgeMotion.snappy) {
                            habit.done.toggle()
                        }
                    }
                    LifestyleWellbeingStore.saveHabits(habits)
                    acknowledgeToggle()
                }
            }
        }
    }

    /// Selection haptic per tap; closing the last habit is the event moment.
    private func acknowledgeToggle() {
        guard !habits.isEmpty, completed == habits.count else {
            ForgeHaptics.play(.selection)
            return
        }
        ForgeHaptics.play(.success)
        eventGlow = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.35) {
            eventGlow = false
        }
    }
}

/// Agenda-row anatomy for a checkable habit: a scaled check, the name in the
/// row-title role, 44 pt of tap height from `forgeTapOutset` so rows keep
/// Home's 12 pt rhythm without crowding.
struct HabitRow: View {
    let name: String
    let isDone: Bool
    let onToggle: () -> Void

    @ScaledMetric(relativeTo: .subheadline) private var checkSize: CGFloat = 24

    var body: some View {
        Button(action: onToggle) {
            HStack(spacing: ForgeLayout.rowGap) {
                checkMark
                Text(name)
                    .font(HomeType.status)
                    .foregroundStyle(isDone ? Color.textTertiary : Color.textPrimary)
                    .strikethrough(isDone, color: .textTertiary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, ForgeLayout.rowVerticalPadding)
            .forgeTapOutset(vertical: 6)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isDone ? .isSelected : [])
    }

    private var checkMark: some View {
        let size = ForgeLayout.scaledCap(checkSize, base: 24)
        return ZStack {
            Circle()
                .stroke(isDone ? Color.vitality : Color.white.opacity(0.24), lineWidth: 1.5)
            if isDone {
                Circle()
                    .fill(Color.vitality)
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.46, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private enum MindfulPractice: String, CaseIterable, Identifiable {
    case breathe, body, focus, rest
    var id: String { rawValue }

    var title: String {
        switch self {
        case .breathe: return "Breathe"
        case .body: return "Body"
        case .focus: return "Focus"
        case .rest: return "Rest"
        }
    }

    var line: String {
        switch self {
        case .breathe: return "Box breathing. Four in, hold, four out."
        case .body: return "A slow scan from the feet up."
        case .focus: return "One point. Come back when you wander."
        case .rest: return "Wind-down. Nothing to achieve."
        }
    }

    var symbol: String {
        switch self {
        case .breathe: return "wind"
        case .body: return "figure.mind.and.body"
        case .focus: return "circle.dotted"
        case .rest: return "moon.haze.fill"
        }
    }

    var tint: Color {
        switch self {
        case .breathe: return Color.steel
        case .body: return Color.aurora
        case .focus: return Color.ember
        case .rest: return Color.aurora
        }
    }
}

struct MindfulnessCard: View {
    @ObservedObject var vm: LifestyleViewModel
    @State private var practice: MindfulPractice = .breathe
    @State private var minutes = 5
    @State private var isRunning = false
    @State private var remainingSeconds = 300
    @State private var inhale = false
    @State private var timer: Timer?
    @State private var sessionEndDate: Date? = nil

    private let lengths = [3, 5, 10, 15]

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// The orb grows with Dynamic Type (capped) so the timer never overflows it.
    @ScaledMetric(relativeTo: .largeTitle) private var orbSize: CGFloat = 132

    private var practiceOptions: [ForgeSegmentOption<MindfulPractice>] {
        MindfulPractice.allCases.map { ForgeSegmentOption(value: $0, title: $0.title) }
    }

    private var lengthOptions: [ForgeSegmentOption<Int>] {
        lengths.map { ForgeSegmentOption(value: $0, title: "\($0)m") }
    }

    /// Four blocks (spec §2.4): header, practice, length, session.
    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "Mindfulness") {
                ForgeCardMeta(text: "\(max(vm.mindfulMinutesToday, 0)) min · \(max(vm.mindfulMinutesWeek, 0)) this week")
                    .minimumScaleFactor(ForgeLayout.labelMinScale)
            }
            practiceBlock
            if !isRunning {
                ForgeSegmentedControl(
                    lengthOptions,
                    selection: $minutes,
                    accent: .vitality,
                    bleed: ForgeLayout.cardPadding
                )
            }
            sessionBlock
        }
        .forgeContentCard(tint: .vitality)
        .onDisappear {
            if isRunning {
                stopSession(logged: false)
            } else {
                timer?.invalidate()
                timer = nil
            }
        }
    }

    /// Practice selector and its one-line description. Locked while a
    /// session runs.
    private var practiceBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForgeSegmentedControl(
                practiceOptions,
                selection: $practice,
                accent: .vitality,
                bleed: ForgeLayout.cardPadding
            )
            .disabled(isRunning)
            .opacity(isRunning ? 0.5 : 1)

            Text(practice.line)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
    }

    /// The orb and its one action.
    private var sessionBlock: some View {
        VStack(spacing: ForgeLayout.blockGap) {
            breathingOrb
            ForgeSecondaryButton(
                title: isRunning ? "End" : "Begin \(practice.title.lowercased())",
                icon: isRunning ? "stop.fill" : "play.fill",
                accent: isRunning ? ForgeProgressChrome.emberSteel : Color.vitality
            ) {
                if isRunning {
                    stopSession(logged: remainingSeconds < minutes * 60)
                } else {
                    startSession()
                }
            }
        }
    }

    /// Box-breath cue from the session clock, in step with the orb's
    /// 4 s inhale / 4 s exhale.
    private var breathCue: String {
        let elapsed = max(0, minutes * 60 - remainingSeconds)
        return (elapsed / 4) % 2 == 0 ? "in" : "out"
    }

    /// The disc breathes only while a user-started session runs (spec §8);
    /// under Reduce Motion it holds still.
    private var orbAnimation: Animation? {
        if reduceMotion { return nil }
        if isRunning {
            return Animation.easeInOut(duration: 4).repeatForever(autoreverses: true)
        }
        return Animation.easeOut(duration: 0.35)
    }

    private var breathingOrb: some View {
        let size = ForgeLayout.scaledCap(orbSize, base: 132)
        let disc = size * (inhale ? 104.0 / 132.0 : 78.0 / 132.0)
        return ZStack {
            Circle()
                .strokeBorder(Color.white.opacity(0.08), lineWidth: 8)
            Circle()
                .fill(Color.vitality.opacity(inhale ? 0.14 : 0.07))
                .frame(width: disc, height: disc)
                .animation(orbAnimation, value: inhale)
            orbLabel
                .padding(.horizontal, FDS.Spacing.lg)
        }
        .frame(width: size, height: size)
        .frame(maxWidth: .infinity)
        .padding(.vertical, FDS.Spacing.md)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isRunning ? .updatesFrequently : [])
    }

    /// One number style idle and running, so nothing jumps on Begin.
    private var orbLabel: some View {
        VStack(spacing: ForgeLayout.labelValueGap) {
            Text(isRunning ? timeString(remainingSeconds) : "\(minutes):00")
                .font(HomeType.heroScore)
                .foregroundStyle(Color.textPrimary)
                .forgeGlanceText()
                .contentTransition(.numericText())
            Text(isRunning ? breathCue : practice.title.lowercased())
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .tracking(1.4)
                .textCase(.uppercase)
                .forgeGlanceText()
        }
    }

    private func startSession() {
        let totalSeconds = minutes * 60
        remainingSeconds = totalSeconds
        let endDate = Date().addingTimeInterval(TimeInterval(totalSeconds))
        sessionEndDate = endDate
        isRunning = true
        inhale = true
        timer?.invalidate()
        let newTimer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            let left = max(0, Int(ceil(endDate.timeIntervalSinceNow)))
            if left != remainingSeconds {
                remainingSeconds = left
            }
            if left <= 0 {
                stopSession(logged: true)
            }
        }
        RunLoop.main.add(newTimer, forMode: .common)
        timer = newTimer
    }

    private func stopSession(logged: Bool) {
        timer?.invalidate()
        timer = nil
        sessionEndDate = nil
        isRunning = false
        inhale = false
        guard logged else { return }
        let elapsed = minutes * 60 - remainingSeconds
        let loggedMinutes = max(1, Int(ceil(Double(elapsed) / 60.0)))
        Task { await vm.logMindfulSession(minutes: loggedMinutes) }
    }

    private func timeString(_ seconds: Int) -> String {
        String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct StressManagementCard: View {
    let stats: DailyHealthStats?
    var conditionLine: String = ""
    @State private var selectedLevel = LifestyleWellbeingStore.loadStressLevel()

    private let levels: [(label: String, sub: String, color: Color)] = [
        ("Low", "steady", .textTertiary),
        ("Balanced", "okay", .textTertiary),
        ("High", "tense", .textTertiary),
    ]

    private var stressTip: String {
        if let stats, stats.hrv > 0, stats.hrv < 40 {
            return "HRV \(stats.hrv.forgeTruncatedInt)ms — a short breathe or walk helps."
        }
        switch selectedLevel {
        case 0: return "Steady — keep sleep and movement consistent."
        case 2: return "Tense — easier day, water, earlier wind-down."
        default: return "A 5-min breathe or walk resets more than you'd think."
        }
    }

    private var levelOptions: [ForgeSegmentOption<Int>] {
        levels.enumerated().map { ForgeSegmentOption(value: $0.offset, title: $0.element.label) }
    }

    /// The user's pick is saved the moment they make it, exactly as before;
    /// the HRV read in `onAppear` still only updates what is shown.
    private var levelSelection: Binding<Int> {
        Binding(
            get: { selectedLevel },
            set: { level in
                selectedLevel = level
                LifestyleWellbeingStore.saveStressLevel(level)
            }
        )
    }

    private var levelName: String {
        let names = ["low", "balanced", "high"]
        return names.indices.contains(selectedLevel) ? names[selectedLevel] : names[1]
    }

    /// Status map (spec §5): low stress reads as met, high as a fair-band
    /// warning, never alert red.
    private var levelColor: Color {
        switch selectedLevel {
        case 0: return Color.vitality
        case 2: return Color.amber
        default: return Color.steel
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Stress", meta: levelName, metaColor: levelColor)

            ForgeSegmentedControl(
                levelOptions,
                selection: levelSelection,
                accent: .vitality,
                bleed: ForgeLayout.cardPadding
            )

            Text(stressTip)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            if !conditionLine.isEmpty {
                Text(conditionLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
        .forgeContentCard(tint: .vitality)
        .onAppear {
            if let stats, stats.hrv > 0 {
                selectedLevel = stats.hrv < 35 ? 2 : stats.hrv < 50 ? 1 : 0
            }
        }
    }
}

struct SleepOptimizationCard: View {
    let stats: DailyHealthStats?
    let metrics: LifestyleMetrics
    var conditionLine: String = ""

    private var tips: [(icon: String, tip: String, color: Color)] {
        let sleepGap = max(0, metrics.sleepTarget - (stats?.sleepHours ?? metrics.sleepAverage))
        // Colors follow the spec §5 status map: this is advice, not an error,
        // so nothing here is warning yellow or alert red.
        var generated: [(icon: String, tip: String, color: Color)] = [
            ("moon.fill", "Aim for \(String(format: "%.1f", metrics.sleepTarget))h tonight (\(String(format: "%.1f", sleepGap))h to go)", .steel),
            ("iphone.slash", "No screens 45 min before bed", .amber),
            ("thermometer.medium", "Keep room at 65–68°F", .vitality),
        ]
        if (stats?.caffeine ?? 0) > 200 {
            generated.append(("cup.and.saucer.fill", "Caffeine is elevated today — cut off by 2 PM", .aurora))
        } else {
            generated.append(("cup.and.saucer.fill", "No caffeine after 2 PM", .aurora))
        }
        return generated
    }

    /// Agenda-row anatomy without per-row wells: a small tinted icon well
    /// and the tip as a regular-weight sentence that wraps.
    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Sleep Optimization")

            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(tips, id: \.tip) { tip in
                    HStack(alignment: .center, spacing: ForgeLayout.rowGap) {
                        ForgeIconWell(systemImage: tip.icon, tint: tip.color, diameter: 28)
                        Text(tip.tip)
                            .font(HomeType.body)
                            .foregroundStyle(Color.textSecondary)
                            .forgeWrapping()
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if !conditionLine.isEmpty {
                Text(conditionLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
        .forgeContentCard(tint: .steel)
    }
}

struct AIInsightsModal: View {
    @Binding var isPresented: Bool
    let recommendations: [AIRecommendation]
    let metrics: LifestyleMetrics
    let stats: DailyHealthStats?
    var summary: String? = nil       // live ARIA narrative (nil → heuristic list only)
    var isLive: Bool = false

    private var insights: [LifestyleInsight] {
        var items: [LifestyleInsight] = recommendations.map { rec in
            LifestyleInsight(
                title: rec.title,
                insight: rec.description,
                action: rec.category.rawValue,
                color: rec.impact.color
            )
        }

        items.append(LifestyleInsight(
            title: "Quality of Life Score",
            insight: "Your composite QOL is \(metrics.qualityOfLifeScore)/100 with physical health at \(metrics.physicalHealth) and mental wellbeing at \(metrics.mentalWellbeing).",
            action: "View breakdown",
            color: .ember
        ))

        if let stats {
            if stats.steps < 8000 {
                items.append(LifestyleInsight(
                    title: "Movement Opportunity",
                    insight: "You're at \(stats.steps.formatted()) steps. A 15-minute walk adds roughly 2,000 steps and improves afternoon energy.",
                    action: "Plan walk",
                    color: .steel
                ))
            }
            if stats.sleepHours < 7.5 {
                items.append(LifestyleInsight(
                    title: "Sleep Debt Alert",
                    insight: "Last night: \(String(format: "%.1f", stats.sleepHours))h. Extending sleep toward 8h improves HRV and training readiness.",
                    action: "Set bedtime",
                    color: Color.aurora
                ))
            }
            if stats.hrv < 45 {
                items.append(LifestyleInsight(
                    title: "Recharge Priority",
                    insight: "HRV at \(stats.hrv.forgeTruncatedInt)ms suggests elevated stress load. Favor mobility, hydration, and lower-intensity training today.",
                    action: "Adjust intensity",
                    color: .amber
                ))
            }
        }

        return items
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Top corners of the panel, continuous like every other Forge surface.
    private static let panelShape = UnevenRoundedRectangle(
        topLeadingRadius: FDS.Radius.xxl,
        bottomLeadingRadius: 0,
        bottomTrailingRadius: 0,
        topTrailingRadius: FDS.Radius.xxl,
        style: .continuous
    )

    var body: some View {
        GeometryReader { geo in
            ZStack {
                // Dim layer: tap to close. VoiceOver closes with the labelled
                // button instead, so the layer itself stays out of its way.
                Color.black.opacity(0.65).ignoresSafeArea()
                    .onTapGesture { dismiss() }
                    .accessibilityHidden(true)

                VStack(spacing: 0) {
                    Spacer()
                    panel
                        .frame(maxHeight: geo.size.height * 0.78)
                }
            }
        }
    }

    /// The sheet surface: grabber, header, then the insights at the sheet
    /// rhythm (16 between cards, 28 after the last).
    private var panel: some View {
        VStack(spacing: 0) {
            Capsule()
                .fill(Color.textTertiary.opacity(0.5))
                .frame(width: 36, height: 4)
                .padding(.vertical, FDS.Spacing.md)
                .accessibilityHidden(true)

            header
                .padding(.horizontal, ForgeLayout.screenInset)
                .padding(.bottom, FDS.Spacing.md)

            ScrollView(showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                    if let summary {
                        ariaBanner(summary)
                    }
                    ForEach(insights) { insight in
                        AIInsightCard(insight: insight)
                    }
                }
                .forgeScreenInsets(top: FDS.Spacing.xs)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.surface)
        .clipShape(Self.panelShape)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    /// ARIA mark (32 pt or smaller holds its still pose) beside the shared
    /// sheet header, which brings the labelled 44 pt close button.
    private var header: some View {
        HStack(alignment: .center, spacing: FDS.Spacing.md) {
            ARIAIdentityMark(state: .idle, mood: .energized, size: 28, amplitude: 0.24)
            ForgeSheetHeader(title: "AI Life Insights", onClose: dismiss)
        }
    }

    /// ARIA's read: the one aurora (ARIA intelligence) card at the top.
    private func ariaBanner(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            HStack(spacing: FDS.Spacing.sm) {
                ARIAIdentityMark(state: isLive ? .speaking : .idle, mood: .energized, size: 18, amplitude: isLive ? 0.45 : 0.2)
                Text(isLive ? "ARIA · LIVE" : "ARIA")
                    .forgeSectionLabel(tint: .aurora)
                    .lineLimit(1)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
            }
            Text(text)
                .font(HomeType.body)
                .foregroundStyle(Color.textPrimary)
                .lineSpacing(3)
                .forgeWrapping()
        }
        .forgeContentCard(tint: .aurora)
    }

    private func dismiss() {
        if reduceMotion {
            isPresented = false
        } else {
            withForgeMotion(ForgeMotion.smooth) { isPresented = false }
        }
    }
}

/// One insight: a row-title lead, the sentence (first three lines, the rest
/// behind the disclosure link), then the link. Tinted by the insight's color;
/// no glowing dot.
struct AIInsightCard: View {
    let insight: LifestyleInsight
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(insight.title)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(insight.insight)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .lineSpacing(3)
                    .lineLimit(expanded ? nil : 3)
                    .forgeWrapping()
            }
            ForgeTextLink(title: insight.action, accent: insight.color, expanded: expanded) {
                toggle()
            }
        }
        .forgeContentCard(tint: insight.color)
        .contentShape(Rectangle())
        .onTapGesture { toggle() }
    }

    private func toggle() {
        if reduceMotion {
            expanded.toggle()
        } else {
            withForgeMotion(ForgeMotion.smooth) { expanded.toggle() }
        }
    }
}

/// Wellbeing isn't only fitness. ARIA names a hobby path from how this
/// person actually works — reserved vs burned-out social energy — and the
/// same snapshot Chat / Home send.
struct HobbyPathCard: View {
    @EnvironmentObject var store: AppStore
    @State private var suggestionLog: HobbyFit.SuggestionLog = Self.loadLog()

    private var hobby: HobbyPathEngine.Snapshot {
        store.predictiveCoachPicture().hobby
    }

    /// Row glyphs for the agenda-row icon wells, keyed by `LivingHobby`'s raw
    /// value so a new hobby falls back instead of breaking the build.
    private static let hobbySymbols: [String: String] = [
        "outdoors": "leaf.fill",
        "gym": "dumbbell.fill",
        "cooking": "fork.knife",
        "making": "hammer.fill",
        "music": "music.note",
        "reading": "book.fill",
        "games": "gamecontroller.fill",
        "rest": "sofa.fill",
    ]

    /// Four blocks (spec §2.4): eyebrow, lead pair, suggestions, link.
    var body: some View {
        let snapshot = hobby
        return VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "Hobby path") {
                ForgeCardMeta(
                    text: snapshot.path.rawValue.replacingOccurrences(of: "_", with: " "),
                    color: .amber
                )
                .textCase(.uppercase)
            }

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                Text(snapshot.headline)
                    .font(ForgeType.title)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
                Text(snapshot.coachingLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }

            suggestionBlock(snapshot)

            ForgeTextLink(title: "Ask ARIA to pick a hobby", accent: .amber) {
                store.openChat(with: HomeInsightFlow.hobbyPrompt(hobby: snapshot), voice: false)
            }
        }
        .forgeContentCard(tint: .amber)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(snapshot.headline). \(snapshot.coachingLine) \(snapshot.windowLine)")
        .onAppear {
            suggestionLog = Self.loadLog()
        }
    }

    /// The timing line introduces the suggestions it qualifies; each
    /// suggestion is an agenda row (icon well, status title, body subtitle).
    private func suggestionBlock(_ snapshot: HobbyPathEngine.Snapshot) -> some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Text(snapshot.windowLine)
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
            ForEach(snapshot.suggestions.prefix(3)) { item in
                suggestionRow(item)
            }
            if let cooled = HobbyFit.suggestions(
                hobbies: store.predictiveCoachPicture().fitHobbies,
                path: snapshot.path,
                mentality: store.predictiveCoachPicture().mentality,
                keepLight: store.predictiveCoachPicture().keepLight,
                log: suggestionLog,
                todayISO: Self.todayISO()
            ).first(where: { !$0.cooldownLine.isEmpty }) {
                Text(cooled.cooldownLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
        }
    }

    private func suggestionRow(_ item: HobbyPathEngine.Suggestion) -> some View {
        HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            ForgeIconWell(
                systemImage: Self.hobbySymbols[item.hobby.rawValue] ?? "circle.grid.2x2",
                tint: .amber
            )
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text(item.hobby.title)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                Text(item.firstStep)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .combine)
        .overlay(alignment: .trailing) {
            HStack(spacing: FDS.Spacing.xs) {
                Button("Keep") {
                    let updated = HobbyFit.rememberAccepted(suggestionLog, id: item.hobby.rawValue, nowISO: Self.todayISO())
                    suggestionLog = updated
                    Self.saveLog(updated)
                    ForgeHaptics.play(.selection)
                }
                .font(HomeType.micro)
                Button("Not now") {
                    let updated = HobbyFit.rememberIgnored(
                        suggestionLog,
                        id: item.hobby.rawValue,
                        cooldownUntil: Self.isoDaysFromNow(7)
                    )
                    suggestionLog = updated
                    Self.saveLog(updated)
                    ForgeHaptics.play(.selection)
                }
                .font(HomeType.micro)
            }
        }
    }

    private static let dayKeyFormatter: DateFormatter = {
        let f = DateFormatter()
        f.calendar = Calendar.autoupdatingCurrent.dayKeyCalendar
        f.timeZone = .autoupdatingCurrent
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()
    private static let decoder = JSONDecoder()
    private static let encoder = JSONEncoder()

    private static func todayISO() -> String {
        dayKeyFormatter.string(from: Date())
    }

    private static func isoDaysFromNow(_ days: Int) -> String {
        let date = Calendar.current.date(byAdding: .day, value: days, to: Date()) ?? Date()
        return dayKeyFormatter.string(from: date)
    }

    private static func loadLog() -> HobbyFit.SuggestionLog {
        guard let data = UserDefaults.standard.data(forKey: HobbyFit.SuggestionLog.storageKey),
              let log = try? decoder.decode(HobbyFit.SuggestionLog.self, from: data) else {
            return HobbyFit.SuggestionLog()
        }
        return log
    }

    private static func saveLog(_ log: HobbyFit.SuggestionLog) {
        if let data = try? encoder.encode(log) {
            UserDefaults.standard.set(data, forKey: HobbyFit.SuggestionLog.storageKey)
        }
    }
}

struct YourPeopleCard: View {
    @EnvironmentObject var store: AppStore
    @State private var directory = PeopleDirectoryStore.load()
    @State private var showSheet = false

    /// Empty: a lead statement and one clear action (the card's whole job).
    /// Filled: the names as static chips that wrap, with an edit link.
    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Your people")
            if directory.coachingPeople.isEmpty {
                VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                    Text("ARIA doesn't know who matters yet.")
                        .font(ForgeType.title)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                    Text(PeoplePrivacyCopy.emptyCard)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textSecondary)
                        .forgeWrapping()
                }
                ForgeSecondaryButton(title: "Add your people", icon: "person.badge.plus", accent: .vitality) {
                    showSheet = true
                }
            } else {
                ForgeFlowLayout(spacing: ForgeLayout.chipGap) {
                    ForEach(directory.coachingPeople) { person in
                        ForgeChip(
                            label: "\(person.firstName) · \(person.relation.title)",
                            icon: "person.fill",
                            energy: .vitality
                        )
                    }
                }
                ForgeTextLink(title: "Edit your people", accent: .vitality) {
                    showSheet = true
                }
            }
        }
        .forgeContentCard(tint: .vitality)
        .sheet(isPresented: $showSheet, onDismiss: reload) {
            YourPeopleSheet()
                .environmentObject(store)
        }
        .onAppear(perform: reload)
    }

    private func reload() {
        directory = PeopleDirectoryStore.load()
        store.objectWillChange.send()
    }
}

struct PeopleSettingsSection: View {
    @EnvironmentObject var store: AppStore
    @State private var directory = PeopleDirectoryStore.load()
    @State private var showSheet = false
    @State private var confirmForget = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your people")
                .forgeSectionLabel()
                .padding(.top, FDS.Spacing.xl)
                .padding(.bottom, FDS.Spacing.md)
                .accessibilityAddTraits(.isHeader)
            Text(PeoplePrivacyCopy.settingsHonesty)
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
                .padding(.bottom, FDS.Spacing.md)
            SectionCard {
                Button {
                    showSheet = true
                } label: {
                    SettingsRow(icon: "person.crop.circle.badge.plus", iconColor: .steel, label: "Edit your people", trailingText: countLabel, showChevron: true)
                }
                .buttonStyle(.plain)
                Divider().background(Color.borderColor)
                Button {
                    confirmForget = true
                } label: {
                    SettingsRow(icon: "trash", iconColor: Color.alert, label: "Forget your people", trailingText: "On this iPhone")
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $showSheet, onDismiss: { directory = PeopleDirectoryStore.load() }) {
            YourPeopleSheet().environmentObject(store)
        }
        .confirmationDialog("Forget your people?", isPresented: $confirmForget, titleVisibility: .visible) {
            Button("Forget", role: .destructive) {
                PeopleDirectoryStore.forget()
                directory = PeopleDirectoryStore.load()
                store.objectWillChange.send()
            }
            Button("Keep them", role: .cancel) {}
        } message: {
            Text("Removes first names and labels from this iPhone. Contacts permission is unchanged.")
        }
        .onAppear { directory = PeopleDirectoryStore.load() }
    }

    private var countLabel: String {
        let n = directory.coachingPeople.count
        return n == 1 ? "1 person" : "\(n) people"
    }
}

struct YourPeopleSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var directory = PeopleDirectoryStore.load()
    @State private var draft = ""
    @State private var relation: PeopleDirectory.Relation = .friend
    @State private var showPicker = false
    @State private var notice: String?

    /// Sheet rhythm (spec §2.3): the toolbar keeps its Done button, content
    /// sits at 16 pt insets with 16 between groups, and every control is 44 pt.
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: ForgeLayout.sectionGap) {
                    introBlock
                    addCard
                    if !directory.people.isEmpty {
                        peopleCard
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .forgeScreenInsets(top: FDS.Spacing.lg)
            }
            .scrollDismissesKeyboard(.interactively)
            .forgeScreenBackground(accent: .vitality)
            .navigationTitle("Your people")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .fullScreenCover(isPresented: $showPicker) {
            ContactPickerView(
                onPicks: { picks in
                    showPicker = false
                    confirmPicks(picks)
                },
                onCancel: { showPicker = false }
            )
            .ignoresSafeArea()
        }
    }

    /// The privacy line, any notice, and the Contacts picker. The system
    /// picker returns only tapped people — no address-book permission.
    private var introBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            Text(PeoplePrivacyCopy.sheetIntro)
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            if let notice {
                Text(notice)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
            ForgeSecondaryButton(title: "Pick from Contacts", icon: "person.crop.circle", accent: .vitality) {
                showPicker = true
            }
        }
    }

    /// Name field over the relation picker and Add, which sit side by side
    /// and stack at accessibility sizes.
    private var addCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            TextField("First name", text: $draft)
                .submitLabel(.done)
                .textInputAutocapitalization(.words)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .padding(.horizontal, ForgeLayout.tilePadding)
                .frame(minHeight: ForgeUX.minTap)
                .forgeWell(padding: 0)
            ForgeAdaptiveStack(spacing: ForgeLayout.tileGap) {
                relationMenu
                ForgeSecondaryButton(title: "Add", icon: "plus", accent: .vitality) {
                    addDraft()
                }
            }
        }
        .forgeContentCard()
    }

    private var relationMenu: some View {
        Menu {
            ForEach(PeopleDirectory.Relation.allCases, id: \.self) { item in
                Button(item.title) { relation = item }
            }
        } label: {
            HStack(spacing: FDS.Spacing.sm) {
                Text(relation.title)
                    .font(HomeType.label)
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                Image(systemName: "chevron.up.chevron.down")
                    .font(ForgeType.caption)
                    .accessibilityHidden(true)
            }
            .foregroundStyle(Color.textPrimary)
            .frame(maxWidth: .infinity)
            .frame(minHeight: ForgeUX.minTap)
            .padding(.horizontal, FDS.Spacing.lg)
            .background(Color.white.opacity(0.08))
            .clipShape(RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: FDS.Radius.md, style: .continuous)
                    .stroke(Color.white.opacity(0.12), lineWidth: ForgeUX.hairline)
            )
        }
        .tint(Color.textPrimary)
    }

    /// The confirmed people as agenda rows, each with a 44 pt Remove.
    private var peopleCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForEach(directory.people) { person in
                HStack(spacing: ForgeLayout.rowGap) {
                    ForgeIconWell(systemImage: "person.fill", tint: .vitality)
                    Text("\(person.firstName) · \(person.relation.title)")
                        .font(HomeType.status)
                        .foregroundStyle(Color.textPrimary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        ForgeHaptics.play(.press)
                        remove(person)
                    } label: {
                        Text("Remove")
                            .font(HomeType.label)
                            .foregroundStyle(Color.danger)
                            .padding(.horizontal, FDS.Spacing.sm)
                            .frame(minHeight: ForgeUX.minTap)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove \(person.firstName)")
                }
            }
        }
        .forgeContentCard()
    }

    private func persist(_ next: PeopleDirectory.Directory) {
        var updated = next
        updated.optedIn = true
        updated.people = Array(updated.people.prefix(PeopleDirectory.maxPeople))
        PeopleDirectoryStore.save(updated)
        directory = updated
        store.objectWillChange.send()
    }

    private func addDraft() {
        guard let person = PeopleDirectory.admit(rawName: draft, relation: relation) else {
            notice = "Use a first name. Not an email or a phone number."
            return
        }
        notice = nil
        draft = ""
        var next = directory
        next.people.removeAll { $0.firstName.lowercased() == person.firstName.lowercased() }
        next.people.append(person)
        persist(next)
    }

    /// Same confirm path as a typed name: `PeopleDirectory.admit` then save.
    private func confirmPicks(_ picks: [(givenName: String, identifier: String)]) {
        persist(PeopleContactPicks.applying(picks, relation: relation, to: directory))
    }

    private func remove(_ person: PeopleDirectory.Person) {
        var next = directory
        next.people.removeAll { $0.id == person.id }
        persist(next)
    }
}

/// Honest people-screen copy. Confirmed first names enter ARIA's on-device
/// context and coaching prompts; phone numbers and emails are never read.
enum PeoplePrivacyCopy {
    static let savedLine = "Only people you pick are saved — first name and a label, on this iPhone."
    static let coachingLine = "Those names go into ARIA's on-device context and coaching prompts. Phone numbers and emails are never read or sent."
    static var settingsHonesty: String { "\(savedLine) \(coachingLine)" }
    static var sheetIntro: String {
        "\(savedLine) \(coachingLine) This is lifestyle coaching — not a read on your social life."
    }
    static let emptyCard = "Pick a few first names — partner, roommate, training buddy. Not your whole address book. ARIA uses those names in coaching. Phone numbers and emails are never read or sent."
}

/// Admit tapped Contacts-picker rows through `PeopleDirectory.admit`.
enum PeopleContactPicks {
    static func applying(
        _ picks: [(givenName: String, identifier: String)],
        relation: PeopleDirectory.Relation,
        to directory: PeopleDirectory.Directory
    ) -> PeopleDirectory.Directory {
        var next = directory
        next.optedIn = true
        for pick in picks {
            guard let person = PeopleDirectory.admit(
                rawName: pick.givenName,
                relation: relation,
                contactIdentifier: pick.identifier
            ) else { continue }
            next.people.removeAll {
                $0.contactIdentifier == pick.identifier
                    || $0.firstName.lowercased() == person.firstName.lowercased()
            }
            next.people.append(person)
        }
        next.people = Array(next.people.prefix(PeopleDirectory.maxPeople))
        return next
    }
}

/// System Contacts picker. Needs no Contacts permission; only tapped people return.
struct ContactPickerView: UIViewControllerRepresentable {
    var onPicks: ([(givenName: String, identifier: String)]) -> Void
    var onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        picker.predicateForSelectionOfContact = NSPredicate(value: true)
        picker.displayedPropertyKeys = [CNContactGivenNameKey]
        return picker
    }

    func updateUIViewController(_ uiViewController: CNContactPickerViewController, context: Context) {}

    final class Coordinator: NSObject, CNContactPickerDelegate {
        let parent: ContactPickerView
        init(_ parent: ContactPickerView) { self.parent = parent }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            parent.onPicks(contacts.map { (givenName: $0.givenName, identifier: $0.identifier) })
        }

        func contactPickerDidCancel(_ picker: CNContactPickerViewController) {
            parent.onCancel()
        }
    }
}
