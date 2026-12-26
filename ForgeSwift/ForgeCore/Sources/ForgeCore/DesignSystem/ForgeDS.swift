import SwiftUI

// MARK: - Forge Design System tokens (shared iOS + watchOS)
//
// Lockstep with `shared/design-tokens.json` via `ForgeDesignTokens`.
// Named `ForgeDS` so the iOS app can alias `FDS` without a clash.
// Motion lives in `ForgeMotion`, haptics in `ForgeHaptics`.

public enum ForgeDS {

    public enum Spacing {
        public static let xxs: CGFloat = CGFloat(ForgeDesignTokens.Spacing.xxs)
        public static let xs:  CGFloat = CGFloat(ForgeDesignTokens.Spacing.xs)
        public static let sm:  CGFloat = CGFloat(ForgeDesignTokens.Spacing.sm)
        public static let md:  CGFloat = CGFloat(ForgeDesignTokens.Spacing.md)
        public static let lg:  CGFloat = CGFloat(ForgeDesignTokens.Spacing.lg)
        public static let xl:  CGFloat = CGFloat(ForgeDesignTokens.Spacing.xl)
        public static let xxl: CGFloat = CGFloat(ForgeDesignTokens.Spacing.xxl)
        public static let xxxl: CGFloat = CGFloat(ForgeDesignTokens.Spacing.xxxl)
    }

    public enum Radius {
        public static let xs:   CGFloat = CGFloat(ForgeDesignTokens.Radius.xs)
        public static let sm:   CGFloat = CGFloat(ForgeDesignTokens.Radius.sm)
        public static let md:   CGFloat = CGFloat(ForgeDesignTokens.Radius.md)
        public static let lg:   CGFloat = CGFloat(ForgeDesignTokens.Radius.lg)
        public static let xl:   CGFloat = CGFloat(ForgeDesignTokens.Radius.xl)
        public static let xxl:  CGFloat = CGFloat(ForgeDesignTokens.Radius.xxl)
        public static let pill: CGFloat = CGFloat(ForgeDesignTokens.Radius.pill)
    }

    public enum Stroke {
        public static let hairline: CGFloat = CGFloat(ForgeDesignTokens.Stroke.hairline)
        public static let thin: CGFloat = CGFloat(ForgeDesignTokens.Stroke.thin)
        public static let ring: CGFloat = CGFloat(ForgeDesignTokens.Stroke.ring)
        public static let compactRing: CGFloat = CGFloat(ForgeDesignTokens.Stroke.compactRing)
    }

    /// SF Symbol sizes: `.font(.system(size: ForgeDS.Icon.sm, weight: .semibold))`.
    public enum Icon {
        public static let xxs: CGFloat = CGFloat(ForgeDesignTokens.Icon.xxs)
        public static let xs:  CGFloat = CGFloat(ForgeDesignTokens.Icon.xs)
        public static let sm:  CGFloat = CGFloat(ForgeDesignTokens.Icon.sm)
        public static let md:  CGFloat = CGFloat(ForgeDesignTokens.Icon.md)
        public static let lg:  CGFloat = CGFloat(ForgeDesignTokens.Icon.lg)
        public static let xl:  CGFloat = CGFloat(ForgeDesignTokens.Icon.xl)
    }

    public static let minTap: CGFloat = CGFloat(ForgeDesignTokens.UX.minTap)
    public static let iconSize: CGFloat = CGFloat(ForgeDesignTokens.UX.iconSize)
    public static let safeInset: CGFloat = CGFloat(ForgeDesignTokens.UX.safeInset)
    public static let disabledOpacity: Double = ForgeDesignTokens.UX.disabledOpacity
}

// MARK: - Named type scale
//
// One system: display / title / headline / body / caption / metric.
// Faces live in `ForgeFont` (Geist for UI + numbers, Instrument Serif for
// display). Phone roles scale with Dynamic Type via `relativeTo:`.
// Watch / widgets use Compact (same names, fixed sizes).
// Metrics always use Geist's tabular figures (`monospacedDigit`).

public enum ForgeType {
    /// Editorial display — greeting, hero headlines. Serif.
    public static var display: Font { font(.display) }
    public static var title: Font { font(.title) }
    public static var headline: Font { font(.headline) }
    public static var body: Font { font(.body) }
    /// Body with emphasis — replaces `body.weight(.medium)` (static faces).
    public static var bodyMedium: Font { font(.bodyMedium) }
    public static var bodyStrong: Font { font(.bodyStrong) }
    public static var caption: Font { font(.caption) }
    public static var metric: Font { font(.metric) }
    /// Screen titles. Serif, large, quiet.
    public static var pageTitle: Font { font(.pageTitle) }
    /// The one number a screen is about (readiness, sleep score). Light
    /// weight at size — confident without shouting.
    public static var heroScore: Font { font(.heroScore) }
    public static var micro: Font { font(.micro) }
    /// Uppercase section eyebrows (pair with `eyebrowTracking`).
    public static var eyebrow: Font { font(.eyebrow) }
    /// ARIA's voice line — what the coach says, set as text, not an orb.
    public static var ariaVoice: Font { font(.ariaVoice) }

