import SwiftUI

// MARK: - StandBy nest face (shared)
//
// Rendered from two places: the real WidgetKit StandBy widget
// (`ForgeWidgetExtension/StandByNestWidget.swift`) and the in-app
// customization screen's live preview. Both must show pixel-identical
// output, so the view lives once here rather than being duplicated —
// the same reasoning `HomeWidgetSnapshot` itself is documented with
// ("same struct on both ends of the App Group").
//
// This is ForgeCore's first `View`. Everything else here is deliberately
// UI-framework-light (see the package header comment), but duplicating this
// Canvas-based rendering across the widget extension and app targets would
// be exactly the kind of drift this codebase avoids elsewhere — ForgeCore
// already depends on SwiftUI for `Color(forgeHex:)`, so this does not add a
// new framework dependency, only a new use of one already present.
//
// No WidgetKit import: this view takes `nightMode` as an explicit parameter
// instead of reading `\.widgetRenderingMode` itself, so it has zero
// WidgetKit dependency and works unmodified inside the plain app target.
public struct StandByNestFaceView: View {
    public var snapshot: HomeWidgetSnapshot
    public var date: Date
    public var metrics: [StandByMetricKind]
    public var nightMode: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        snapshot: HomeWidgetSnapshot,
        date: Date,
        metrics: [StandByMetricKind],
        nightMode: Bool = false
    ) {
        self.snapshot = snapshot
        self.date = date
        self.metrics = metrics
        self.nightMode = nightMode
    }

    private var band: ReadinessBand { ReadinessBand(score: snapshot.readiness) }

    private var frozen: Bool {
        !AriaNestGeometry.StandBy.shouldAnimate(reduceMotion: reduceMotion, nightMode: nightMode)
    }

    private var clockColor: Color {
        Color(forgeHex: AriaNestGeometry.StandBy.clockHex)
    }

    private var hydrationPercent: Int {
        (snapshot.hydrationFraction * 100).forgeRoundedInt
    }

    private var sleepText: String {
        if let debtNeed = HomeWidgetSleepDisplay.debtNeedLine(snapshot) {
            if let energy = HomeWidgetSleepDisplay.energyGlanceLine(snapshot) {
                return "\(debtNeed) · \(energy)"
            }
            return debtNeed
        }
        guard HomeWidgetSleepDisplay.hasSleepToShow(snapshot) else {
            return HomeWidgetSleepDisplay.emptyCopy
        }
        let hours = HomeWidgetSleepDisplay.hoursText(snapshot, style: .compact)
        guard HomeWidgetSleepDisplay.hasHoursToShow(snapshot.sleepHours),
              let score = snapshot.sleepScore else {
            if let score = snapshot.sleepScore {
                return "Score \(score) \(HomeWidgetSleepDisplay.estimateLabel)"
            }
            return hours
        }
        return "\(hours) · \(score) \(HomeWidgetSleepDisplay.estimateLabel)"
    }

    private func text(for metric: StandByMetricKind) -> String {
        switch metric {
        case .sleep:     return sleepText
        case .hydration: return "\(hydrationPercent)% of goal"
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 4) {
                ZStack {
                    StandByProgressSweep(
                        progress: Double(min(max(snapshot.readiness, 0), 100)) / 100,
                        color: clockColor
                    )
                    VStack(spacing: 0) {
                        Text("\(snapshot.readiness)")
                            .font(ForgeFont.sans(26, weight: .bold))
                            .foregroundStyle(clockColor)
                            .contentTransition(.numericText())
                            .minimumScaleFactor(0.8)
                            .lineLimit(1)
                        Text(snapshot.readinessLabel)
                            .font(ForgeFont.sans(9, weight: .semibold))
                            .tracking(0.4)
                            .foregroundStyle(nightMode ? clockColor.opacity(0.85) : band.color)
                    }
                }
                .frame(width: 72, height: 72)
                Spacer(minLength: 4)
                AriaNestMarkStandBy(size: 22, frozen: frozen, nightMode: nightMode)
            }

            ForEach(metrics) { metric in
                statRow(icon: metric.systemImage, text: text(for: metric))
            }

            Spacer(minLength: 0)

            Text(date, format: Self.timeFormat)
                .font(ForgeFont.sans(13, weight: .medium))
                .monospacedDigit()
                .foregroundStyle(clockColor.opacity(nightMode ? 0.85 : 0.6))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var parts = ["Forge StandBy.", "Readiness \(snapshot.readiness), \(snapshot.readinessLabel)."]
        for metric in metrics {
            parts.append("\(metric.title) \(text(for: metric)).")
        }
        parts.append(date.formatted(Self.timeFormat) + ".")
        return parts.joined(separator: " ")
    }

    private func statRow(icon: String, text: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .semibold))
            Text(text)
                .font(ForgeFont.sans(12, weight: .semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .foregroundStyle(clockColor.opacity(nightMode ? 0.9 : 0.78))
    }

    private static let timeFormat = Date.FormatStyle(date: .omitted, time: .shortened)
}

