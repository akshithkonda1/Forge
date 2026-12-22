import SwiftUI
import ForgeCore

// MARK: - ReadinessRing
//
// Watch Home's readiness mark. One arc, tinted by the shared band
// (Peak / Good / Fair / Low). No nest, no ember orb, no tick clock.
// The track stays up in always-on; the arc dims.

struct ReadinessRing<Center: View>: View {
    let score: Int?
    /// Below `WatchHomeReadiness.estimateConfidence` the arc is dashed.
    var confidence: Double = 1.0
    var lineWidth: CGFloat = CGFloat(WatchHomeReadiness.stroke)
    @ViewBuilder var center: () -> Center

    @Environment(\.isLuminanceReduced) private var luminanceReduced
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var glance: WatchHomeReadiness.Glance {
        WatchHomeReadiness.glance(score: score, confidence: confidence)
    }

    private var bandTint: Color {
        if let hex = glance.bandHex {
            return Color(forgeHex: hex)
        }
        return ForgePalette.textTertiary
    }

    var body: some View {
        ZStack {
            if glance.measured && !luminanceReduced {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [bandTint.opacity(0.22), Color.clear],
                            center: .center,
                            startRadius: 8,
                            endRadius: CGFloat(WatchHomeReadiness.ringSize) * 0.56
                        )
                    )
            }

            // Static instrument bezel ticks (zero clocks, purely structural).
            ZStack {
                ForEach(0..<24, id: \.self) { tick in
                    let fraction = Double(tick) / 24.0
                    let active = Double(glance.displayedScore ?? 0) / 100.0 >= fraction && glance.measured
                    Capsule()
                        .fill(active ? bandTint.opacity(luminanceReduced ? 0.3 : 0.72) : ForgePalette.textTertiary.opacity(0.18))
                        .frame(width: tick.isMultiple(of: 6) ? 2 : 1, height: tick.isMultiple(of: 6) ? 5 : 3)
                        .offset(y: -(CGFloat(WatchHomeReadiness.ringSize) * 0.5 + 3))
                        .rotationEffect(.degrees(fraction * 360))
                }
            }
            .accessibilityHidden(true)

            Circle()
                .stroke(trackColor, lineWidth: lineWidth)

            if let displayed = glance.displayedScore {
                Circle()
                    .trim(from: 0, to: CGFloat(displayed) / 100)
                    .stroke(
                        bandTint,
                        style: StrokeStyle(
                            lineWidth: lineWidth,
                            lineCap: .round,
                            dash: glance.isEstimate
                                ? [lineWidth * 1.3, lineWidth * 0.9]
                                : []
                        )
                    )
                    .rotationEffect(.degrees(-90))
                    .opacity(luminanceReduced ? WatchHomeReadiness.dimmedArcOpacity : 1)
                    .animation(reduceMotion ? nil : ForgeMotion.gentle, value: displayed)
            }

            center()
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Readiness")
        .accessibilityValue(glance.spoken)
        .accessibilityHint("Opens today's recommended reset.")
    }

    private var trackColor: Color {
        guard glance.measured else { return ForgePalette.surfaceElevated }
        return bandTint.opacity(WatchHomeReadiness.trackOpacity)
    }
}

// MARK: - Watch Home hero

/// Score in the ring, band word with it. At accessibility sizes the word
/// moves under the ring so it is not clipped. The ring does not run a clock.
struct WatchReadinessHero: View {
    let score: Int?
    let confidence: Double

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var glance: WatchHomeReadiness.Glance {
        WatchHomeReadiness.glance(score: score, confidence: confidence)
    }

    private var bandInside: Bool {
        WatchHomeReadiness.showsBandInsideRing(
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
    }

    private var tint: Color {
        if let hex = glance.bandHex {
            return Color(forgeHex: hex)
        }
        return ForgePalette.textTertiary
    }

    var body: some View {
        VStack(spacing: ForgeDS.Spacing.xs) {
            ReadinessRing(
                score: score,
                confidence: confidence,
                lineWidth: CGFloat(WatchHomeReadiness.stroke)
            ) {
                VStack(spacing: 0) {
                    Text(glance.scoreText)
                        .font(
                            ForgeFont.sans(
                                CGFloat(WatchHomeReadiness.scorePointSize),
                                weight: .semibold,
                                relativeTo: .title
                            )
                            .monospacedDigit()
                        )
                        .minimumScaleFactor(CGFloat(WatchHomeReadiness.minimumScale))
                        .lineLimit(1)
                        .foregroundStyle(tint)
                    if bandInside {
                        bandText
                    }
                }
                .padding(.horizontal, CGFloat(WatchHomeReadiness.stroke) + 6)
            }
            .frame(
                width: CGFloat(WatchHomeReadiness.ringSize),
                height: CGFloat(WatchHomeReadiness.ringSize)
            )

            if !bandInside {
                bandText
                    .accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Readiness")
        .accessibilityValue(glance.spoken)
        .accessibilityHint("Opens the guided reset. Workout and sleep are further down Home.")
    }

    private var bandText: some View {
        Text(glance.bandLabel)
            .font(
                ForgeFont.sans(
                    CGFloat(WatchHomeReadiness.bandPointSize),
                    weight: .medium,
                    relativeTo: .caption2
                )
            )
            .foregroundStyle(tint)
            .lineLimit(1)
            .minimumScaleFactor(CGFloat(WatchHomeReadiness.minimumScale))
    }
}

#Preview("Peak") {
    WatchReadinessHero(score: 91, confidence: 0.9)
}

#Preview("Not yet") {
    WatchReadinessHero(score: nil, confidence: 0)
}

#Preview("Estimate") {
    WatchReadinessHero(score: 72, confidence: 0.2)
}
