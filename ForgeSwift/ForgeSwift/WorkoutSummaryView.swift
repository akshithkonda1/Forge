import SwiftUI
import ForgeCore

struct WorkoutSummaryView: View {
    let data: WorkoutSummaryData
    var measurementSystem: MeasurementSystem = .imperial
    var onSendToAria: (() -> Void)? = nil
    let onDismiss: () -> Void
    @State private var showDashboard = false
    @State private var celebrate = false
    @State private var showCooldown = false
    @ScaledMetric(relativeTo: .largeTitle) private var scoreRingSize: CGFloat = 180
    @Environment(\.dynamicTypeSize) private var typeSize

    private var workoutScore: Int {
        var s = 60
        if data.personalRecords.count > 0 { s += min(20, data.personalRecords.count * 7) }
        if data.avgRPE >= 6 && data.avgRPE <= 8.5 { s += 10 }
        if data.minO2 >= 95 { s += 5 }
        if data.totalSets >= 12 { s += 5 }
        return min(100, s)
    }
    private var scoreLabel: String {
        switch workoutScore { case 90...: return "Elite"; case 80...: return "Excellent"; case 70...: return "Strong"; case 60...: return "Solid"; default: return "Good" }
    }
    private var scoreColor: Color { HomeReadiness.color(workoutScore) }

    var body: some View {
        summaryScroll
            .fullScreenCover(isPresented: $showCooldown) {
                WarmUpView(moves: cooldownMoves, style: .cooldown) { showCooldown = false }
            }
    }

    private var cooldownMoves: [WarmUpPlan.Move] {
        let loads: [(area: WarmUpPlan.Area, load: Double)] = data.muscleVolume.compactMap { key, load in
            TargetMuscle(rawValue: key).map { (area: WarmUpPreference.area(for: $0), load: load) }
        }
        return CooldownPlan.make(loads: loads.sorted { $0.load != $1.load ? $0.load > $1.load : $0.area.rawValue < $1.area.rawValue })
    }

    private var cooldownButton: some View {
        ForgeSecondaryButton(title: "Cool down (2 min)", icon: "wind", accent: .steel) {
            showCooldown = true
        }
        .accessibilityHint("A few easy holds for the muscles you worked. Skip any time.")
    }

    private var summaryScroll: some View {
        ScrollView(showsIndicators: false) {
            VStack(spacing: ForgeLayout.sectionGap) {
                heroPlate
                statsBlock
                cooldownButton
                if !data.personalRecords.isEmpty {
                    personalRecordsCard
                        .forgeScrollDepth()
                }
                if !muscleShares.isEmpty {
                    muscleBalanceCard
                        .forgeScrollDepth()
                }
                if !data.hrHistory.isEmpty {
                    HRSparklineCard(hrHistory: data.hrHistory, peakHR: data.peakHR, avgHR: data.avgHR)
                        .forgeScrollDepth()
                }
                ZoneBreakdownCard(hrHistory: data.hrHistory)
                    .forgeScrollDepth()
                dashboardRow
                    .forgeScrollDepth()
                actionButtons
            }
            .forgeScreenInsets(top: FDS.Spacing.xl)
        }
        .forgeScreenBackground(accent: .ember)
        .sheet(isPresented: $showDashboard) { ARIADashboardView(snapshot: data.ariaSnapshot, isPreWorkout: false) }
        .onAppear { celebrate = true }
        // The workout is logged: one success, the moment the summary lands.
        .forgeHaptic(.success, trigger: celebrate)
    }

    // MARK: - Hero

