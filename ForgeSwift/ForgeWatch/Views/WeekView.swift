import SwiftUI
import WatchKit
import ForgeCore

// MARK: - WeekView
//
// What you actually did this week. The watch could start a workout and log a
// practice and then had nothing to say about either — every backward-looking
// question meant reaching for the phone, which is the wrong way round for the
// device that recorded it.
//
// Counts and totals only, no scoring. A week with two sessions in it is not a
// failed week, and a surface that grades one is a surface people stop opening.

struct WeekView: View {
    @Environment(WatchHealthKitManager.self) private var health
    @Environment(MindfulnessSessionManager.self) private var session

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ForgeDS.Spacing.md) {
                readinessTrend
                totals
                nights
            }
            .padding(.horizontal, 2)
        }
        .navigationTitle("This week")
    }

    // MARK: Readiness

    private var scores: [Int] {
        // Sleep quality per night is the readiness input the watch actually
        // keeps a week of; overall readiness is only computed for today.
        health.recentNights.prefix(7).compactMap { night in
            // Shared mapping: an unstaged night reads as "stages unknown",
            // not as zero deep and zero REM.
            let inputs = ReadinessHealthContext(night: night).inputs()
            let score = ReadinessCalculator.score(from: inputs)
            return score.confidence > 0 ? score.sleepQuality : nil
        }
    }

    @State private var highlightedNight: Int?
    @State private var crownOffset: Double = 0
    @FocusState private var crownFocused: Bool

    private var averageDeltaText: String? {
        guard scores.count >= 2, let latest = scores.first else { return nil }
        let avg = scores.reduce(0, +) / scores.count
        let diff = latest - avg
        if abs(diff) <= 2 { return "On baseline" }
        return diff > 0 ? "+\(diff) vs avg" : "\(diff) vs avg"
    }

    private var readinessTrend: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
            HStack(spacing: ForgeDS.Spacing.xs) {
                Text("Sleep quality")
                    .font(ForgeFont.sans(11, weight: .semibold))
                    .foregroundStyle(ForgePalette.textSecondary)
                Spacer(minLength: 0)
                if let idx = highlightedNight, scores.indices.contains(idx) {
                    Text("\(scores.reversed()[idx])")
                        .font(ForgeFont.sans(11, weight: .bold))
                        .foregroundStyle(ForgePalette.steelLight)
                        .contentTransition(.numericText())
                } else if let delta = averageDeltaText {
                    Text(delta)
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(ForgePalette.steelLight)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(ForgePalette.steel.opacity(0.16)))
                }
                Image(systemName: "digitalcrown.horizontal.arrow.counterclockwise.fill")
                    .font(.system(size: ForgeDS.Icon.xxs))
                    .foregroundStyle(ForgePalette.textTertiary.opacity(crownFocused ? 0.9 : 0.35))
            }

            if scores.count >= 2 {
                Sparkline(values: scores.reversed().map(Double.init), highlightedIndex: highlightedNight)
                    .frame(height: 34)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        // Tap cycles highlight.
                        if let current = highlightedNight {
                            let next = current + 1
                            highlightedNight = next < scores.count ? next : nil
                        } else {
                            highlightedNight = 0
                        }
                        WKInterfaceDevice.current().play(.click)
                    }
                    .focusable(true)
                    .focused($crownFocused)
                    .digitalCrownRotation(
                        $crownOffset,
                        from: 0,
                        through: Double(max(0, scores.count - 1)),
                        by: 1,
                        sensitivity: .medium,
                        isContinuous: false,
                        isHapticFeedbackEnabled: true
                    )
                    .onChange(of: crownOffset) { _, newValue in
                        let idx = min(max(0, Int(newValue.rounded())), scores.count - 1)
                        highlightedNight = idx
                    }
                    .onAppear {
                        crownFocused = true
                        crownOffset = Double(scores.count - 1)
                    }
                    .accessibilityElement()
                    .accessibilityLabel(trendAccessibility)
                    .accessibilityAdjustableAction { direction in
                        switch direction {
                        case .increment:
                            let next = min(scores.count - 1, (highlightedNight ?? -1) + 1)
                            highlightedNight = next
                            crownOffset = Double(next)
                        case .decrement:
                            if let cur = highlightedNight, cur > 0 {
                                highlightedNight = cur - 1
                                crownOffset = Double(cur - 1)
                            } else {
                                highlightedNight = nil
                            }
                        @unknown default: break
                        }
                    }
                HStack(spacing: ForgeDS.Spacing.xs) {
                    Text(highlightedNight != nil ? "Crown to scrub · tap to pin" : "Tap or crown to inspect")
                        .font(ForgeType.Compact.micro)
                        .foregroundStyle(ForgePalette.textTertiary)
                    Spacer(minLength: 0)
                }
            } else {
                Text("A couple more nights and a trend appears here.")
                    .font(ForgeFont.sans(11))
                    .foregroundStyle(ForgePalette.textTertiary)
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
        .animation(.easeInOut(duration: 0.2), value: highlightedNight)
    }

    private var trendAccessibility: String {
        guard let latest = scores.first, scores.count >= 2 else { return "Not enough nights yet." }
        let average = scores.reduce(0, +) / scores.count
        let direction = latest > average + 3 ? "above" : latest < average - 3 ? "below" : "close to"
        return "Sleep quality \(latest) last night, \(direction) your \(scores.count)-night average of \(average)."
    }

    // MARK: Totals

    private var totals: some View {
        HStack(spacing: ForgeDS.Spacing.sm) {
            tile(
                value: "\(session.recentSessions.filter(\.completed).count)",
                label: "resets",
                tint: ForgePalette.success
            )
            tile(
                value: "\(Int(health.mindfulMinutesToday.rounded()))",
                label: "mindful min\ntoday",
                tint: ForgePalette.aurora
            )
            tile(
                value: health.hoursSinceLastWorkout.map { hours in
                    hours < 24 ? "\(Int(hours))h" : "\(Int(hours / 24))d"
                } ?? "–",
                label: "since\ntraining",
                tint: ForgePalette.ember
            )
        }
    }

    @State private var tappedTile: String?

    private func tile(value: String, label: String, tint: Color) -> some View {
        let isTapped = tappedTile == label
        return VStack(spacing: 1) {
            Text(value)
                .font(ForgeType.metric(18))
                .foregroundStyle(tint)
                .contentTransition(.numericText())
            Text(label)
                .font(ForgeType.Compact.micro)
                .foregroundStyle(ForgePalette.textTertiary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, ForgeDS.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                .fill(isTapped ? tint.opacity(0.18) : ForgePalette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: ForgeDS.Radius.md, style: .continuous)
                        .stroke(isTapped ? tint.opacity(0.45) : ForgePalette.border, lineWidth: 0.5)
                )
        )
        .scaleEffect(isTapped ? 0.97 : 1)
        .forgeAnimation(ForgeMotion.snappy, value: tappedTile)
        .contentShape(Rectangle())
        .onTapGesture {
            WKInterfaceDevice.current().play(.click)
            tappedTile = label
            Task {
                try? await Task.sleep(nanoseconds: 250_000_000)
                tappedTile = nil
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(value) \(label.replacingOccurrences(of: "\n", with: " "))")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: Nights

    private var nights: some View {
        VStack(alignment: .leading, spacing: ForgeDS.Spacing.sm) {
            Text("Nights")
                .font(ForgeFont.sans(11, weight: .semibold))
                .foregroundStyle(ForgePalette.textSecondary)

            if health.recentNights.isEmpty {
                Text("No sleep recorded yet. Wear your watch overnight and this fills in.")
                    .font(ForgeFont.sans(11))
                    .foregroundStyle(ForgePalette.textTertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(Array(health.recentNights.prefix(7).enumerated()), id: \.offset) { _, night in
                    let goalFraction = min(1, max(0.15, night.totalMinutes / 480.0))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text(night.start.map(Self.dayLabel) ?? "—")
                                .font(ForgeFont.sans(11, weight: .medium))
                                .foregroundStyle(ForgePalette.textSecondary)
                                .frame(width: 34, alignment: .leading)
                            Text(night.durationLabel)
                                .font(ForgeFont.sans(12, weight: .semibold))
                                .foregroundStyle(ForgePalette.textPrimary)
                            Spacer(minLength: 0)
                            Text("\(Int(night.deepMinutes.rounded()))m deep")
                                .font(ForgeType.Compact.micro)
                                .foregroundStyle(ForgePalette.indigo)
                        }
                        GeometryReader { geo in
                            ZStack(alignment: .leading) {
                                Capsule()
                                    .fill(ForgePalette.surfaceElevated)
                                Capsule()
                                    .fill(
                                        LinearGradient(
                                            colors: [ForgePalette.indigo, ForgePalette.steelLight],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                    )
                                    .frame(width: max(6, geo.size.width * CGFloat(goalFraction)))
                            }
                        }
                        .frame(height: 4)
                    }
                    .accessibilityElement(children: .combine)
                }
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
    }

    private static func dayLabel(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "EEE"
        return formatter.string(from: date)
    }
}

// MARK: - Sparkline

/// A line, not a chart. Swift Charts is available but a 7-point trend on a
/// 41mm screen needs one stroke and a dot, and Canvas draws that in well under
/// the frame budget the breathing session already competes for.
private struct Sparkline: View {
    let values: [Double]
    var highlightedIndex: Int? = nil

    var body: some View {
        Canvas { context, size in
            guard values.count >= 2 else { return }
            let lowest = values.min() ?? 0
            let highest = values.max() ?? 1
            let span = max(1, highest - lowest)

            func point(_ index: Int) -> CGPoint {
                let x = size.width * CGFloat(index) / CGFloat(values.count - 1)
                let normalized = (values[index] - lowest) / span
                // Inset so the extremes are not clipped by the stroke width.
                let y = size.height * (1 - CGFloat(normalized)) * 0.86 + size.height * 0.07
                return CGPoint(x: x, y: y)
            }

            var areaPath = Path()
            areaPath.move(to: CGPoint(x: 0, y: size.height))
            for index in 0..<values.count { areaPath.addLine(to: point(index)) }
            areaPath.addLine(to: CGPoint(x: size.width, y: size.height))
            areaPath.closeSubpath()
            context.fill(
                areaPath,
                with: .linearGradient(
                    Gradient(colors: [ForgePalette.steel.opacity(0.28), Color.clear]),
                    startPoint: CGPoint(x: 0, y: 0),
                    endPoint: CGPoint(x: 0, y: size.height)
                )
            )

            var path = Path()
            path.move(to: point(0))
            for index in 1..<values.count { path.addLine(to: point(index)) }
            context.stroke(
                path,
                with: .color(ForgePalette.steel),
                style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round)
            )

            // Highlighted dot with outer ring.
            if let idx = highlightedIndex, values.indices.contains(idx) {
                let p = point(idx)
                context.fill(
                    Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)),
                    with: .color(ForgePalette.steel.opacity(0.25))
                )
                context.fill(
                    Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)),
                    with: .color(ForgePalette.steelLight)
                )
            } else {
                let last = point(values.count - 1)
                context.fill(
                    Path(ellipseIn: CGRect(x: last.x - 3, y: last.y - 3, width: 6, height: 6)),
                    with: .color(ForgePalette.steelLight)
                )
            }
        }
        .drawingGroup()
    }
}
