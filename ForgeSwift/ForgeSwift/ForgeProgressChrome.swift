import SwiftUI
import ForgeCore

/// Calm Forge progress chrome — a solid sweep on a quiet track.
/// Personal and grounded: no HUD, no Iron Man / Tony Stark suit, no cockpit,
/// scanlines, tick dial, or always-on glow.
enum ForgeProgressChrome {
    static let tickCount = HomeReadinessTokens.tickCount
    static let majorEvery = HomeReadinessTokens.majorEvery
    static let ringSize = CGFloat(HomeReadinessTokens.ringSize)
    static let compactRingSize = CGFloat(HomeReadinessTokens.compactRingSize)
    static let stroke = CGFloat(HomeReadinessTokens.stroke)
    static let compactStroke = CGFloat(HomeReadinessTokens.compactStroke)
    static let tickHz = HomeReadinessTokens.tickHz
    static let tickInterval = HomeReadinessTokens.tickInterval
    static let inArcMinimumScale = CGFloat(HomeReadinessTokens.inArcMinimumScale)
    static let glowRadius = CGFloat(HomeReadinessTokens.glowRadius)
    static let miss = Color(hex: HomeReadinessTokens.missHex)
    static let plate = Color(hex: HomeReadinessTokens.plateHex)
    static let emberSteel = Color(hex: HomeReadinessTokens.emberSteelHex)

    static func energy(for score: Int) -> Color {
        score > 0 ? HomeReadiness.color(score) : miss
    }

    static func sweep(from percent: Int) -> CGFloat {
        CGFloat(HomeReadinessTokens.sweep(from: percent))
    }

    static func isClockPaused(
        reduceMotion: Bool,
        sceneActive: Bool,
        onscreen: Bool,
        animate: Bool
    ) -> Bool {
        HomeReadinessTokens.isClockPaused(
            reduceMotion: reduceMotion,
            sceneActive: sceneActive,
            onscreen: onscreen,
            animate: animate
        )
    }
}

/// Concentric progress ring. Center content is the caller's score/vibe.
/// One solid band — the arc length is the data. No tick dial, no glow loop.
struct ForgeProgressRing<Center: View>: View {
    var progress: Int
    var energy: Color
    var size: CGFloat = ForgeProgressChrome.ringSize
    var stroke: CGFloat = ForgeProgressChrome.stroke
    var animate: Bool = true
    var almostThere: Bool = false
    /// Accepted for call-site compatibility. Glow is retired.
    var eventGlow: Bool = false
    @ViewBuilder var center: () -> Center

    @State private var sweep: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let auraStore = ForgeAuraStore.shared

    private var target: CGFloat { ForgeProgressChrome.sweep(from: progress) }

