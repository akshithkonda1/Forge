import SwiftUI
import ForgeCore

// MARK: - Atmosphere + motion (premium refresh)
//
// Auth, splash and onboarding sit on the same flat field as the rest of the
// app. Every type below keeps its initializer so call sites are unchanged;
// the washes, flecks, sheens and shimmer are gone. Motion is reserved for
// moments (entrances, presses), never ambient loops.

/// Flat field for auth, splash, and onboarding. Parameters are accepted for
/// API compatibility; nothing animates and no color is washed in.
struct PremiumAtmosphere: View {
    var accent: Color = ForgePalette.ember
    var secondary: Color = Color(hex: "A9D8FF")
    var intensity: Double = 1.0
    var animated: Bool = true
    /// Splash uses a single slow drift. Auth / onboarding may loop.
    var loopMotion: Bool = true

    var body: some View {
        Color.background
            .ignoresSafeArea()
            .allowsHitTesting(false)
    }
}

/// Behind ARIA: a single hairline ring, no bloom. Presence is carried by the
/// mark itself and the words next to it.
struct PremiumPresenceBloom: View {
    var size: CGFloat = 200
    var accent: Color = ForgePalette.ember
    var frost: Color = Color(hex: "A9D8FF")
    var live: Bool = true

    var body: some View {
        Circle()
            .stroke(Color.white.opacity(0.08), lineWidth: 0.5)
            .frame(width: size * 0.78, height: size * 0.78)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// Compact Forge mark — a solid ember tile with a hairline edge. No sheen.
struct ForgeBrandMark: View {
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(Color.ember)
            .frame(width: size, height: size)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5)
            )
            .accessibilityHidden(true)
    }
}

/// Staggered entrance for Day-0 copy blocks.
struct PremiumEntrance: ViewModifier {
    let index: Int
    let appeared: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(appeared ? 1 : 0)
            .offset(y: appeared ? 0 : (reduceMotion ? 0 : 14))
            .animation(
                (reduceMotion ? Animation.easeOut(duration: 0.2) : ForgeMotion.gentle)
                    .delay(Double(index) * 0.07),
                value: appeared
            )
    }
}

extension View {
    func premiumEntrance(index: Int, appeared: Bool) -> some View {
        modifier(PremiumEntrance(index: index, appeared: appeared))
    }
}

/// Progress capsules: the current step widens. No ambient pulse.
struct PremiumProgressDots: View {
    let count: Int
    let current: Int

    var body: some View {
        HStack(spacing: FDS.Spacing.sm) {
            ForEach(0..<count, id: \.self) { i in
                Capsule()
                    .fill(i == current ? Color.paper : Color.white.opacity(0.16))
                    .frame(width: i == current ? 22 : 6, height: 4)
                    .forgeAnimation(ForgeMotion.snappy, value: current)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

