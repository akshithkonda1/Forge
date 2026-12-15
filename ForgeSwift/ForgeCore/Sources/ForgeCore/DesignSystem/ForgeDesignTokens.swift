import Foundation

/// Cross-client design tokens. Lockstep with `shared/design-tokens.json`.
///
/// Home (PR #444) is the look: existing palette, Geist + Instrument Serif
/// type (see `ForgeFont`), Peak / Good / Fair / Low, event-only glow. Nest brand stays
/// `AriaNestGeometry`. Watch compact type uses the same role names at
/// smaller sizes. Web CSS reads the same JSON.
public enum ForgeDesignTokens: Sendable {
    public static let kind = "forge-design-tokens"
    public static let surface = "all-clients"
    public static let mixLock = "home-is-source"

    public enum ColorHex {
        // Flat, neutral near-blacks: no blue cast. The app's `Theme.swift`
        // reads these through `ForgePalette`, so there is one set.
        public static let background = "09090B"
        public static let surface = "111113"
        public static let surfaceElevated = "18181B"
        public static let surfaceHover = "1F1F23"
        public static let cardBackground = "0F0F11"
        public static let border = "2A2A32"
        public static let borderLight = "3A3A44"
        public static let ember = "FF4D00"
        public static let emberLight = "FF7A3D"
        public static let emberDark = "C43A00"
        /// The hot centre of the forge flame.
        public static let emberCore = "FFE28A"
        public static let steel = "5B8DEF"
        public static let steelLight = "7BA6F7"
        public static let steelDark = "3D6FD4"
        public static let aurora = "A78BFA"
        public static let vitality = "22C55E"
        public static let indigo = "6366F1"
        public static let amber = "FFB84D"
        public static let alert = "EF4444"
        public static let textPrimary = "FAFAFA"
        public static let textSecondary = "A1A1AA"
        public static let textTertiary = "84848D"
        public static let textMuted = "52525B"
        /// The same three under Settings › Accessibility › Increase Contrast
        /// (`Color.forgeContrast` in the app swaps them in live).
        public static let textSecondaryHighContrast = "C8C8D0"
        public static let textTertiaryHighContrast = "AEAEB7"
        public static let textMutedHighContrast = "8C8C95"
        /// Warm white: the wordmark and the Day-0 primary button fill.
        public static let paper = "F7F4F0"
        /// Text on `paper`.
        public static let ink = "0A0A0A"
        public static let success = "34D399"
        public static let warning = "FBBF24"
        public static let danger = "F87171"
        /// ARIA listening.
        public static let teal = "2DD4BF"
        public static let plate = "7EC8FF"
        public static let miss = "7BA6F7"

        /// Every color token by its JSON name, for the lockstep test.
        public static let all: [String: String] = [
            "background": background, "surface": surface, "surfaceElevated": surfaceElevated,
            "surfaceHover": surfaceHover, "cardBackground": cardBackground,
            "border": border, "borderLight": borderLight,
            "ember": ember, "emberLight": emberLight, "emberDark": emberDark, "emberCore": emberCore,
            "steel": steel, "steelLight": steelLight, "steelDark": steelDark,
            "aurora": aurora, "vitality": vitality, "indigo": indigo, "amber": amber, "alert": alert,
            "textPrimary": textPrimary, "textSecondary": textSecondary,
            "textTertiary": textTertiary, "textMuted": textMuted,
            "textSecondaryHighContrast": textSecondaryHighContrast,
            "textTertiaryHighContrast": textTertiaryHighContrast,
            "textMutedHighContrast": textMutedHighContrast,
            "paper": paper, "ink": ink,
            "success": success, "warning": warning, "danger": danger,
            "teal": teal, "plate": plate, "miss": miss,
        ]
    }

    public enum Spacing {
        /// Between a label and its value.
        public static let xxs: Double = 2
        public static let xs: Double = 4
        public static let sm: Double = 8
        public static let md: Double = 12
        public static let lg: Double = 16
        public static let xl: Double = 24
        public static let xxl: Double = 32
        public static let xxxl: Double = 48
    }

    public enum Radius {
        public static let xs: Double = 6
        public static let sm: Double = 10
        public static let md: Double = 14
        public static let lg: Double = 18
        public static let xl: Double = 22
        public static let xxl: Double = 28
        public static let pill: Double = 999
    }

    public enum Stroke {
        public static let hairline: Double = 0.8
        public static let thin: Double = 1
        public static let ring: Double = 5.5
        public static let compactRing: Double = 4.5
    }

    /// SF Symbol point sizes. `md` is `UX.iconSize`.
    public enum Icon {
        public static let xxs: Double = 11
        public static let xs: Double = 12
        public static let sm: Double = 14
        public static let md: Double = 16
        public static let lg: Double = 18
        public static let xl: Double = 22
    }

    public enum Shadow {
        public static let cardY: Double = 6
        public static let cardRadius: Double = 10
        public static let cardOpacity: Double = 0.28
        public static let glowRadius: Double = 5
        public static let glowOpacity: Double = 0.16
    }

    /// The named type scale, as `ForgeType` ships it. `ForgeType` builds its
    /// fonts from these values, so the JSON, this enum and the app cannot
    /// disagree. `family` is "serif" (Instrument Serif) or "sans" (Geist).
    public enum TypeRole: String, CaseIterable, Sendable {
        case display
        case title
        case headline
        case body
        case caption
        case metric

        public var family: String {
            self == .display ? "serif" : "sans"
        }

        /// Points at the default (Large) text size.
        public var size: Double {
            switch self {
            case .display: return 30
            case .title: return 20
            case .headline: return 17
            case .body: return 15
            case .caption: return 12
            case .metric: return 20
            }
        }

