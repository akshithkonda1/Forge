import SwiftUI
import Charts
import Accessibility
import HealthKit
import ForgeCore

// MARK: - Personal Biometric Baseline (computed from real 7-day series only)

/// Personal baseline range derived strictly from observed non-zero readings.
/// Returns `nil` when fewer than 3 readings exist so the UI never fabricates
/// a personal range.
fileprivate struct BiometricBaseline: Equatable {
    let low: Double
    let high: Double
    let mean: Double

    static func compute(from values: [Double]) -> BiometricBaseline? {
        let valid = values.filter { $0.isFinite && $0 > 0 }
        guard valid.count >= 3 else { return nil }
        let mean = valid.reduce(0, +) / Double(valid.count)
        let variance = valid.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(valid.count)
        let sd = max(sqrt(variance), mean * 0.06)
        return BiometricBaseline(
            low: max(0, mean - sd),
            high: mean + sd,
            mean: mean
        )
    }
}

/// Today's Apple Health numbers plus the 7-day trend. Two zones split by one
/// hairline: today's stat tiles with unified stat anatomy, then the weekly
/// chart with personal baseline band and VoiceOver audio graph.
struct LiveHealthDashboard: View {
    let stats: DailyHealthStats
    let trends: [WeeklyHealthTrend]

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            header

            // Today's key metrics. Missing readings show an em dash, as on Home.
            ForgeStatGrid(columns: 2) {
                HealthMetricTile(
                    icon: "figure.walk",
                    label: "Steps",
                    value: stats.steps > 0 ? stats.steps.formatted() : "—",
                    target: "10,000",
                    progress: Double(stats.steps) / 10000.0,
                    color: Color.vitality
                )

                HealthMetricTile(
                    icon: "flame.fill",
                    label: "Active Cal",
                    value: stats.activeCalories > 0 ? "\(stats.activeCalories)" : "—",
                    unit: stats.activeCalories > 0 ? "cal" : nil,
                    target: "600",
                    progress: Double(stats.activeCalories) / 600.0,
                    color: Color.ember
                )

                HealthMetricTile(
                    icon: "moon.zzz.fill",
                    label: "Sleep",
                    value: stats.sleepHours > 0 ? String(format: "%.1f", stats.sleepHours) : "—",
                    unit: stats.sleepHours > 0 ? "h" : nil,
                    target: "8h",
                    progress: stats.sleepHours / 8.0,
                    color: Color.steel
                )

                HealthMetricTile(
                    icon: "waveform.path.ecg",
                    label: "HRV",
                    value: stats.hrv > 0 ? "\(stats.hrv.forgeTruncatedInt)" : "—",
                    unit: stats.hrv > 0 ? "ms" : nil,
                    target: "50+",
                    progress: stats.hrv / 50.0,
                    color: Color.aurora
                )

                // Cardio fitness — surfaced from HealthKit, previously unused
                if stats.vo2Max > 0 {
                    HealthMetricTile(
                        icon: "lungs.fill",
                        label: "VO₂ Max",
                        value: String(format: "%.0f", stats.vo2Max),
                        target: "50",
                        progress: stats.vo2Max / 50.0,
                        color: Color.indigo
                    )
                }

                if stats.exerciseMinutes > 0 {
                    HealthMetricTile(
                        icon: "figure.run",
                        label: "Exercise",
                        value: "\(stats.exerciseMinutes.forgeTruncatedInt)",
                        unit: "min",
                        target: "30m",
                        progress: stats.exerciseMinutes / 30.0,
                        color: Color.amber
                    )
                }
            }

