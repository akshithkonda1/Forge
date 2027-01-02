import SwiftUI
import Observation
import ForgeCore
#if canImport(UIKit)
import UIKit
#endif

// MARK: - Color Design Tokens (premium dark system)
//
// Every token color here forwards to `ForgePalette`, which builds it from
// `shared/design-tokens.json` via `ForgeDesignTokens`. Change a value in the
// JSON (and `ForgeDesignTokens.ColorHex`), never here: a hex literal in this
// file is how the app and the token file drifted apart once already.

extension Color {
    // Backgrounds — flat, neutral near-blacks (no blue cast, no washes).
    // Depth comes from one step of surface lightness plus a hairline.
    static let background      = ForgePalette.background
    static let surface         = ForgePalette.surface
    static let surfaceElevated = ForgePalette.surfaceElevated
    static let surfaceHover    = ForgePalette.surfaceHover
    static let cardBackground  = ForgePalette.cardBackground
    static let surfaceGlass    = Color.white.opacity(0.04)

    // Borders — hairline luminance
    static let borderColor = ForgePalette.border
    static let borderLight = ForgePalette.borderLight
    /// Brightens under Increase Contrast so card edges stay visible.
    static let borderHairline = Color.forgeContrast(Color.white.opacity(0.08), high: Color.white.opacity(0.24))
    /// Nested well surface & stroke, chip fills, progress tracks, and pinned bar rules.
    static let wellFill       = Color.forgeContrast(Color.white.opacity(0.045), high: Color.white.opacity(0.09))
    static let wellBorder     = Color.forgeContrast(Color.white.opacity(0.08), high: Color.white.opacity(0.22))
    static let chipFill       = Color.forgeContrast(Color.white.opacity(0.08), high: Color.white.opacity(0.14))
    static let chipBorder     = Color.forgeContrast(Color.white.opacity(0.12), high: Color.white.opacity(0.28))
    static let trackFill      = Color.forgeContrast(Color.white.opacity(0.08), high: Color.white.opacity(0.20))
    static let barHairline    = Color.forgeContrast(Color.white.opacity(0.08), high: Color.white.opacity(0.22))
    /// The one separator: a 0.5–1 pt line at this opacity.
    static let forgeSeparator = Color.forgeContrast(Color.white.opacity(0.07), high: Color.white.opacity(0.18))
    static let borderEmber = Color.ember.opacity(0.35)

    // Ember (primary brand energy)
    static let ember      = ForgePalette.ember
    static let emberLight = ForgePalette.emberLight
    static let emberDark  = ForgePalette.emberDark
    static let emberSoft  = ForgePalette.ember.opacity(0.14)

    // Steel (secondary / focus / recovery)
    static let steel      = ForgePalette.steel
    static let steelLight = ForgePalette.steelLight
    static let steelDark  = ForgePalette.steelDark
    /// Miss / rest chrome — steel, never alert red. Lockstep with `missHex`.
    static let miss       = ForgePalette.miss

    // Violet accent (ARIA / intelligence)
    static let aurora = ForgePalette.aurora

    // Vitality green. Distinct from `success`: the brand green Home uses for
    // lifestyle, peak readiness and positive-state chips.
    static let vitality = ForgePalette.vitality

    // Indigo, for partner / support surfaces.
    static let indigo = ForgePalette.indigo

    // Amber, for nutrition and fuel accents.
    static let amber = ForgePalette.amber

    // Alert red used by the readiness ramp. Slightly hotter than `danger`,
    // which stays reserved for genuine error states.
    static let alert = ForgePalette.alert

    // Text
    /// Warm white — brand wordmark, primary-on-dark button fill.
    static let paper = ForgePalette.paper
    /// Text on `paper`.
    static let ink = ForgePalette.ink
    static let textPrimary   = ForgePalette.textPrimary
    // Secondary text tokens brighten under Increase Contrast (Settings →
    // Accessibility → Display & Text Size), resolved from the trait collection
    // like system colours, so the change applies live, with no view code.
    static let textSecondary = Color.forgeContrast(ForgePalette.textSecondary, high: ForgePalette.textSecondaryHighContrast)
    /// Smallest text that carries meaning: at least 4.5:1 on every surface
    /// (8.0+ with Increase Contrast).
    static let textTertiary  = Color.forgeContrast(ForgePalette.textTertiary, high: ForgePalette.textTertiaryHighContrast)
    /// Decoration only: chevrons, disabled glyphs. Too faint for text;
    /// 5.3:1+ with Increase Contrast, where chevrons must read.
    static let textMuted     = Color.forgeContrast(ForgePalette.textMuted, high: ForgePalette.textMutedHighContrast)

    // Status
    static let success = ForgePalette.success
    static let warning = ForgePalette.warning
    static let danger  = ForgePalette.danger

    /// `normal`, or `high` when the user turns on Increase Contrast.
    static func forgeContrast(_ normal: Color, high: Color) -> Color {
        #if os(iOS)
        let normalColor = UIColor(normal)
        let highColor = UIColor(high)
        return Color(UIColor { traits in
            traits.accessibilityContrast == .high ? highColor : normalColor
        })
        #else
        return normal
        #endif
    }