/// Solid sweep — same Forge chrome as Home. No tick dial.
struct StandByProgressSweep: View {
    var progress: Double
    var color: Color

    var body: some View {
        let clamped = min(1, max(0, progress))
        ZStack {
            Circle()
                .stroke(color.opacity(0.18), style: StrokeStyle(lineWidth: 2, lineCap: .round))
            Circle()
                .trim(from: 0, to: clamped)
                .stroke(color.opacity(0.9), style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .accessibilityHidden(true)
    }
}

/// Idle nest only. Same geometry as Watch `AriaNestMarkWatch`. Still-pose when
/// Reduce Motion or vibrant (low-light) StandBy. Tick ≤ 12 Hz otherwise.
struct AriaNestMarkStandBy: View {
    var size: CGFloat
    var frozen: Bool
    var nightMode: Bool

    var body: some View {
        let interval = AriaNestGeometry.StandBy.tickInterval(
            reduceMotion: frozen,
            nightMode: nightMode
        )
        TimelineView(.animation(minimumInterval: interval, paused: frozen)) { timeline in
            let time = frozen
                ? AriaNestGeometry.stillPose
                : timeline.date.timeIntervalSinceReferenceDate
            Canvas { context, canvasSize in
                paint(context: &context, canvasSize: canvasSize, time: time)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func paint(context: inout GraphicsContext, canvasSize: CGSize, time: Double) {
        let s = min(canvasSize.width, canvasSize.height)
        guard s >= 2 else { return }
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let orange = Color(forgeHex: AriaNestGeometry.forgeOrangeHex)
        let pearl = Color(forgeHex: AriaNestGeometry.pearlHex)
        let pearlHot = Color(forgeHex: AriaNestGeometry.pearlHotHex)
        let metalCool = Color(forgeHex: AriaNestGeometry.metalCoolHex)

        if !nightMode {
            let washR = s * 0.42
            context.fill(
                Path(ellipseIn: CGRect(
                    x: center.x - washR,
                    y: center.y - washR,
                    width: washR * 2,
                    height: washR * 2
                )),
                with: .radialGradient(
                    Gradient(colors: [
                        pearlHot.opacity(0.14),
                        orange.opacity(0.04),
                        .clear
                    ]),
                    center: center,
                    startRadius: 1,
                    endRadius: washR
                )
            )
        }

        for index in AriaNestGeometry.visibleRingIndices(size: Double(s)).reversed() {
            let pose = AriaNestGeometry.livingHex(
                index: index,
                time: time,
                presence: .idle,
                amplitude: AriaNestGeometry.StandBy.idleAmplitude,
                reduceMotion: frozen
            )
            let stroke = Color(forgeHex: AriaNestGeometry.ringHex(at: index))
            let path = nestPath(
                center: center,
                width: s * pose.rx,
                height: s * pose.ry,
                rotation: pose.rotation,
                wavePhase: pose.wavePhase,
                waveAmp: pose.waveAmp
            )
            let opacity = nightMode ? min(1, pose.opacity + 0.12) : pose.opacity
            context.stroke(
                path,
                with: .color(stroke.opacity(min(1, opacity))),
                lineWidth: CGFloat(AriaNestGeometry.strokeWidth(size: Double(s), index: index))
            )
        }

        let core = AriaNestGeometry.orbCore(
            time: time,
            presence: .idle,
            amplitude: AriaNestGeometry.StandBy.idleAmplitude,
            reduceMotion: frozen
        )
        let diameter = s * core.diameter
        let body = CGRect(
            x: center.x - diameter * core.sx / 2,
            y: center.y - diameter * core.sy / 2,
            width: diameter * core.sx,
            height: diameter * core.sy
        )
        context.fill(
            Path(ellipseIn: body),
            with: .radialGradient(
                Gradient(colors: [
                    pearlHot.opacity(0.96),
                    metalCool.opacity(0.88),
                    pearl.opacity(0.7)
                ]),
                center: CGPoint(x: center.x - diameter * 0.12, y: center.y - diameter * 0.14),
                startRadius: 0,
                endRadius: diameter * 0.55
            )
        )
    }

    private func nestPath(
        center: CGPoint,
        width: CGFloat,
        height: CGFloat,
        rotation: Double,
        wavePhase: Double,
        waveAmp: Double
    ) -> Path {
        let points = AriaNestGeometry.nestRingPoints(
            roundness: AriaNestGeometry.cornerRoundness,
            wavePhase: wavePhase,
            waveAmp: waveAmp
        )
        let cosR = cos(rotation)
        let sinR = sin(rotation)
        var path = Path()
        for (i, point) in points.enumerated() {
            let x = CGFloat(point.x) * width * 0.5
            let y = CGFloat(point.y) * height * 0.5
            let mapped = CGPoint(
                x: center.x + x * cosR - y * sinR,
                y: center.y + x * sinR + y * cosR
            )
            if i == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
        }
        path.closeSubpath()
        return path
    }
}

/// Static, zero-clock Forge Nest emblem for iOS Widgets, Live Activities, and
/// compact headers. Uses `AriaNestGeometry` soft-hex rings and ember hearth core.
public struct ForgeNestBadgeView: View {
    public var size: CGFloat
    public var isVibrant: Bool

    public init(size: CGFloat = 16, isVibrant: Bool = false) {
        self.size = size
        self.isVibrant = isVibrant
    }

    public var body: some View {
        ZStack {
            ForEach(0..<AriaNestGeometry.ringCount, id: \.self) { idx in
                let pose = AriaNestGeometry.livingHex(
                    index: idx,
                    time: AriaNestGeometry.stillPose,
                    presence: .idle,
                    amplitude: 0.25,
                    reduceMotion: true
                )
                ForgeNestBadgeHexShape(wavePhase: pose.wavePhase, waveAmp: pose.waveAmp)
                    .stroke(
                        Color(forgeHex: isVibrant ? AriaNestGeometry.StandBy.clockHex : AriaNestGeometry.ringHex(at: idx))
                            .opacity(min(1, pose.opacity)),
                        lineWidth: max(1, size * 0.085)
                    )
                    .frame(width: size * CGFloat(pose.rx), height: size * CGFloat(pose.ry))
                    .rotationEffect(.radians(pose.rotation))
            }

            Circle()
                .fill(Color(forgeHex: isVibrant ? AriaNestGeometry.StandBy.clockHex : AriaNestGeometry.forgeOrangeHex))
                .frame(width: size * 0.28, height: size * 0.28)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct ForgeNestBadgeHexShape: Shape {
    var wavePhase: Double
    var waveAmp: Double

    func path(in rect: CGRect) -> Path {
        let points = AriaNestGeometry.nestRingPoints(
            roundness: AriaNestGeometry.cornerRoundness,
            wavePhase: wavePhase,
            waveAmp: waveAmp
        )
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let halfW = rect.width * 0.5
        let halfH = rect.height * 0.5
        var path = Path()
        for (i, pt) in points.enumerated() {
            let mapped = CGPoint(
                x: center.x + CGFloat(pt.x) * halfW,
                y: center.y + CGFloat(pt.y) * halfH
            )
            if i == 0 { path.move(to: mapped) } else { path.addLine(to: mapped) }
        }
        path.closeSubpath()
        return path
    }
}