            // Weekly Trend Chart (Swift Charts — flat, interactive, audio-graph accessible)
            if !trends.isEmpty {
                Divider().background(Color.white.opacity(0.08))
                WeeklyTrendChart(trends: trends)
            }
        }
        .forgeContentCard(tint: .vitality)
    }

    /// Eyebrow with Home's live pill trailing, then the source line.
    private var header: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            ForgeCardHeader(title: "Live Health Data") {
                livePill
            }
            Text("Powered by Apple Health")
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
    }

    /// Home's live pill (HomeDataStatusPill): a static 6 pt dot and a micro
    /// label in a hairline capsule. No pulse and no glow at rest.
    private var livePill: some View {
        HStack(spacing: FDS.Spacing.xs) {
            Circle()
                .fill(Color.vitality)
                .frame(width: 6, height: 6)
                .accessibilityHidden(true)
            Text("Live")
                .font(HomeType.micro)
                .foregroundStyle(Color.vitality)
                .textCase(.uppercase)
                .lineLimit(1)
        }
        .padding(.horizontal, FDS.Spacing.sm)
        .padding(.vertical, FDS.Spacing.xs)
        .background(Color.white.opacity(0.05))
        .clipShape(Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

enum TrendMetric: String, CaseIterable, Identifiable {
    case steps = "Steps"
    case activeCalories = "Active"
    case sleep = "Sleep"
    case hrv = "HRV"
    var id: String { rawValue }

    /// Same tokens as the matching `HealthMetricTile`s above.
    var color: Color {
        switch self {
        case .steps:          return Color.vitality
        case .activeCalories: return Color.ember
        case .sleep:          return Color.steel
        case .hrv:            return Color.aurora
        }
    }

    var isContinuousSignal: Bool {
        switch self {
        case .sleep, .hrv: return true
        case .steps, .activeCalories: return false
        }
    }

    var unitTitle: String {
        switch self {
        case .steps:          return "steps"
        case .activeCalories: return "cal"
        case .sleep:          return "hours"
        case .hrv:            return "ms"
        }
    }

    func value(_ t: WeeklyHealthTrend) -> Double {
        switch self {
        case .steps:          return Double(t.steps)
        case .activeCalories: return Double(t.activeCalories)
        case .sleep:          return t.sleepHours
        case .hrv:            return t.avgHRV
        }
    }

    /// Sleep/HRV days with no reading are stored as 0 upstream. Zero hours
    /// of sleep / 0 ms HRV is not a measurement, so continuous series treat
    /// it as a gap, never a plotted/announced zero. Steps/active calories
    /// keep 0: a sedentary day is a real reading.
    func isMissing(_ t: WeeklyHealthTrend) -> Bool {
        isContinuousSignal && value(t) <= 0
    }

    /// Contiguous runs of observed days, so the line breaks at gaps
    /// instead of diving through them.
    func observedRuns(_ trends: [WeeklyHealthTrend]) -> [[WeeklyHealthTrend]] {
        var runs: [[WeeklyHealthTrend]] = []
        for t in trends {
            if isMissing(t) {
                if runs.last?.isEmpty == false { runs.append([]) }
            } else {
                if runs.isEmpty { runs.append([]) }
                runs[runs.count - 1].append(t)
            }
        }
        return runs.filter { !$0.isEmpty }
    }

    func format(_ v: Double) -> String {
        switch self {
        case .steps:          return v.forgeTruncatedInt.formatted()
        case .activeCalories: return "\(v.forgeTruncatedInt) cal"
        case .sleep:          return String(format: "%.1f h", v)
        case .hrv:            return "\(v.forgeTruncatedInt) ms"
        }
    }
}

/// VoiceOver Audio Graph descriptor for 7-day biometric trends.
private struct WeeklyTrendAudioGraph: AXChartDescriptorRepresentable {
    let trends: [WeeklyHealthTrend]
    let metric: TrendMetric

    func makeChartDescriptor() -> AXChartDescriptor {
        let observed = trends.filter { !metric.isMissing($0) }
        let labels = observed.map { $0.date.formatted(.dateTime.weekday(.abbreviated)) }
        let values = observed.map { metric.value($0) }
        let maxVal = max(values.max() ?? 1, 1)

        var seen = Set<String>()
        let uniqueLabels = labels.filter { seen.insert($0).inserted }
        let xAxis = AXCategoricalDataAxisDescriptor(
            title: "Day",
            categoryOrder: uniqueLabels
        )
        let yAxis = AXNumericDataAxisDescriptor(
            title: metric.rawValue,
            range: 0...maxVal,
            gridlinePositions: []
        ) { value in
            metric.format(value)
        }
        let points = zip(labels, values).map { label, val in
            AXDataPoint(x: label, y: val, label: "\(label), \(metric.format(val))")
        }
        let series = AXDataSeriesDescriptor(
            name: metric.rawValue,
            isContinuous: metric.isContinuousSignal,
            dataPoints: points
        )
        return AXChartDescriptor(
            title: "7-Day \(metric.rawValue) Trend",
            summary: "Seven days of \(metric.rawValue.lowercased()) readings in \(metric.unitTitle).",
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: [series]
        )
    }
}

/// Interactive 7-day chart. Toggles between Steps / Active / Sleep / HRV, renders
/// flat zero-gradient marks with an optional shaded 7-day personal baseline band,
/// and exposes a VoiceOver Audio Graph.
struct WeeklyTrendChart: View {
    let trends: [WeeklyHealthTrend]
    @State private var metric: TrendMetric = .steps
    @State private var selectedDate: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Plot height grows with Dynamic Type so the micro axis labels keep room.
    @ScaledMetric(relativeTo: .caption) private var trendPlotSize: CGFloat = 150

    private var selectedTrend: WeeklyHealthTrend? {
        guard let selectedDate else { return nil }
        return trends.min {
            abs($0.date.timeIntervalSince(selectedDate)) < abs($1.date.timeIntervalSince(selectedDate))
        }
    }

    private var baseline: BiometricBaseline? {
        BiometricBaseline.compute(from: trends.map { metric.value($0) })
    }

    private var metricOptions: [ForgeSegmentOption<TrendMetric>] {
        TrendMetric.allCases.map { ForgeSegmentOption(value: $0, title: $0.rawValue) }
    }

    /// VoiceOver summary: the metric, then every day's value, so the numbers
    /// are reachable without drag selection.
    private var chartSummary: String {
        let days = trends.map { t in
            let day = t.date.formatted(.dateTime.weekday(.abbreviated))
            return metric.isMissing(t) ? "\(day) no reading" : "\(day) \(metric.format(metric.value(t)))"
        }
        return "7-Day Trends, \(metric.rawValue): " + days.joined(separator: ", ")
    }

    /// The chart is the card's second zone: header, selector and plot are its
    /// blocks, so they sit at `blockGap` like the zone above the hairline.
    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "7-Day Trends") {
                if let t = selectedTrend {
                    Text("\(t.date.formatted(.dateTime.weekday(.abbreviated))) · \(metric.isMissing(t) ? "no reading" : metric.format(metric.value(t)))")
                        .font(HomeType.micro)
                        .foregroundStyle(metric.color)
                        .monospacedDigit()
                        .lineLimit(1)
                        .transition(.opacity)
                } else if let baseline {
                    Text("Typical \(metric.format(baseline.low))–\(metric.format(baseline.high))")
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .monospacedDigit()
                        .lineLimit(1)
                }
            }

            ForgeSegmentedControl(
                metricOptions,
                selection: $metric,
                accent: .vitality,
                bleed: ForgeLayout.cardPadding
            )
            .accessibilityLabel("Metric")

            trendChart
        }
    }

    private var trendChart: some View {
        Chart {
            // Shaded personal baseline band when >= 3 observed days exist.
            if let baseline {
                RectangleMark(
                    yStart: .value("Typical low", baseline.low),
                    yEnd: .value("Typical high", baseline.high)
                )
                .foregroundStyle(metric.color.opacity(0.09))
                .accessibilityHidden(true)

                RuleMark(y: .value("Typical mean", baseline.mean))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                    .foregroundStyle(Color.white.opacity(0.16))
                    .accessibilityHidden(true)
            }

            if metric.isContinuousSignal {
                ForEach(Array(metric.observedRuns(trends).enumerated()), id: \.offset) { runIndex, run in
                    ForEach(run) { t in
                        LineMark(
                            x: .value("Day", t.date, unit: .day),
                            y: .value(metric.rawValue, metric.value(t)),
                            series: .value("Segment", runIndex)
                        )
                        .interpolationMethod(.catmullRom)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                        .foregroundStyle(metric.color)
                    }
                }
                ForEach(trends.filter { !metric.isMissing($0) }) { t in
                    PointMark(
                        x: .value("Day", t.date, unit: .day),
                        y: .value(metric.rawValue, metric.value(t))
                    )
                    .symbolSize(selectedTrend?.id == t.id ? 48 : 26)
                    .foregroundStyle(metric.color)
                    .opacity(selectedTrend == nil || selectedTrend?.id == t.id ? 1 : 0.35)
                }
            } else {
                ForEach(trends) { t in
                    BarMark(
                        x: .value("Day", t.date, unit: .day),
                        y: .value(metric.rawValue, metric.value(t))
                    )
                    .foregroundStyle(metric.color)
                    .cornerRadius(FDS.Radius.xs) // Charts mark API (continuous by default), not View.cornerRadius
                    .opacity(selectedTrend == nil || selectedTrend?.id == t.id ? 1 : 0.35)
                }
            }
        }
        .chartXSelection(value: $selectedDate)
        .chartXAxis {
            AxisMarks(values: .stride(by: .day)) { _ in
                AxisValueLabel(format: .dateTime.weekday(.narrow))
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
            }
        }
        .chartYAxis {
            AxisMarks(position: .leading) { _ in
                AxisGridLine()
                    .foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel()
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
            }
        }
        .frame(height: ForgeLayout.scaledCap(trendPlotSize, base: 150))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: metric)
        .accessibilityChartDescriptor(WeeklyTrendAudioGraph(trends: trends, metric: metric))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(chartSummary)
    }
}

