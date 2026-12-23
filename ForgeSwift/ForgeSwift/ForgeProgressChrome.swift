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

    private var target: CGFloat { ForgeProgressChrome.sweep(from: progress) }

    var body: some View {
        let ring = size - 24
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
                .stroke(
                    AngularGradient(
                        gradient: Gradient(colors: [
                            energy.opacity(0.65),
                            energy,
                            energy.opacity(0.95)
                        ]),
                        center: .center,
                        startAngle: .degrees(-90),
                        endAngle: .degrees(-90 + Double(sweep) * 360)
                    ),
                    style: StrokeStyle(lineWidth: stroke, lineCap: .round)
                )
                .frame(width: ring, height: ring)
                .rotationEffect(.degrees(-90))
                .shadow(color: energy.opacity(eventGlow ? 0.45 : 0.20), radius: eventGlow ? 10 : 5)

            if sweep > 0.03 {
                Circle()
                    .fill(Color.paper.opacity(0.92))
                    .frame(width: stroke * 0.42, height: stroke * 0.42)
                    .shadow(color: energy.opacity(0.8), radius: 4)
                    .offset(y: -ring / 2)
                    .rotationEffect(.degrees(Double(sweep) * 360))
            }

            center()
        }
        .frame(width: size, height: size)
        .scaleEffect(eventGlow && !reduceMotion ? 1.025 : 1.0)
        .animation(reduceMotion ? nil : ForgeMotion.snappy, value: eventGlow)
        .onAppear { applySweep(animated: !reduceMotion && animate) }
        .onChange(of: progress) { _, _ in
            applySweep(animated: !reduceMotion && animate)
        }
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