    // Hex initializer
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let a, r, g, b: UInt64
        switch hex.count {
        case 3:  (a, r, g, b) = (255, (int >> 8) * 17, (int >> 4 & 0xF) * 17, (int & 0xF) * 17)
        case 6:  (a, r, g, b) = (255, int >> 16, int >> 8 & 0xFF, int & 0xFF)
        case 8:  (a, r, g, b) = (int >> 24, int >> 16 & 0xFF, int >> 8 & 0xFF, int & 0xFF)
        default: (a, r, g, b) = (255, 255, 255, 255)
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: Double(a) / 255
        )
    }

    /// Round-trip partner to `init(hex:)` — lets colors ride along in `Codable` models.
    /// Falls back to steel-grey for colors UIKit can't resolve to RGB (e.g. some
    /// dynamic system colors), so persistence never loses a card.
    var forgeHexString: String {
        #if canImport(UIKit)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(self).getRed(&r, green: &g, blue: &b, alpha: &a) else { return "8A94A6" }
        return String(
            format: "%02X%02X%02X",
            (r * 255).forgeRoundedInt, (g * 255).forgeRoundedInt, (b * 255).forgeRoundedInt
        )
        #else
        return "8A94A6"
        #endif
    }
}

// MARK: - Gradient helpers
//
// Premium refresh: decorative gradients are retired. These helpers keep their
// names and types so call sites compile unchanged, but each now resolves to a
// flat fill (or nothing). Gradients that encode data (sleep stages, HR zones,
// trend fills) are drawn locally by their charts and are untouched.

extension LinearGradient {
    /// A "gradient" of one color — a flat fill that still type-checks as
    /// `LinearGradient` wherever a gradient used to be passed.
    static func flat(_ color: Color) -> LinearGradient {
        LinearGradient(colors: [color, color], startPoint: .top, endPoint: .bottom)
    }
}

// MARK: - Forge Aura & Studio Customization

enum ForgeAura: String, CaseIterable, Identifiable, Codable {
    case solarEmber
    case cyberPulse
    case bioAurora
    case prismBloom
    case neonPulse
    case crimsonNova

    var id: String { rawValue }

    var title: String {
        switch self {
        case .solarEmber: return "Solar Ember"
        case .cyberPulse: return "Cyber Pulse"
        case .bioAurora: return "Bio Aurora"
        case .prismBloom: return "Prism Bloom"
        case .neonPulse: return "Neon Pulse"
        case .crimsonNova: return "Crimson Nova"
        }
    }

    var subtitle: String {
        switch self {
        case .solarEmber: return "Warm kinetic energy"
        case .cyberPulse: return "Precision telemetry"
        case .bioAurora: return "Bioluminescent recovery"
        case .prismBloom: return "Iridescent contrast"
        case .neonPulse: return "High-voltage focus"
        case .crimsonNova: return "Apex intensity"
        }
    }

    var primary: Color {
        switch self {
        case .solarEmber: return .ember
        case .cyberPulse: return .steel
        case .bioAurora: return .vitality
        case .prismBloom: return .indigo
        case .neonPulse: return .vitality
        case .crimsonNova: return .alert
        }
    }

    var secondary: Color {
        switch self {
        case .solarEmber: return .amber
        case .cyberPulse: return .indigo
        case .bioAurora: return .steel
        case .prismBloom: return .ember
        case .neonPulse: return .amber
        case .crimsonNova: return .ember
        }
    }

    var icon: String {
        switch self {
        case .solarEmber: return "flame.fill"
        case .cyberPulse: return "waveform.path.ecg"
        case .bioAurora: return "sparkles"
        case .prismBloom: return "prism.fill"
        case .neonPulse: return "bolt.fill"
        case .crimsonNova: return "sun.max.fill"
        }
    }
}

enum ForgeRingStyle: String, CaseIterable, Identifiable, Codable {
    case orbital
    case solarHalo
    case minimal

    var id: String { rawValue }

    var title: String {
        switch self {
        case .orbital: return "Orbital"
        case .solarHalo: return "Solar Halo"
        case .minimal: return "Minimal"
        }
    }
}

enum ForgeGlowIntensity: String, CaseIterable, Identifiable, Codable {
    case subtle
    case vivid
    case electric

    var id: String { rawValue }

    var title: String {
        switch self {
        case .subtle: return "Subtle"
        case .vivid: return "Vivid"
        case .electric: return "Electric"
        }
    }

    var washOpacity: Double {
        switch self {
        case .subtle: return 0.7
        case .vivid: return 1.0
        case .electric: return 1.45
        }
    }

    var shadowBoost: CGFloat {
        switch self {
        case .subtle: return 0.7
        case .vivid: return 1.0
        case .electric: return 1.45
        }
    }
}

@MainActor
@Observable
final class ForgeAuraStore {
    static let shared = ForgeAuraStore()