/// `ForgeStatTile` anatomy (Home's lifestyleChip in a well) plus a clamped
/// progress bar and its target. Units stay neutral so the icon carries the
/// domain tint and the value leads. Fills its `ForgeStatGrid` row cleanly.
struct HealthMetricTile: View {
    let icon: String
    let label: String
    let value: String
    var unit: String? = nil
    let target: String
    let progress: Double
    let color: Color
    /// Kept for source compatibility. There is no entrance sweep any more:
    /// `ForgeProgressBar` animates only when the value changes (and never
    /// under Reduce Motion).
    var appeared: Bool = true

    private var percent: Int {
        guard progress.isFinite else { return 0 }
        return (min(1, max(0, progress)) * 100).forgeRoundedInt
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            Image(systemName: icon)
                .forgeIconFont(FDS.Icon.sm, weight: .semibold)
                .foregroundStyle(color)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(value)
                        .font(FDS.TypeScale.Dynamic.headline)
                        .monospacedDigit()
                        .foregroundStyle(Color.textPrimary)
                        .forgeSingleLine()
                        .contentTransition(.numericText())
                    if let unit, !unit.isEmpty {
                        Text(unit)
                            .font(HomeType.label)
                            .foregroundStyle(Color.textTertiary)
                            .lineLimit(1)
                    }
                }
                Text(label)
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                ForgeProgressBar(fraction: progress, tint: color, height: 4)
                Text("/ \(target)")
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .monospacedDigit()
                    .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .forgeWell()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)\(unit.map { " \($0)" } ?? "") of \(target)")
        .accessibilityValue("\(percent) percent")
    }
}

// MARK: - Biometrics Baseline Band & Flat Sparkline

/// Compact Oura-style horizontal personal baseline band with a crisp current-value
/// marker. Only rendered when a real personal baseline exists (>= 3 observed days).
private struct BiometricRangeBand: View {
    let current: Double
    let baseline: BiometricBaseline
    let accent: Color
    let rangeCaption: String

    private var domainMin: Double {
        let span = max(baseline.high - baseline.low, 1)
        return max(0, min(baseline.low, current) - span * 0.45)
    }

    private var domainMax: Double {
        let span = max(baseline.high - baseline.low, 1)
        return max(baseline.high, current) + span * 0.45
    }

    private func position(for value: Double, in width: CGFloat) -> CGFloat {
        let span = max(domainMax - domainMin, 0.0001)
        let frac = min(1, max(0, (value - domainMin) / span))
        return CGFloat(frac) * width
    }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.xs) {
            GeometryReader { geo in
                let w = max(geo.size.width, 1)
                let bandStart = position(for: baseline.low, in: w)
                let bandEnd = position(for: baseline.high, in: w)
                let bandWidth = max(bandEnd - bandStart, 10)
                let markerX = min(max(position(for: current, in: w), 5), w - 5)

                ZStack(alignment: .leading) {
                    Capsule()
                        .fill(Color.white.opacity(0.06))
                        .frame(height: 6)

                    Capsule()
                        .fill(Color.steel.opacity(0.24))
                        .overlay(
                            Capsule().stroke(Color.steel.opacity(0.45), lineWidth: ForgeUX.hairline)
                        )
                        .frame(width: bandWidth, height: 6)
                        .offset(x: bandStart)

                    Circle()
                        .fill(accent)
                        .overlay(Circle().stroke(Color.surface, lineWidth: 1.5))
                        .frame(width: 10, height: 10)
                        .offset(x: markerX - 5)
                }
                .frame(maxHeight: .infinity, alignment: .center)
            }
            .frame(height: 12)
            .accessibilityHidden(true)

            Text(rangeCaption)
                .font(HomeType.micro)
                .monospacedDigit()
                .foregroundStyle(Color.textTertiary)
                .lineLimit(1)
        }
    }
}

fileprivate struct BiometricSparklinePoint: Identifiable {
    let id: Int
    let label: String
    let value: Double
}

private struct BiometricSparklineAudioGraph: AXChartDescriptorRepresentable {
    let title: String
    let unit: String
    let points: [BiometricSparklinePoint]

    func makeChartDescriptor() -> AXChartDescriptor {
        let maxVal = max(points.map(\.value).max() ?? 1, 1)
        var seen = Set<String>()
        let uniqueLabels = points.map(\.label).filter { seen.insert($0).inserted }
        let xAxis = AXCategoricalDataAxisDescriptor(
            title: "Day",
            categoryOrder: uniqueLabels
        )
        let yAxis = AXNumericDataAxisDescriptor(
            title: title,
            range: 0...maxVal,
            gridlinePositions: []
        ) { value in
            "\(value.forgeRoundedInt) \(unit)"
        }
        let series = AXDataSeriesDescriptor(
            name: title,
            isContinuous: true,
            dataPoints: points.map { AXDataPoint(x: $0.label, y: $0.value) }
        )
        return AXChartDescriptor(
            title: "\(title) 7-Day Trend",
            summary: "Seven-day \(title.lowercased()) readings in \(unit).",
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: [series]
        )
    }
}

/// Quiet, flat Swift Charts sparkline (zero gradient, zero glow) with optional
/// shaded personal baseline band and VoiceOver Audio Graph support.
private struct BiometricSparkline: View {
    let title: String
    let unit: String
    let points: [BiometricSparklinePoint]
    let baseline: BiometricBaseline?
    let accent: Color

    var body: some View {
        Chart {
            if let baseline {
                RectangleMark(
                    yStart: .value("Typical low", baseline.low),
                    yEnd: .value("Typical high", baseline.high)
                )
                .foregroundStyle(Color.steel.opacity(0.12))
                .accessibilityHidden(true)
            }
            ForEach(points) { point in
                LineMark(
                    x: .value("Day", point.id),
                    y: .value(title, point.value)
                )
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                .foregroundStyle(accent)
            }
            if let last = points.last {
                PointMark(
                    x: .value("Day", last.id),
                    y: .value(title, last.value)
                )
                .symbolSize(24)
                .foregroundStyle(accent)
            }
        }
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .frame(height: 28)
        .accessibilityChartDescriptor(
            BiometricSparklineAudioGraph(title: title, unit: unit, points: points)
        )
        .accessibilityLabel("\(title) 7-day trend")
    }
}

