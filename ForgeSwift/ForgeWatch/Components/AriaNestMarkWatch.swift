import SwiftUI
import ForgeCore

// MARK: - AriaNestMarkWatch
//
// Wrist identity mark — the same nest life as the phone. One Canvas inside
// one TimelineView at ≤12 Hz. Glow is two flat fills, no blur. Watch Home
// readiness is `ReadinessRing` only. This view is the brand mark.
//
// Geometry is `AriaNestGeometry` in ForgeCore. Do not invent a second nest.

struct AriaNestMarkWatch: View {
    var presence: AriaNestGeometry.Presence = .idle
    var size: CGFloat = 64
    var amplitude: Double = 0.28

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isLuminanceReduced) private var luminanceReduced
    @Environment(\.forgeMinimalAnimation) private var minimalAnimation
    @State private var speechClock = AriaNestGeometry.SpeechEnvelopeClock()

    private var lifeStill: Bool {
        reduceMotion || minimalAnimation || luminanceReduced
    }

    private var frozen: Bool {
        lifeStill
            || !AriaNestGeometry.shouldOrbit(size: Double(size), reduceMotion: false)
    }

    var body: some View {
        TimelineView(.animation(
            minimumInterval: frozen ? 1 : AriaNestGeometry.tickInterval,
            paused: frozen
        )) { timeline in
            let t = frozen
                ? AriaNestGeometry.stillPose
                : timeline.date.timeIntervalSinceReferenceDate
            let speaking = presence == .speaking && !frozen
            let speechEnvelope = speechClock.level(time: t, speaking: speaking)
            Canvas { context, canvasSize in
                paint(
                    context: &context,
                    canvasSize: canvasSize,
                    time: t,
                    speechEnvelope: speechEnvelope
                )
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private func paint(
        context: inout GraphicsContext,
        canvasSize: CGSize,
        time: Double,
        speechEnvelope: Double
    ) {
        let s = min(canvasSize.width, canvasSize.height)
        guard s >= 2 else { return }
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        let orange = Color(forgeHex: AriaNestGeometry.forgeOrangeHex)
        let pearl = Color(forgeHex: AriaNestGeometry.pearlHex)
        let life = AriaNestGeometry.nestLife(
            presence: presence,
            amplitude: amplitude,
            time: time,
            reduceMotion: lifeStill,
            speechEnvelope: speechEnvelope
        )
        for index in AriaNestGeometry.visibleRingIndices(size: Double(s)).reversed() {
            let pose = AriaNestGeometry.livingHex(
                index: index,
                time: time,
                presence: presence,
                amplitude: amplitude,
                reduceMotion: frozen
            )
            let stroke = pearl
            let path = nestPath(
                center: center,
                width: s * pose.rx,
                height: s * pose.ry,
                rotation: pose.rotation,
                wavePhase: pose.wavePhase,
                waveAmp: pose.waveAmp
            )
            let line = CGFloat(AriaNestGeometry.strokeWidth(size: Double(s), index: index))
            if life.hue <= 0 {
                context.stroke(path, with: .color(stroke.opacity(min(1, pose.opacity))), lineWidth: line)
            } else {
                let mixed = AriaNestGeometry.mix(
                    AriaNestGeometry.rgb(hex: AriaNestGeometry.pearlHex),
                    AriaNestGeometry.rgb(hex: AriaNestGeometry.ringAccentHex(index: index, lightField: false)),
                    life.hue
                )
                let tint = Color(red: mixed.r, green: mixed.g, blue: mixed.b)
                context.stroke(path, with: .color(tint.opacity(pose.opacity)), lineWidth: line)
            }
            if AriaNestGeometry.ringIsOrangeAccent(index) && life.glow > 0.01 {
                let energy = nestPath(
                    center: center,
                    width: s * life.glowDiameter,
                    height: s * life.glowDiameter * AriaNestGeometry.energyHeightScale,
                    rotation: pose.rotation,
                    wavePhase: pose.wavePhase,
                    waveAmp: min(0.02, pose.waveAmp)
                )
                context.stroke(
                    energy,
                    with: .color(orange.opacity(min(0.92, 0.4 + life.glow * 0.4))),
                    lineWidth: CGFloat(AriaNestGeometry.energyStrokeWidth(size: Double(s)))
                )
            }
        }

        let core = AriaNestGeometry.orbCore(
            time: time,
            presence: presence,
            amplitude: amplitude,
            reduceMotion: frozen,
            speechEnvelope: speechEnvelope
        )
        let diameter = s * core.diameter
        let body = CGRect(
            x: center.x - diameter * core.sx / 2,
            y: center.y - diameter * core.sy / 2,
            width: diameter * core.sx,
            height: diameter * core.sy
        )
        context.fill(Path(ellipseIn: body), with: .color(orange))
        let heat = min(AriaNestGeometry.hearthSpecularMax, life.coreHeat)
        if heat > 0.01 {
            let hot = diameter * 0.42
            context.fill(
                Path(ellipseIn: CGRect(
                    x: center.x - hot / 2,
                    y: center.y - hot / 2,
                    width: hot,
                    height: hot
                )),
                with: .color(Color(forgeHex: AriaNestGeometry.pearlHotHex).opacity(heat))
            )
        }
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

/// Static, zero-clock Forge Nest emblem for Watch cards and ARIA attributions.
/// Uses the same `AriaNestGeometry` soft-hex proportions and ember hearth core
/// without spinning a `TimelineView` or `Canvas`.
struct AriaNestBadgeWatch: View {
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            ForEach(0..<AriaNestGeometry.ringCount, id: \.self) { idx in
                let pose = AriaNestGeometry.livingHex(
                    index: idx,
                    time: AriaNestGeometry.stillPose,
                    presence: .idle,
                    amplitude: 0.25,
                    reduceMotion: true
                )
                WatchNestBadgeRingShape(wavePhase: pose.wavePhase, waveAmp: pose.waveAmp)
                    .stroke(
                        Color(forgeHex: AriaNestGeometry.ringHex(at: idx))
                            .opacity(min(1, pose.opacity)),
                        lineWidth: max(1, size * 0.08)
                    )
                    .frame(width: size * CGFloat(pose.rx), height: size * CGFloat(pose.ry))
                    .rotationEffect(.radians(pose.rotation))
            }

            Circle()
                .fill(Color(forgeHex: AriaNestGeometry.forgeOrangeHex))
                .frame(width: size * 0.28, height: size * 0.28)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private struct WatchNestBadgeRingShape: Shape {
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

#Preview("Watch nest idle") {
    ZStack {
        Color.black.ignoresSafeArea()
        AriaNestMarkWatch(presence: .idle, size: 72)
    }
}

#Preview("Watch nest still") {
    ZStack {
        Color.black.ignoresSafeArea()
        AriaNestMarkWatch(presence: .idle, size: 72)
            .environment(\.forgeMinimalAnimation, true)
    }
}