    private enum Keys {
        static let aura = "forge.studio.aura.v1"
        static let ringStyle = "forge.studio.ringStyle.v1"
        static let glowIntensity = "forge.studio.glowIntensity.v1"
        static let orbitalMotion = "forge.studio.orbitalMotion.v1"
        static let showMorning = "forge.studio.showMorning.v1"
        static let showCycle = "forge.studio.showCycle.v1"
        static let expandTelemetry = "forge.studio.expandTelemetry.v1"
    }

    var aura: ForgeAura {
        didSet { UserDefaults.standard.set(aura.rawValue, forKey: Keys.aura) }
    }

    var ringStyle: ForgeRingStyle {
        didSet { UserDefaults.standard.set(ringStyle.rawValue, forKey: Keys.ringStyle) }
    }

    var glowIntensity: ForgeGlowIntensity {
        didSet { UserDefaults.standard.set(glowIntensity.rawValue, forKey: Keys.glowIntensity) }
    }

    var orbitalMotionEnabled: Bool {
        didSet { UserDefaults.standard.set(orbitalMotionEnabled, forKey: Keys.orbitalMotion) }
    }

    var showMorningCard: Bool {
        didSet { UserDefaults.standard.set(showMorningCard, forKey: Keys.showMorning) }
    }

    var showCycleCard: Bool {
        didSet { UserDefaults.standard.set(showCycleCard, forKey: Keys.showCycle) }
    }

    var expandTelemetryByDefault: Bool {
        didSet { UserDefaults.standard.set(expandTelemetryByDefault, forKey: Keys.expandTelemetry) }
    }

    private init() {
        let d = UserDefaults.standard
        self.aura = d.string(forKey: Keys.aura).flatMap(ForgeAura.init(rawValue:)) ?? .solarEmber
        // Default Home is the restrained editorial look. Studio still offers
        // Orbital / Solar Halo, Vivid / Electric glow, and orbital motion.
        self.ringStyle = d.string(forKey: Keys.ringStyle).flatMap(ForgeRingStyle.init(rawValue:)) ?? .minimal
        self.glowIntensity = d.string(forKey: Keys.glowIntensity).flatMap(ForgeGlowIntensity.init(rawValue:)) ?? .subtle
        self.orbitalMotionEnabled = d.object(forKey: Keys.orbitalMotion) as? Bool ?? false
        self.showMorningCard = d.object(forKey: Keys.showMorning) as? Bool ?? true
        self.showCycleCard = d.object(forKey: Keys.showCycle) as? Bool ?? true
        self.expandTelemetryByDefault = d.object(forKey: Keys.expandTelemetry) as? Bool ?? false
    }

    func cycleNextAura() {
        let all = ForgeAura.allCases
        guard let idx = all.firstIndex(of: aura) else { return }
        aura = all[(idx + 1) % all.count]
    }

    func resetDefaults() {
        aura = .solarEmber
        ringStyle = .minimal
        glowIntensity = .subtle
        orbitalMotionEnabled = false
        showMorningCard = true
        showCycleCard = true
        expandTelemetryByDefault = false
    }
}

private struct ForgeLuminousBorderModifier: ViewModifier {
    let cornerRadius: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let auraStore = ForgeAuraStore.shared

    func body(content: Content) -> some View {
        let aura = auraStore.aura
        let boost = auraStore.glowIntensity.washOpacity
        let paused = reduceMotion || !auraStore.orbitalMotionEnabled
        let decorative = auraStore.glowIntensity != .subtle

        content.overlay {
            if decorative {
                TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: paused)) { context in
                    let angle = paused ? 35.0 : (context.date.timeIntervalSinceReferenceDate * 18.0).truncatingRemainder(dividingBy: 360.0)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            AngularGradient(
                                gradient: Gradient(colors: [
                                    aura.primary.opacity(0.36 * boost),
                                    aura.secondary.opacity(0.18 * boost),
                                    Color.white.opacity(0.06),
                                    aura.primary.opacity(0.08),
                                    aura.secondary.opacity(0.28 * boost),
                                    aura.primary.opacity(0.36 * boost)
                                ]),
                                center: .center,
                                angle: .degrees(angle)
                            ),
                            lineWidth: 1.25
                        )
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

extension View {
    /// Futuristic specular border that drifts smoothly around hero cards.
    func forgeLuminousBorder(cornerRadius: CGFloat = 22) -> some View {
        modifier(ForgeLuminousBorderModifier(cornerRadius: cornerRadius))
    }

    /// Screen chrome: deep obsidian field. A top-edge wash appears only when
    /// Studio Glow Intensity is Vivid or Electric.
    func forgeScreenBackground(accent: Color = .ember) -> some View {
        let glow = ForgeAuraStore.shared.glowIntensity
        let boost = glow.washOpacity
        return background {
            ZStack(alignment: .top) {
                Color.background.ignoresSafeArea()
                if glow != .subtle {
                    RadialGradient(
                        colors: [
                            ForgeAuraStore.shared.aura.primary.opacity(0.12 * boost),
                            ForgeAuraStore.shared.aura.secondary.opacity(0.055 * boost),
                            Color.clear
                        ],
                        center: .top,
                        startRadius: 12,
                        endRadius: 440
                    )
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
            }
        }
    }
}