    private var heroPlate: some View {
        VStack(spacing: ForgeLayout.heroGap) {
            scoreRing
            if typeSize.isAccessibilitySize {
                Text(scoreLabel)
                    .forgeSectionLabel(tint: scoreColor)
                    .multilineTextAlignment(.center)
            }
            heroTitleBlock
            if !data.personalRecords.isEmpty || data.readiness > 0 || !data.autoRegLog.isEmpty {
                ForgeFlowLayout(spacing: ForgeLayout.chipGap, lineSpacing: ForgeLayout.chipGap, alignment: .center) {
                    if !data.personalRecords.isEmpty {
                        ForgeVibeChip(label: prCountLabel, energy: .amber)
                    }
                    if data.readiness > 0 {
                        ForgeVibeChip(label: "Readiness \(data.readiness)", energy: HomeReadiness.color(data.readiness))
                    }
                    if !data.autoRegLog.isEmpty {
                        ForgeChip(label: "\(data.autoRegLog.count) ARIA call\(data.autoRegLog.count == 1 ? "" : "s")", icon: "sparkles")
                    }
                }
            }
        }
        .frame(maxWidth: .infinity)
        .forgeContentCard()
        .accessibilityElement(children: .contain)
    }

    private var scoreRing: some View {
        let ringSize = ForgeLayout.scaledCap(scoreRingSize, base: 180)
        return ForgeProgressRing(progress: workoutScore, energy: scoreColor, size: ringSize, eventGlow: celebrate) {
            VStack(spacing: ForgeLayout.labelValueGap) {
                Text("\(workoutScore)")
                    .font(HomeType.heroScore)
                    .foregroundStyle(Color.textPrimary)
                    .contentTransition(.numericText())
                    .forgeGlanceText()
                if !typeSize.isAccessibilitySize {
                    Text(scoreLabel)
                        .forgeSectionLabel(tint: scoreColor)
                        .forgeGlanceText()
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Workout score \(workoutScore) out of 100, \(scoreLabel)")
    }

    private var heroTitleBlock: some View {
        VStack(spacing: ForgeLayout.pairGap) {
            Text("Workout Complete")
                .font(FDS.TypeScale.Dynamic.pageTitle)
                .foregroundStyle(Color.textPrimary)
                .multilineTextAlignment(.center)
                .forgeWrapping()
                .accessibilityAddTraits(.isHeader)
            if !data.workoutName.isEmpty {
                Text(data.workoutName)
                    .font(HomeType.body)
                    .foregroundStyle(Color.textSecondary)
                    .multilineTextAlignment(.center)
                    .forgeWrapping()
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var prCountLabel: String {
        "\(data.personalRecords.count) PR\(data.personalRecords.count == 1 ? "" : "s")"
    }

    // MARK: - Stats

    private var statsBlock: some View {
        VStack(spacing: ForgeLayout.sectionGap) {
            ForgeStatGrid(columns: 3) {
                ForgeStatTile(label: "Duration", value: formatDuration(data.duration), energy: .ember, icon: "clock.fill")
                let volumeDisplay = data.totalVolume > 0
                    ? "\(TrainingWeight.volume(data.totalVolume, measurementSystem)) \(TrainingWeight.unit(measurementSystem))"
                    : "—"
                ForgeStatTile(label: "Volume", value: volumeDisplay, energy: .steel, icon: "scalemass.fill")
                ForgeStatTile(label: "Sets", value: "\(data.totalSets)", energy: .vitality, icon: "repeat")
            }
            VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
                ForgeCardHeader("Also logged")
                ForgeStatGrid(columns: 3) {
                    ForgeStatTile(label: "Avg HR", value: measured(data.avgHR), unit: data.avgHR > 0 ? "bpm" : nil, energy: .steel, icon: "waveform.path.ecg")
                    ForgeStatTile(label: "Peak HR", value: measured(data.peakHR), unit: data.peakHR > 0 ? "bpm" : nil, energy: .ember, icon: "heart.fill")
                    ForgeStatTile(label: "Kcal", value: "\(data.caloriesBurned)", energy: .ember, icon: "flame.fill")
                    ForgeStatTile(label: "Reps", value: "\(data.totalReps)", energy: .amber, icon: "hand.raised.fill")
                    ForgeStatTile(label: "Avg RPE", value: data.avgRPE > 0 ? String(format: "%.1f", data.avgRPE) : "—", energy: rpeColor(data.avgRPE), icon: "bolt.fill")
                    ForgeStatTile(label: "Exercises", value: "\(data.exercisesCompleted)", energy: .ember, icon: "dumbbell.fill")
                    if data.minO2 > 0 {
                        ForgeStatTile(label: "Min O₂", value: measured(data.minO2, suffix: "%"), energy: o2Color, icon: "lungs.fill")
                    }
                }
            }
            .forgeContentCard()
        }
    }

    private var o2Color: Color {
        if data.minO2 > 0 && data.minO2 < 94 { return ForgeProgressChrome.miss }
        return ForgeProgressChrome.plate
    }

    /// A zero from the session means "not measured", so it reads as a dash.
    private func measured(_ value: Int, suffix: String = "") -> String {
        value > 0 ? "\(value)\(suffix)" : "—"
    }

    // MARK: - Muscle balance

    private var muscleShares: [(muscle: TargetMuscle, fraction: Double)] {
        let pairs: [(TargetMuscle, Double)] = data.muscleVolume.compactMap { key, value in
            guard value > 0, let muscle = TargetMuscle(rawValue: key) else { return nil }
            return (muscle, value)
        }
        let total = pairs.reduce(0) { $0 + $1.1 }
        guard total > 0 else { return [] }
        return pairs
            .sorted { $0.1 > $1.1 }
            .prefix(5)
            .map { ($0.0, $0.1 / total) }
    }

    private var muscleBalanceCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Muscles trained", meta: "Share of load")
            VStack(alignment: .leading, spacing: ForgeLayout.rowGap) {
                ForEach(muscleShares, id: \.muscle) { item in
                    let pct = Int((item.fraction * 100).rounded())
                    VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
                        HStack(spacing: FDS.Spacing.sm) {
                            Text(item.muscle.label)
                                .font(HomeType.label)
                                .foregroundStyle(Color.textPrimary)
                            Spacer(minLength: FDS.Spacing.sm)
                            Text("\(pct)%")
                                .font(HomeType.micro)
                                .monospacedDigit()
                                .foregroundStyle(Color.textSecondary)
                        }
                        ForgeProgressBar(fraction: item.fraction, tint: item.muscle.accent, height: 6)
                            .accessibilityHidden(true)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("\(item.muscle.label), \(pct) percent of session load")
                }
            }
        }
        .forgeContentCard(tint: .steel)
    }

    // MARK: - Personal records

    private var personalRecordsCard: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader(title: "Personal Records", tint: .amber) {
                Image(systemName: "crown.fill")
                    .font(.system(size: FDS.Icon.sm, weight: .semibold))
                    .foregroundStyle(Color.amber)
                    .accessibilityHidden(true)
            }
            VStack(spacing: ForgeLayout.rowGap) {
                ForEach(data.personalRecords, id: \.self) { pr in
                    personalRecordRow(pr)
                }
            }
        }
        .forgeContentCard(accent: .amber)
    }

    private func personalRecordRow(_ pr: String) -> some View {
        ForgeAdaptiveStack(spacing: ForgeLayout.rowGap) {
            Text(pr)
                .font(HomeType.status)
                .foregroundStyle(Color.textPrimary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
            ForgeVibeChip(label: "New PR", energy: .amber)
        }
        .padding(.vertical, ForgeLayout.rowVerticalPadding)
        .frame(minHeight: ForgeUX.minTap)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(pr), new personal record")
    }

    // MARK: - ARIA dashboard

    private var dashboardRow: some View {
        Button {
            ForgeHaptics.play(.selection)
            showDashboard = true
        } label: {
            ForgeListRow(
                icon: "brain.head.profile",
                iconColor: .ember,
                title: "Open ARIA Dashboard",
                subtitle: "Muscle balance, auto-reg log & how to improve",
                showChevron: true
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(ForgePressStyle(scale: 0.985))
        .forgeContentCard(tint: .ember)
        .accessibilityLabel("Open ARIA Dashboard")
        .accessibilityHint("Shows muscle balance, the auto-regulation log and how to improve")
    }

    // MARK: - Actions

    private var actionButtons: some View {
        VStack(spacing: ForgeLayout.tileGap) {
            ForgePrimaryButton(title: "Done", icon: "checkmark", accent: .ember, action: onDismiss)
            ForgeSecondaryButton(title: "Send to ARIA", icon: "paperplane.fill", accent: .ember) {
                if let onSendToAria {
                    onSendToAria()
                } else {
                    showDashboard = true
                }
            }
        }
    }

    private func rpeColor(_ rpe: Double) -> Color {
        if rpe <= 0 { return .textMuted }
        if rpe <= 4 { return .vitality }
        if rpe <= 7 { return .amber }
        return ForgeProgressChrome.miss
    }
    private func formatDuration(_ s: Int) -> String { let m = s / 60; let sec = s % 60; return m > 0 ? "\(m)m \(sec)s" : "\(sec)s" }
}

// MARK: - Heart-rate zones

private struct SummaryHRZone {
    let name: String
    let subtitle: String
    let color: Color
    let range: ClosedRange<Int>
}

private enum SummaryHRZones {
    static let all: [SummaryHRZone] = [
        SummaryHRZone(name: "Z1", subtitle: "Recovery", color: ForgeProgressChrome.plate, range: 100...114),
        SummaryHRZone(name: "Z2", subtitle: "Aerobic", color: Color.vitality, range: 115...133),
        SummaryHRZone(name: "Z3", subtitle: "Tempo", color: Color.amber, range: 134...152),
        SummaryHRZone(name: "Z4", subtitle: "Threshold", color: Color.ember, range: 153...171),
        SummaryHRZone(name: "Z5", subtitle: "Peak", color: Color.emberDark, range: 172...220),
    ]
}

private struct SummaryZoneBar {
    let zone: String
    let subtitle: String
    let color: Color
    var count: Int = 0
}

private struct ZoneStackedBar: View {
    let bars: [SummaryZoneBar]
    let total: Int

    var body: some View {
        let segmentGap: CGFloat = 2
        let active = bars.filter { $0.count > 0 }
        GeometryReader { geo in
            let usable = max(0, geo.size.width - segmentGap * CGFloat(max(0, active.count - 1)))
            HStack(spacing: segmentGap) {
                ForEach(active, id: \.zone) { bar in
                    Rectangle()
                        .fill(bar.color)
                        .frame(width: usable * CGFloat(bar.count) / CGFloat(max(1, total)))
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 10)
        .accessibilityHidden(true)
    }
}

private struct ZoneBreakdownCard: View {
    let hrHistory: [Int]

    private var zoneBars: [SummaryZoneBar] {
        var bars = SummaryHRZones.all.map { SummaryZoneBar(zone: $0.name, subtitle: $0.subtitle, color: $0.color) }
        for hr in hrHistory {
            for i in SummaryHRZones.all.indices where SummaryHRZones.all[i].range.contains(hr) {
                bars[i].count += 1
            }
        }
        return bars
    }

    var body: some View {
        let bars = zoneBars
        let total = bars.reduce(0) { $0 + $1.count }
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            header
            if hrHistory.isEmpty {
                ForgeEmptyNote(
                    title: "No heart-rate data this session",
                    message: "Wear your Watch next time.",
                    systemImage: "applewatch",
                    tint: .steel
                )
            } else {
                ZoneStackedBar(bars: bars, total: total)
                VStack(spacing: ForgeLayout.rowGap) {
                    ForEach(bars, id: \.zone) { bar in
                        zoneRow(bar, total: total)
                    }
                }
            }
        }
        .forgeContentCard(tint: .ember)
    }

    @ViewBuilder
    private var header: some View {
        if hrHistory.isEmpty {
            ForgeCardHeader("Heart Rate Zones")
        } else {
            ForgeCardHeader("Heart Rate Zones", meta: "\(hrHistory.count) samples")
        }
    }

    private func zoneRow(_ bar: SummaryZoneBar, total: Int) -> some View {
        let time = zoneTime(bar.count)
        let fraction = total > 0 ? Double(bar.count) / Double(total) : 0
        let percent = Int((fraction * 100).rounded())
        return VStack(alignment: .leading, spacing: ForgeLayout.pairGap) {
            ForgeMetricRow(
                label: "\(bar.zone) · \(bar.subtitle)",
                value: time.value,
                unit: time.unit,
                tint: bar.color,
                detail: "\(percent)%"
            )
            ForgeProgressBar(fraction: fraction, tint: bar.color, height: 4)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(bar.zone) \(bar.subtitle), \(time.value) \(time.unit), \(percent) percent")
    }

    /// Samples arrive every 2 seconds.
    private func zoneTime(_ count: Int) -> (value: String, unit: String) {
        let secs = count * 2
        return secs < 60 ? ("\(secs)", "s") : ("\(secs / 60)", "m")
    }
}

// MARK: - Heart-rate line

private struct HRSparklineCard: View {
    let hrHistory: [Int]
    let peakHR: Int
    let avgHR:  Int

    private var smoothed: [Int] {
        guard hrHistory.count > 4 else { return hrHistory }
        let step = max(1, hrHistory.count / 60)
        return stride(from: 0, to: hrHistory.count, by: step).map { hrHistory[$0] }
    }

    private var minHR: Int { hrHistory.min() ?? 0 }

    private var chartSummary: String {
        "Heart rate over the session. Peak \(peakHR) beats per minute, average \(avgHR)."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ForgeLayout.blockGap) {
            ForgeCardHeader("Heart Rate", meta: minHR > 0 && peakHR > 0 ? "\(minHR)–\(peakHR) bpm" : "")
            VStack(spacing: ForgeLayout.labelValueGap) {
                ForgeMetricRow(label: "Peak", value: peakHR > 0 ? "\(peakHR)" : "—", unit: peakHR > 0 ? "bpm" : nil, tint: .ember)
                ForgeMetricRow(label: "Avg", value: avgHR > 0 ? "\(avgHR)" : "—", unit: avgHR > 0 ? "bpm" : nil, tint: .steel)
            }
            chart
                .frame(height: 96)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(chartSummary)
        }
        .forgeContentCard(tint: .ember)
    }

    private var chart: some View {
        Canvas { ctx, size in
            let pts = smoothed
            guard pts.count > 1 else { return }
            let minV = Double(pts.min() ?? 60); let maxV = Double(pts.max() ?? 200); let rng = max(maxV - minV, 1)
            let insetY: CGFloat = 6
            let plotH = max(1, size.height - insetY * 2)
            let xStep = size.width / Double(pts.count - 1)
            func y(_ v: Int) -> Double { insetY + plotH - (Double(v) - minV) / rng * plotH }
            func pt(_ i: Int) -> CGPoint { CGPoint(x: Double(i) * xStep, y: y(pts[i])) }
            for z in SummaryHRZones.all {
                let yT = max(0.0, y(z.range.upperBound))
                let yB = min(size.height, y(z.range.lowerBound))
                if yB > yT { ctx.fill(Path(CGRect(x: 0, y: yT, width: size.width, height: yB - yT)), with: .color(z.color.opacity(0.09))) }
            }
            var area = Path()
            area.move(to: CGPoint(x: 0, y: size.height))
            for i in pts.indices { area.addLine(to: pt(i)) }
            area.addLine(to: CGPoint(x: size.width, y: size.height))
            area.closeSubpath()
            ctx.fill(area, with: .color(Color.ember.opacity(0.11)))

            var line = Path()
            for i in pts.indices { i == 0 ? line.move(to: pt(0)) : line.addLine(to: pt(i)) }
            ctx.stroke(line, with: .color(Color.ember.opacity(0.9)), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

            if let maxIndex = pts.indices.max(by: { pts[$0] < pts[$1] }) {
                let peakPt = pt(maxIndex)
                let dot = Path(ellipseIn: CGRect(x: peakPt.x - 4, y: peakPt.y - 4, width: 8, height: 8))
                ctx.fill(dot, with: .color(Color.ember))
                ctx.stroke(dot, with: .color(Color.surface), lineWidth: 1.5)
            }
        }
    }
}