        public var weight: String {
            switch self {
            case .display, .body: return "regular"
            case .title, .headline, .metric: return "semibold"
            case .caption: return "medium"
            }
        }

        /// The Dynamic Type style the role scales with.
        public var textStyle: String {
            switch self {
            case .display: return "title2"
            case .title: return "title3"
            case .headline: return "headline"
            case .body: return "subheadline"
            case .caption: return "caption"
            case .metric: return "title3"
            }
        }

        public var tracking: Double {
            switch self {
            case .display: return -0.4
            case .title: return -0.3
            case .headline: return -0.2
            case .body: return 0
            case .caption: return 0.2
            case .metric: return -0.4
            }
        }

        public var lineHeight: Double {
            switch self {
            case .display: return 1.15
            case .title: return 1.2
            case .headline: return 1.25
            case .body: return 1.35
            case .caption: return 1.3
            case .metric: return 1.1
            }
        }

        public var tabular: Bool {
            self == .metric
        }

        /// Watch / widget size. Compact roles are always sans.
        public var compactSize: Double {
            switch self {
            case .display: return 16
            case .title: return 13
            case .headline: return 12
            case .body: return 11
            case .caption: return 10
            case .metric: return 18
            }
        }

        public var compactWeight: String {
            switch self {
            case .display, .title, .headline, .metric: return "semibold"
            case .body: return "regular"
            case .caption: return "medium"
            }
        }
    }

    /// Named styles outside the six roles (`type.extras` in the JSON).
    public enum TypeExtra: String, CaseIterable, Sendable {
        case pageTitle
        case heroScore
        case micro
        case eyebrow
        case bodyMedium
        case bodyStrong
        case ariaVoice

        public var family: String {
            switch self {
            case .pageTitle, .ariaVoice: return "serif"
            default: return "sans"
            }
        }

        public var size: Double {
            switch self {
            case .pageTitle: return 36
            case .heroScore: return 40
            case .micro, .eyebrow: return 11
            case .bodyMedium, .bodyStrong: return 15
            case .ariaVoice: return 24
            }
        }

        public var weight: String {
            switch self {
            case .pageTitle, .ariaVoice: return "regular"
            case .heroScore: return "semibold"
            case .micro, .bodyMedium: return "medium"
            case .eyebrow, .bodyStrong: return "semibold"
            }
        }

        public var textStyle: String {
            switch self {
            case .pageTitle: return "title"
            case .heroScore: return "largeTitle"
            case .micro, .eyebrow: return "caption2"
            case .bodyMedium, .bodyStrong: return "subheadline"
            case .ariaVoice: return "title3"
            }
        }

        public var tabular: Bool {
            self == .heroScore
        }

        public var tracking: Double {
            switch self {
            case .pageTitle: return -0.5
            case .heroScore: return -0.6
            case .micro, .eyebrow: return 1.4
            case .bodyMedium, .bodyStrong, .ariaVoice: return 0
            }
        }

        /// Only `micro` has a watch size.
        public var compactSize: Double? {
            self == .micro ? 9 : nil
        }

        public var compactWeight: String? {
            self == .micro ? "medium" : nil
        }
    }

    /// Bundled faces — see `ForgeFont` (both SIL OFL 1.1).
    public static let displayFamily = "instrument-serif"
    public static let bodyFamily = "geist"
    public static let metricFamily = "geist-tabular"
    public static let eyebrowTracking: Double = 1.4

    public enum Motion {
        public static let eventOnly = true
        public static let liveGlowDefault = false
        public static let respectReduceMotion = true
        public static let maxTickHz: Double = 12
        public static let curve = "standard"
        /// Taps, toggles, chips, press states.
        public static let snappyResponse: Double = 0.25
        public static let snappyDamping: Double = 0.82
        /// Cards expanding, content swapping, sheets and page changes.
        public static let smoothResponse: Double = 0.35
        public static let smoothDamping: Double = 0.86
        /// Arrivals: a banner, a result, a hero settling in.
        public static let gentleResponse: Double = 0.5
        public static let gentleDamping: Double = 0.9
        public static let sweepSeconds: Double = 1.2
    }

    public enum UX {
        public static let minTap: Double = 44
        public static let onePrimaryCTA = true
        public static let primaryCTAPlacement = "hero-bottom"
        public static let navBack = "leading"
        public static let sheetClose = "trailing"
        public static let permissionSkip = "always-visible"
        public static let darkAppearance = "required"
        public static let iconWeight = "semibold"
        public static let iconSize: Double = 16
        /// A disabled control's opacity (secondary buttons, press-style cards).
        public static let disabledOpacity: Double = 0.45
        public static let safeInset: Double = 16
    }

    /// The whole haptic vocabulary. `ForgeHaptics` plays these; nothing else
    /// in the apps reaches for a feedback generator directly.
    public enum Haptic: String, CaseIterable, Sendable {
        /// Pickers, segmented controls, tabs, chips.
        case selection
        /// Primary buttons and deliberate taps: a light impact.
        case press
        /// A workout or set logged, a goal closed.
        case success
        /// Something needs attention (an age gate, a sync that came back empty).
        case warning
        /// A failure the person can see on screen.
        case error

        public var token: String {
            switch self {
            case .selection: return "selection"
            case .press: return "light"
            case .success: return "notification.success"
            case .warning: return "notification.warning"
            case .error: return "notification.error"
            }
        }
    }

    public static let bannedPhrases = [
        "diagnos", "treat", "prescribe", "cure", "medical advice",
        "recovery-first", "recovery week", "Adaptive Recovery"
    ]

    public static let neverExpandARIA = true
    public static let ariaRole = "lifestyle coach"

    public static func containsBannedPhrase(_ line: String) -> String? {
        let lower = line.lowercased()
        return bannedPhrases.first { lower.contains($0.lowercased()) }
    }
}