    /// A role's font, built from `ForgeDesignTokens` (and so from
    /// `shared/design-tokens.json`). Scales with Dynamic Type.
    public static func font(_ role: ForgeDesignTokens.TypeRole) -> Font {
        build(family: role.family, size: role.size, weight: role.weight,
              textStyle: role.textStyle, tabular: role.tabular)
    }

    public static func font(_ extra: ForgeDesignTokens.TypeExtra) -> Font {
        build(family: extra.family, size: extra.size, weight: extra.weight,
              textStyle: extra.textStyle, tabular: extra.tabular)
    }

    private static func build(
        family: String,
        size: Double,
        weight: String,
        textStyle: String,
        tabular: Bool
    ) -> Font {
        let style = Self.textStyle(named: textStyle)
        let font = family == "serif"
            ? ForgeFont.serif(CGFloat(size), relativeTo: style)
            : ForgeFont.sans(CGFloat(size), weight: Self.weight(named: weight), relativeTo: style)
        return tabular ? font.monospacedDigit() : font
    }

    /// Token weight names ("regular", "semibold", …) as SwiftUI weights.
    public static func weight(named name: String) -> Font.Weight {
        switch name {
        case "light": return .light
        case "medium": return .medium
        case "semibold": return .semibold
        case "bold": return .bold
        default: return .regular
        }
    }

    /// Token text-style names ("title2", "subheadline", …) as SwiftUI styles.
    public static func textStyle(named name: String) -> Font.TextStyle {
        switch name {
        case "largeTitle": return .largeTitle
        case "title": return .title
        case "title2": return .title2
        case "title3": return .title3
        case "headline": return .headline
        case "subheadline": return .subheadline
        case "callout": return .callout
        case "footnote": return .footnote
        case "caption": return .caption
        case "caption2": return .caption2
        default: return .body
        }
    }

    public static func tracking(_ role: ForgeDesignTokens.TypeRole) -> CGFloat {
        CGFloat(role.tracking)
    }

    public static var eyebrowTracking: CGFloat {
        CGFloat(ForgeDesignTokens.eyebrowTracking)
    }

    /// Watch / widget / complication sizes — same role names, smaller canvas.
    /// All sans: the serif is too delicate at wrist sizes.
    public enum Compact {
        public static var display: Font { compact(.display) }
        public static var title: Font { compact(.title) }
        public static var headline: Font { compact(.headline) }
        public static var body: Font { compact(.body) }
        public static var caption: Font { compact(.caption) }
        public static var metric: Font { compact(.metric).monospacedDigit() }
        public static var micro: Font { ForgeFont.sans(
            CGFloat(ForgeDesignTokens.TypeExtra.micro.compactSize ?? 9),
            weight: ForgeType.weight(named: ForgeDesignTokens.TypeExtra.micro.compactWeight ?? "medium")
        ) }

        private static func compact(_ role: ForgeDesignTokens.TypeRole) -> Font {
            ForgeFont.sans(CGFloat(role.compactSize), weight: ForgeType.weight(named: role.compactWeight))
        }
    }

    /// Legacy size helpers — prefer the named roles above. Fixed size, like
    /// the `.system(size:)` calls they stood in for.
    public static func title(_ size: CGFloat = 28) -> Font {
        ForgeFont.sans(size, weight: .semibold)
    }

    public static func body(_ size: CGFloat = 15) -> Font {
        ForgeFont.sans(size, weight: .regular)
    }

    public static func caption(_ size: CGFloat = 12) -> Font {
        ForgeFont.sans(size, weight: .medium)
    }

    public static func metric(_ size: CGFloat = 32) -> Font {
        ForgeFont.sans(size, weight: .semibold).monospacedDigit()
    }

    /// Large serif headline at a fixed size (hero copy, empty states).
    public static func serif(_ size: CGFloat = 32, italic: Bool = false) -> Font {
        ForgeFont.serif(size, italic: italic)
    }
}


// MARK: - Icons that follow Dynamic Type
//
// SF Symbols set with `.font(.system(size: FDS.Icon.sm))` stay at one size
// while the text beside them grows with the reader's text size. This modifier
// keeps the same token sizes at the default text size and scales them with
// Dynamic Type, relative to `.body`, the way the system text styles do.
//
// Growth is capped at `maxScale` (the same 1.6x cap as `ForgeEmojiFont`) so a
// glyph in a fixed circle or row can't crowd out its label at accessibility
// sizes. The tab bar keeps its fixed icon on purpose: it uses the Large
// Content Viewer instead, as the system tab bar does.

public struct ForgeIconFont: ViewModifier {
    /// Largest growth over the token size, at accessibility text sizes.
    public static let maxScale: CGFloat = 1.6

    private let base: CGFloat
    private let weight: Font.Weight
    @ScaledMetric private var scaled: CGFloat

    public init(size: CGFloat, weight: Font.Weight = .regular) {
        base = size
        self.weight = weight
        _scaled = ScaledMetric(wrappedValue: size, relativeTo: .body)
    }

    public func body(content: Content) -> some View {
        content.font(.system(size: min(scaled, base * Self.maxScale), weight: weight))
    }
}

extension View {
    /// An SF Symbol at a Forge icon token (`FDS.Icon` / `ForgeDS.Icon`) that
    /// grows with Dynamic Type. Use in place of `.font(.system(size:))`.
    public func forgeIconFont(_ size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(ForgeIconFont(size: size, weight: weight))
    }
}