/// Readiness & biometrics breakdown: eyebrow with the status band, the score
/// ring beside the training call (answer first), then each contributing signal
/// with personal baseline range band and 7-day sparkline where observed data exists.
struct RecoveryMetricsCard: View {
    let stats: DailyHealthStats
    var trends: [WeeklyHealthTrend] = []
    @ScaledMetric(relativeTo: .title3) private var readinessRingSize: CGFloat = 96

    var recoveryScore: Int {
        var score = 0

        // HRV component (40% weight). Clamp the Double first — Int() of a
        // huge finite HRV still traps if min(..., 100) runs after the convert.
        let hrv = stats.hrv.isFinite ? stats.hrv : 0
        let hrvScaled = min(100, max(0, hrv * 1.5)).rounded()
        let hrvScore = hrvScaled.isFinite ? hrvScaled.forgeTruncatedInt : 0
        score += (Double(hrvScore) * 0.4).forgeTruncatedInt

        // Resting HR component (30% weight)
        let resting = stats.restingHeartRate
        let hrScore = resting > 0 && resting.isFinite
            ? max(100 - ((resting - 60) * 2).forgeRoundedInt, 0)
            : 70
        score += (Double(hrScore) * 0.3).forgeTruncatedInt

        // Sleep component (30% weight)
        let sleepHours = stats.sleepHours.isFinite ? stats.sleepHours : 0
        let sleepScore = (min(100, max(0, (sleepHours / 8.0) * 100))).forgeRoundedInt
        score += (Double(sleepScore) * 0.3).forgeTruncatedInt

        return min(score, 100)
    }

    /// Status map: Peak vitality, Good amber, Fair steel, Low calm steel-miss.
    /// Never alert red for a body state.
    var recoveryStatus: (label: String, color: Color) {
        let band = HomeReadinessTokens.band(for: recoveryScore)
        switch band {
        case .peak: return (band.label, Color.vitality)
        case .good: return (band.label, Color.amber)
        case .fair: return (band.label, Color.steel)
        case .low:  return (band.label, ForgeProgressChrome.miss)
        }
    }

    private struct Reading {
        let value: String
        let unit: String?
        let status: String
        let color: Color
        let current: Double?
        let baseline: BiometricBaseline?
        let rangeCaption: String?
        let sparkline: [BiometricSparklinePoint]
    }

    private var isReadyToTrain: Bool { recoveryScore >= 70 }

    private var hrvSeries: [BiometricSparklinePoint] {
        trends.enumerated().compactMap { idx, t in
            guard t.avgHRV > 0 else { return nil }
            return BiometricSparklinePoint(
                id: idx,
                label: t.date.formatted(.dateTime.weekday(.abbreviated)),
                value: t.avgHRV
            )
        }
    }

    private var sleepSeries: [BiometricSparklinePoint] {
        trends.enumerated().compactMap { idx, t in
            guard t.sleepHours > 0 else { return nil }
            return BiometricSparklinePoint(
                id: idx,
                label: t.date.formatted(.dateTime.weekday(.abbreviated)),
                value: t.sleepHours
            )
        }
    }

    private var missingReading: Reading {
        Reading(value: "—", unit: nil, status: "", color: Color.textTertiary, current: nil, baseline: nil, rangeCaption: nil, sparkline: [])
    }

    private var hrvReading: Reading {
        guard stats.hrv > 0 else { return missingReading }
        let baseline = BiometricBaseline.compute(from: hrvSeries.map(\.value))
        let status: String
        let color: Color
        if let baseline {
            if stats.hrv > baseline.high {
                status = "Above typical"
                color = Color.vitality
            } else if stats.hrv < baseline.low {
                status = "Below typical"
                color = ForgeProgressChrome.miss
            } else {
                status = "In range"
                color = Color.steel
            }
        } else {
            if stats.hrv > 50 { status = "In range"; color = Color.vitality }
            else if stats.hrv > 30 { status = "Steady"; color = Color.steel }
            else { status = "Below typical"; color = ForgeProgressChrome.miss }
        }
        let caption = baseline.map { "Typical \(($0.low).forgeRoundedInt)–\(($0.high).forgeRoundedInt) ms" }
        return Reading(
            value: "\(stats.hrv.forgeTruncatedInt)",
            unit: "ms",
            status: status,
            color: color,
            current: stats.hrv,
            baseline: baseline,
            rangeCaption: caption,
            sparkline: hrvSeries.count >= 3 ? hrvSeries : []
        )
    }

    /// Resting Heart Rate currently degrades honestly to a single-reading row
    /// because `WeeklyHealthTrend` does not yet carry a 7-day RHR series.
    private var restingHeartRateReading: Reading {
        guard stats.restingHeartRate > 0 else { return missingReading }
        let status: String
        let color: Color
        if stats.restingHeartRate < 60 {
            status = "In range"
            color = Color.vitality
        } else if stats.restingHeartRate < 70 {
            status = "Steady"
            color = Color.steel
        } else {
            status = "Above typical"
            color = Color.amber
        }
        return Reading(
            value: "\(stats.restingHeartRate.forgeTruncatedInt)",
            unit: "bpm",
            status: status,
            color: color,
            current: stats.restingHeartRate,
            baseline: nil,
            rangeCaption: nil,
            sparkline: []
        )
    }

    private var sleepReading: Reading {
        guard stats.sleepHours > 0 else { return missingReading }
        let baseline = BiometricBaseline.compute(from: sleepSeries.map(\.value))
        let status: String
        let color: Color
        if let baseline {
            if stats.sleepHours > baseline.high {
                status = "Above typical"
                color = Color.vitality
            } else if stats.sleepHours < baseline.low {
                status = "Below typical"
                color = ForgeProgressChrome.miss
            } else {
                status = "In range"
                color = Color.steel
            }
        } else {
            if stats.sleepHours >= 8 { status = "In range"; color = Color.vitality }
            else if stats.sleepHours >= 7 { status = "Steady"; color = Color.steel }
            else { status = "Below typical"; color = ForgeProgressChrome.miss }
        }
        let caption = baseline.map { String(format: "Typical %.1f–%.1f h", $0.low, $0.high) }
        return Reading(
            value: String(format: "%.1f", stats.sleepHours),
            unit: "h",
            status: status,
            color: color,
            current: stats.sleepHours,
            baseline: baseline,
            rangeCaption: caption,
            sparkline: sleepSeries.count >= 3 ? sleepSeries : []
        )
    }