    var body: some View {
        let ring = size - 24
        let aura = auraStore.aura
        let style = auraStore.ringStyle
        let glow = auraStore.glowIntensity
        let restrained = style == .minimal
        let orbitalPaused = reduceMotion || !auraStore.orbitalMotionEnabled

        Group {
            if restrained {
                restrainedRing(ring: ring, glow: glow)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: orbitalPaused)) { context in
                    decorativeRing(
                        ring: ring,
                        aura: aura,
                        style: style,
                        glow: glow,
                        orbitalPaused: orbitalPaused,
                        time: context.date.timeIntervalSinceReferenceDate
                    )
                }
            }
        }
        .scaleEffect(eventGlow && !reduceMotion ? 1.028 : 1.0)
        .animation(reduceMotion ? nil : ForgeMotion.snappy, value: eventGlow)
        .onAppear { applySweep(animated: !reduceMotion && animate) }
        .onChange(of: progress) { _, _ in
            applySweep(animated: !reduceMotion && animate)
        }
    }

    /// Default Home ring: one solid sweep, hairline track, no idle glow.
    private func restrainedRing(ring: CGFloat, glow: ForgeGlowIntensity) -> some View {
        ZStack {
            Circle()
                .stroke(Color.wellBorder, style: StrokeStyle(lineWidth: 1))
                .frame(width: ring + 10, height: ring + 10)
            Circle()
                .stroke(ForgeProgressChrome.plate.opacity(0.16), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .frame(width: ring, height: ring)
            if almostThere && sweep < 0.999 {
                Circle()
                    .trim(from: sweep, to: 1)
                    .stroke(
                        ForgeProgressChrome.plate.opacity(0.22),
                        style: StrokeStyle(lineWidth: stroke * 0.55, lineCap: .round)
                    )
                    .frame(width: ring, height: ring)
                    .rotationEffect(.degrees(-90))
            }
            Circle()
                .trim(from: 0, to: sweep)
                .stroke(energy, style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .frame(width: ring, height: ring)
                .rotationEffect(.degrees(-90))
                .shadow(
                    color: glow == .subtle ? .clear : energy.opacity((eventGlow ? 0.36 : 0.0) * glow.washOpacity),
                    radius: glow == .subtle ? 0 : (eventGlow ? 8 : 0) * glow.shadowBoost
                )
            center()
        }
        .frame(width: size, height: size)
    }

    private func decorativeRing(
        ring: CGFloat,
        aura: ForgeAura,
        style: ForgeRingStyle,
        glow: ForgeGlowIntensity,
        orbitalPaused: Bool,
        time: TimeInterval
    ) -> some View {
        let t = orbitalPaused ? 0.0 : time
        let outerDeg = (t * 8.0).truncatingRemainder(dividingBy: 360.0)
        let innerDeg = -(t * 14.0).truncatingRemainder(dividingBy: 360.0)
        let breath = (orbitalPaused ? 0.14 : (0.11 + 0.06 * sin(t * 1.6))) * glow.washOpacity
        let pulsePhase = orbitalPaused ? 0.0 : (t / 2.8).truncatingRemainder(dividingBy: 1.0)

        return ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            aura.primary.opacity(breath),
                            aura.secondary.opacity(breath * 0.48),
                            Color.clear
                        ],
                        center: .center,
                        startRadius: ring * 0.18,
                        endRadius: size * 0.58
                    )
                )
                .frame(width: size * 1.1, height: size * 1.1)
                .allowsHitTesting(false)

            if style == .orbital {
                Circle()
                    .stroke(
                        aura.secondary.opacity(0.32 * glow.washOpacity),
                        style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [3, 9])
                    )
                    .frame(width: ring + 14, height: ring + 14)
                    .rotationEffect(.degrees(outerDeg))

                Circle()
                    .trim(from: 0.05, to: 0.24)
                    .stroke(aura.primary.opacity(0.42 * glow.washOpacity), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: ring - 14, height: ring - 14)
                    .rotationEffect(.degrees(innerDeg))

                Circle()
                    .trim(from: 0.55, to: 0.74)
                    .stroke(aura.secondary.opacity(0.36 * glow.washOpacity), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .frame(width: ring - 14, height: ring - 14)
                    .rotationEffect(.degrees(innerDeg))
            } else if style == .solarHalo {
                if !orbitalPaused {
                    Circle()
                        .stroke(aura.primary.opacity((1.0 - pulsePhase) * 0.28 * glow.washOpacity), lineWidth: 1.5)
                        .frame(width: ring + 12, height: ring + 12)
                        .scaleEffect(0.94 + pulsePhase * 0.16)
                }

                ForEach(0..<24, id: \.self) { idx in
                    let isMajor = idx % 6 == 0
                    Capsule()
                        .fill(isMajor ? aura.secondary.opacity(0.65) : aura.primary.opacity(0.26))
                        .frame(width: isMajor ? 2 : 1.2, height: isMajor ? 7 : 4)
                        .offset(y: -(ring / 2 + 9))
                        .rotationEffect(.degrees(Double(idx) * 15 + outerDeg * 0.25))
                }
            }

            Circle()
                .stroke(Color.wellBorder, style: StrokeStyle(lineWidth: 1))
                .frame(width: ring + 10, height: ring + 10)
            Circle()
                .stroke(ForgeProgressChrome.plate.opacity(0.16), style: StrokeStyle(lineWidth: stroke, lineCap: .round))
                .frame(width: ring, height: ring)
            if almostThere && sweep < 0.999 {
                Circle()
                    .trim(from: sweep, to: 1)
                    .stroke(
                        ForgeProgressChrome.plate.opacity(0.22),
                        style: StrokeStyle(lineWidth: stroke * 0.55, lineCap: .round)
                    )
                    .frame(width: ring, height: ring)
                    .rotationEffect(.degrees(-90))
            }
            Circle()
                .trim(from: 0, to: sweep)
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            energy.opacity(0.65),
                            aura.primary,
                            aura.secondary,
                            energy
                        ]),
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(-90 + Double(sweep) * 360)
                    ),
                    style: StrokeStyle(lineWidth: stroke, lineCap: .round)
                )
                .frame(width: ring, height: ring)
                .rotationEffect(.degrees(-90))
                .shadow(
                    color: aura.primary.opacity((eventGlow ? 0.54 : 0.26) * glow.washOpacity),
                    radius: (eventGlow ? 12 : 6) * glow.shadowBoost
                )

            if sweep > 0.03 {
                Circle()
                    .fill(Color.paper.opacity(0.95))
                    .frame(width: stroke * 0.44, height: stroke * 0.44)
                    .shadow(color: aura.secondary.opacity(0.88), radius: 5 * glow.shadowBoost)
                    .offset(y: -ring / 2)
                    .rotationEffect(.degrees(Double(sweep) * 360))
            }

            center()
        }
        .frame(width: size, height: size)
    }

    private func applySweep(animated: Bool) {
        let next = HomeReadinessTokens.ringSweep(
            percent: progress,
            reduceMotion: reduceMotion || !animated,
            animatedProgress: nil
        )
        if animated && !reduceMotion {
            withAnimation(ForgeMotion.sweep.delay(0.12)) { sweep = CGFloat(next) }
        } else {
            sweep = CGFloat(next)
        }
    }
}

extension View {
    func forgeGlanceText() -> some View {
        minimumScaleFactor(ForgeProgressChrome.inArcMinimumScale).lineLimit(1)
    }
}

struct ForgeVibeChip: View {
    var label: String
    var energy: Color

    var body: some View {
        Text(label.uppercased())
            .font(HomeType.micro)
            .foregroundStyle(energy)
            .tracking(1.4)
            .padding(.horizontal, FDS.Spacing.sm)
            .padding(.vertical, FDS.Spacing.xs)
            .background(energy.opacity(0.14))
            .clipShape(Capsule())
            .overlay(Capsule().stroke(energy.opacity(0.32), lineWidth: ForgeUX.hairline))
    }
}