    var body: some View {
        let status = recoveryStatus
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Readiness & Vitals", meta: status.label, metaColor: status.color)
            summary(status)
            Divider().background(Color.white.opacity(0.08))
            metricRows
        }
        .forgeContentCard(tint: .steel)
    }

    /// Ring and training call side by side; stacks at accessibility sizes so
    /// the sentence never squeezes against the ring.
    private func summary(_ status: (label: String, color: Color)) -> some View {
        ForgeAdaptiveStack(spacing: FDS.Spacing.lg, alignment: .center) {
            ForgeProgressRing(
                progress: recoveryScore,
                energy: status.color,
                size: ForgeLayout.scaledCap(readinessRingSize, base: 96),
                stroke: ForgeProgressChrome.compactStroke
            ) {
                Text("\(recoveryScore)")
                    .font(HomeType.metric)
                    .foregroundStyle(Color.textPrimary)
                    .forgeGlanceText()
                    .contentTransition(.numericText())
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Readiness \(recoveryScore), \(status.label)")

            readinessCopy
        }
    }

    private var readinessCopy: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.sm) {
                Image(systemName: isReadyToTrain ? "checkmark.circle.fill" : "leaf.fill")
                    .forgeIconFont(FDS.Icon.sm, weight: .semibold)
                    .foregroundStyle(isReadyToTrain ? Color.vitality : ForgeProgressChrome.miss)
                    .accessibilityHidden(true)
                Text(isReadyToTrain ? "A hard session fits" : "Keep today light")
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
            }
            Text(isReadyToTrain
                 ? "Today can take the work."
                 : "Easy movement, or skip it. The day still counts.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var metricRows: some View {
        let hrv = hrvReading
        let resting = restingHeartRateReading
        let sleep = sleepReading
        return VStack(alignment: .leading, spacing: ForgeLayout.tileGap) {
            RecoveryMetricRow(
                icon: "waveform.path.ecg",
                label: "Heart Rate Variability",
                value: hrv.value,
                unit: hrv.unit,
                status: hrv.status,
                color: hrv.color,
                current: hrv.current,
                baseline: hrv.baseline,
                rangeCaption: hrv.rangeCaption,
                sparkline: hrv.sparkline
            )
            RecoveryMetricRow(
                icon: "heart.fill",
                label: "Resting Heart Rate",
                value: resting.value,
                unit: resting.unit,
                status: resting.status,
                color: resting.color,
                current: resting.current,
                baseline: resting.baseline,
                rangeCaption: resting.rangeCaption,
                sparkline: resting.sparkline
            )
            RecoveryMetricRow(
                icon: "bed.double.fill",
                label: "Sleep Duration",
                value: sleep.value,
                unit: sleep.unit,
                status: sleep.status,
                color: sleep.color,
                current: sleep.current,
                baseline: sleep.baseline,
                rangeCaption: sleep.rangeCaption,
                sparkline: sleep.sparkline
            )
        }
    }
}

/// Biometric signal row inside a calm `forgeWell`: unified stat anatomy
/// (domain icon well, quiet micro label, tabular value with neutral unit, calm
/// status pill) plus an optional personal baseline range band and flat 7-day
/// sparkline when observed series data is available.
struct RecoveryMetricRow: View {
    let icon: String
    let label: String
    let value: String
    var unit: String? = nil
    let status: String
    let color: Color
    fileprivate var current: Double? = nil
    fileprivate var baseline: BiometricBaseline? = nil
    fileprivate var rangeCaption: String? = nil
    fileprivate var sparkline: [BiometricSparklinePoint] = []

    @Environment(\.dynamicTypeSize) private var typeSize

    private var showsChip: Bool { !status.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            HStack(alignment: .center, spacing: ForgeLayout.rowGap) {
                ForgeIconWell(systemImage: icon, tint: color)

                VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                    Text(label)
                        .font(HomeType.micro)
                        .foregroundStyle(Color.textTertiary)
                        .lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                        .minimumScaleFactor(ForgeLayout.labelMinScale)
                    HStack(alignment: .firstTextBaseline, spacing: 3) {
                        Text(value)
                            .font(HomeType.metric)
                            .monospacedDigit()
                            .foregroundStyle(Color.textPrimary)
                            .forgeSingleLine()
                            .contentTransition(.numericText())
                        if let unit, !unit.isEmpty {
                            Text(unit)
                                .font(HomeType.label)
                                .foregroundStyle(Color.textTertiary)
                                .lineLimit(1)
                        }
                    }
                    if showsChip && typeSize.isAccessibilitySize {
                        statusChip
                    }
                }
                .layoutPriority(1)

                Spacer(minLength: FDS.Spacing.sm)

                if showsChip && !typeSize.isAccessibilitySize {
                    statusChip
                }
            }

            if let current, let baseline, let rangeCaption {
                BiometricRangeBand(
                    current: current,
                    baseline: baseline,
                    accent: color,
                    rangeCaption: rangeCaption
                )
            }

            if sparkline.count >= 3 {
                BiometricSparkline(
                    title: label,
                    unit: unit ?? "",
                    points: sparkline,
                    baseline: baseline,
                    accent: color
                )
            }
        }
        .forgeWell()
        .accessibilityElement(children: sparkline.count >= 3 ? .contain : .combine)
    }

    private var statusChip: some View {
        ForgeChip(label: status, energy: color, selected: true)
            .fixedSize()
    }
}

/// Seven concentric pillar arcs around the QoL score, then one full-width
/// contributor row per pillar (Home's metric rows), then ARIA's read.
struct MultiArcQOLCard: View {
    let metrics: LifestyleMetrics
    /// One-shot arc reveal. Reduce Motion ignores this and draws the arcs still.
    @State private var reveal: CGFloat = 0
    /// Decoded once per visit, not on every body pass while the arcs draw.
    @State private var livingSnapshot = QualityOfLifeLivingStore.load()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The arc chart grows a little with Dynamic Type (capped at 1.15x so it
    /// still fits a 375 pt phone inside the card's 20 pt padding).
    @ScaledMetric(relativeTo: .largeTitle) private var qolChartSize: CGFloat = 230

    private typealias PillarArc = (label: String, value: Int, color: Color, radius: CGFloat)

    /// Categorical palette exception (spec §5): the seven pillars must stay
    /// distinct and pink has no token, so the existing literal is declared once.
    private static let pillarPink = Color(hex: "F472B6")
    private static let chartBase: CGFloat = 230
    /// Radii step by 12. A 4 pt stroke keeps air between the rings, and the
    /// inner arc (radius 36) keeps a clear hole for the score.
    private static let arcStroke: CGFloat = 4
    private static let scoreHole: CGFloat = 56

    private var chartSide: CGFloat {
        ForgeLayout.scaledCap(qolChartSize, base: MultiArcQOLCard.chartBase, maxGrowth: 1.15)
    }

    /// Pillar order matches the arcs. The living snapshot wins; otherwise the
    /// card projects the metrics it already has.
    private func pillarArcs(_ snap: QualityOfLifeLivingStore.Snapshot?) -> [PillarArc] {
        let colors: [Color] = [
            Color.aurora, Color.success, Color.amber,
            Color.steel, Color.ember, Color.indigo, MultiArcQOLCard.pillarPink,
        ]
        let radii: [CGFloat] = [108, 96, 84, 72, 60, 48, 36]
        return QualityOfLifePillar.allCases.enumerated().map { index, pillar in
            let value = snap?.pillarScores[pillar.rawValue]
                ?? legacyProjection(for: pillar)
            return (pillar.title, value, colors[index % colors.count], radii[index % radii.count])
        }
    }

    private func arcFraction(_ value: Int) -> CGFloat {
        CGFloat(max(0, min(100, value))) / 100
    }

    /// Legacy pillar inputs, so a same-score pillar change still reloads the snapshot.
    private var snapshotToken: String {
        "\(metrics.qualityOfLifeScore)|\(metrics.sleepQuality)|\(metrics.physicalHealth)|\(metrics.nutritionScore)|\(metrics.energyLevels)|\(metrics.mentalWellbeing)"
    }

    /// Status map (spec §5), applied locally so the model stays untouched:
    /// thriving vitality, steady steel, strained amber, depleted steel-miss.
    private func bandTone(_ band: QualityOfLifeBand) -> Color {
        switch band {
        case .thriving: return Color.vitality
        case .steady: return Color.steel
        case .strained: return Color.amber
        case .depleted: return ForgeProgressChrome.miss
        }
    }

    private func hasInsights(_ snap: QualityOfLifeLivingStore.Snapshot) -> Bool {
        !snap.drivers.isEmpty || !snap.missingPillars.isEmpty || !snap.coaching.isEmpty
    }

    private func legacyProjection(for pillar: QualityOfLifePillar) -> Int {
        switch pillar {
        case .sleep: return metrics.sleepQuality
        case .activity: return metrics.physicalHealth
        case .nutrition: return metrics.nutritionScore
        case .hydration: return metrics.physicalHealth
        case .vitals: return metrics.energyLevels
        case .mind: return metrics.mentalWellbeing
        case .social: return metrics.mentalWellbeing
        }
    }

    var body: some View {
        let snap = livingSnapshot
        let arcs = pillarArcs(snap)
        let band = snap?.qualityBand ?? QualityOfLifeBand(score: metrics.qualityOfLifeScore)
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Quality of Life", meta: band.label, metaColor: bandTone(band))

            arcChart(arcs, band: band)

            // One full-width contributor row per pillar, same order and colors
            // as the arcs. Stacked at Home's 2 pt, never in two columns.
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                ForEach(Array(arcs.enumerated()), id: \.offset) { _, arc in
                    ArcLegendItem(label: arc.label, value: arc.value, color: arc.color)
                }
            }

            if let snap, hasInsights(snap) {
                insights(snap, band: band)
            }
        }
        .forgeContentCard(tint: .vitality)
        .onAppear {
            livingSnapshot = QualityOfLifeLivingStore.load()
            if reduceMotion {
                reveal = 1
                return
            }
            guard reveal == 0 else { return }
            withAnimation(.easeOut(duration: 0.35)) { reveal = 1 }
        }
        .onChange(of: snapshotToken) { _, _ in
            livingSnapshot = QualityOfLifeLivingStore.load()
        }
    }

    /// One canvas draws every pillar arc. Reduce Motion paints them complete.
    /// Otherwise a single reveal sweeps them, instead of fourteen shape layers.
    private func arcChart(_ arcs: [PillarArc], band: QualityOfLifeBand) -> some View {
        let unit = chartSide / MultiArcQOLCard.chartBase
        let lineWidth = MultiArcQOLCard.arcStroke * unit
        let drawn = reduceMotion ? CGFloat(1) : reveal
        return VStack(spacing: ForgeLayout.pairGap) {
            ZStack {
                Canvas(rendersAsynchronously: true) { context, size in
                    let center = CGPoint(x: size.width / 2, y: size.height / 2)
                    for arc in arcs {
                        let radius = arc.radius * unit
                        let track = Path(ellipseIn: CGRect(
                            x: center.x - radius,
                            y: center.y - radius,
                            width: radius * 2,
                            height: radius * 2
                        ))
                        context.stroke(
                            track,
                            with: .color(Color.white.opacity(0.06)),
                            lineWidth: lineWidth
                        )
                        let fraction = arcFraction(arc.value) * drawn
                        guard fraction > 0.001 else { continue }
                        var sweep = Path()
                        sweep.addArc(
                            center: center,
                            radius: radius,
                            startAngle: .degrees(-90),
                            endAngle: .degrees(-90 + 360 * fraction),
                            clockwise: false
                        )
                        context.stroke(
                            sweep,
                            with: .color(arc.color),
                            style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                        )
                    }
                }
                .frame(width: chartSide, height: chartSide)

                centerScore(maxWidth: MultiArcQOLCard.scoreHole * unit)
            }
            .frame(width: chartSide, height: chartSide)

            // At accessibility sizes the meta label moves under the chart so
            // the score keeps the whole hole.
            if typeSize.isAccessibilitySize {
                qolLabel
            }
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Quality of life \(metrics.qualityOfLifeScore), \(band.label)")
    }

    private func centerScore(maxWidth: CGFloat) -> some View {
        VStack(spacing: ForgeLayout.labelValueGap) {
            Text("\(metrics.qualityOfLifeScore)")
                .font(HomeType.heroScore)
                .foregroundStyle(Color.textPrimary)
                .forgeGlanceText()
                .contentTransition(.numericText())
            if !typeSize.isAccessibilitySize {
                qolLabel
            }
        }
        .frame(maxWidth: maxWidth)
    }

    private var qolLabel: some View {
        Text("QOL")
            .font(HomeType.micro)
            .foregroundStyle(Color.textTertiary)
            .tracking(1.4)
            .lineLimit(1)
    }

    private func insights(_ snap: QualityOfLifeLivingStore.Snapshot, band: QualityOfLifeBand) -> some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            if !snap.drivers.isEmpty {
                Text(band == .thriving
                     ? "Holding you up: \(snap.drivers.joined(separator: " · "))"
                     : "Pulling the grade: \(snap.drivers.joined(separator: " · "))")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
            if !snap.missingPillars.isEmpty {
                Text("Still unmeasured: \(snap.missingPillars.prefix(3).joined(separator: ", "))")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }
            if !snap.coaching.isEmpty {
                Text(snap.coaching)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// One QoL pillar as Home's contributor row (`ForgeMetricRow`): a 2 x 16
/// tint bar in the pillar's arc color, the name, and the score. Stack a
/// group of them at `ForgeLayout.labelValueGap`.
struct ArcLegendItem: View {
    let label: String
    let value: Int
    let color: Color

    var body: some View {
        ForgeMetricRow(label: label, value: "\(value)", tint: color)
    }
}

enum AgingVendorStore {
    static var ages: [AgingVendorAge] = []

    static func replaceAll(_ incoming: [AgingVendorAge]) {
        ages = incoming
    }

    static func ingest(metricType: String, years: Double, source: String, confidence: Double = 0.85) {
        guard let age = AgingVendorAge(metricType: metricType, years: years, source: source, confidence: confidence) else {
            return
        }
        ages.removeAll { $0.kind == age.kind && $0.source.caseInsensitiveCompare(age.source) == .orderedSame }
        ages.append(age)
    }

    static func ingest(metrics: [CloudHealthMetric]) {
        for metric in metrics {
            ingest(metricType: metric.metricType, years: metric.value, source: metric.source)
        }
    }
}

enum AgingBridge {
    static func snapshot(
        age: Int?,
        sexFemale: Bool?,
        stats: DailyHealthStats?,
        vendorAges: [AgingVendorAge]? = nil
    ) -> AgingSnapshot {
        AgingSnapshot.evaluate(
            chronologicalAge: age.map(Double.init),
            sexFemale: sexFemale,
            vo2Max: stats.flatMap { $0.vo2Max > 0 ? $0.vo2Max : nil },
            hrv: stats.flatMap { $0.hrv > 0 ? $0.hrv : nil },
            restingHR: stats.flatMap { $0.restingHeartRate > 0 ? $0.restingHeartRate : nil },
            sleepHours: stats.flatMap { $0.sleepHours > 0 ? $0.sleepHours : nil },
            vendorAges: vendorAges ?? AgingVendorStore.ages
        )
    }

    @MainActor
    static func snapshot(store: AppStore) -> AgingSnapshot {
        let stats = HealthKitManager.shared.todayStats
        let sleepHours = stats.flatMap { $0.sleepHours > 0 ? $0.sleepHours : nil }
            ?? (store.health.dailyMetrics.totalSleep > 0 ? Double(store.health.dailyMetrics.totalSleep) / 60.0 : nil)
        let sexFemale: Bool? = {
            guard let sex = store.profile.userProfile.biologicalSex else { return nil }
            switch sex {
            case .female: return true
            case .male: return false
            case .intersex, .preferNotToSay: return nil
            }
        }()
        return AgingSnapshot.evaluate(
            chronologicalAge: store.profile.userProfile.age.map(Double.init),
            sexFemale: sexFemale,
            vo2Max: stats.flatMap { $0.vo2Max > 0 ? $0.vo2Max : nil },
            hrv: stats.flatMap { $0.hrv > 0 ? $0.hrv : nil }
                ?? (store.health.dailyMetrics.hrv > 0 ? Double(store.health.dailyMetrics.hrv) : nil),
            restingHR: stats.flatMap { $0.restingHeartRate > 0 ? $0.restingHeartRate : nil }
                ?? (store.health.dailyMetrics.restingHR > 0 ? Double(store.health.dailyMetrics.restingHR) : nil),
            sleepHours: sleepHours,
            vendorAges: AgingVendorStore.ages
        )
    }
}

/// A content card (not a plate): eyebrow, the two ages and their bar, the
/// one-breath sentence, then everything else behind a "Details" disclosure.
/// Four blocks at most; nothing is removed, only folded.
struct BiologicalAgeCard: View {
    let snapshot: AgingSnapshot
    @State private var showDetails = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            header

            if snapshot.showsOnTrain {
                ageBlock

                if !snapshot.oneBreathLine.isEmpty {
                    Text(snapshot.oneBreathLine)
                        .font(ForgeType.title)
                        .foregroundStyle(Color.textPrimary)
                        .forgeWrapping()
                        .accessibilityAddTraits(.isHeader)
                }

                detailsDisclosure
            } else {
                missingAgeNote
            }
        }
        .forgeContentCard(tint: .aurora)
        // The card now holds a button (Details), so it contains its children
        // instead of combining them; the summary stays as the container label.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibilityLine)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            ForgeCardHeader("Heart")
            Text("One sentence from the signals Forge already has")
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
    }

    /// Calendar and training age as stat pairs (value over a sentence-case
    /// label), with the comparison bar beneath.
    private var ageBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            HStack(alignment: .firstTextBaseline, spacing: FDS.Spacing.lg) {
                ageColumn(title: "Calendar", value: snapshot.chronologicalAge)
                Image(systemName: "arrow.left.arrow.right")
                    .forgeIconFont(FDS.Icon.sm, weight: .bold)
                    .foregroundStyle(Color.textMuted)
                    .accessibilityHidden(true)
                ageColumn(
                    title: "Training",
                    value: snapshot.confidence > 0.25 ? snapshot.biologicalAge : nil,
                    emphasis: true
                )
                Spacer(minLength: 0)
            }

            if snapshot.hasComparison, snapshot.confidence > 0.25 {
                // Decorative: the two ages above carry the same comparison.
                ForgeProgressBar(fraction: Double(barFraction), tint: tone, height: 8)
                    .accessibilityHidden(true)
            }
        }
    }

    private var detailsDisclosure: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeTextLink(title: "Details", accent: .aurora, expanded: showDetails) {
                if reduceMotion {
                    showDetails.toggle()
                } else {
                    withForgeMotion(ForgeMotion.smooth) { showDetails.toggle() }
                }
            }

            if showDetails {
                // The toggle is unanimated under Reduce Motion, so this
                // transition only plays when motion is allowed.
                detailsContent
                    .forgeTransition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
            }
        }
    }

    private var detailsContent: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            if !snapshot.comparisonLine.isEmpty {
                Text(snapshot.comparisonLine)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textPrimary)
                    .forgeWrapping()
            }

            FourBulletList(bullets: TranslationCatalog.heart.bullets)

            if !snapshot.trainingHint.isEmpty {
                Text(snapshot.trainingHint)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }

            if AgingNorms.webConfirmed {
                Text("Cardio norms confirmed from a public fitness page.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textTertiary)
                    .forgeWrapping()
            }

            if !snapshot.components.isEmpty {
                componentRows
            }

            Text("Lifestyle estimate from the signals Forge already has — not a medical biological age.")
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Two-line rows (name over source) with the age trailing, grouped in a
    /// well so they read as one nested list.
    private var componentRows: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
            ForEach(Array(snapshot.components.prefix(4).enumerated()), id: \.offset) { _, component in
                componentRow(component)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
    }

    private func componentRow(_ component: AgingComponent) -> some View {
        HStack(alignment: .center, spacing: ForgeLayout.rowGap) {
            VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
                Text(component.name)
                    .font(HomeType.status)
                    .foregroundStyle(Color.textPrimary)
                    .lineLimit(2)
                Text(component.source)
                    .font(HomeType.micro)
                    .foregroundStyle(Color.textTertiary)
                    .lineLimit(2)
            }
            .layoutPriority(1)
            Spacer(minLength: FDS.Spacing.sm)
            Text("\(component.years.forgeRoundedInt)")
                .font(HomeType.metric)
                .foregroundStyle(Color.textPrimary)
                .forgeSingleLine()
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }

    /// No age yet: Home's in-card empty anatomy (icon well plus a sentence).
    private var missingAgeNote: some View {
        HStack(alignment: .top, spacing: ForgeLayout.rowGap) {
            ForgeIconWell(systemImage: "clock.arrow.2.circlepath", tint: tone)
            Text("Add your age in You, then ARIA can compare calendar age with training age from VO₂, HRV, resting heart rate, and sleep.")
                .font(HomeType.body)
                .foregroundStyle(Color.textSecondary)
                .forgeWrapping()
            Spacer(minLength: 0)
        }
    }

    private var accessibilityLine: String {
        if !snapshot.oneBreathLine.isEmpty { return snapshot.oneBreathLine }
        if !snapshot.comparisonLine.isEmpty { return snapshot.comparisonLine }
        return "Training age unavailable"
    }

    /// Status map (spec §5): younger is a positive state, older a
    /// fair/warning-level metric, matched or unknown stays the card's aurora.
    private var tone: Color {
        switch snapshot.state {
        case .younger: return Color.vitality
        case .older: return Color.amber
        case .matched, .unknown: return Color.aurora
        }
    }

    private var barFraction: CGFloat {
        guard let chrono = snapshot.chronologicalAge, let bio = snapshot.biologicalAge, chrono > 0 else { return 0.5 }
        return CGFloat(min(1.0, max(0.15, bio / max(chrono, bio))))
    }

    private func ageColumn(title: String, value: Double?, emphasis: Bool = false) -> some View {
        let text = value.map { "\(($0).forgeRoundedInt)" } ?? "—"
        return VStack(alignment: .leading, spacing: ForgeLayout.labelValueGap) {
            Text(text)
                .font(emphasis ? HomeType.heroScore : HomeType.metric)
                .foregroundStyle(emphasis ? tone : Color.textPrimary)
                .forgeSingleLine()
                .contentTransition(.numericText())
            Text(title)
                .font(HomeType.micro)
                .foregroundStyle(Color.textTertiary)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
        }
        .layoutPriority(1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(title) \(text)")
    }
}

/// Up to four bulleted sentences (`ForgeBulletRow`: body text, the bullet on
/// the first baseline, wrapping instead of truncating).
struct FourBulletList: View {
    let bullets: [String]

    var body: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            ForEach(bullets, id: \.self) { bullet in
                ForgeBulletRow(text: bullet)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct MetabolicTranslationCard: View {
    let mealsLogged: Int
    let glucoseMgDl: Double?
    var storyLine: String = ""
    /// Apple Watch-derived hints, each labeled as an estimate. Empty when a
    /// CGM is connected (glucose is the source of truth) or the toggle is off.
    var watchLines: [String] = []
    var onDevices: () -> Void = {}

    /// Four blocks: eyebrow with today's lead facts, what Forge reads, the
    /// watch estimate (in a well, so estimates stay visibly apart from
    /// measurements), and the devices link as the card footer.
    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            leadBlock

            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                FourBulletList(bullets: TranslationCatalog.metabolic.bullets)
                if let note = TranslationCatalog.metabolic.accessoryNote {
                    Text(note)
                        .font(HomeType.body)
                        .foregroundStyle(Color.textTertiary)
                        .forgeWrapping()
                }
            }

            if !watchLines.isEmpty {
                watchEstimate
            }

            ForgeTextLink(
                title: glucoseMgDl == nil ? "Connect a CGM in Devices" : "Devices",
                accent: .ember,
                action: onDevices
            )
            .accessibilityHint("Opens the device library")
        }
        .forgeContentCard(tint: .amber)
        // Contains (not combines) so the bullets and the Devices link stay
        // reachable; the glucose line remains the container's label.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(glucoseLine)
    }

    private var leadBlock: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            ForgeCardHeader(TranslationCatalog.metabolic.title)
            Text(glucoseLine)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .forgeWrapping()
            if mealsLogged > 0 {
                Text(mealsLogged == 1 ? "1 meal logged today." : "\(mealsLogged) meals logged today.")
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .forgeWrapping()
            }
        }
    }

    private var watchEstimate: some View {
        VStack(alignment: .leading, spacing: FDS.Spacing.sm) {
            // `forgeSectionLabel` uppercases through `.textCase`, so the
            // eyebrow renders exactly as before.
            Text("Estimated from Apple Watch")
                .forgeSectionLabel(tint: Color.textTertiary)
                .forgeSingleLine(minScale: ForgeLayout.labelMinScale)
                .accessibilityAddTraits(.isHeader)
            ForEach(watchLines, id: \.self) { line in
                ForgeBulletRow(text: line)
            }
            Text("Estimates, not measurements — not medical advice.")
                .font(HomeType.body)
                .foregroundStyle(Color.textTertiary)
                .forgeWrapping()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .forgeWell()
    }

    private var glucoseLine: String {
        if !storyLine.isEmpty { return storyLine }
        if let glucoseMgDl {
            return "Latest glucose · \(glucoseMgDl.forgeRoundedInt) mg/dL"
        }
        return "Glucose from a CGM — sold separately"
    }
}

